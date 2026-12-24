local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local jp = require("spring-tools.java_parser")
local schema = require("spring-tools.schema_parser")
local indexer = require("spring-tools.indexer")

local M = {}

M.endpoints = {}
M.grpc_endpoints = {}
M.graphql_endpoints = {}
M.runtime_endpoints = {}
M.runtime_grpc = {}
M.runtime_graphql = {}

local grpc_method_order = { UNARY = 1, SERVER_STREAM = 2, CLIENT_STREAM = 3, BIDI_STREAM = 4 }
local graphql_operation_order = { QUERY = 1, MUTATION = 2, SUBSCRIPTION = 3, SCHEMA = 4, DATA = 5 }

local function simple_service_name(full)
  return (full or ""):match("([^.]+)$") or full
end

local function merge_grpc(proto_endpoints, impl_endpoints)
  local by_simple = {}
  for _, ep in ipairs(proto_endpoints) do
    local simple = simple_service_name(ep.full_service or ep.service)
    by_simple[simple] = by_simple[simple] or {}
    table.insert(by_simple[simple], ep)
  end

  local merged = {}
  local seen = {}
  local used_proto = {}

  for _, ep in ipairs(impl_endpoints) do
    local match = nil
    for _, candidate in ipairs(by_simple[ep.service] or {}) do
      if candidate.rpc and ep.rpc and candidate.rpc:lower() == ep.rpc:lower() then
        match = candidate
        break
      end
    end

    local entry
    if match then
      used_proto[match.path] = true
      entry = vim.tbl_extend("force", match, {
        file = ep.file,
        line = ep.line,
        mtime = ep.mtime,
        implementation = true,
        type_name = ep.type_name,
        proto_file = match.file,
        proto_line = match.line,
      })
    else
      entry = ep
    end

    if entry.path and not seen[entry.path] then
      seen[entry.path] = true
      table.insert(merged, entry)
    end
  end

  for _, ep in ipairs(proto_endpoints) do
    if not used_proto[ep.path] and not seen[ep.path] then
      seen[ep.path] = true
      table.insert(merged, ep)
    end
  end

  table.sort(merged, function(a, b)
    local sa, sb = a.full_service or a.service or "", b.full_service or b.service or ""
    if sa ~= sb then return sa < sb end
    local oa, ob = grpc_method_order[a.method] or 99, grpc_method_order[b.method] or 99
    if oa ~= ob then return oa < ob end
    return (a.rpc or "") < (b.rpc or "")
  end)

  return merged
end

local function merge_graphql(schema_ops, code_ops)
  local by_name = {}
  for i, op in ipairs(code_ops) do
    by_name[op.name] = by_name[op.name] or {}
    table.insert(by_name[op.name], i)
  end

  local merged = {}
  local seen = {}
  local used_code = {}

  for _, op in ipairs(schema_ops) do
    local key = op.operation .. ":" .. op.name
    if not seen[key] then
      local match_idx = nil
      for _, idx in ipairs(by_name[op.name] or {}) do
        local code = code_ops[idx]
        if not used_code[idx]
          and (code.operation == op.operation or code.operation == "SCHEMA" or code.operation == "DATA") then
          match_idx = idx
          break
        end
      end
      if match_idx then
        used_code[match_idx] = true
        local code = code_ops[match_idx]
        table.insert(merged, vim.tbl_extend("force", op, {
          file = code.file,
          line = code.line,
          mtime = code.mtime,
          method_name = code.method_name,
          implementation = true,
          schema_file = op.file,
          schema_line = op.line,
        }))
      else
        table.insert(merged, op)
      end
      seen[key] = true
    end
  end

  for i, op in ipairs(code_ops) do
    if not used_code[i] then
      local key = op.operation .. ":" .. op.name
      if not seen[key] then
        seen[key] = true
        table.insert(merged, op)
      end
    end
  end

  table.sort(merged, function(a, b)
    local oa, ob = graphql_operation_order[a.operation] or 99, graphql_operation_order[b.operation] or 99
    if oa ~= ob then return oa < ob end
    return (a.name or "") < (b.name or "")
  end)

  return merged
end

function M.extract_path(annotation_line)
  local path = annotation_line:match("%((.*)%)")
  if not path then return "" end

  path = path:gsub('"', ""):gsub("'", "")
  path = path:match("^%s*(.-)%s*$")

  local parts = vim.split(path, ",")
  for _, part in ipairs(parts) do
    part = part:gsub("^%s*(.-)%s*$", "%1")
    if not part:match("=") then
      return part
    end
    local val = part:match("value%s*=%s*(.*)")
    if val then
      return val:gsub('"', ""):gsub("'", "")
    end
  end
  return ""
end

function M.determine_method(mapping_type, annotation_line)
  local default_method = jp.http_methods[mapping_type]
  if mapping_type == "RequestMapping" then
    local method_str = annotation_line:match("method%s*=%s*RequestMethod%.(%w+)")
    if not method_str then
      method_str = annotation_line:match("method%s*=%s*(%w+)")
    end
    if method_str then
      return method_str
    end
    return "GET"
  end
  return default_method
end

local function cache_is_valid(cached, project_root, current_files)
  for _, list in ipairs({ cached.rest or {}, cached.grpc or {}, cached.graphql or {} }) do
    for _, entry in ipairs(list) do
      if utils.file_modified_since(entry.file, entry.mtime) then
        return false
      end
    end
  end
  for _, entry in ipairs(cached.schema_files or {}) do
    if utils.file_modified_since(entry.file, entry.mtime) then
      return false
    end
  end
  -- notice new/deleted source files (stored file->mtime signature)
  if project_root then
    local sig = cached.files
    if not sig then return false end
    local current = current_files or utils.find_java_files(project_root)
    local n = 0
    for _ in pairs(sig) do n = n + 1 end
    if n ~= #current then return false end
    for _, f in ipairs(current) do
      if sig[f] == nil or utils.file_modified_since(f, sig[f]) then return false end
    end
  end
  return true
end

local function try_cached(cached, project_root, current_files)
  if not (cached and type(cached) == "table" and cached.rest and cache_is_valid(cached, project_root, current_files)) then
    return false
  end
  M.endpoints = cached.rest
  M.feign_clients = cached.feign or {}
  M.grpc_endpoints = cached.grpc or {}
  M.graphql_endpoints = cached.graphql or {}
  local graphql_path = (config.options.endpoints and config.options.endpoints.graphql_path) or "/graphql"
  for _, ep in ipairs(M.graphql_endpoints) do
    ep.path = graphql_path
  end
  return true
end

local function new_state()
  return { rest = {}, feign = {}, grpc_impls = {}, graphql_code = {}, filesig = {} }
end

local function process_file(state, file)
  local mtime = vim.fn.getftime(file)
  state.filesig[file] = mtime
  local parsed = jp.parse_file_cached(file)
  if not parsed then return end

  for _, ep in ipairs(jp.find_endpoints(parsed, file)) do
    ep.mtime = mtime
    table.insert(state.rest, ep)
  end
  for _, ep in ipairs(jp.find_grpc_services(parsed, file)) do
    ep.mtime = mtime
    table.insert(state.grpc_impls, ep)
  end
  if jp.find_feign_clients then
    local okf, clients = pcall(jp.find_feign_clients, parsed, file)
    if okf and clients then
      for _, c in ipairs(clients) do c.mtime = mtime; table.insert(state.feign, c) end
    end
  end
  for _, ep in ipairs(jp.find_graphql_operations(parsed, file)) do
    ep.mtime = mtime
    table.insert(state.graphql_code, ep)
  end
  -- shared parse: cache owns cleanup (indexer)
end

local function finish(state, project_root)
  local proto_endpoints = {}
  local graphql_schema = {}
  local schema_watch = {}
  for _, file in ipairs(schema.find_schema_files(project_root)) do
    local mtime = vim.fn.getftime(file)
    table.insert(schema_watch, { file = file, mtime = mtime })
    if file:match("%.proto$") then
      for _, ep in ipairs(schema.parse_proto(file)) do
        ep.mtime = mtime
        table.insert(proto_endpoints, ep)
      end
    else
      for _, ep in ipairs(schema.parse_graphql_schema(file)) do
        ep.mtime = mtime
        table.insert(graphql_schema, ep)
      end
    end
  end

  -- Publish this scan's (per-scan state) results to the module globals
  -- for legacy/single-project readers. Chunked async scans for other
  -- roots may run interleaved, but they accumulate into their own state
  -- lists and their callbacks receive their own snapshot, so they can
  -- no longer reset/corrupt this scan's REST list mid-flight.
  M.endpoints = state.rest
  M.feign_clients = state.feign
  M.grpc_endpoints = merge_grpc(proto_endpoints, state.grpc_impls)
  M.graphql_endpoints = merge_graphql(graphql_schema, state.graphql_code)

  local graphql_path = (config.options.endpoints and config.options.endpoints.graphql_path) or "/graphql"
  for _, ep in ipairs(M.graphql_endpoints) do
    ep.path = graphql_path
  end

  local cache_key = "endpoint_index_v3:" .. project_root
  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data[cache_key] = {
    feign = M.feign_clients,
    rest = M.endpoints,
    grpc = M.grpc_endpoints,
    graphql = M.graphql_endpoints,
    schema_files = schema_watch,
    files = state.filesig,
  }
  utils.mark_dirty()
  utils.save_cache()

  return M.endpoints
end

function M.scan_endpoints(dir)
  dir = dir or vim.fn.getcwd()
  local project_root = utils.find_project_root(dir)
  if not project_root then
    return {}
  end

  local cache_key = "endpoint_index_v3:" .. project_root
  local cached = utils.cache.data and utils.cache.data[cache_key]
  if try_cached(cached, project_root) then return M.endpoints end

  local state = new_state()
  for _, file in ipairs(utils.find_java_files(project_root)) do
    process_file(state, file)
  end
  return finish(state, project_root)
end

-- Non-blocking variant: background file discovery + time-sliced chunked
-- processing (see spring-tools.indexer.each_chunked). cb(result) fires
-- on the main loop when done, where result = { rest, grpc, graphql,
-- feign } snapshot for THIS root (safe even if another root's scan
-- finishes afterwards). Concurrent calls for the same root share one
-- run; different roots run independently (pending is keyed by root).
M._async_pending = {}

function M._has_pending()
  return next(M._async_pending) ~= nil
end

function M.scan_endpoints_async(dir, cb)
  cb = cb or function() end
  local project_root = utils.find_project_root(dir or vim.fn.getcwd())
  if not project_root then cb({ rest = {}, grpc = {}, graphql = {} }); return end
  local pending = M._async_pending[project_root]
  if pending then
    pending.cbs[#pending.cbs + 1] = cb
    return
  end
  pending = { root = project_root, cbs = { cb } }
  M._async_pending[project_root] = pending
  local function drain(result)
    if M._async_pending[project_root] == pending then
      M._async_pending[project_root] = nil
    end
    for _, fn in ipairs(pending.cbs) do fn(result) end
  end
  utils.find_files_async(project_root, { "*.java", "*.kt" }, function(files)
    local cache_key = "endpoint_index_v3:" .. project_root
    local cached = utils.cache.data and utils.cache.data[cache_key]
    if try_cached(cached, project_root, files) then
      drain({ rest = M.endpoints, grpc = M.grpc_endpoints,
        graphql = M.graphql_endpoints, feign = M.feign_clients })
      return
    end
    local state = new_state()
    indexer.each_chunked(files, function(f) process_file(state, f) end,
      { label = "Indexing endpoints" },
      function()
        finish(state, project_root)
        drain({ rest = state.rest, grpc = M.grpc_endpoints,
          graphql = M.graphql_endpoints, feign = state.feign })
      end)
  end)
end

function M.explore()
  M.scan_endpoints()

  if #M.endpoints == 0 then
    utils.notify("No REST endpoints detected", vim.log.levels.INFO)
    return
  end

  local items = {}
  for _, ep in ipairs(M.endpoints) do
    table.insert(items, ep)
  end

  table.sort(items, function(a, b)
    if a.method ~= b.method then
      local order = { GET = 1, POST = 2, PUT = 3, DELETE = 4, PATCH = 5 }
      return (order[a.method] or 99) < (order[b.method] or 99)
    end
    return a.path < b.path
  end)

  utils.pick(items, {
    prompt_title = " REST Endpoints (" .. #M.endpoints .. ") ",
    entry_maker = function(ep)
      return {
        value = ep,
        display = ep.method .. " " .. ep.path .. "  (" .. vim.fn.fnamemodify(ep.file, ":t") .. ")",
        ordinal = ep.method .. " " .. ep.path,
      }
    end,
  }, function(ep)
    local actions = {
      { label = "Jump to definition", ep = ep },
      { label = "Copy curl command", ep = ep },
      { label = "Open in browser", ep = ep },
    }
    utils.pick(actions, { prompt_title = " Endpoint: " .. ep.method .. " " .. ep.path }, function(action)
      if action.label == "Jump to definition" then
        vim.cmd("edit " .. ep.file)
        vim.api.nvim_win_set_cursor(0, { ep.line, 0 })
        vim.cmd("normal! zz")
      elseif action.label == "Copy curl command" then
        M.copy_curl(ep)
      elseif action.label == "Open in browser" then
        M.open_in_browser(ep)
      end
    end)
  end)
end

function M.copy_curl(ep)
  local port = "8080"
  local url = "http://localhost:" .. port .. ep.path
  local curl_cmd = "curl -X " .. ep.method .. " " .. url
  vim.fn.setreg("+", curl_cmd)
  utils.notify("Curl command copied to clipboard: " .. curl_cmd)
end

function M.open_in_browser(ep)
  local port = "8080"
  local url = "http://localhost:" .. port .. ep.path
  if vim.fn.has("mac") == 1 then
    vim.fn.system({ "open", url })
  elseif vim.fn.has("unix") == 1 then
    vim.fn.system({ "xdg-open", url })
  else
    utils.notify("Open in browser not supported on this OS", vim.log.levels.WARN)
  end
  utils.notify("Opening: " .. url)
end

return M

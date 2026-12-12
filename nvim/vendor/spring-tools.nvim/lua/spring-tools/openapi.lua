local utils = require("spring-tools.utils")

local M = {}

local function open_url(url)
  if vim.fn.has("mac") == 1 then
    vim.fn.system({ "open", url })
  elseif vim.fn.has("unix") == 1 then
    vim.fn.system({ "xdg-open", url })
  elseif vim.fn.has("win32") == 1 then
    vim.fn.system({ "cmd", "/c", "start", url })
  end
end

function M.default_url(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  local ports = require("spring-tools.ports")
  local port = "8080"
  local context = ""
  if root then
    port = ports.get_http_port(root) or port
    local props = ports.read_config(root)
    context = props["server.servlet.context-path"] or ""
  end
  return "http://localhost:" .. port .. context .. "/swagger-ui/index.html"
end

function M.docs_url(root)
  local url = M.default_url(root)
  return url:gsub("/swagger%-ui/index%.html$", "/v3/api-docs")
end

function M.open(url)
  url = url or M.default_url()
  open_url(url)
  utils.notify("Opening: " .. url)
end

function M.copy_docs_url()
  local url = M.docs_url()
  vim.fn.setreg("+", url)
  utils.notify("Copied: " .. url)
end

-- ---------------------------------------------------------------------------
-- Static OpenAPI parsing (JSON via vim.json; YAML via a small indentation
-- parser sufficient for paths/operations). Produces endpoint-shaped tables:
-- { method, path, operation_id, summary, tags={}, file, line }
-- ---------------------------------------------------------------------------

local function cap(s) s=tostring(s); return s:sub(1,1):upper()..s:sub(2):lower() end

local HTTP_METHODS = { get = "GET", put = "PUT", post = "POST", delete = "DELETE",
  options = "OPTIONS", head = "HEAD", patch = "PATCH", trace = "TRACE" }

local function endpoints_from_spec(spec, source_file)
  local out = {}
  if type(spec) ~= "table" or type(spec.paths) ~= "table" then return out end
  local base = ""
  if type(spec.servers) == "table" and spec.servers[1] and spec.servers[1].url
    and spec.servers[1].url:find("^/") then
    base = (spec.servers[1].url:gsub("/+$", ""))
  end
  for path, ops in pairs(spec.paths) do
    if type(ops) == "table" then
      for mkey, op in pairs(ops) do
        local method = HTTP_METHODS[mkey:lower()]
        if method and type(op) == "table" then
          out[#out + 1] = {
            method = method,
            path = base .. path,
            operation_id = op.operationId,
            summary = op.summary or op.description,
            tags = op.tags,
            file = source_file,
            line = 1,
            protocol = "rest",
            source = "openapi",
            spec_path = path,
          }
        end
      end
    end
  end
  table.sort(out, function(a, b)
    if a.path ~= b.path then return a.path < b.path end
    return a.method < b.method
  end)
  return out
end
M._from_spec = endpoints_from_spec

--- Minimal YAML paths extractor: walks indentation, collecting
---   paths:  /x:  get:  post: ...  operationId: ...
local function parse_yaml_spec(lines)
  local paths = {}
  local cur_path, cur_op = nil, nil
  local in_paths = false
  local paths_indent = nil
  for _, line in ipairs(lines) do
    if line:match("^%s*#") then goto continue end
    if line:match("^%s*$") then goto continue end
    local indent = #(line:match("^(%s*)"))
    local stripped = line:gsub("^%s+", "")
    if indent == 0 then
      in_paths = stripped:match("^paths:%s*$") ~= nil
      paths_indent = in_paths and indent or nil
      cur_path, cur_op = nil, nil
    elseif in_paths then
      if paths_indent and indent > paths_indent and indent <= paths_indent + 2 then
        local p = stripped:match("^([^:%s]+):")
        if p and p:sub(1, 1) == "/" then
          cur_path = p
          paths[cur_path] = paths[cur_path] or {}
          cur_op = nil
        end
      elseif cur_path then
        local mk = stripped:match("^([%a]+):")
        if mk and HTTP_METHODS[mk:lower()] and indent <= (paths_indent or 0) + 4 then
          cur_op = { }
          paths[cur_path][mk:lower()] = cur_op
        elseif cur_op then
          local oid = stripped:match("^operationId:%s*(.+)$")
          local summ = stripped:match("^summary:%s*(.+)$")
          if oid then cur_op.operationId = oid:gsub("^%s+", ""):gsub("%s+$", ""):gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1") end
          if summ then cur_op.summary = summ:gsub("^%s+", "") end
        end
      end
    end
    ::continue::
  end
  return { paths = paths }
end
M._parse_yaml_spec = parse_yaml_spec

function M.parse_file(file)
  if vim.fn.filereadable(file) ~= 1 then return nil, "not readable: " .. tostring(file) end
  local lines = vim.fn.readfile(file)
  local content = table.concat(lines, "\n")
  if file:match("%.ya?ml$") then
    return endpoints_from_spec(parse_yaml_spec(lines), file)
  end
  local ok, spec = pcall(vim.json.decode, content)
  if not ok or type(spec) ~= "table" then return nil, "invalid JSON spec: " .. file end
  return endpoints_from_spec(spec, file)
end

--- Find a local spec file under the project (openapi.json/yaml, swagger.json, api-docs...).
function M.find_spec_file(root)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local candidates = {
    "openapi.json", "openapi.yaml", "openapi.yml",
    "swagger.json", "swagger.yaml", "swagger.yml",
    "api-docs.json", "src/main/resources/openapi.json", "src/main/resources/openapi.yaml",
    "src/main/resources/swagger.json", "docs/openapi.json", "docs/openapi.yaml",
  }
  for _, c in ipairs(candidates) do
    local p = root .. "/" .. c
    if vim.fn.filereadable(p) == 1 then return p end
  end
  -- shallow search for any *openapi*.json/yaml within 3 levels
  for _, pat in ipairs({ "*openapi*.json", "*openapi*.yaml", "*openapi*.yml", "*swagger*.json" }) do
    local hits = vim.fn.globpath(root, "**/" .. pat, false, true)
    table.sort(hits, function(a, b) return #a < #b end)
    if hits[1] then return hits[1] end
  end
  return nil
end

--- Fetch the live /v3/api-docs JSON and parse it. cb(endpoints, err)
function M.fetch_live(root, cb)
  local url = M.docs_url(root)
  local stdout = {}
  utils.job_start({ "curl", "-s", "--max-time", "10", url }, {
    on_stdout = function(_, d) for _, l in ipairs(d or {}) do stdout[#stdout + 1] = l end end,
    on_exit = function(_, code)
      vim.schedule(function()
        local body = table.concat(stdout, "\n")
        if code ~= 0 or body == "" then cb(nil, "fetch failed (" .. code .. ") — is the app running with springdoc?"); return end
        local ok, spec = pcall(vim.json.decode, body)
        if not ok then cb(nil, "invalid JSON from " .. url); return end
        cb(endpoints_from_spec(spec, url))
      end)
    end,
  })
end

--- Compare spec operations against statically-scanned endpoints.
--- Returns { missing_in_code={...}, extra_in_code={...} }
function M.drift(spec_eps, root)
  local eps_mod = require("spring-tools.endpoints")
  eps_mod.scan_endpoints(root)
  local code = {}
  for _, e in ipairs(eps_mod.endpoints or {}) do code[e.method .. " " .. e.path] = e end
  local spec = {}
  for _, e in ipairs(spec_eps or {}) do spec[e.method .. " " .. e.path] = e end
  local missing, extra = {}, {}
  for k, e in pairs(spec) do if not code[k] then missing[#missing + 1] = e end end
  for k, e in pairs(code) do if not spec[k] then extra[#extra + 1] = e end end
  local by = function(a, b) return (a.method .. a.path) < (b.method .. b.path) end
  table.sort(missing, by); table.sort(extra, by)
  return { missing_in_code = missing, extra_in_code = extra }
end
M._drift = M.drift

--- Import spec endpoints as saved requests (name = operationId or METHOD path).
function M.import_requests(spec_eps, root)
  local reqs = require("spring-tools.requests")
  root = root or utils.find_project_root(vim.fn.getcwd())
  local n = 0
  for _, e in ipairs(spec_eps or {}) do
    reqs.save({ method = e.method, path = e.path, project_root = root }, "", e.operation_id or (e.method .. " " .. e.path), root)
    n = n + 1
  end
  utils.notify(("Imported %d OpenAPI endpoints as saved requests"):format(n))
  return n
end

--- Generate a stub @RestController method for one spec operation (string).
function M.stub_for(ep, is_kotlin)
  local meth = (ep.operation_id or ep.method:lower() .. "Operation"):gsub("[^%w_]", "_")
  local path_vars = {}
  for v in (ep.path or ""):gmatch("{([^}]+)}") do path_vars[#path_vars + 1] = v end
  local params = {}
  for _, v in ipairs(path_vars) do params[#params + 1] = "@PathVariable String " .. v end
  if is_kotlin then
    local kparams = {}
    for _, v in ipairs(path_vars) do kparams[#kparams + 1] = "@PathVariable " .. v .. ": String" end
    return {
      "    @" .. cap(ep.method) .. "Mapping(\"" .. ep.path .. "\")",
      "    fun " .. meth .. "(" .. table.concat(kparams, ", ") .. "): ResponseEntity<?> {",
      "        TODO(\"Not yet implemented\")",
      "    }",
    }
  end
  return {
    "    @" .. cap(ep.method) .. "Mapping(\"" .. ep.path .. "\")",
    "    public ResponseEntity<?> " .. meth .. "(" .. table.concat(params, ", ") .. ") {",
    "        throw new UnsupportedOperationException(\"Not yet implemented\");",
    "    }",
  }
end
function M.pick()
  local root = utils.find_project_root(vim.fn.getcwd())
  local function after(eps, source)
    if not eps or #eps == 0 then utils.notify("No endpoints in spec", vim.log.levels.INFO); return end
    utils.pick(eps, {
      prompt_title = " OpenAPI (" .. source .. ", " .. #eps .. ") ",
      entry_maker = function(e)
        return { value = e, display = e.method .. " " .. e.path .. (e.operation_id and ("  " .. e.operation_id) or ""), ordinal = e.method .. " " .. e.path }
      end,
    }, function(e)
      vim.ui.select({ "Send request", "Save as request", "Copy stub method", "Drift vs code" },
        { prompt = e.method .. " " .. e.path .. ": " }, function(choice)
          if not choice then return end
          if choice:find("Send") then
            require("spring-tools.http_client").send(e, "", e.path)
          elseif choice:find("Save") then
            require("spring-tools.requests").save(e, "", e.operation_id or (e.method .. " " .. e.path), root)
          elseif choice:find("stub") then
            local lines = M.stub_for(e, vim.bo.filetype == "kotlin")
            vim.fn.setreg("+", table.concat(lines, "\n"))
            utils.notify("Stub copied to clipboard")
          elseif choice:find("Drift") then
            M.show_drift(eps, root)
          end
        end)
      end)
  end
  local file = M.find_spec_file(root)
  if file then
    local eps, err = M.parse_file(file)
    if eps then after(eps, vim.fn.fnamemodify(file, ":t")); return end
    utils.notify(err or "failed to parse spec", vim.log.levels.WARN)
  end
  utils.notify("Fetching live spec from " .. M.docs_url(root) .. "…")
  M.fetch_live(root, function(eps, err)
    if err then utils.notify(err, vim.log.levels.WARN); return end
    after(eps, "live /v3/api-docs")
  end)
end

function M.show_drift(spec_eps, root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  local function render(eps)
    if not eps then
      utils.notify("Fetching live spec…")
      M.fetch_live(root, function(e, err)
        if err then utils.notify(err, vim.log.levels.WARN); return end
        M.show_drift(e, root)
      end)
      return
    end
    local d = M.drift(eps, root)
    local ui = require("spring-tools.ui")
    local lines = { ("OpenAPI drift — spec: %d ops"):format(#eps), "" }
    lines[#lines + 1] = ("In spec, missing in code (%d):"):format(#d.missing_in_code)
    for _, e in ipairs(d.missing_in_code) do lines[#lines + 1] = "  " .. e.method .. " " .. e.path end
    lines[#lines + 1] = ""
    lines[#lines + 1] = ("In code, not in spec (%d):"):format(#d.extra_in_code)
    for _, e in ipairs(d.extra_in_code) do lines[#lines + 1] = "  " .. e.method .. " " .. e.path end
    local buf, _ = ui.create_float_win({ width = 100, height = math.min(#lines + 4, 40), title = " OpenAPI Drift " })
    ui.set_lines(buf, lines)
    vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
  end
  if spec_eps then render(spec_eps) else render(nil) end
end

return M

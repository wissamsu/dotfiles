local utils = require("spring-tools.utils")

local M = {}

local graphql_root_types = {
  Query = "QUERY",
  Mutation = "MUTATION",
  Subscription = "SUBSCRIPTION",
}

local function read_lines(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok then return nil end
  return lines
end

local function count_char(line, ch)
  local n = 0
  for i = 1, #line do
    if line:sub(i, i) == ch then n = n + 1 end
  end
  return n
end

local function count_braces(line)
  return count_char(line, "{"), count_char(line, "}")
end

local function strip_proto_comments(line, in_block)
  if in_block then
    local end_idx = line:find("*/", 1, true)
    if not end_idx then return "", true end
    line = line:sub(end_idx + 2)
    in_block = false
  end
  while true do
    local block_start = line:find("/*", 1, true)
    local line_start = line:find("//", 1, true)
    if block_start and (not line_start or block_start < line_start) then
      local block_end = line:find("*/", block_start + 2, true)
      if block_end then
        line = line:sub(1, block_start - 1) .. line:sub(block_end + 2)
      else
        return line:sub(1, block_start - 1), true
      end
    elseif line_start then
      return line:sub(1, line_start - 1), false
    else
      return line, false
    end
  end
end

function M.find_schema_files(root)
  local cmd = table.concat({
    "find", utils.escape_shell_arg(root),
    "\\( -type d \\( -name .git -o -name target -o -name build -o -name out -o -name node_modules -o -name .gradle \\) -prune \\)",
    "-o", "-type", "f", "\\(",
    "-name", "'*.proto'", "-o",
    "-name", "'*.graphqls'", "-o",
    "-name", "'*.graphql'",
    "\\)", "-print",
  }, " ")
  local handle = io.popen(cmd)
  if not handle then return {} end
  local result = handle:read("*a")
  handle:close()
  local files = {}
  for f in vim.gsplit(result, "\n", { plain = true, trimempty = true }) do
    table.insert(files, f)
  end
  return files
end

function M.parse_proto(file_path)
  local lines = read_lines(file_path)
  if not lines then return {} end

  local endpoints = {}
  local package = ""
  local depth = 0
  local service = nil
  local service_depth = nil
  local in_block = false
  local pending = nil

  local function flush_pending()
    if not pending then return end
    local text = pending.text
    local req_stream = text:match("%(%s*stream%s")
    local res_stream = text:match("returns%s*%(%s*stream%s")
    local method
    if req_stream and res_stream then
      method = "BIDI_STREAM"
    elseif req_stream then
      method = "CLIENT_STREAM"
    elseif res_stream then
      method = "SERVER_STREAM"
    else
      method = "UNARY"
    end
    local svc = pending.service or ""
    local full = (package ~= "" and package .. "." or "") .. svc
    endpoints[#endpoints + 1] = {
      protocol = "grpc",
      service = svc,
      full_service = full,
      rpc = pending.name,
      method = method,
      path = "/" .. full .. "/" .. pending.name,
      file = file_path,
      line = pending.line,
    }
    pending = nil
  end

  for i, raw in ipairs(lines) do
    local line
    line, in_block = strip_proto_comments(raw, in_block)

    if pending then
      pending.text = pending.text .. " " .. line
      if line:find(";", 1, true) then flush_pending() end
    else
      local pkg = line:match("^%s*package%s+([%w_%.]+)%s*;")
      if pkg then package = pkg end

      local svc = line:match("^%s*service%s+([%w_]+)%s*{")
      if svc then
        service = svc
        service_depth = depth + 1
      end

      if service and service_depth and depth == service_depth then
        local rpc_name = line:match("^%s*rpc%s+([%w_]+)")
        if rpc_name then
          pending = { name = rpc_name, text = line, line = i, service = service }
          if line:find(";", 1, true) then flush_pending() end
        end
      end
    end

    local opens, closes = count_braces(line)
    local new_depth = depth + opens - closes
    if service and service_depth and new_depth < service_depth then
      flush_pending()
      service = nil
      service_depth = nil
    end
    depth = new_depth
  end
  flush_pending()

  return endpoints
end

function M.parse_graphql_schema(file_path)
  local lines = read_lines(file_path)
  if not lines then return {} end

  local fields = {}
  local current_type = nil
  local depth = 0
  local parens = 0
  local in_description = false

  for i, raw in ipairs(lines) do
    local line = raw

    if in_description then
      local close = line:find('"""', 1, true)
      if close then
        line = line:sub(close + 3)
        in_description = false
      else
        line = ""
      end
    end
    while true do
      local open = line:find('"""', 1, true)
      if not open then break end
      local close = line:find('"""', open + 3, true)
      if close then
        line = line:sub(1, open - 1) .. line:sub(close + 3)
      else
        line = line:sub(1, open - 1)
        in_description = true
        break
      end
    end

    local hash = line:find("#", 1, true)
    if hash then line = line:sub(1, hash - 1) end

    local opens, closes = count_braces(line)

    if parens > 0 then
      parens = parens + count_char(line, "(") - count_char(line, ")")
      if parens < 0 then parens = 0 end
    else
      if depth == 0 then
        local type_name = line:match("^%s*extend%s+type%s+([%w_]+)")
          or line:match("^%s*type%s+([%w_]+)")
        if type_name then
          current_type = graphql_root_types[type_name]
        end
      end

      if current_type and depth == 1 then
        local field_name = line:match("^%s*([%w_]+)%s*[%(:]")
        if field_name then
          fields[#fields + 1] = {
            protocol = "graphql",
            source = "schema",
            operation = current_type,
            name = field_name,
            file = file_path,
            line = i,
          }
          parens = count_char(line, "(") - count_char(line, ")")
          if parens < 0 then parens = 0 end
        end
      end
    end

    depth = depth + opens - closes
    if depth <= 0 then
      depth = 0
      current_type = nil
    end
  end

  return fields
end

function M.find_graphql_operations(root)
  local operations = {}
  for _, file in ipairs(M.find_schema_files(root)) do
    if file:match("%.graphqls?$") then
      local parsed = M.parse_graphql_schema(file)
      for _, op in ipairs(parsed) do
        operations[#operations + 1] = op
      end
    end
  end
  return operations
end

function M.find_grpc_endpoints(root)
  local endpoints = {}
  for _, file in ipairs(M.find_schema_files(root)) do
    if file:match("%.proto$") then
      local parsed = M.parse_proto(file)
      for _, ep in ipairs(parsed) do
        endpoints[#endpoints + 1] = ep
      end
    end
  end
  return endpoints
end

return M

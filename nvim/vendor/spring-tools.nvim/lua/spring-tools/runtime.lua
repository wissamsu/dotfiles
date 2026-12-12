local utils = require("spring-tools.utils")

local M = {}

local function run(cmd, cb)
  local stdout = {}
  local stderr = {}
  utils.job_start(cmd, {
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do stdout[#stdout + 1] = line end
    end,
    on_stderr = function(_, data)
      for _, line in ipairs(data or {}) do stderr[#stderr + 1] = line end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        cb(code, table.concat(stdout, "\n"), table.concat(stderr, "\n"))
      end)
    end,
  })
end

function M.reflect_grpc(port, cb)
  port = tostring(port or "9090")
  if vim.fn.executable("grpcurl") ~= 1 then
    if cb then cb(nil, "grpcurl is not installed") end
    return
  end
  local address = "localhost:" .. port
  run({ "grpcurl", "-plaintext", "-max-time", "5", address, "list" }, function(code, out, err)
    if code ~= 0 then
      if cb then cb(nil, err ~= "" and err or "gRPC reflection failed") end
      return
    end
    local services = {}
    for line in out:gmatch("[^\r\n]+") do
      local service = line:match("^%s*(.-)%s*$")
      if service ~= "" then services[#services + 1] = service end
    end
    if #services == 0 then
      if cb then cb(nil, "no services returned by reflection") end
      return
    end
    local results = {}
    local remaining = #services
    local failed = false
    for _, service in ipairs(services) do
      run({ "grpcurl", "-plaintext", "-max-time", "5", address, "list", service }, function(method_code, method_out)
        if method_code == 0 then
          for line in method_out:gmatch("[^\r\n]+") do
            local full = line:match("^%s*(.-)%s*$")
            if full ~= "" then
              local rpc = full:match("([%w_]+)$") or full
              results[#results + 1] = {
                protocol = "grpc",
                runtime = true,
                service = service:match("([%w_]+)$") or service,
                full_service = service,
                rpc = rpc,
                method = "UNARY",
                path = "/" .. service .. "/" .. rpc,
              }
            end
          end
        else
          failed = true
        end
        remaining = remaining - 1
        if remaining == 0 then
          if #results == 0 then
            if cb then cb(nil, failed and "could not list methods via reflection" or "no methods found") end
            return
          end
          table.sort(results, function(a, b) return a.path < b.path end)
          if cb then cb(results) end
        end
      end)
    end
  end)
end

function M.introspect_graphql(port, path, cb)
  port = tostring(port or "8080")
  path = path or "/graphql"
  if vim.fn.executable("curl") ~= 1 then
    if cb then cb(nil, "curl is not installed") end
    return
  end
  local query = "query SpringToolsIntrospection { __schema { queryType { fields { name } } mutationType { fields { name } } subscriptionType { fields { name } } } }"
  local payload = vim.json.encode({ query = query })
  local cmd = {
    "curl", "-s", "--connect-timeout", "3", "--max-time", "10",
    "-X", "POST", "http://localhost:" .. port .. path,
    "-H", "Content-Type: application/json",
    "--data-raw", payload,
  }
  run(cmd, function(code, out, err)
    if code ~= 0 or out == "" then
      if cb then cb(nil, err ~= "" and err or "GraphQL introspection failed") end
      return
    end
    local ok, data = pcall(vim.json.decode, out)
    if not ok or type(data) ~= "table" or type(data.data) ~= "table" then
      if cb then cb(nil, "introspection is disabled or returned invalid JSON") end
      return
    end
    local schema = data.data.__schema or {}
    local results = {}
    local types = {
      { key = "queryType", operation = "QUERY" },
      { key = "mutationType", operation = "MUTATION" },
      { key = "subscriptionType", operation = "SUBSCRIPTION" },
    }
    for _, t in ipairs(types) do
      local root = schema[t.key]
      for _, field in ipairs(root and root.fields or {}) do
        if field.name then
          results[#results + 1] = {
            protocol = "graphql",
            runtime = true,
            operation = t.operation,
            name = field.name,
            path = path,
          }
        end
      end
    end
    if #results == 0 then
      if cb then cb(nil, "no GraphQL operations returned") end
      return
    end
    if cb then cb(results) end
  end)
end

return M

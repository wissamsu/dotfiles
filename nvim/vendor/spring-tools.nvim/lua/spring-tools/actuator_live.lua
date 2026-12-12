local utils = require("spring-tools.utils")

local M = {}

local function parse_predicate(predicate)
  local methods = {}
  local prefix = predicate:match("^{([^%[]*)%[")
  if prefix then
    for m in prefix:gmatch("%u+") do methods[#methods + 1] = m end
  end
  if #methods == 0 then methods[1] = "ANY" end
  local path = predicate:match("%[([^%]]+)%]") or predicate
  return methods, path
end

local function collect_mappings(data)
  local results = {}
  local seen = {}

  local function walk(value)
    if type(value) ~= "table" then return end
    if type(value.predicate) == "string" then
      local methods, path = parse_predicate(value.predicate)
      local handler = value.handler
      if type(handler) ~= "string" then handler = nil end
      for _, method in ipairs(methods) do
        local key = method .. " " .. path .. " " .. tostring(handler or "")
        if not seen[key] then
          seen[key] = true
          results[#results + 1] = {
            protocol = "rest",
            runtime = true,
            source = "actuator",
            method = method,
            path = path,
            handler = handler,
            details_text = value.predicate,
          }
        end
      end
    end
    for _, child in pairs(value) do
      if type(child) == "table" then walk(child) end
    end
  end

  walk(data)
  table.sort(results, function(a, b)
    if a.path ~= b.path then return a.path < b.path end
    return a.method < b.method
  end)
  return results
end

function M.fetch(root, port, cb)
  port = port or "8080"
  local cmd = {
    "curl", "-s", "--connect-timeout", "3", "--max-time", "10",
    "http://localhost:" .. tostring(port) .. "/actuator/mappings",
  }
  local stdout = {}
  utils.job_start(cmd, {
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do stdout[#stdout + 1] = line end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        if code ~= 0 then
          cb(nil, "curl exited with code " .. code)
          return
        end
        local body = table.concat(stdout, "\n")
        if body == "" then
          cb(nil, "empty response (is Actuator mappings exposed?)")
          return
        end
        local ok, data = pcall(vim.json.decode, body)
        if not ok or type(data) ~= "table" then
          cb(nil, "invalid Actuator mappings response")
          return
        end
        local results = collect_mappings(data)
        if #results == 0 then
          cb(nil, "no runtime mappings found (check management.endpoints.web.exposure.include)")
          return
        end
        for _, ep in ipairs(results) do ep.project_root = root end
        cb(results)
      end)
    end,
  })
end

function M.health(root, port, cb)
  port = port or "8080"
  local cmd = {
    "curl", "-s", "--connect-timeout", "3", "--max-time", "10",
    "http://localhost:" .. tostring(port) .. "/actuator/health",
  }
  local stdout = {}
  utils.job_start(cmd, {
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do stdout[#stdout + 1] = line end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        local body = table.concat(stdout, "\n")
        if code ~= 0 or body == "" then
          if cb then cb(nil, "health endpoint unreachable") end
          return
        end
        local ok, data = pcall(vim.json.decode, body)
        if ok and type(data) == "table" then
          local status = data.status or "UNKNOWN"
          local details = {}
          for name, comp in pairs(data.components or {}) do
            details[#details + 1] = name .. "=" .. tostring(comp.status)
          end
          table.sort(details)
          if cb then cb(status, details) end
        else
          if cb then cb(nil, "invalid health response") end
        end
      end)
    end,
  })
end

M._collect_mappings = collect_mappings

return M

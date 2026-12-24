local config = require("spring-tools.config")
local utils = require("spring-tools.utils")

local M = {}

local function parse_properties(lines)
  local props = {}
  for _, raw in ipairs(lines) do
    local line = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if line ~= "" and not line:match("^[#!]") then
      local key, value = line:match("^([^=:]+)[=:](.*)$")
      if key then
        key = key:gsub("%s+$", "")
        value = value:gsub("^%s+", ""):gsub("%s+$", "")
        props[key] = value
      end
    end
  end
  return props
end

local function parse_yaml(lines)
  local props = {}
  local stack = {}
  for _, raw in ipairs(lines) do
    if not raw:match("^%s*#") and not raw:match("^%s*%-") then
      local indent = #(raw:match("^(%s*)"))
      local stripped = raw:gsub("^%s+", ""):gsub("%s+$", "")
      local key, value = stripped:match("^([%w%.%-_]+):%s*(.*)$")
      if key then
        while #stack > 0 and stack[#stack].indent >= indent do
          table.remove(stack)
        end
        local full = {}
        for _, s in ipairs(stack) do full[#full + 1] = s.key end
        full[#full + 1] = key
        local full_key = table.concat(full, ".")
        if value ~= "" and not value:match("^[|>]") then
          value = value:gsub("%s+#.*$", "")
          value = value:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
          props[full_key] = value
        else
          table.insert(stack, { key = key, indent = indent })
        end
      end
    end
  end
  return props
end

-- Short-TTL cache: read_config glob+reads every application*.properties/
-- yml under 4 dirs, and the dashboard poll reaches it every 1s (via
-- get_port -> get_http_port, twice when server.port is unset). 5s is
-- ample for port/display purposes; a BufWritePost on a config file
-- (below) invalidates immediately, and M.invalidate_config_cache()
-- exists for explicit callers/tests. Callers must not mutate the
-- returned table.
M._config_cache = {}
local CONFIG_CACHE_TTL = 5

function M.invalidate_config_cache(root)
  if root then M._config_cache[root] = nil else M._config_cache = {} end
end

function M.read_config(root)
  if not root then return {} end
  local hit = M._config_cache[root]
  if hit and (os.time() - hit.time) < CONFIG_CACHE_TTL then return hit.result end
  local dirs = {
    root .. "/src/main/resources",
    root .. "/src/main/resources/config",
    root .. "/config",
    root,
  }
  local base, profile_files = {}, {}
  local seen = {}
  for _, dir in ipairs(dirs) do
    if vim.fn.isdirectory(dir) == 1 then
      for _, pat in ipairs({ "application.*", "bootstrap.*", "application-*.*", "bootstrap-*.*" }) do
        for _, f in ipairs(vim.fn.globpath(dir, pat, false, true)) do
          if not seen[f] and (f:match("%.properties$") or f:match("%.ya?ml$")) then
            seen[f] = true
            if f:match("application%-") or f:match("bootstrap%-") then
              profile_files[#profile_files + 1] = f
            else
              base[#base + 1] = f
            end
          end
        end
      end
    end
  end

  local result = {}
  local function merge(files)
    for _, f in ipairs(files) do
      local ok, lines = pcall(vim.fn.readfile, f)
      if ok and lines then
        local props = f:match("%.properties$") and parse_properties(lines) or parse_yaml(lines)
        for k, v in pairs(props) do result[k] = v end
      end
    end
  end

  merge(base)
  local active = result["spring.profiles.active"]
  local active_names = {}
  if active then
    for name in tostring(active):gmatch("[^,%s%[%]]+") do
      active_names[name] = true
    end
  end
  local ordered_profiles = {}
  local others = {}
  for _, f in ipairs(profile_files) do
    local name = f:match("application%-(.+)%.[^%.]+$") or f:match("bootstrap%-(.+)%.[^%.]+$")
    if name and active_names[name] then
      ordered_profiles[#ordered_profiles + 1] = f
    else
      others[#others + 1] = f
    end
  end
  table.sort(ordered_profiles)
  table.sort(others)
  merge(ordered_profiles)
  merge(others)
  M._config_cache[root] = { result = result, time = os.time() }
  return result
end

-- Saving a config file in-editor invalidates its project's cache (the
-- root is the project dir two levels above src/main/resources, or the
-- file's own dir fallback); simply clearing all roots is cheap and safe.
pcall(function()
  local grp = vim.api.nvim_create_augroup("SpringToolsPortsCache", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = grp,
    pattern = { "application*.properties", "application*.yml", "application*.yaml",
      "bootstrap*.properties", "bootstrap*.yml", "bootstrap*.yaml" },
    callback = function() M.invalidate_config_cache() end,
  })
end)

function M.read_property(root, key)
  local props = M.read_config(root)
  return props[key]
end

function M.get_http_port(root)
  local port = M.read_property(root, "server.port")
  if port and tonumber(port) and tonumber(port) > 0 then return tostring(port) end
  local management = M.read_property(root, "management.server.port")
  if management and tonumber(management) and tonumber(management) > 0 then return tostring(management) end
  return nil
end

function M.get_grpc_port(root)
  for _, key in ipairs({
    "grpc.server.port", "grpc.port", "spring.grpc.server.port",
    "net.devh.boot.grpc.server.port",
  }) do
    local port = M.read_property(root, key)
    if port and tonumber(port) and tonumber(port) > 0 then return tostring(port) end
  end
  local fallback = config.options.endpoints and config.options.endpoints.grpc_port
  return fallback or "9090"
end

function M.get_graphql_path(root)
  if root then
    local path = M.read_property(root, "spring.graphql.path")
    if path and path ~= "" then return path end
  end
  return (config.options.endpoints and config.options.endpoints.graphql_path) or "/graphql"
end

function M.list_profiles(root)
  local names = { default = true }
  local dirs = { root .. "/src/main/resources", root .. "/src/main/resources/config", root .. "/config", root }
  for _, dir in ipairs(dirs) do
    if vim.fn.isdirectory(dir) == 1 then
      for _, pat in ipairs({ "application-*.properties", "application-*.yml", "application-*.yaml" }) do
        for _, f in ipairs(vim.fn.globpath(dir, pat, false, true)) do
          local name = f:match("application%-(.+)%.[^%.]+$")
          if name then names[name] = true end
        end
      end
    end
  end
  local list = {}
  for name in pairs(names) do list[#list + 1] = name end
  table.sort(list)
  return list
end

function M.get_active_profile(root)
  if not root then return nil end
  local key = "profile:" .. root
  local saved = utils.cache.data and utils.cache.data[key]
  if saved and saved ~= "" then return saved end
  local active = M.read_property(root, "spring.profiles.active")
  if active then
    return (active:match("([^,%s]+)"))
  end
  return "default"
end

function M.set_active_profile(root, profile)
  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data["profile:" .. root] = profile
  utils.mark_dirty()
  utils.save_cache()
end

function M.profile_file(root, profile)
  if not profile or profile == "default" then return nil end
  local resources = root .. "/src/main/resources"
  for _, ext in ipairs({ "properties", "yml", "yaml" }) do
    local path = resources .. "/application-" .. profile .. "." .. ext
    if vim.fn.filereadable(path) == 1 then return path end
  end
  return nil
end

return M

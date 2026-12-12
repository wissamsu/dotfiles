local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local project_mod = require("spring-tools.project")

local M = {}

local function normalize_base(url)
  if not url or url == "" then return nil end
  local base = tostring(url):gsub("/+$", "")
  if not base:find("/eureka$", 1, false) then base = base .. "/eureka" end
  return base
end
M._normalize_base = normalize_base

--- Display-safe base: strip any userinfo credentials.
function M.redact(url)
  if not url then return "?" end
  return (tostring(url):gsub("://[^/@]+@", "://***@"))
end

local function leaf_projects()
  local projs = {}
  local list = project_mod.is_multi_project()
    and project_mod.get_workspace_projects()
    or { project_mod.get_active_project() }
  for _, p in ipairs(list or {}) do
    if p and not p.is_virtual then projs[#projs + 1] = p end
  end
  local leaves = {}
  for _, a in ipairs(projs) do
    local ancestor = false
    for _, b in ipairs(projs) do
      if a.root ~= b.root and b.root:sub(1, #a.root + 1) == a.root .. "/" then ancestor = true end
    end
    if not ancestor then leaves[#leaves + 1] = a end
  end
  return leaves
end

--- Eureka server base URL: setup option first, then the first workspace
--- project's eureka.client.serviceUrl.defaultZone, else localhost:8761.
function M.server_url()
  local opt = config.options.eureka and config.options.eureka.url
  local base = normalize_base(opt)
  if base then return base end
  local ports = require("spring-tools.ports")
  for _, p in ipairs(leaf_projects()) do
    local zone = ports.read_property(p.root, "eureka.client.serviceUrl.defaultZone")
    if zone and zone ~= "" then
      -- Resolve ${ENV:default} placeholders (common in application.yaml).
      zone = tostring(zone):gsub("%${([^}:]+)(:?)([^}]*)}", function(name, colon, default)
        local v = vim.env[name]
        if v ~= nil and v ~= "" then return v end
        return colon == ":" and default or ""
      end)
      local first = zone:match("^%s*([^,%s]+)")
      base = normalize_base(first)
      if base then return base end
    end
  end
  return "http://localhost:8761/eureka"
end

local function as_list(v)
  if v == nil then return {} end
  if type(v) == "table" and v[1] ~= nil then return v end
  if type(v) == "table" then return { v } end
  return {}
end
M._as_list = as_list

local function instance_port(inst)
  local p = inst and inst.port
  if type(p) == "table" then return p["$"] end
  return p
end

--- Parse a decoded /eureka/apps payload into
--- { { name=, instances={ {id,host,ip,app,status,port,vip,home,health,status_page} } } }
--- sorted by app name. Eureka collapses single-element arrays into objects.
function M.parse_apps(data)
  local apps = {}
  local raw = data and data.applications and data.applications.application
  for _, app in ipairs(as_list(raw)) do
    local instances = {}
    for _, inst in ipairs(as_list(app.instance)) do
      if type(inst) == "table" then
        instances[#instances + 1] = {
          id = inst.instanceId, host = inst.hostName, ip = inst.ipAddr,
          app = inst.app or app.name, status = inst.status or "?",
          port = instance_port(inst), vip = inst.vipAddress,
          home = inst.homePageUrl, health = inst.healthCheckUrl,
          status_page = inst.statusPageUrl,
          lease = inst.leaseInfo, data_center = inst.dataCenterInfo,
          raw = inst,
        }
      end
    end
    table.sort(instances, function(a, b) return tostring(a.id) < tostring(b.id) end)
    apps[#apps + 1] = { name = app.name or "?", instances = instances }
  end
  table.sort(apps, function(a, b) return tostring(a.name) < tostring(b.name) end)
  return apps
end

--- GET /eureka/apps. cb(apps_or_nil, err, raw_body)
function M.fetch_apps(cb, opts)
  opts = opts or {}
  local url = normalize_base(opts.url) or M.server_url()
  local timeout = (config.options.eureka and config.options.eureka.timeout) or 10
  local stdout, stderr = {}, {}
  utils.job_start({
    "curl", "-s", "--connect-timeout", "3", "--max-time", tostring(timeout),
    "-H", "Accept: application/json", url .. "/apps",
  }, {
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do stdout[#stdout + 1] = line end
    end,
    on_stderr = function(_, data)
      for _, line in ipairs(data or {}) do if line ~= "" then stderr[#stderr + 1] = line end end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        local body = table.concat(stdout, "\n")
        if code ~= 0 then
          cb(nil, "curl exited " .. code .. " for " .. M.redact(url) .. ((#stderr > 0) and (" -- " .. stderr[1]) or ""), body)
          return
        end
        if body == "" then cb(nil, "empty response from " .. M.redact(url) .. " (eureka server up?)", body); return end
        local ok, data = pcall(vim.json.decode, body)
        if ok and type(data) == "table" then cb(M.parse_apps(data), nil, body) else cb(nil, "invalid JSON from " .. M.redact(url) .. " (eureka JSON enabled?)", body) end
      end)
    end,
  })
end

local function norm(s)
  return tostring(s or ""):lower():gsub("[^%w]", "")
end

--- Workspace project matching an Eureka app: by normalized project/app
--- name, else by instance home-page port vs the project's server.port.
function M.match_project(app_name, home_url)
  local ports = require("spring-tools.ports")
  local home_port = home_url and tostring(home_url):match("^%w+://[^/]+:(%d+)")
  local projects = leaf_projects()
  for _, p in ipairs(projects) do
    if norm(p.name) == norm(app_name) then return p end
  end
  if home_port then
    for _, p in ipairs(projects) do
      if ports.get_http_port(p.root) == home_port then return p end
    end
  end
  return nil
end

M._leaf_projects = leaf_projects

return M

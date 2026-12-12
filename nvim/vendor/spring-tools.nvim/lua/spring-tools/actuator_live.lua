local utils = require("spring-tools.utils")
local config = require("spring-tools.config")

local M = {}

-- ---------------------------------------------------------------------------
-- Base URL resolution: local (default) or a named remote profile from
--   actuator = { base_url = "https://staging:8443", profiles = { prod = "..." } }
-- A profile name may also be passed explicitly (opts.profile).
-- ---------------------------------------------------------------------------
-- Per-project base overrides (e.g. set from a Eureka instance's
-- homePageUrl on jump). Precedence: explicit profile > actuator.base_url
-- config > per-root override > auto-detected local URL.
M._base_overrides = {}
function M.set_base_override(root, url)
  if root then M._base_overrides[root] = url and tostring(url):gsub("/+$", "") or nil end
end

function M.base_url(root, port, profile)
  local act = config.options.actuator or {}
  local base = nil
  if profile and act.profiles and act.profiles[profile] then base = act.profiles[profile] end
  base = base or act.base_url
  if not base and root then base = M._base_overrides[root] end
  if base and base ~= "" then
    return (base:gsub("/+$", "")), true
  end
  local ports = require("spring-tools.ports")
  port = port or ports.get_http_port(root) or "8080"
  -- management.server.port differs from server.port in some apps; ports module
  -- already prefers server.port, fall back to management port there.
  local base = "http://localhost:" .. tostring(port)
  -- server.servlet.context-path prefixes every endpoint incl. actuator
  -- (only when actuator shares server.port; a distinct management port
  -- serves actuator at its root).
  local ctx = ports.read_property(root, "server.servlet.context-path")
  local mgmt = ports.read_property(root, "management.server.port")
  if ctx and ctx ~= "" and (not mgmt or tostring(mgmt) == tostring(port)) then
    base = base .. (ctx:gsub("/+$", ""))
  end
  return base, false
end

--- curl -H args from actuator.auth_profile (or opts.auth_profile), reusing
--- http_client.auth_profiles + .env lookup from spring-tools.http_env.
--- Returns {} when no profile is configured.
local function auth_args(root, opts)
  opts = opts or {}
  local profile = opts.auth_profile
    or (config.options.actuator and config.options.actuator.auth_profile)
  if not profile then return {} end
  local ok, http_env = pcall(require, "spring-tools.http_env")
  if not ok then return {} end
  local headers, err = http_env.auth_headers(profile, http_env.load_env(root))
  if not headers then
    utils.notify("Actuator auth: " .. tostring(err), vim.log.levels.WARN)
    return {}
  end
  local args = {}
  for _, h in ipairs(headers) do
    args[#args + 1] = "-H"
    args[#args + 1] = h
  end
  return args
end
M._auth_args = auth_args

local HTTP_MARKER = "__ST_HTTP__:"

local function split_http_code(body)
  local code = tostring(body or ""):match("\n" .. HTTP_MARKER .. "(%d+)%s*$")
  if code then
    return tonumber(code), (body:gsub("\n" .. HTTP_MARKER .. "%d+%s*$", ""))
  end
  return nil, body
end
M._split_http_code = split_http_code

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

--- Generic Actuator GET. cb(decoded_table_or_nil, err, raw_body)
--- opts: { profile=..., port=..., timeout=seconds }
function M.get(root, path, cb, opts)
  opts = opts or {}
  local base = M.base_url(root, opts.port, opts.profile)
  local url = base .. path
  local stdout, stderr = {}, {}
  local cmd = { "curl", "-s", "--connect-timeout", "3", "--max-time", tostring(opts.timeout or 10),
    "-w", "\n" .. HTTP_MARKER .. "%{http_code}" }
  for _, a in ipairs(auth_args(root, opts)) do cmd[#cmd + 1] = a end
  cmd[#cmd + 1] = url
  utils.job_start(cmd, {
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do stdout[#stdout + 1] = line end
    end,
    on_stderr = function(_, data)
      for _, line in ipairs(data or {}) do if line ~= "" then stderr[#stderr + 1] = line end end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        local http_code, body = split_http_code(table.concat(stdout, "\n"))
        if http_code and http_code >= 400 then
          cb(nil, "HTTP " .. http_code .. " for " .. url, body)
          return
        end
        if code ~= 0 then
          cb(nil, "curl exited " .. code .. " for " .. url .. ((#stderr > 0) and (" -- " .. stderr[1]) or ""), body)
          return
        end
        if body == "" then cb(nil, "empty response from " .. url .. " (endpoint exposed?)", body); return end
        local ok, data = pcall(vim.json.decode, body)
        if ok and type(data) == "table" then cb(data, nil, body) else cb(nil, "invalid JSON from " .. url, body) end
      end)
    end,
  })
end

--- Generic Actuator POST/DELETE. cb(ok_bool, err, raw) ; body is a Lua table (JSON) or nil.
function M.request(root, method, path, body, cb, opts)
  opts = opts or {}
  local base = M.base_url(root, opts.port, opts.profile)
  local url = base .. path
  local cmd = { "curl", "-s", "--connect-timeout", "3", "--max-time", tostring(opts.timeout or 10),
    "-w", "\n" .. HTTP_MARKER .. "%{http_code}", "-X", method }
  if body ~= nil then
    table.insert(cmd, "-H"); table.insert(cmd, "Content-Type: application/json")
    table.insert(cmd, "--data-raw"); table.insert(cmd, vim.json.encode(body))
  end
  for _, a in ipairs(auth_args(root, opts)) do cmd[#cmd + 1] = a end
  cmd[#cmd + 1] = url
  local stdout = {}
  utils.job_start(cmd, {
    on_stdout = function(_, data) for _, l in ipairs(data or {}) do stdout[#stdout + 1] = l end end,
    on_exit = function(_, code)
      vim.schedule(function()
        local http_code, body = split_http_code(table.concat(stdout, "\n"))
        if cb then
          if http_code and http_code >= 400 then
            cb(false, "HTTP " .. http_code .. " for " .. url, body)
          else
            cb(code == 0, code ~= 0 and ("request failed (" .. code .. ")") or nil, body)
          end
        end
      end)
    end,
  })
end

function M.fetch(root, port, cb)
  -- Backwards-compatible: GET /actuator/mappings -> list of endpoint tables
  if type(port) == "function" then cb, port = port, nil end
  M.get(root, "/actuator/mappings", function(data, err)
    if not data then cb(nil, err); return end
    local results = collect_mappings(data)
    if #results == 0 then cb(nil, "no runtime mappings found (check management.endpoints.web.exposure.include)"); return end
    for _, ep in ipairs(results) do ep.project_root = root end
    cb(results)
  end, { port = port })
end

function M.health(root, port, cb)
  if type(port) == "function" then cb, port = port, nil end
  M.get(root, "/actuator/health", function(data, err)
    if not data then cb(nil, err); return end
    local details, components = {}, {}
    for name, comp in pairs(data.components or {}) do
      if type(comp) == "table" then
        components[#components + 1] = { name = name, status = tostring(comp.status or "?"), details = comp.details }
        details[#details + 1] = name .. "=" .. tostring(comp.status or "?")
      end
    end
    table.sort(details)
    table.sort(components, function(a, b) return a.name < b.name end)
    cb(data.status or "UNKNOWN", details, components)
  end, { port = port })
end

-- ---------------------------------------------------------------------------
-- Individual live sections. Each cb(result_table, err).
-- ---------------------------------------------------------------------------

local function is_secret_key(k)
  local lk = tostring(k):lower()
  return lk:find("password", 1, true) ~= nil or lk:find("secret", 1, true) ~= nil
      or lk:find("token", 1, true) ~= nil or lk:find("credential", 1, true) ~= nil
      or lk:find("apikey", 1, true) ~= nil or lk:find("api%-key", 1, true) ~= nil
end
M._is_secret_key = is_secret_key

local function mask(k, v)
  if is_secret_key(k) then return "******" end
  if type(v) == "table" then return vim.json.encode(v) end
  return tostring(v)
end
M._mask = mask

--- /actuator/env -> { {key, value(masked), origin} } sorted
function M.env(root, cb, opts)
  M.get(root, "/actuator/env", function(data, err)
    if not data then cb(nil, err); return end
    local out, seen = {}, {}
    local function add(key, value, origin)
      if seen[key] then return end
      seen[key] = true
      out[#out + 1] = { key = key, value = mask(key, value), origin = origin or "?", masked = is_secret_key(key) and true or nil }
    end
    for src, body in pairs(data.activeProfiles or {}) do end -- noop, kept for clarity
    for src, body in pairs(data.propertySources or {}) do
      if type(body) == "table" then
        for k, v in pairs(body.properties or {}) do
          local val = type(v) == "table" and v.value or v
          add(k, val, src)
        end
      end
    end
    table.sort(out, function(a, b) return a.key < b.key end)
    cb(out, nil, { active_profiles = data.activeProfiles })
  end, opts)
end

--- /actuator/beans -> live bean names { {name,type,scope,resource} }
function M.beans(root, cb, opts)
  M.get(root, "/actuator/beans", function(data, err)
    if not data then cb(nil, err); return end
    local out = {}
    for ctx, body in pairs(data.contexts or {}) do
      for name, info in pairs((body and body.beans) or {}) do
        if type(info) == "table" then
          out[#out + 1] = { name = name, type = info.type, scope = info.scope,
            resource = info.resource, aliases = info.aliases, context = ctx }
        end
      end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    cb(out)
  end, opts)
end

--- /actuator/conditions -> why beans were created/skipped.
--- Returns { positive={ {bean, provenance} }, negative={...} }
function M.conditions(root, cb, opts)
  M.get(root, "/actuator/conditions", function(data, err)
    if not data then cb(nil, err); return end
    local function flatten(map)
      local out = {}
      for ctx, body in pairs(data.contexts or {}) do
        local entries = (body and body.contexts and body.contexts[ctx] and body.contexts[ctx])
          or (body and body.positiveContexts and body.positiveContexts[ctx])
          or map
        for name, info in pairs(entries or {}) do
          if type(info) == "table" then
            out[#out + 1] = { bean = name, context = ctx,
              outcomes = info.outcomes or info, matches = info.matches }
          end
        end
      end
      return out
    end
    local pos, neg = {}, {}
    for ctx, body in pairs(data.contexts or {}) do
      if type(body) == "table" then
        for _, name in ipairs({ "positiveMatches", "negativeMatches" }) do
          local entries = body[name]
          if type(entries) == "table" then
            -- Spring Boot 3 shape: contexts.<id>.positiveMatches = { bean = {notMatched=[..], matched=[..]} }
            for bean, info in pairs(entries) do
              if type(info) == "table" then
                local item = { bean = bean, context = ctx, matched = info.matched, not_matched = info.notMatched }
                if name == "positiveMatches" then pos[#pos + 1] = item else neg[#neg + 1] = item end
              end
            end
          end
        end
      end
    end
    if #pos == 0 and #neg == 0 then
      -- Older / flattened shapes: best-effort walk for any positive/negative lists.
      pos, neg = flatten(data.positiveMatches), flatten(data.negativeMatches)
    end
    table.sort(pos, function(a, b) return a.bean < b.bean end)
    table.sort(neg, function(a, b) return a.bean < b.bean end)
    cb({ positive = pos, negative = neg })
  end, opts)
end

--- /actuator/configprops -> flattened { {key, value(masked), origin} }
function M.configprops(root, cb, opts)
  M.get(root, "/actuator/configprops", function(data, err)
    if not data then cb(nil, err); return end
    local out = {}
    local function walk(prefix, value, origin)
      if type(value) == "table" then
        if value.value ~= nil and (value.origin or value.originDescription) then
          out[#out + 1] = { key = prefix, value = mask(prefix, value.value),
            origin = tostring(value.origin and value.origin.description or value.originDescription or "?") }
        else
          for k, v in pairs(value) do
            if k ~= "origin" and k ~= "originDescription" then
              walk(prefix == "" and tostring(k) or (prefix .. "." .. tostring(k)), v, origin)
            end
          end
        end
      elseif value ~= nil then
        out[#out + 1] = { key = prefix, value = mask(prefix, value), origin = origin or "?" }
      end
    end
    walk("", data.contexts or data, "?")
    table.sort(out, function(a, b) return a.key < b.key end)
    cb(out)
  end, opts)
end

--- /actuator/loggers -> { {name, configured, effective} }
function M.loggers(root, cb, opts)
  M.get(root, "/actuator/loggers", function(data, err)
    if not data then cb(nil, err); return end
    local out = {}
    for name, info in pairs(data.loggers or {}) do
      if type(info) == "table" then
        out[#out + 1] = { name = name, configured = info.configuredLevel, effective = info.effectiveLevel }
      end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    cb(out, nil, { levels = data.levels })
  end, opts)
end

function M.set_logger_level(root, name, level, cb, opts)
  M.request(root, "POST", "/actuator/loggers/" .. name, { configuredLevel = level }, cb, opts)
end

function M.reset_logger(root, name, cb, opts)
  M.request(root, "DELETE", "/actuator/loggers/" .. name, nil, cb, opts)
end

--- /actuator/metrics -> names; detail(name) -> decoded table
function M.metrics(root, cb, opts)
  M.get(root, "/actuator/metrics", function(data, err)
    if not data then cb(nil, err); return end
    local names = data.names or {}
    table.sort(names)
    cb(names)
  end, opts)
end

function M.metric_detail(root, name, cb, opts)
  M.get(root, "/actuator/metrics/" .. name, cb, opts)
end

--- /actuator/caches -> { {name, target, ...} } ; clear(name) via DELETE
function M.caches(root, cb, opts)
  M.get(root, "/actuator/caches", function(data, err)
    if not data then cb(nil, err); return end
    local out = {}
    for _, ctx in pairs(data.contexts or {}) do
      if type(ctx) == "table" then
        for name, info in pairs(ctx.caches or {}) do
          out[#out + 1] = { name = name, target = type(info) == "table" and info.target or info }
        end
      end
    end
    table.sort(out, function(a, b) return a.name < b.name end)
    cb(out)
  end, opts)
end

function M.clear_cache(root, name, cb, opts)
  M.request(root, "DELETE", "/actuator/caches/" .. name, nil, cb, opts)
end

--- /actuator/threaddump -> pretty lines (one per thread, stack frames indented)
function M.threaddump(root, cb, opts)
  M.get(root, "/actuator/threaddump", function(data, err, raw)
    if not data then cb(nil, err); return end
    local lines = {}
    for _, t in ipairs(data.threads or {}) do
      lines[#lines + 1] = ("[%s] %s (%s)"):format(t.threadId or "?", t.threadName or "?", t.threadState or "?")
      for _, f in ipairs(t.stackTrace or {}) do
        lines[#lines + 1] = "    at " .. f.className .. "." .. f.methodName
          .. "(" .. (f.fileName or "?") .. ":" .. (f.lineNumber or "?") .. ")"
      end
      lines[#lines + 1] = ""
    end
    if #lines == 0 then lines = vim.split(raw or "", "\n") end
    cb(lines)
  end, opts)
end

--- /actuator/scheduledtasks -> raw decoded table (shape varies by Spring version)
function M.scheduledtasks(root, cb, opts)
  M.get(root, "/actuator/scheduledtasks", function(data, err)
    if not data then cb(nil, err); return end
    local out = {}
    local function walk(v, kind)
      if type(v) ~= "table" then return end
      if v.target ~= nil or v.runnable ~= nil then
        out[#out + 1] = { kind = kind or "?", target = tostring(v.target or v.runnable or "?"),
          expression = v.expression, initialDelay = v.initialDelay }
      end
      for _, c in pairs(v) do if type(c) == "table" then walk(c, kind) end end
    end
    for kind, v in pairs(data) do walk(v, kind) end
    cb(out, nil, data)
  end, opts)
end

--- Spring Cloud Gateway: /actuator/gateway/routes -> { {id, uri, predicates, filters} }
function M.gateway_routes(root, cb, opts)
  M.get(root, "/actuator/gateway/routes", function(data, err)
    if not data then cb(nil, err); return end
    local out = {}
    if type(data) == "table" then
      for _, r in ipairs(data) do
        if type(r) == "table" then
          out[#out + 1] = { id = r.route_id or r.predicate or "?", uri = r.uri,
            predicates = r.predicates, filters = r.filters }
        end
      end
    end
    cb(out)
  end, opts)
end

--- Download heap dump (binary) to `dest` via curl -o. cb(ok, err)
function M.heapdump(root, dest, cb, profile)
  local base = M.base_url(root, nil, profile)
  local cmd = { "curl", "-s", "--max-time", "120", "-o", dest }
  for _, a in ipairs(auth_args(root, {})) do cmd[#cmd + 1] = a end
  cmd[#cmd + 1] = base .. "/actuator/heapdump"
  utils.job_start(cmd, {
    on_exit = function(_, code)
      vim.schedule(function()
        if cb then cb(code == 0, code ~= 0 and ("heapdump download failed (" .. code .. ")") or nil) end
      end)
    end,
  })
end

--- Startup timeline (/actuator/startup) flattened to lines.
function M.startup(root, cb, opts)
  M.get(root, "/actuator/startup", function(data, err)
    if not data then cb(nil, err); return end
    local lines, events = {}, data.timeline or data.events or {}
    for _, e in ipairs(events) do
      if type(e) == "table" then
        lines[#lines + 1] = ("%-8s %s  %s"):format(tostring(e.duration or "?"), tostring(e.startTime or ""),
          tostring(e.name or e.title or "?"))
      end
    end
    cb(lines)
  end, opts)
end

M._collect_mappings = collect_mappings

return M

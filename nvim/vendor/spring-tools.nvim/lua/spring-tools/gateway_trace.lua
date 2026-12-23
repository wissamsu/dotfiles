-- Gateway trace (#14): "I called /api/orders — which route matched,
-- where did it go, and which service/code handles it?"
-- Uses live /actuator/gateway/routes (Spring Cloud Gateway) plus the
-- static endpoint index to resolve the target service to local code.
local utils = require("spring-tools.utils")
local loading = require("spring-tools.ui.loading")

local M = {}

local function path_pattern_to_lua(pat)
  local esc = pat:gsub("([%%^%$%(%)%.%[%]%+%-])", "%%%1")
  esc = esc:gsub("%*%*", "\001"):gsub("%*", "[^/]*"):gsub("\001", ".*")
  return "^" .. esc .. "$"
end

--- Pure: does this route pattern match a request path?
function M.path_matches(pattern, path)
  if not pattern or not path then return false end
  if pattern == path then return true end
  return path:match(path_pattern_to_lua(pattern)) ~= nil
end

--- Pure: extract Path= patterns from an actuator route's predicates.
--- Handles both wire shapes: { {name="Path", args={values={...}}} } (list)
--- and map-style { Path = "/x/**" } / { Path = {"/x/**"} }.
function M.route_paths(route)
  local out = {}
  local preds = route and route.predicates
  if type(preds) ~= "table" then return out end
  local function from_args(args)
    if type(args) ~= "table" then return end
    if args.values and type(args.values) == "table" then
      for _, v in ipairs(args.values) do out[#out + 1] = tostring(v) end
    end
    for k, v in pairs(args) do
      if type(k) == "string" and k:match("^pattern") and type(v) == "string" then
        out[#out + 1] = v
      end
    end
  end
  for k, v in pairs(preds) do
    if type(k) == "string" and k == "Path" then
      if type(v) == "string" then out[#out + 1] = v
      elseif type(v) == "table" then for _, x in ipairs(v) do out[#out + 1] = tostring(x) end end
    elseif type(v) == "table" then
      local name = v.name or v.predicate
      if name == "Path" then from_args(v.args or v) end
    end
  end
  return out
end

--- Pure: pick the best matching route for a path (longest literal wins).
--- Returns route|nil, matched_pattern|nil.
function M.match_route(path, routes)
  local best, best_pat, best_len = nil, nil, -1
  for _, r in ipairs(routes or {}) do
    for _, pat in ipairs(M.route_paths(r)) do
      if M.path_matches(pat, path) then
        local lit = pat:gsub("/%*%*$", ""):gsub("/%*$", "")
        if #lit > best_len then best, best_pat, best_len = r, pat, #lit end
      end
    end
  end
  return best, best_pat
end

--- Service name from a gateway uri: lb://orders-service, http://host:8081
function M.service_of_uri(uri)
  if not uri then return nil end
  local lb = uri:match("^lb://([^/]+)")
  if lb then return lb end
  return uri:match("^https?://([^/%:]+)")
end

local function show(lines)
  require("spring-tools.ui.output").show(lines, "Gateway trace")
end

--- Trace one request path. cb(lines) optional.
function M.trace(path, root, cb)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  if not path or path == "" then
    vim.ui.input({ prompt = "Request path (e.g. /api/orders/42): ", default = "/" }, function(p)
      if p and p ~= "" then M.trace(p, root, cb) end
    end)
    return
  end
  local lh = loading.start("Fetching gateway routes…")
  local live = require("spring-tools.actuator_live")
  live.gateway_routes(root, function(routes, err)
    vim.schedule(function()
      lh.stop()
      if not routes then
        utils.notify("Gateway routes unavailable: " .. tostring(err or "?")
          .. " (is this the gateway service, with actuator exposed?)", vim.log.levels.WARN)
        if cb then cb(nil, err) end
        return
      end
      local lines = { "Gateway trace for: " .. path, "" }
      local route, pat = M.match_route(path, routes)
      if not route then
        lines[#lines + 1] = "No route matched. Routes on this gateway:"
        for _, r in ipairs(routes) do
          for _, p in ipairs(M.route_paths(r)) do
            lines[#lines + 1] = ("  %-30s %s -> %s"):format(r.id or "?", p, r.uri or "?")
          end
        end
        show(lines)
        if cb then cb(lines) end
        return
      end
      local svc = M.service_of_uri(route.uri)
      lines[#lines + 1] = ("Matched route : %s (pattern %s)"):format(route.id or "?", pat)
      lines[#lines + 1] = ("Target      : %s"):format(route.uri or "?")
      lines[#lines + 1] = ("Service     : %s"):format(svc or "?")
      -- resolve service -> local project endpoints, if present in workspace
      local eps_mod = require("spring-tools.endpoints")
      local found = 0
      lines[#lines + 1] = ""
      lines[#lines + 1] = "Local endpoints for that service:"
      pcall(function()
        local projs = require("spring-tools.project").get_workspace_projects()
        for _, proj in ipairs(projs or {}) do
          if not proj.is_virtual and svc and (proj.name == svc or proj.root:find(svc, 1, true)) then
            local eps = eps_mod.scan_endpoints(proj.root) or {}
            for _, ep in ipairs(eps) do
              found = found + 1
              if found <= 30 then
                lines[#lines + 1] = ("  %-6s %-40s (%s:%s)"):format(ep.method or "?", ep.path or "?", ep.file or "?", ep.line or "?")
              end
            end
          end
        end
      end)
      if found == 0 then
        lines[#lines + 1] = "  (service not found in this workspace — may be deployed elsewhere)"
      elseif found > 30 then
        lines[#lines + 1] = ("  … and %d more"):format(found - 30)
      end
      show(lines)
      if cb then cb(lines) end
    end)
  end)
end

return M

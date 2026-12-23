-- Security map (#5): "which role can call which endpoint?"
-- Joins three sources of truth a Spring dev actually writes:
--   1. @PreAuthorize/@PostAuthorize/@Secured/@RolesAllowed on methods
--      (already collected per-endpoint in details.roles)
--   2. class-level security annotations on the controller
--   3. SecurityFilterChain rules: .requestMatchers("/x").hasRole("Y"),
--      .hasAuthority(...), .permitAll(), .authenticated(), anyRequest()...
-- Each row: METHOD path  ->  requirement   (Enter jumps to the code)
local utils = require("spring-tools.utils")
local jp = require("spring-tools.java_parser")

local M = {}

M.items = {}

local SEC_ANNOS = {
  PreAuthorize = true, PostAuthorize = true, Secured = true, RolesAllowed = true,
}

local function anno_req(ann)
  local text = ann.text or ""
  local expr = text:match("%(%s*\"([^\"]*)\"") or text:match("%(%s*value%s*=%s*\"([^\"]*)\"")
  if ann.name == "Secured" or ann.name == "RolesAllowed" then
    local roles = {}
    for r in text:gmatch('"([^"]+)"') do roles[#roles + 1] = r end
    if #roles > 0 then return "@" .. ann.name .. " " .. table.concat(roles, ", ") end
  end
  return "@" .. ann.name .. (expr and (" " .. expr) or "")
end

--- Pure-ish line scan of SecurityFilterChain rules in given lines.
--- Returns { {pattern=, requirement=, file=, line=, any_request=bool} }
function M.scan_chain_lines(lines, file)
  local rules = {}
  -- Line pass: the last matcher call seen applies to the access call
  -- (.hasRole/.permitAll/...) that follows it in the chain.
  local pending_pat, pending_line = nil, nil
  local function flush(req)
    if pending_pat then
      rules[#rules + 1] = { pattern = pending_pat, requirement = req, file = file, line = pending_line }
      pending_pat = nil
    end
  end
  for i, line in ipairs(lines) do
    local pat = line:match('%.?requestMatchers?%s*%(%s*"([^"]+)"')
      or line:match('%.?antMatchers?%s*%(%s*"([^"]+)"')
      or line:match('%.?mvcMatchers?%s*%(%s*"([^"]+)"')
    if pat then pending_pat, pending_line = pat, i end
    local anyreq = line:match('anyRequest%(%)')
    local role = line:match('%.hasRole%("([^"]+)"%)')
    local auth = line:match('%.hasAuthority%("([^"]+)"%)')
    local anyrole = line:match('%.hasAnyRole%(([^%)]*)%)') or line:match('%.hasAnyAuthority%(([^%)]*)%)')
    local permit = line:match('%.permitAll%(%)')
    local authd = line:match('%.authenticated%(%)')
    if anyreq then
      local req = role and ("hasRole('" .. role .. "')") or auth and ("hasAuthority('" .. auth .. "')")
        or anyrole and ("hasAnyRole/Authority(" .. anyrole:gsub('"', "'") .. ")")
        or permit and "permitAll" or authd and "authenticated" or nil
      if req then
        rules[#rules + 1] = { pattern = "/**", requirement = req, file = file, line = i, any_request = true }
      end
    elseif role or auth or anyrole or permit or authd then
      local req = role and ("hasRole('" .. role .. "')") or auth and ("hasAuthority('" .. auth .. "')")
        or anyrole and ("hasAnyRole/Authority(" .. anyrole:gsub('"', "'") .. ")")
        or permit and "permitAll" or "authenticated"
      flush(req)
    end
  end
  return rules
end

--- Pure: requirement for an endpoint path from chain rules.
--- Exact match wins, then longest literal prefix; `/**` suffix = prefix.
function M.chain_requirement(path, rules)
  local best, best_len = nil, -1
  for _, r in ipairs(rules or {}) do
    local pat = r.pattern
    local lit = pat:gsub("/%*%*$", ""):gsub("/%*$", "")
    local matched = pat == path
      or (pat:sub(-3) == "/**" and (path == lit or path:sub(1, #lit + 1) == lit .. "/"))
      or (path == lit)
    if matched and #lit > best_len then
      best, best_len = r, #lit
    end
  end
  return best
end

--- Build the map for a root. Returns items sorted by path.
function M.build(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  M.items = {}
  if not root then return M.items end

  -- 1+2) endpoints with method/class annotations via shared parse
  local endpoints_mod = require("spring-tools.endpoints")
  endpoints_mod.scan_endpoints(root)
  local eps = endpoints_mod.endpoints or {}

  local class_sec = {} -- file -> first class-level requirement
  local chain_rules = {}

  for _, file in ipairs(utils.find_java_files(root)) do
    local parsed = jp.parse_file_cached(file)
    if parsed then
      for _, t in ipairs(jp.collect_types(parsed)) do
        for _, ann in ipairs(t.annotations or {}) do
          if SEC_ANNOS[ann.name] and not class_sec[file] then
            class_sec[file] = anno_req(ann)
          end
        end
      end
      local lines = parsed.lines or parsed.clean_lines or {}
      if #lines > 0 and table.concat(lines, "\n"):find("SecurityFilterChain", 1, true) then
        for _, r in ipairs(M.scan_chain_lines(lines, file)) do
          chain_rules[#chain_rules + 1] = r
        end
      end
      -- shared parse: cache owns cleanup (indexer)
    end
  end

  for _, ep in ipairs(eps) do
    local req, source = nil, nil
    local roles = ep.details and ep.details.roles
    if roles and #roles > 0 then
      req, source = table.concat(roles, "; "), "annotation"
    elseif class_sec[ep.file] then
      req, source = class_sec[ep.file], "class-annotation"
    else
      local r = M.chain_requirement(ep.path, chain_rules)
      if r then req, source = r.requirement, "filter-chain" end
    end
    M.items[#M.items + 1] = {
      label = ("%s %s"):format(ep.method or "?", ep.path or "?"),
      detail = req or "(no security rule found — check SecurityFilterChain)",
      requirement = req, source = source, path = ep.path,
      file = ep.file, line = ep.line,
      method_name = ep.method_name,
    }
  end

  -- chain rules that match no scanned endpoint are still worth showing
  local covered = {}
  for _, it in ipairs(M.items) do covered[it.label] = true end
  for _, r in ipairs(chain_rules) do
    local seen = false
    for _, it in ipairs(M.items) do
      if it.requirement == r.requirement and it.path == r.pattern then seen = true end
    end
    if not seen and not r.any_request then
      M.items[#M.items + 1] = {
        label = "ANY " .. r.pattern,
        detail = r.requirement .. "  (filter-chain, no matching endpoint)",
        requirement = r.requirement, source = "filter-chain",
        file = r.file, line = r.line,
      }
    end
  end

  table.sort(M.items, function(a, b)
    if a.label == b.label then return (a.requirement or "") < (b.requirement or "") end
    return a.label < b.label
  end)
  return M.items
end

function M.pick(root)
  local items = M.build(root)
  if #items == 0 then
    utils.notify("No endpoints/security rules found", vim.log.levels.INFO)
    return
  end
  utils.pick(items, {
    prompt_title = " Security Map (endpoint -> who can call it) ",
    entry_maker = function(it)
      return {
        value = it,
        display = ("%-28s -> %s"):format(it.label, it.detail),
        ordinal = it.label .. " " .. (it.requirement or ""),
      }
    end,
  }, function(it)
    if it.file then require("spring-tools.ui.sidebar").open_in_main(it.file, it.line) end
  end)
end

return M

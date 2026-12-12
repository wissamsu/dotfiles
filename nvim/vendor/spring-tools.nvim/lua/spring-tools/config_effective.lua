local utils = require("spring-tools.utils")
local explorer = require("spring-tools.config_explorer")
local ui = require("spring-tools.ui")

local M = {}

-- Precedence (lowest → highest), mirroring Spring Boot's externalized config:
--   application/bootstrap base  <  application-{profile}  <  OS env  <  CLI args
-- Within the same rank, later files (sorted) win.

local function is_secret(key)
  local lk = key:lower()
  return lk:find("password", 1, true) or lk:find("secret", 1, true)
    or lk:find("token", 1, true) or lk:find("credential", 1, true)
    or lk:find("apikey", 1, true) or lk:find("api%-key", 1, true)
end
M._is_secret = is_secret

local function display_value(key, value)
  if is_secret(key) then return "******" end
  return tostring(value)
end
M._display_value = display_value

--- Resolve ${VAR} and ${VAR:default} placeholders from env (os.getenv + .env files).
function M.resolve_placeholders(value, env)
  env = env or {}
  local function repl(m)
    local name, def = m:match("%${([^}:]+):([^}]*)}")
    if not name then name = m:match("%${([^}]+)}") end
    if not name then return m end
    if env[name] ~= nil and env[name] ~= "" then return env[name] end
    local o = os.getenv(name)
    if o ~= nil and o ~= "" then return o end
    return def or ""
  end
  local out = tostring(value)
  -- iterate because a replacement may itself contain a placeholder
  for _ = 1, 5 do
    if not out:find("%${") then break end
    out = out:gsub("%${[^}]+}", repl)
  end
  return out
end

local function load_dotenv(root)
  local env = {}
  for _, name in ipairs({ ".env", ".env.local" }) do
    local path = root .. "/" .. name
    if vim.fn.filereadable(path) == 1 then
      for _, line in ipairs(vim.fn.readfile(path)) do
        local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
        if k and v and not line:match("^%s*#") then
          env[k] = v:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1")
        end
      end
    end
  end
  return env
end
M._load_dotenv = load_dotenv

local function profiles_of_file(file)
  local name = file:match("application%-(.+)%.[^%.]+$") or file:match("bootstrap%-(.+)%.[^%.]+$")
  return name
end

--- Compute the effective (merged, precedence-resolved) properties for a profile.
--- opts: { profile=, cli_args={} (list of "--key=value" or table map), env_extra={} }
--- Returns sorted list { {key, value(resolved), raw, origin, source_file, masked} } plus count.
function M.effective(root, opts)
  opts = opts or {}
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then return {}, 0 end
  local profile = opts.profile
  if not profile or profile == "" then
    pcall(function() profile = require("spring-tools.ports").get_active_profile(root) end)
    profile = profile or "default"
  end
  -- comma/space separated active profiles
  local wanted = {}
  if profile ~= "default" then
    for p in tostring(profile):gmatch("[^,%s]+") do wanted[p] = true end
  end

  local files = explorer.find_config_files(root)
  local ranked = {}
  for _, f in ipairs(files) do
    local prof = profiles_of_file(f)
    local rank = nil
    if prof == nil then rank = 1
    elseif wanted[prof] then rank = 2 end
    if rank then ranked[#ranked + 1] = { file = f, rank = rank, prof = prof } end
  end
  table.sort(ranked, function(a, b)
    if a.rank ~= b.rank then return a.rank < b.rank end
    return a.file < b.file
  end)

  local dotenv = load_dotenv(root)
  local eff = {} -- key -> entry
  local order = {}
  local function put(key, value, origin, file)
    if not eff[key] then order[#order + 1] = key end
    eff[key] = { key = key, raw = value, origin = origin, source_file = file }
  end

  for _, r in ipairs(ranked) do
    local lines = vim.fn.readfile(r.file)
    local props
    if r.file:match("%.ya?ml$") then props = explorer.parse_yaml(lines, r.file)
    else props = explorer.parse_properties(lines, vim.fn.fnamemodify(r.file, ":t")) end
    for _, p in ipairs(props) do
      put(p.key, p.value, r.prof and ("application-" .. r.prof) or "base", r.file)
    end
  end

  -- Environment variables that map to properties: SPRING_*, SERVER_PORT, etc.
  -- Only surface env keys that correspond to a known property OR look Spring-ish,
  -- to avoid dumping the entire process env.
  local env_extra = opts.env_extra or {}
  local env_all = {}
  for k, v in pairs(env_extra) do env_all[k] = v end
  for k, v in pairs(dotenv) do if env_all[k] == nil then env_all[k] = v end end
  if vim.fn.has("unix") == 1 or vim.fn.has("win32") == 1 then
    -- vim.env exposes the process environment on all platforms.
    for k in pairs(vim.env) do end -- enumeration not supported; rely on candidates below
  end
  env_all = vim.tbl_extend("force", env_all, {})
  -- candidate env names: derived from known keys (upper-case, _ for dot/dash)
  for _, key in ipairs(order) do
    local env_name = key:upper():gsub("%.", "_"):gsub("-", "_")
    local v = env_all[env_name]
    if v == nil then v = os.getenv(env_name) end
    if v ~= nil then put(key, v, "env:" .. env_name, nil) end
  end
  -- also SPRING_PROFILES_ACTIVE special-case
  if profile and profile ~= "default" then
    put("spring.profiles.active", profile, "profile-selection", nil)
  end

  -- CLI args (highest precedence)
  local cli = opts.cli_args or {}
  local cli_map = {}
  if type(cli) == "table" and not vim.islist(cli) then
    cli_map = cli
  elseif type(cli) == "table" then
    for _, a in ipairs(cli) do
      local k, v = tostring(a):match("^%-%-([^=]+)=(.*)$")
      if k then cli_map[k] = v end
    end
  end
  for k, v in pairs(cli_map) do put(k, v, "cli", nil) end

  local resolved_env = vim.tbl_extend("force", env_all, {})
  local list = {}
  for _, key in ipairs(order) do
    local e = eff[key]
    local resolved = M.resolve_placeholders(e.raw, resolved_env)
    list[#list + 1] = {
      key = key,
      value = resolved,
      display = is_secret(key) and "******" or resolved,
      raw = e.raw,
      origin = e.origin,
      source_file = e.source_file,
      masked = is_secret(key) or nil,
    }
  end
  table.sort(list, function(a, b) return a.key < b.key end)
  return list, #list
end
M._effective = M.effective

--- Find @Value("${...}") injection points across the project.
function M.value_usages(root)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local out = {}
  for _, file in ipairs(utils.find_java_files(root)) do
    local ok, lines = pcall(vim.fn.readfile, file)
    if ok and lines then
      for i, line in ipairs(lines) do
        for ph in line:gmatch("@Value%(?%s*\"(%$%{[^}]+})\"") do
          local key = ph:match("%$%{([^}:]+)") or ph
          local def = ph:match(":(.-)}$")
          out[#out + 1] = { key = key, placeholder = ph, default = def, file = file, line = i }
        end
        for ctor in line:gmatch("@Value") do end -- (kept simple; @Value above covers fields/params)
      end
    end
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out
end
M._value_usages = M.value_usages

function M.pick(profile)
  local root = utils.find_project_root(vim.fn.getcwd())
  if not root then utils.notify("No Spring project found", vim.log.levels.WARN); return end
  local list = M.effective(root, { profile = profile })
  if #list == 0 then utils.notify("No configuration properties found", vim.log.levels.INFO); return end
  utils.pick(list, {
    prompt_title = " Effective Config (" .. #list .. ") ",
    entry_maker = function(e)
      return {
        value = e,
        display = e.key .. " = " .. tostring(e.display) .. "  [" .. e.origin .. "]",
        ordinal = e.key,
      }
    end,
  }, function(e)
    local actions = {
      { label = "Show value + origin", fn = function()
        local buf, _ = ui.create_float_win({ width = 90, height = 12, title = " " .. e.key .. " " })
        ui.set_lines(buf, {
          e.key .. " = " .. tostring(e.display),
          "",
          "origin:  " .. tostring(e.origin),
          "raw:     " .. tostring(e.raw),
          "file:    " .. tostring(e.source_file or "-"),
        })
        vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
      end },
      { label = "@Value usages", fn = function() M.pick_usages(e.key) end },
      { label = "Open source file", fn = function()
        if e.source_file then vim.cmd("edit " .. e.source_file) else utils.notify("No source file (env/cli origin)", vim.log.levels.WARN) end
      end },
    }
    utils.pick(actions, { prompt_title = e.key }, function(a) if a then a.fn() end end)
  end)
end

function M.pick_usages(query)
  local root = utils.find_project_root(vim.fn.getcwd())
  local usages = M.value_usages(root)
  if query then
    usages = vim.tbl_filter(function(u) return u.key:find(query, 1, true) ~= nil end, usages)
  end
  if #usages == 0 then utils.notify("No @Value usages" .. (query and (" for " .. query) or ""), vim.log.levels.INFO); return end
  utils.pick(usages, {
    prompt_title = " @Value Usages (" .. #usages .. ") ",
    entry_maker = function(u)
      return {
        value = u,
        display = u.placeholder .. "  " .. vim.fn.fnamemodify(u.file, ":t") .. ":" .. u.line,
        ordinal = u.key .. " " .. u.file,
      }
    end,
  }, function(u)
    vim.cmd("edit " .. u.file)
    vim.api.nvim_win_set_cursor(0, { u.line, 0 })
  end)
end

function M.open(profile)
  local root = utils.find_project_root(vim.fn.getcwd())
  if not root then utils.notify("No Spring project found", vim.log.levels.WARN); return end
  local list = M.effective(root, { profile = profile })
  local lines = { ("Effective config%s — %d properties"):format(profile and (" (" .. profile .. ")") or "", #list), "" }
  for _, e in ipairs(list) do
    lines[#lines + 1] = ("  %-45s = %-30s [%s]"):format(e.key, tostring(e.display):sub(1, 30), e.origin)
  end
  local buf, _ = ui.create_float_win({ width = 110, height = math.min(#lines + 4, 45), title = " Effective Config ", fullscreen = true })
  ui.set_lines(buf, lines)
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
end

return M

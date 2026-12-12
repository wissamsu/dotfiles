local utils = require("spring-tools.utils")
local config = require("spring-tools.config")

local M = {}

--- Load variables from .env files (config.http_client.env_files, default
--- { ".env", ".env.local" }) under root, merged with os env / vim.env.
function M.load_env(root)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local vars = {}
  local files = (config.options.http_client and config.options.http_client.env_files)
    or { ".env", ".env.local" }
  for _, name in ipairs(files) do
    local path = name:sub(1, 1) == "/" and name or (root .. "/" .. name)
    if vim.fn.filereadable(path) == 1 then
      for _, line in ipairs(vim.fn.readfile(path)) do
        if not line:match("^%s*#") then
          local k, v = line:match("^%s*(?:export%s+)?([%w_]+)%s*=%s*(.-)%s*$")
          if k and v then vars[k] = v:gsub('^"(.*)"$', "%1"):gsub("^'(.*)'$", "%1") end
        end
      end
    end
  end
  -- os environment fills gaps (does not override .env)
  return vars
end

local function lookup(name, vars)
  if vars and vars[name] ~= nil then return vars[name] end
  local o = os.getenv(name)
  if o ~= nil then return o end
  local ve = vim.env[name]
  return ve
end

--- Substitute {{var}} and ${var} placeholders. Unknown vars are left as-is
--- (and reported in the returned missing list).
function M.substitute(text, vars)
  if text == nil or text == "" then return text, {} end
  vars = vars or {}
  local missing = {}
  local out = tostring(text)
  out = out:gsub("{{%s*([%w_]+)%s*}}", function(name)
    local v = lookup(name, vars)
    if v == nil then missing[#missing + 1] = name; return "{{" .. name .. "}}" end
    return tostring(v)
  end)
  out = out:gsub("%${([%w_]+)}", function(name)
    local v = lookup(name, vars)
    if v == nil then missing[#missing + 1] = name; return "${" .. name .. "}" end
    return tostring(v)
  end)
  return out, missing
end

--- Build auth headers for a named profile from setup({ http_client = { auth_profiles = {
---   dev = { bearer = "token" }  -- or { token_env = "DEV_TOKEN" }
---   basic = { basic = "user:pass" } / { username=, password_env= }
---   api_key = { header = "X-API-Key", value = "..." } / { env = "API_KEY" }
--- }}})
function M.auth_headers(profile_name, vars)
  local profiles = config.options.http_client and config.options.http_client.auth_profiles
  if not profiles or not profile_name then return nil, "no auth profiles configured" end
  local p = profiles[profile_name]
  if not p then return nil, "unknown auth profile: " .. tostring(profile_name) end
  vars = vars or {}
  local token = p.token or p.bearer or (p.token_env and lookup(p.token_env, vars)) or (p.env and lookup(p.env, vars))
  if p.bearer or p.token or p.token_env then
    if not token then return nil, "auth profile " .. profile_name .. " has no token" end
    return { "Authorization: Bearer " .. tostring(token) }
  end
  if p.basic then
    local creds = p.basic
    return { "Authorization: Basic " .. vim.base64.encode(creds) }
  end
  if p.username then
    local pass = p.password or (p.password_env and lookup(p.password_env, vars)) or ""
    return { "Authorization: Basic " .. vim.base64.encode(p.username .. ":" .. pass) }
  end
  if p.header then
    local val = p.value or token
    if not val then return nil, "auth profile " .. profile_name .. " has no value/env" end
    return { p.header .. ": " .. tostring(val) }
  end
  return nil, "auth profile " .. profile_name .. " is empty/invalid"
end

function M.profile_names()
  local profiles = config.options.http_client and config.options.http_client.auth_profiles
  local out = {}
  if profiles then for k in pairs(profiles) do out[#out + 1] = k end end
  table.sort(out)
  return out
end

--- Apply env substitution + optional auth profile to a curl-args string.
--- Returns (new_args, missing_vars). Auth headers are appended as -H args (not shell-escaped;
--- values come from the user's own env/config).
function M.apply(args, root, auth_profile)
  local vars = M.load_env(root)
  local out, missing = M.substitute(args or "", vars)
  if auth_profile then
    local headers, err = M.auth_headers(auth_profile, vars)
    if headers then
      for _, h in ipairs(headers) do
        out = out .. " -H '" .. h:gsub("'", "'\\''") .. "'"
      end
    elseif err then
      utils.notify(err, vim.log.levels.WARN)
    end
  end
  return out, missing
end

M._substitute = M.substitute

return M

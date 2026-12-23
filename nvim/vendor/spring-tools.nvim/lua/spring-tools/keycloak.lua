-- Keycloak / OAuth2 token helper (#2).
-- Detects the issuer + client from application config (or setup({keycloak={...}})),
-- fetches an access token with curl (password or client_credentials grant,
-- refresh_token when available), caches it in memory until shortly before
-- expiry, and — when keycloak.auto_attach is on — registers it as the
-- `keycloak` http_client auth profile so endpoint sends carry
-- `Authorization: Bearer <fresh token>` automatically.
-- Tokens are never written to disk and never shown in full.
local config = require("spring-tools.config")
local utils = require("spring-tools.utils")
local loading = require("spring-tools.ui.loading")

local M = {}

M._token = nil -- { access_token, refresh_token, expires_at (epoch s) }

local function envval(name)
  if not name then return nil end
  local v = os.getenv(name)
  if v == nil or v == "" then v = vim.env[name] end
  if v == "" then v = nil end
  return v
end

local function resolve_placeholders(v)
  if type(v) ~= "string" then return v end
  -- ${ENV_VAR} / ${ENV_VAR:default} used in application.yml
  local name, def = v:match("^%${([%w_]+):?(.-)}?$")
  if name then return envval(name) or (def ~= "" and def or nil) end
  return v
end

--- Pure: realm name from an issuer URL like http://host:8180/realms/foo
function M.realm_of(issuer)
  if not issuer then return nil end
  return issuer:match("/realms/([^/]+)")
end

--- Pure: token endpoint for an issuer (Keycloak standard layout).
function M.token_url_of(issuer)
  if not issuer then return nil end
  local u = issuer:gsub("/+$", "")
  if u:find("/protocol/openid%-connect/token$") then return u end
  return u .. "/protocol/openid-connect/token"
end

--- Pure: decode the payload segment of a JWT (no signature check — this
--- is only used to read exp/claims for expiry handling). Returns table|nil.
function M.decode_jwt(token)
  if not token then return nil end
  local seg = token:match("^[^.]+%.([^.]+)%.")
  if not seg then return nil end
  local b64 = seg:gsub("-", "+"):gsub("_", "/")
  local pad = #b64 % 4
  if pad == 2 then b64 = b64 .. "==" elseif pad == 3 then b64 = b64 .. "=" end
  local ok, raw = pcall(vim.base64.decode, b64)
  if not ok or not raw then return nil end
  local okj, data = pcall(vim.json.decode, raw)
  return okj and data or nil
end

--- Pure: is this token still usable (not within skew of expiry)?
function M.token_valid(tok, now)
  if not tok or not tok.access_token then return false end
  local skew = 60
  local kc = config.options.keycloak
  if kc and kc.refresh_skew_seconds then skew = kc.refresh_skew_seconds end
  now = now or os.time()
  if tok.expires_at then return tok.expires_at > now + skew end
  local payload = M.decode_jwt(tok.access_token)
  if payload and payload.exp then return payload.exp > now + skew end
  return false
end

--- Detect connection settings: setup({keycloak={}}) wins, then
--- application config via ports.read_config.
function M.detect(root)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local kc = config.options.keycloak or {}
  local props = {}
  local ok_ports, ports = pcall(require, "spring-tools.ports")
  if ok_ports then
    local okp, p = pcall(ports.read_config, root)
    if okp and type(p) == "table" then props = p end
  end
  local function prop(k) return resolve_placeholders(props[k]) end

  local issuer = resolve_placeholders(kc.issuer)
    or prop("spring.security.oauth2.resourceserver.jwt.issuer-uri")
    or prop("spring.security.oauth2.client.provider.keycloak.issuer-uri")
  -- legacy/typical keycloak config
  local auth_server = prop("keycloak.auth-server-url") or prop("keycloak.authServerUrl")
  local realm = prop("keycloak.realm")
  if not issuer and auth_server and realm then
    issuer = auth_server:gsub("/+$", "") .. "/realms/" .. realm
  end
  -- generic property provider.*.issuer-uri (first registered client)
  local reg_name = nil
  if not issuer then
    for k, v in pairs(props) do
      local rn = k:match("^spring%.security%.oauth2%.client%.registration%.([^%.]+)%.provider$")
      if rn then reg_name = rn end
      local iu = k:match("^spring%.security%.oauth2%.client%.provider%.[^%.]+%.issuer%-uri$")
      if iu and not issuer then issuer = resolve_placeholders(v) end
    end
  end
  if not reg_name then
    for k in pairs(props) do
      reg_name = k:match("^spring%.security%.oauth2%.client%.registration%.([^%.]+)%.client%-id$")
      if reg_name then break end
    end
  end

  local client_id = resolve_placeholders(kc.client_id)
  local client_secret = resolve_placeholders(kc.client_secret) or envval(kc.client_secret_env)
  if reg_name then
    local pre = "spring.security.oauth2.client.registration." .. reg_name .. "."
    client_id = client_id or prop(pre .. "client-id")
    client_secret = client_secret or prop(pre .. "client-secret")
    if not issuer then
      local prov = prop(pre .. "provider")
      if prov then issuer = prop("spring.security.oauth2.client.provider." .. prov .. ".issuer-uri") end
    end
  end
  if not client_id then client_id = prop("keycloak.resource") or prop("keycloak.client-id") end

  local username = resolve_placeholders(kc.username) or envval(kc.username_env)
  local password = resolve_placeholders(kc.password) or envval(kc.password_env)

  local grant = kc.grant_type
  if not grant then
    if username and password then grant = "password"
    elseif client_secret then grant = "client_credentials" end
  end
  if M._token and M._token.refresh_token then grant = "refresh_token" end

  return {
    issuer = issuer,
    realm = M.realm_of(issuer) or realm,
    token_url = resolve_placeholders(kc.token_url) or M.token_url_of(issuer),
    client_id = client_id,
    client_secret = client_secret,
    username = username,
    password = password,
    grant_type = grant,
    scopes = kc.scopes,
    root = root,
  }
end

--- Pure: build the curl argv for a token request (secret stays in argv,
--- same as a shell curl — never logged by this module).
function M.build_token_args(conn)
  if not conn or not conn.token_url then return nil, "no token URL (configure keycloak.issuer or spring.security.oauth2.resourceserver.jwt.issuer-uri)" end
  if not conn.grant_type then
    return nil, "no grant available: set keycloak username/password (password grant) or client secret (client_credentials)"
  end
  if not conn.client_id then return nil, "no client-id (set spring.security.oauth2.client.registration.<name>.client-id or keycloak.client_id)" end
  local cmd = { "curl", "-s", "--max-time", "15", "-X", "POST", conn.token_url }
  local function d(k, v)
    cmd[#cmd + 1] = "-d"; cmd[#cmd + 1] = k .. "=" .. tostring(v)
  end
  if conn.grant_type == "refresh_token" and M._token and M._token.refresh_token then
    d("grant_type", "refresh_token")
    d("refresh_token", M._token.refresh_token)
  elseif conn.grant_type == "password" then
    d("grant_type", "password")
    d("username", conn.username or "")
    d("password", conn.password or "")
  elseif conn.grant_type == "client_credentials" then
    d("grant_type", "client_credentials")
  else
    return nil, "unsupported grant_type: " .. tostring(conn.grant_type)
  end
  d("client_id", conn.client_id)
  if conn.client_secret then d("client_secret", conn.client_secret) end
  if conn.scopes then d("scope", conn.scopes) end
  return cmd
end

local function store_token(data)
  if not data or not data.access_token then return nil end
  local payload = M.decode_jwt(data.access_token)
  local expires_at = nil
  if payload and payload.exp then
    expires_at = payload.exp
  elseif data.expires_in then
    expires_at = os.time() + tonumber(data.expires_in)
  end
  M._token = {
    access_token = data.access_token,
    refresh_token = data.refresh_token or (M._token and M._token.refresh_token),
    expires_at = expires_at,
  }
  local kc = config.options.keycloak or {}
  if kc.auto_attach ~= false then
    config.options.http_client = config.options.http_client or {}
    config.options.http_client.auth_profiles = config.options.http_client.auth_profiles or {}
    config.options.http_client.auth_profiles.keycloak = { bearer = data.access_token }
    if config.options.actuator and not config.options.actuator.auth_profile then
      config.options.actuator.auth_profile = "keycloak"
    end
  end
  return M._token
end

--- Fetch (or reuse) a token. cb(token_table|nil, err|nil).
--- opts: { root=?, username=?, password=?, force=? }
function M.fetch(opts, cb)
  opts = opts or {}
  if not opts.force and M.token_valid(M._token) then
    if cb then cb(M._token) end
    return M._token
  end
  local conn = M.detect(opts.root)
  if opts.username then conn.username = opts.username; conn.grant_type = "password" end
  if opts.password ~= nil then conn.password = opts.password; conn.grant_type = "password" end
  local cmd, err = M.build_token_args(conn)
  if not cmd then
    if cb then cb(nil, err) end
    return nil
  end
  if vim.fn.executable("curl") ~= 1 then
    if cb then cb(nil, "curl not found") end
    return nil
  end
  local lh = loading.start("Requesting Keycloak token (" .. (conn.realm or "?") .. ")…")
  local out = {}
  utils.job_start(cmd, {
    on_stdout = function(_, data)
      if data then for _, l in ipairs(data) do out[#out + 1] = l end end
    end,
    on_stderr = function() end,
    on_exit = function(_, code)
      vim.schedule(function()
        lh.stop()
        local body = table.concat(out, "\n")
        local okj, data = pcall(vim.json.decode, body)
        if code ~= 0 or not okj or not data or not data.access_token then
          local e = "token request failed"
          if okj and data and data.error_description then e = e .. ": " .. data.error_description
          elseif okj and data and data.error then e = e .. ": " .. data.error
          else e = e .. " (curl exit " .. code .. ")" end
          if cb then cb(nil, e) end
          return
        end
        local tok = store_token(data)
        utils.notify("Keycloak token acquired (realm: " .. tostring(conn.realm or "?")
          .. (tok.expires_at and (", expires in " .. math.max(0, tok.expires_at - os.time()) .. "s") or "") .. ")")
        if cb then cb(tok) end
      end)
    end,
  })
  return nil
end

function M.status()
  local tok = M._token
  if not tok then return "No Keycloak token fetched yet (:SpringKeycloakToken)" end
  local payload = M.decode_jwt(tok.access_token)
  local exp = tok.expires_at or (payload and payload.exp)
  local left = exp and (exp - os.time()) or nil
  return ("Token: %s, expires in %s, refresh token: %s"):format(
    M.token_valid(tok) and "valid" or "EXPIRED",
    left and (left .. "s") or "?",
    tok.refresh_token and "yes" or "no")
end

function M.clear()
  M._token = nil
  local p = config.options.http_client and config.options.http_client.auth_profiles
  if p then p.keycloak = nil end
end

--- Prompt for username/password if not configured, then fetch.
function M.get_token_interactive(opts)
  opts = opts or {}
  local conn = M.detect(opts.root)
  local function proceed(username, password)
    M.fetch({ root = opts.root, username = username, password = password, force = opts.force }, function(tok, err)
      if not tok then utils.notify(err or "token fetch failed", vim.log.levels.ERROR) end
    end)
  end
  if conn.username and conn.password then
    proceed(conn.username, conn.password)
  elseif conn.grant_type == "client_credentials" and not conn.username then
    proceed(nil, nil)
  else
    vim.ui.input({ prompt = "Keycloak username: ", default = conn.username or "" }, function(u)
      if u == nil then return end
      vim.ui.input({ prompt = "Keycloak password: " }, function(pw)
        if pw == nil then return end
        proceed(u, pw)
      end)
    end)
  end
end

return M

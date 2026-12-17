-- Redis support for the Data tab + live commands.
--
-- Detection is intentionally line-based (Java + Kotlin, no treesitter),
-- mirroring messaging.lua: servers come from docker-compose services
-- (image/command/ports, incl. Valkey) with an application-config fallback,
-- hashes/repositories/templates/caches/listeners from a source scan.
--
-- Live access never needs a host redis-cli: it prefers
-- `docker exec <container> redis-cli ...` (the kafka-console-consumer
-- pattern in messaging.lua) and falls back to a host redis-cli/valkey-cli.
-- Passwords are used in argv but always masked in anything displayed.
local utils = require("spring-tools.utils")
local docker_files = require("spring-tools.docker_files")
local messaging = require("spring-tools.messaging")

local M = {}

M.servers = {}
M.hashes = {}
M.repositories = {}
M.templates = {}
M.caches = {}
M.listeners = {}
M.dependencies = {}

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

local function unquote(s)
  s = (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if (s:sub(1, 1) == '"' and s:sub(-1) == '"') or (s:sub(1, 1) == "'" and s:sub(-1) == "'") then
    return s:sub(2, -2)
  end
  return s
end

--- Resolve ${VAR:default} / ${VAR} against the environment (one pass is
--- enough for application config values).
function M.resolve_placeholder(v)
  if type(v) ~= "string" then return v end
  local out = v:gsub("%${([^}:]+):([^}]*)}", function(name, def)
    local e = vim.env[name]
    return (e ~= nil and e ~= "") and e or def
  end)
  out = out:gsub("%${([^}]+)}", function(name)
    return vim.env[name] or ""
  end)
  return out
end

local function is_redis_service(svc)
  local img = (svc.image or ""):lower()
  local name = (svc.name or ""):lower()
  -- Companion UIs have redis in the name/image but are not servers and
  -- ship no redis-cli.
  for _, marker in ipairs({ "commander", "insight", "explorer", "redis-ui", "redisinsight" }) do
    if name:find(marker, 1, true) or img:find(marker, 1, true) then return false end
  end
  if img:find("redis", 1, true) or img:find("valkey", 1, true) then return true end
  if (name == "redis" or name == "valkey") and img ~= "" then return true end
  if svc.env and (svc.env.REDIS_PASSWORD or svc.env.REDIS_PORT) and img:find("redis", 1, true) then return true end
  return false
end

local function parse_service_command(path, service)
  -- messaging.parse_compose_file does not capture `command:`; pull the
  -- --requirepass/--port tokens out of this service's block line-based.
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then return nil, nil end
  local in_svc, password, port = false, nil, nil
  for _, line in ipairs(lines) do
    local indent = #(line:match("^(%s*)") or "")
    local stripped = line:gsub("^%s+", "")
    if indent == 2 and stripped:match("^[%w_.-]+:%s*$") then
      in_svc = stripped:gsub(":.*$", "") == service
    elseif in_svc and indent <= 2 and stripped ~= "" then
      in_svc = false
    end
    if in_svc then
      local p
      p = line:match("%-%-requirepass%s+([^%s%],]+)")
      if p then
        -- flow-style command lists end the token with `",]` etc.
        password = unquote(p:gsub('["%],]+$', ""):gsub('^"', ""))
      end
      p = line:match("%-%-port%s+(%d+)")
      if p then port = tonumber(p) end
    end
  end
  return password, port
end

--- Redis/Valkey server candidates from one compose file. Each:
--- { service, image, compose_file, container_name, host="localhost",
---   port=<published>, container_port=6379, password=?, database=0 }
function M.servers_from_compose(path)
  local services, order = messaging.parse_compose_file(path)
  local out = {}
  for _, name in ipairs(order) do
    local svc = services[name]
    if is_redis_service(svc) then
      local container_port = 6379
      local password, cmd_port = parse_service_command(path, name)
      if cmd_port then container_port = cmd_port end
      password = password or svc.env.REDIS_PASSWORD
      -- published host port for the container port (last port entry wins)
      local host_port = nil
      for _, p in ipairs(svc.ports or {}) do
        if p.container == container_port and p.host then host_port = p.host end
      end
      out[#out + 1] = {
        service = name,
        image = svc.image,
        compose_file = path,
        container_name = svc.container_name,
        host = "localhost",
        port = host_port,
        container_port = container_port,
        password = password,
        database = 0,
        root = vim.fn.fnamemodify(path, ":h"),
      }
    end
  end
  return out, services, order
end

local REDIS_KEY_PREFIXES = { "spring.data.redis.", "spring.redis." }

local function app_config_connection(root)
  local ok_ports, ports = pcall(require, "spring-tools.ports")
  if not ok_ports then return nil end
  local props = ports.read_config(root)
  if not props then return nil end
  local found = false
  local function get(suffix)
    for _, prefix in ipairs(REDIS_KEY_PREFIXES) do
      local v = props[prefix .. suffix]
      if v ~= nil and v ~= "" then
        found = true
        return M.resolve_placeholder(v)
      end
    end
    return nil
  end
  local conn = {
    host = get("host"),
    port = get("port"),
    password = get("password"),
    username = get("username"),
    database = get("database"),
    ssl = get("ssl.enabled") or get("ssl"),
    timeout = get("timeout"),
    source = "application config",
  }
  if not found then return nil end
  conn.port = tonumber(conn.port)
  conn.database = tonumber(conn.database) or 0
  return conn
end

--- Parse redis://[:password@]host[:port][/db] profile URLs.
function M.parse_profile_url(url)
  if type(url) ~= "string" then return nil end
  local rest = url:gsub("^rediss?://", "")
  local hostport = rest
  local password = nil
  local at = rest:find("@", 1, true)
  if at then
    local auth = rest:sub(1, at - 1):gsub("^:", "")
    if auth ~= "" then password = auth end
    hostport = rest:sub(at + 1)
  end
  -- sequential matches: `x or y` assigned to multiple locals would
  -- truncate x to a single value
  local host, port, db = hostport:match("^([^:/]+):(%d+)/(%d+)")
  if not host then host, port = hostport:match("^([^:/]+):(%d+)") end
  if not host then host, db = hostport:match("^([^:/]+)/(%d+)") end
  if not host then host = hostport:match("^([^:/]+)") end
  if not host or host == "" then return nil end
  return {
    host = host,
    port = tonumber(port) or 6379,
    database = tonumber(db) or 0,
    password = password,
    source = "redis profile",
  }
end

local function configured_connection(root)
  local opts = require("spring-tools.config").options.redis or {}
  if opts.profile and opts.profiles and opts.profiles[opts.profile] then
    local conn = M.parse_profile_url(opts.profiles[opts.profile])
    if conn then return conn end
  end
  if opts.host then
    return {
      host = opts.host,
      port = opts.port or 6379,
      password = opts.password,
      database = opts.database or 0,
      source = "spring-tools setup redis.host",
    }
  end
  return app_config_connection(root)
end

--- All servers for a root (compose at the root; application-config
--- connection as fallback pseudo-server). Config values win for
--- host/port/password when present, resolved against compose services
--- (an app service-name host like `redis` maps to the published port).
function M.servers_for_root(root)
  local out, seen = {}, {}
  local all_services = {}
  for _, path in ipairs(docker_files.compose_files(root)) do
    local servers, services = M.servers_from_compose(path)
    for n, s in pairs(services) do all_services[n] = s end
    for _, srv in ipairs(servers) do
      local key = (srv.host or "localhost") .. ":" .. tostring(srv.port or srv.container_port) .. "@" .. path
      if not seen[key] then seen[key] = true; out[#out + 1] = srv end
    end
  end
  local conn = configured_connection(root)
  if conn then
    conn.host = conn.host or "localhost"
    conn.port = conn.port or 6379
    -- host names a compose service (e.g. REDIS_HOST=redis in compose env):
    -- from this machine that host is only reachable via its published port
    -- or docker exec; surface the published mapping when we have one.
    local svc = all_services[conn.host]
    if svc and svc.name ~= conn.host then svc = nil end
    if svc then
      for _, srv in ipairs(out) do
        if srv.service == conn.host then
          conn.host = "localhost"
          conn.port = srv.port or conn.port
          conn.via_service = srv.service
          break
        end
      end
    end
  end
  M._connection = conn
  if #out == 0 and conn then
    out[#out + 1] = {
      service = nil,
      host = conn.host,
      port = conn.port,
      container_port = conn.port,
      password = conn.password,
      database = conn.database or 0,
      root = root,
    }
  elseif conn then
    -- attach the resolved config connection to the compose server(s) so
    -- host/port/password/database shown to the user match what the app uses
    for _, srv in ipairs(out) do
      srv.host = conn.host
      srv.port = conn.port
      if conn.password ~= nil and conn.password ~= "" then srv.password = conn.password end
      srv.database = conn.database or 0
      srv.source = conn.source
    end
  end
  return out
end

--- Effective single connection for live commands at a root:
--- { host, port, password, database, server=<compose server|nil>, source }
function M.connection(root)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local servers = M.servers_for_root(root)
  local conn = configured_connection(root) or {}
  local srv = servers[1]
  local out = {
    host = conn.host or (srv and srv.host) or "localhost",
    port = conn.port or (srv and srv.port) or 6379,
    password = conn.password or (srv and srv.password),
    database = conn.database or (srv and srv.database) or 0,
    server = srv,
    source = conn.source or (srv and "docker-compose") or "default localhost:6379",
  }
  if srv and srv.service and out.host == srv.service then
    out.host = "localhost"
    out.port = srv.port or out.port
  end
  return out
end

function M.display(conn)
  conn = conn or M.connection()
  local db = (conn.database or 0) ~= 0 and ("/" .. conn.database) or ""
  local auth = conn.password and conn.password ~= "" and " (auth)" or ""
  return tostring(conn.host) .. ":" .. tostring(conn.port) .. db .. auth
end

-- ---------------------------------------------------------------------------
-- Code scan: hashes, repositories, templates, caches, listeners, deps
-- ---------------------------------------------------------------------------

local function constants_of(lines)
  local consts = {}
  local text = table.concat(lines, "\n")
  for name, val in text:gmatch('String%s+([A-Za-z_][%w_]*)%s*=%s*"([^"]*)"') do consts[name] = val end
  for name, val in text:gmatch('[Cc]onst%s+val%s+([A-Za-z_][%w_]*)%s*=%s*"([^"]*)"') do consts[name] = val end
  for name, val in text:gmatch('val%s+([A-Za-z_][%w_]*)%s*=%s*"([^"]*)"') do consts[name] = consts[name] or val end
  return consts
end

local function resolve_token(tok, consts)
  tok = tok and tok:gsub("^%s+", ""):gsub("%s+$", "") or nil
  if not tok or tok == "" then return nil end
  local quoted = tok:match('^"([^"]*)"$') or tok:match("^'([^']*)'$")
  if quoted then return quoted end
  if tok:match("^[A-Za-z_][%w_]*$") then return consts[tok] end
  return nil
end

local function window(lines, i, n)
  local parts = {}
  local from = math.max(1, i - (n or 0))
  for j = from, math.min(i + 3, #lines) do parts[#parts + 1] = lines[j] end
  return table.concat(parts, " ")
end

local REPO_BASES = {
  "CrudRepository", "ListCrudRepository", "PagingAndSortingRepository",
  "ReactiveCrudRepository", "ReactiveSortingRepository", "KeyValueRepository",
}

local TEMPLATE_TYPES = {
  "StringRedisTemplate", "ReactiveStringRedisTemplate",
  "ReactiveRedisTemplate", "RedisTemplate", "RedisOperations",
  "ReactiveRedisOperations", "RedissonClient",
}

local function type_name_of(window_text)
  local best, best_pos = nil, math.huge
  for _, kw in ipairs({ "class", "record", "interface", "object" }) do
    local s, _, name = window_text:find("%f[%w_]" .. kw .. "%s+([%a_][%w_]*)")
    if s and s < best_pos then best, best_pos = name, s end
  end
  return best
end

local function scan_file(file, lines, acc)
  local consts = constants_of(lines)
  local text = table.concat(lines, "\n")
  local pkg = text:match("package%s+([%w%.]+)") or ""

  for i, line in ipairs(lines) do
    local w = window(lines, i, 2)
    if line:find("@RedisHash", 1, true) then
      local seg = w:match("@RedisHash%s*%((.-)%)") or ""
      local raw = seg:match('"([^"]+)"') or seg:match("value%s*=%s*([%w_%.]+)") or seg:match("([A-Z_][%w_]*)")
      local value = resolve_token(raw, consts) or raw
      local ttl = seg:match("timeToLive%s*=%s*(%d+)")
      local name = type_name_of(window(lines, i, 0)) or type_name_of(w)
      acc.hashes[#acc.hashes + 1] = {
        name = name or "?", value = value, ttl = ttl and tonumber(ttl) or nil,
        package = pkg, file = file, line = i,
      }
    end

    if line:find("@EnableRedisRepositories", 1, true) then
      acc.templates[#acc.templates + 1] = {
        name = "@EnableRedisRepositories", type = "enable-repositories",
        file = file, line = i,
      }
    end

    for _, t in ipairs(TEMPLATE_TYPES) do
      if line:find(t, 1, true) and (line:find("<", 1, true) or t == "RedissonClient") then
        local bean = line:match("([%w_]+)%s*%(%)") or line:match("([%w_]+)%s*[;=]")
          or line:match("val%s+([%w_]+)") or line:match("var%s+([%w_]+)")
        acc.templates[#acc.templates + 1] = {
          name = bean or t, type = t, file = file, line = i,
        }
        break
      end
    end

    if line:find("RedisCacheManager", 1, true) then
      acc.templates[#acc.templates + 1] = {
        name = "RedisCacheManager", type = "cache-manager", file = file, line = i,
      }
    end
    for name in w:gmatch('withCacheConfiguration%(%s*"([^"]+)"') do
      acc.caches[#acc.caches + 1] = { name = name, kind = "cache-manager", file = file, line = i }
    end
    for name in line:gmatch('%.put%(%s*"([^"]+)"%s*,%s*[^)]*RedisCacheConfiguration') do
      acc.caches[#acc.caches + 1] = { name = name, kind = "cache-manager", file = file, line = i }
    end
    for _, ann in ipairs({ "Cacheable", "CachePut", "CacheEvict", "Caching" }) do
      if line:find("@" .. ann, 1, true) then
        local seg = w:match("@" .. ann .. "%s*%((.-)%)") or ""
        local name = seg:match('cacheNames%s*=%s*%{?%s*"([^"]+)"')
          or seg:match('value%s*=%s*%{?%s*"([^"]+)"')
          or seg:match('^%s*"([^"]+)"')
        if name then
          acc.caches[#acc.caches + 1] = {
            name = resolve_token(name, consts) or name, kind = "annotation",
            annotation = ann, file = file, line = i,
          }
        end
      end
    end

    for channel in w:gmatch('ChannelTopic%(%s*"([^"]+)"') do
      acc.listeners[#acc.listeners + 1] = { channel = channel, kind = "channel", file = file, line = i }
    end
    for channel in w:gmatch('PatternTopic%(%s*"([^"]+)"') do
      acc.listeners[#acc.listeners + 1] = { channel = channel, kind = "pattern", file = file, line = i }
    end
    if line:find("addMessageListener", 1, true) then
      local topic = w:match("addMessageListener%([^,]+,%s*([%w_%.]+)")
      acc.listeners[#acc.listeners + 1] = {
        channel = resolve_token(topic, consts) or topic, kind = "listener",
        file = file, line = i,
      }
    end
    if line:find("RedisMessageListenerContainer", 1, true) then
      acc.templates[#acc.templates + 1] = {
        name = "RedisMessageListenerContainer", type = "listener-container",
        file = file, line = i,
      }
    end
  end

  -- repositories: second pass once hashes in this file are known
  local hash_names = {}
  for _, h in ipairs(acc.hashes) do hash_names[h.name] = true end
  for i, line in ipairs(lines) do
    local w = window(lines, i, 0)
    if line:match("^%s*interface%s+") or line:match("^%s*[%w ]*interface%s+") then
      for _, base in ipairs(REPO_BASES) do
        if w:find(base, 1, true) then
          local name = w:match("interface%s+([%a_][%w_]*)")
          local entity = w:match("extends%s+[%w_%.<>]+%s*<([^,>]+)") or w:match("<([^,>]+),")
          entity = entity and entity:match("([%a_][%w_]*$)") or entity
          if name and entity and (hash_names[entity] or text:find("RedisHash", 1, true)) then
            acc.repositories[#acc.repositories + 1] = {
              name = name, entity = entity, base = base, package = pkg,
              file = file, line = i,
            }
          end
          break
        end
      end
    end
  end
end

local DEP_PATTERNS = {
  { "spring-boot-starter-data-redis-reactive", "data-redis-reactive" },
  { "spring-boot-starter-data-redis", "data-redis" },
  { "spring-boot-starter-cache", "cache" },
  { "spring-session-data-redis", "session-redis" },
  { "org.redisson", "redisson" },
  { "redisson-spring-boot-starter", "redisson" },
  { "spring-data-redis", "spring-data-redis" },
}

local function scan_dependencies(root)
  local out, seen = {}, {}
  local texts = {}
  for _, name in ipairs({ "pom.xml", "build.gradle", "build.gradle.kts" }) do
    local p = root .. "/" .. name
    if vim.fn.filereadable(p) == 1 then
      local ok, lines = pcall(vim.fn.readfile, p)
      if ok and lines then texts[#texts + 1] = table.concat(lines, "\n") end
    end
  end
  local all = table.concat(texts, "\n")
  local function has_dep(needle)
    -- plain (non-reactive) starter is a prefix of the reactive artifact
    -- name, so require the following char not to extend the artifact id
    local from = 1
    while true do
      local s, e = all:find(needle, from, true)
      if not s then return false end
      local nxt = all:sub(e + 1, e + 1)
      if nxt ~= "-" then return true end
      from = e + 1
    end
  end
  for _, spec in ipairs(DEP_PATTERNS) do
    if has_dep(spec[1]) and not seen[spec[2]] then
      seen[spec[2]] = true
      out[#out + 1] = spec[2]
    end
  end
  table.sort(out)
  return out
end

function M.has_redis(data)
  if not data then return false end
  return #(data.dependencies or {}) > 0
    or #(data.hashes or {}) > 0 or #(data.repositories or {}) > 0
    or #(data.templates or {}) > 0 or #(data.caches or {}) > 0
    or #(data.listeners or {}) > 0
    or (data.server ~= nil)
end

-- Cache per root, mtime-validated over java/kt + compose + config files
-- + build files (same tradeoff as messaging/persistence caches).
local root_cache = {}
local function sig_of(files)
  local sig = {}
  for _, f in ipairs(files) do sig[#sig + 1] = { file = f, mtime = vim.fn.getftime(f) } end
  return sig
end
local function sig_valid(sig)
  for _, e in ipairs(sig or {}) do if utils.file_modified_since(e.file, e.mtime) then return false end end
  return true
end

function M.invalidate_cache(root)
  if root then root_cache[root] = nil else root_cache = {} end
end

pcall(function()
  local grp = vim.api.nvim_create_augroup("SpringToolsRedisCache", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = grp,
    pattern = { "*.java", "*.kt", "*.kts", "*.yml", "*.yaml", "*.properties", "pom.xml", "build.gradle", "build.gradle.kts" },
    callback = function(args)
      local file = (args and args.file) or vim.fn.expand("<afile>:p")
      for cached_root in pairs(root_cache) do
        if file:sub(1, #cached_root) == cached_root then root_cache[cached_root] = nil end
      end
    end,
  })
end)

local function config_files(root)
  local out = {}
  for _, pat in ipairs({ "src/main/resources/application*.yml", "src/main/resources/application*.yaml", "src/main/resources/application*.properties" }) do
    for _, f in ipairs(vim.fn.glob(root .. "/" .. pat, false, true)) do out[#out + 1] = f end
  end
  return out
end

local function build_files(root)
  local out = {}
  for _, name in ipairs({ "pom.xml", "build.gradle", "build.gradle.kts" }) do
    if vim.fn.filereadable(root .. "/" .. name) == 1 then out[#out + 1] = root .. "/" .. name end
  end
  return out
end

--- Scan one project root. Returns { servers, server, connection,
--- hashes, repositories, templates, caches, listeners, dependencies }.
--- Every entry carries root=<root> so the Data view's live actions work
--- in multi-project workspaces too.
function M.scan_root(root, force)
  root = root or vim.fn.getcwd()
  local cached = not force and root_cache[root] or nil
  if cached and sig_valid(cached.sig) then
    M.servers, M.hashes, M.repositories = cached.result.servers, cached.result.hashes, cached.result.repositories
    M.templates, M.caches, M.listeners = cached.result.templates, cached.result.caches, cached.result.listeners
    M.dependencies = cached.result.dependencies
    return cached.result
  end
  local servers = M.servers_for_root(root)
  local conn = M.connection(root)
  local compose = docker_files.compose_files(root)
  local java_files = utils.find_java_files(root)
  local cfgs = config_files(root)
  local builds = build_files(root)
  local all_files = {}
  for _, l in ipairs({ java_files, compose, cfgs, builds }) do
    for _, f in ipairs(l) do all_files[#all_files + 1] = f end
  end
  local acc = { hashes = {}, repositories = {}, templates = {}, caches = {}, listeners = {} }
  for _, file in ipairs(java_files) do
    local ok, lines = pcall(vim.fn.readfile, file)
    if ok and lines then scan_file(file, lines, acc) end
  end
  local function dedupe(list, keyfn)
    local seen, out = {}, {}
    for _, e in ipairs(list) do
      local k = keyfn(e)
      if not seen[k] then seen[k] = true; e.root = root; out[#out + 1] = e end
    end
    return out
  end
  local hashes = dedupe(acc.hashes, function(e) return e.file .. "|" .. e.line .. "|" .. tostring(e.name) end)
  local repos = dedupe(acc.repositories, function(e) return e.file .. "|" .. e.line .. "|" .. tostring(e.name) end)
  -- one entry per template type per file / per cache name: a project with
  -- @Cacheable on every service method would otherwise flood the Data tab
  local templates = dedupe(acc.templates, function(e) return e.file .. "|" .. tostring(e.type) end)
  local caches = dedupe(acc.caches, function(e) return tostring(e.name) end)
  local listeners = dedupe(acc.listeners, function(e) return tostring(e.channel) .. "|" .. tostring(e.kind) .. "|" .. e.file .. "|" .. e.line end)
  local by_name = function(a, b) return tostring(a.name) < tostring(b.name) end
  table.sort(hashes, by_name); table.sort(repos, by_name); table.sort(templates, by_name)
  table.sort(caches, by_name)
  table.sort(listeners, function(a, b) return tostring(a.channel) < tostring(b.channel) end)
  local deps = scan_dependencies(root)
  local result = {
    servers = servers, server = servers[1], connection = conn,
    hashes = hashes, repositories = repos, templates = templates,
    caches = caches, listeners = listeners, dependencies = deps,
  }
  root_cache[root] = { sig = sig_of(all_files), result = result }
  M.servers, M.hashes, M.repositories = servers, hashes, repos
  M.templates, M.caches, M.listeners = templates, caches, listeners
  M.dependencies = deps
  return result
end

-- ---------------------------------------------------------------------------
-- Live access: docker exec redis-cli, host cli fallback
-- ---------------------------------------------------------------------------

local function pat_escape(s)
  return (tostring(s):gsub("([%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"))
end

function M.host_cli()
  local opts = require("spring-tools.config").options.redis or {}
  if opts.cli and vim.fn.executable(opts.cli) == 1 then return opts.cli end
  if vim.fn.executable("redis-cli") == 1 then return "redis-cli" end
  if vim.fn.executable("valkey-cli") == 1 then return "valkey-cli" end
  return nil
end

--- Resolve the running redis/valkey container. Tiered like
--- messaging.find_kafka_container: configured override > exact
--- container_name > compose naming <project>-<service>-<n> > exact
--- image > loose redis/valkey image (UIs excluded).
function M.find_container(server)
  local opts = require("spring-tools.config").options.redis or {}
  if opts.container and opts.container ~= "" then
    if vim.fn.executable("docker") ~= 1 then return nil end
    return opts.container
  end
  if vim.fn.executable("docker") ~= 1 then return nil end
  local lines = vim.fn.systemlist({ "docker", "ps", "--format", "{{.Names}}\t{{.Image}}" })
  if vim.v.shell_error ~= 0 then return nil end
  local tiers = {}
  local svc_pat = server and server.service and pat_escape(server.service) or nil
  for _, line in ipairs(lines) do
    local name, image = line:match("^([^\t]+)\t(.*)$")
    if name then
      local img = (image or ""):lower()
      local lname = name:lower()
      local is_ui = lname:find("commander", 1, true) or lname:find("insight", 1, true)
        or img:find("commander", 1, true) or img:find("insight", 1, true)
      if server and server.container_name and name == server.container_name then
        tiers[1] = tiers[1] or name
      elseif svc_pat and (name == server.service or name:match("^.+%-" .. svc_pat .. "%-%d+$")) then
        tiers[2] = tiers[2] or name
      elseif server and server.image and (image or "") == server.image then
        tiers[3] = tiers[3] or name
      elseif not is_ui and (img:find("redis", 1, true) or img:find("valkey", 1, true)) then
        tiers[4] = tiers[4] or name
      end
    end
  end
  return tiers[1] or tiers[2] or tiers[3] or tiers[4]
end

local function redis_cli_args(conn, args, use_db)
  local cmd = { "redis-cli", "--no-auth-warning" }
  local srv = conn.server
  if conn.password and conn.password ~= "" then
    cmd[#cmd + 1] = "-a"; cmd[#cmd + 1] = conn.password
  end
  if use_db and (conn.database or 0) ~= 0 then
    cmd[#cmd + 1] = "-n"; cmd[#cmd + 1] = tostring(conn.database)
  end
  for _, a in ipairs(args or {}) do cmd[#cmd + 1] = a end
  return cmd
end

--- Plan a redis-cli invocation. opts: { container=?, db=bool }
--- Returns { cmd={...}, container=?, cli=?, connection= } or nil, err.
function M.cli_plan(conn, args, opts)
  opts = opts or {}
  conn = conn or M.connection()
  local container = opts.container or M.find_container(conn.server)
  if container then
    local inner = redis_cli_args(conn, args, opts.db)
    local cmd = { "docker", "exec", container }
    for _, a in ipairs(inner) do cmd[#cmd + 1] = a end
    return { cmd = cmd, container = container, connection = conn }
  end
  local cli = M.host_cli()
  if cli then
    local inner = redis_cli_args(conn, args, opts.db)
    inner[1] = cli
    -- host mode needs explicit host/port (docker mode defaults to
    -- localhost:<container_port> inside the container)
    local cmd = { cli, "-h", conn.host or "localhost", "-p", tostring(conn.port or 6379), "--no-auth-warning" }
    if conn.password and conn.password ~= "" then
      cmd[#cmd + 1] = "-a"; cmd[#cmd + 1] = conn.password
    end
    if opts.db and (conn.database or 0) ~= 0 then
      cmd[#cmd + 1] = "-n"; cmd[#cmd + 1] = tostring(conn.database)
    end
    for _, a in ipairs(args or {}) do cmd[#cmd + 1] = a end
    return { cmd = cmd, cli = cli, connection = conn }
  end
  return nil, "No running Redis/Valkey container found and no redis-cli/valkey-cli on PATH. "
    .. "Start it (e.g. docker compose up -d) or install redis-cli."
end

--- Masked one-line rendering of a plan cmd (password never shown).
function M.redact(cmd, conn)
  conn = conn or M._connection or {}
  local pass = conn.password
  local out = {}
  for i, a in ipairs(cmd or {}) do
    if pass ~= nil and pass ~= "" and a == pass and cmd[i - 1] == "-a" then
      out[#out + 1] = "********"
    else
      out[#out + 1] = tostring(a)
    end
  end
  return table.concat(out, " ")
end

--- Run a plan synchronously; stderr is folded in so auth/connection
--- failures are visible. Returns lines, ok(bool), plan.
function M.run_plan(plan)
  if not plan then return {}, false, nil end
  local shell = {}
  for _, a in ipairs(plan.cmd) do shell[#shell + 1] = shell_quote(a) end
  local lines = vim.fn.systemlist(table.concat(shell, " ") .. " 2>&1")
  local ok = vim.v.shell_error == 0
  return lines or {}, ok, plan
end

function M.run_cli(conn, args, opts)
  local plan, err = M.cli_plan(conn, args, opts)
  if not plan then return nil, false, err, nil end
  local lines, ok = M.run_plan(plan)
  return lines, ok, nil, plan
end

-- Keys: one EVAL that SCANs server-side and returns flat key/type/ttl
-- triples under --raw (avoids KEYS * and per-key round trips).
local KEYS_SCRIPT = "local c='0' local out={} local limit=tonumber(ARGV[3]) "
  .. "repeat local r=redis.call('SCAN',c,'MATCH',ARGV[1],'COUNT',ARGV[2]) c=r[1] "
  .. "for _,k in ipairs(r[2]) do if #out>=limit*3 then break end "
  .. "table.insert(out,k) table.insert(out,redis.call('TYPE',k).ok) "
  .. "table.insert(out,tostring(redis.call('TTL',k))) end "
  .. "until c=='0' or #out>=limit*3 return out"

function M.keys_script(pattern, count, limit)
  return KEYS_SCRIPT, { "0", pattern or "*", tostring(count or 500), tostring(limit or 200) }
end

--- Parse flat --raw EVAL output (key, type, ttl, key, type, ttl, ...).
function M.parse_keys_output(lines)
  local out = {}
  local i = 1
  while i + 2 <= #lines do
    out[#out + 1] = { key = lines[i], type = lines[i + 1], ttl = tonumber(lines[i + 2]) }
    i = i + 3
  end
  return out
end

function M.keys_plan(conn, pattern, opts)
  opts = opts or {}
  local ropts = require("spring-tools.config").options.redis or {}
  local limit = opts.limit or ropts.max_keys or 200
  local script, keys = M.keys_script(pattern or "*", opts.count or 500, limit)
  local args = { "--raw", "EVAL", script, "0", keys[2], keys[3], keys[4] }
  local plan, err = M.cli_plan(conn, args, { db = true, container = opts.container })
  if plan then plan.script = script; plan.pattern = pattern or "*"; plan.limit = limit end
  return plan, err
end

function M.scan_keys(conn, pattern, opts)
  local plan, err = M.keys_plan(conn, pattern, opts)
  if not plan then return nil, false, err end
  local lines, ok = M.run_plan(plan)
  if not ok then
    -- e.g. readonly replica without EVAL: fall back to plain --scan
    local fb, ferr = M.cli_plan(conn, { "--scan", "--pattern", plan.pattern }, { db = true, container = opts and opts.container })
    if fb then
      local flines, fok = M.run_plan(fb)
      if fok then
        flines = vim.tbl_filter(function(l) return l ~= "" end, flines)
        local capped = {}
        for idx = 1, math.min(#flines, plan.limit) do capped[idx] = { key = flines[idx], type = "?", ttl = nil } end
        return capped, true, nil, fb
      end
    end
    return nil, false, ferr or table.concat(lines, "\n")
  end
  return M.parse_keys_output(lines), true, nil, plan
end

--- Value-fetch plan for a key type (pure; used by M.get_value and tests).
function M.value_args(key_type, key)
  local t = tostring(key_type or "string")
  if t == "hash" then return { "HGETALL", key } end
  if t == "list" then return { "LRANGE", key, "0", "-1" } end
  if t == "set" then return { "SMEMBERS", key } end
  if t == "zset" then return { "ZRANGE", key, "0", "-1", "WITHSCORES" } end
  if t == "stream" then return { "XRANGE", key, "-", "+" } end
  return { "GET", key }
end

--- Type-aware fetch: TYPE, then the per-type read. Returns lines, ok, err, plan.
function M.get_value(conn, key)
  local lines, ok, err, plan = M.run_cli(conn, { "--raw", "TYPE", key }, { db = true })
  if not lines then return nil, false, err, plan end
  if not ok then return lines, false, nil, plan end
  local ktype = (lines[#lines] or "none"):gsub("^%s+", ""):gsub("%s+$", "")
  if ktype == "none" or ktype == "" then
    return { "(nil) key not found: " .. key }, true, nil, plan
  end
  local args = { "--raw" }
  for _, a in ipairs(M.value_args(ktype, key)) do args[#args + 1] = a end
  return M.run_cli(conn, args, { db = true })
end

local function show_lines(title, lines, intro)
  local ui = require("spring-tools.ui")
  local buf, win = ui.create_float_win({
    width = 110, height = math.min(#lines + 6, 40), title = " " .. title .. " ",
  })
  local out = {}
  for _, l in ipairs(intro or {}) do out[#out + 1] = l end
  for _, l in ipairs(lines or {}) do out[#out + 1] = l end
  if #out == 0 then out = { "(no output)" } end
  ui.set_lines(buf, out)
  vim.keymap.set("n", "q", function()
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "<Esc>", function()
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end, { buffer = buf, silent = true, nowait = true })
  return buf, win
end
M._show_lines = show_lines

local function ttl_text(ttl)
  if ttl == nil then return "?" end
  if ttl < 0 then return "no-expire" end
  return tostring(ttl) .. "s"
end

function M.ping(root)
  local conn = M.connection(root)
  local lines, ok, err, plan = M.run_cli(conn, { "PING" }, {})
  if not lines then utils.notify(err, vim.log.levels.ERROR); return end
  local status = ok and (lines[#lines] or "?") or table.concat(lines, "; ")
  utils.notify(("Redis %s: %s%s"):format(M.display(conn), status,
    plan and plan.container and (" (via container " .. plan.container .. ")") or ""))
end

function M.show_info(root)
  local conn = M.connection(root)
  local lines, ok, err, plan = M.run_cli(conn, { "INFO" }, {})
  if not lines then utils.notify(err, vim.log.levels.ERROR); return end
  local intro = { "Redis @ " .. M.display(conn) .. "  (" .. (conn.source or "?") .. ")" }
  if plan then intro[#intro + 1] = "$ " .. M.redact(plan.cmd, conn) end
  if not ok then
    show_lines("Redis INFO", lines, intro)
    return
  end
  -- keep the sections that matter while developing; INFO is ~200 lines
  local keep, section = {}, nil
  for _, l in ipairs(lines) do
    local hdr = l:match("^# (.+)$")
    if hdr then section = hdr end
    if section == "Server" or section == "Clients" or section == "Memory"
      or section == "Persistence" or section == "Stats" or section == "Keyspace" then
      keep[#keep + 1] = l
    end
  end
  if #keep == 0 then keep = lines end
  show_lines("Redis INFO @ " .. M.display(conn), keep, intro)
end

function M.show_keys(root, pattern)
  local conn = M.connection(root)
  local pattern = pattern or "*"
  local entries, ok, err, plan = M.scan_keys(conn, pattern)
  if not entries then utils.notify(err or "Redis key scan failed", vim.log.levels.ERROR); return end
  local lines = {}
  for _, e in ipairs(entries) do
    lines[#lines + 1] = string.format("%-50s %-8s %s", e.key, e.type or "?", ttl_text(e.ttl))
  end
  local intro = {
    ("Redis keys matching %q @ %s  (%d shown)"):format(pattern, M.display(conn), #entries),
  }
  if plan then intro[#intro + 1] = "$ " .. M.redact(plan.cmd, conn) end
  show_lines("Redis keys @ " .. M.display(conn), lines, intro)
end

function M.show_get(root, key)
  local conn = M.connection(root)
  local lines, ok, err, plan = M.get_value(conn, key)
  if not lines then utils.notify(err or "Redis GET failed", vim.log.levels.ERROR); return end
  local intro = { "Redis get " .. key .. " @ " .. M.display(conn) }
  if plan then intro[#intro + 1] = "$ " .. M.redact(plan.cmd, conn) end
  show_lines("Redis " .. key, lines, intro)
end

M._scan_file = scan_file
M._is_redis_service = is_redis_service
M._parse_service_command = parse_service_command
M._keys_script_src = KEYS_SCRIPT

return M

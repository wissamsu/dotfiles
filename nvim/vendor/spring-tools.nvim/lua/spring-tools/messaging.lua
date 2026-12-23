-- Kafka topics + WebSocket endpoints for the Data tab.
--
-- Detection is intentionally line-based (Java + Kotlin, no treesitter):
-- brokers come from docker-compose services (image/env/ports) with an
-- application-config fallback, topics from NewTopic beans / @KafkaListener /
-- KafkaTemplate.send(...) call sites, and WebSocket endpoints from
-- addHandler(...) registrations, simple-broker prefixes and
-- @MessageMapping/@SendTo/convertAndSend destinations.
--
-- Live tails:
--  * Kafka: `docker exec <broker container> kafka-console-consumer.sh`
--    (no host Kafka tooling needed), falling back to kcat/kafkac.
--  * WebSocket: a dependency-free Python 3 stdlib client (below), falling
--    back to websocat. Plain ws:// and wss://, raw and STOMP.
local utils = require("spring-tools.utils")
local docker_files = require("spring-tools.docker_files")

local M = {}

M.topics = {}
M.websockets = {}
M.brokers = {}

-- ---------------------------------------------------------------------------
-- docker-compose parsing (indentation-based subset; values we need only)
-- ---------------------------------------------------------------------------

local function unquote(s)
  s = (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if (s:sub(1, 1) == '"' and s:sub(-1) == '"') or (s:sub(1, 1) == "'" and s:sub(-1) == "'") then
    s = s:sub(2, -2)
  end
  return s
end

local function parse_port_item(item)
  -- "29092:29092" | "127.0.0.1:8080:80" | "9092" | "8080:80/udp"
  local s = unquote(item):gsub("/%a+$", "")
  local parts = {}
  for p in s:gmatch("[^:]+") do parts[#parts + 1] = p end
  if #parts == 1 then return { host = nil, container = tonumber(parts[1]) } end
  return { host = tonumber(parts[#parts - 1]), container = tonumber(parts[#parts]) }
end

function M.parse_compose_file(path)
  local lines = vim.fn.readfile(path)
  local services, order = {}, {}
  local in_services, cur, cur_key = false, nil, nil
  for _, line in ipairs(lines) do
    if line:match("^%s*#") then goto continue end
    if line:match("^services:%s*$") then in_services = true; goto continue end
    if in_services and line:match("^%S") then in_services = false; cur = nil end
    if in_services then
      local indent = #(line:match("^%s*") or "")
      if indent == 2 then
        local name = line:match("^%s*[%w_.-]+%s*:%s*$") and line:gsub("^%s+", ""):gsub("%s*:.*$", "")
        if name and name ~= "" and not line:match("^%s*-") then
          cur = { name = name, ports = {}, env = {} }
          services[name] = cur
          order[#order + 1] = name
          cur_key = nil
        end
      elseif cur and indent == 4 then
        local key, val = line:match("^%s+([%w_%-]+)%s*:%s*(.-)%s*$")
        if key then
          cur_key = key
          if key == "image" then cur.image = unquote(val) end
          if key == "container_name" then cur.container_name = unquote(val) end
        end
      elseif cur and indent >= 6 then
        local item = line:match("^%s*-%s+(.+)%s*$")
        if cur_key == "ports" and item then
          local p = parse_port_item(item)
          if p.container then cur.ports[#cur.ports + 1] = p end
        elseif cur_key == "environment" then
          if item then
            local k, v = item:match("^([%w_.-]+)%s*=%s*(.-)%s*$")
            if k then cur.env[k] = unquote(v) end
          else
            local k, v = line:match("^%s+([%w_.-]+)%s*:%s*(.-)%s*$")
            if k then cur.env[k] = unquote(v) end
          end
        end
      end
    end
    ::continue::
  end
  return services, order
end

local function listeners_of(s)
  local out = {}
  for name, host, port in tostring(s or ""):gmatch("([%w_]+)://([^:/,%s]+):(%d+)") do
    out[#out + 1] = { name = name, host = host, port = tonumber(port) }
  end
  return out
end

local function published_for(svc, container_port)
  for _, p in ipairs(svc.ports or {}) do
    if p.container == container_port and p.host then return p.host end
  end
  return nil
end

local function is_kafka_service(svc)
  local img = (svc.image or ""):lower()
  local name = (svc.name or ""):lower()
  -- kafka-ui (provectuslabs/kafka-ui) is a web UI, not a broker: its
  -- image/name contain "kafka" but it has no console consumer scripts.
  if name:find("kafka-ui", 1, true) or img:find("kafka-ui", 1, true) then return false end
  if img:find("kafka", 1, true) then return true end
  -- Broker-only env keys; KAFKA_BOOTSTRAP_SERVERS is client config and
  -- must not turn an application service into a broker.
  local broker_keys = { "KAFKA_LISTENERS", "KAFKA_ADVERTISED_LISTENERS", "KAFKA_NODE_ID", "KAFKA_BROKER_ID", "KAFKA_CONTROLLER_QUORUM_VOTERS", "KAFKA_PROCESS_ROLES" }
  for _, k in ipairs(broker_keys) do if svc.env[k] then return true end end
  if name:find("kafka", 1, true) and img ~= "" then return true end
  return false
end

--- Broker candidates from one compose file. Each:
--- { service, image, compose_file, bootstrap="localhost:29092",
---   container_name=?, advertised={...} }
function M.brokers_from_compose(path)
  local services, order = M.parse_compose_file(path)
  local out = {}
  for _, name in ipairs(order) do
    local svc = services[name]
    if is_kafka_service(svc) then
      local advertised = listeners_of(svc.env.KAFKA_ADVERTISED_LISTENERS)
      local container_port = nil
      for _, l in ipairs(listeners_of(svc.env.KAFKA_LISTENERS)) do
        if l.name == "INTERNAL" then container_port = l.port end
      end
      container_port = container_port or 9092
      local bootstrap = nil
      -- advertised localhost listener (remapped through published ports)
      for _, l in ipairs(advertised) do
        if l.host == "localhost" or l.host == "127.0.0.1" then
          local pub = published_for(svc, l.port)
          bootstrap = pub and ("localhost:" .. pub) or (l.host .. ":" .. l.port)
        end
      end
      -- advertised internal listener pointing at a compose service name
      if not bootstrap then
        for _, l in ipairs(advertised) do
          if services[l.host] then
            local pub = published_for(services[l.host], l.port)
            if pub then bootstrap = "localhost:" .. pub; container_port = l.port end
          end
        end
      end
      if not bootstrap then
        local pub = published_for(svc, container_port)
        if pub then bootstrap = "localhost:" .. pub end
      end
      out[#out + 1] = {
        service = name,
        image = svc.image,
        compose_file = path,
        container_name = svc.container_name,
        bootstrap = bootstrap,
        container_port = container_port,
        listeners = listeners_of(svc.env.KAFKA_LISTENERS),
        advertised = advertised,
      }
    end
  end
  -- KAFKA_BOOTSTRAP_SERVERS anywhere in the file (app services) is a useful
  -- fallback / cross-check when no kafka service was recognized.
  return out, services, order
end

local function app_config_bootstrap(root)
  local ok, ports = pcall(require, "spring-tools.ports")
  if not ok then return nil end
  for _, key in ipairs({ "spring.kafka.bootstrap-servers", "kafka.bootstrap-servers" }) do
    local v = ports.read_property(root, key)
    if v and v ~= "" then
      -- ${KAFKA_BOOTSTRAP_SERVERS:localhost:29092} -> default, else env value as-is
      local def = v:match("^%${[^}:]+:(.+)}?$")
      v = def or v
      local host, port = v:match("^([^:,%s]+):(%d+)")
      if host then return host .. ":" .. port end
    end
  end
  return nil
end

local function resolve_bootstrap_host(hostport, services)
  local host, port = hostport:match("^([^:,%s]+):(%d+)")
  if not host then return hostport end
  local svc = services and services[host]
  if svc then
    local pub = published_for(svc, tonumber(port))
    if pub then return "localhost:" .. pub end
  end
  return hostport
end

--- All brokers for a project root (compose files at the root, deduped by
--- bootstrap; application-config bootstrap as fallback broker).
function M.brokers_for_root(root)
  local out, seen = {}, {}
  local all_services = {}
  for _, path in ipairs(docker_files.compose_files(root)) do
    local brokers, services = M.brokers_from_compose(path)
    for n, s in pairs(services) do all_services[n] = s end
    for _, b in ipairs(brokers) do
      -- resolve a service-name bootstrap env (KAFKA_BOOTSTRAP_SERVERS) if needed
      if not b.bootstrap then
        for _, svc in pairs(services) do
          local envb = svc.env.KAFKA_BOOTSTRAP_SERVERS or svc.env.KAFKA_BOOTSTRAP_SERVER
          if envb then b.bootstrap = resolve_bootstrap_host(envb:match("^[^,]+"), services); break end
        end
      end
      local key = b.bootstrap or (b.service .. "@" .. path)
      if not seen[key] then seen[key] = true; out[#out + 1] = b end
    end
  end
  if #out == 0 then
    -- No broker service in this root's compose files. Prefer the
    -- application-config bootstrap (host-reachable, e.g.
    -- ${KAFKA_BOOTSTRAP_SERVERS:localhost:29092}); a bare compose-network
    -- hostname from an app service's env (kafka:9092, broker defined in a
    -- sibling compose file) only works from inside the compose network.
    local env_boot = nil
    for _, svc in pairs(all_services) do
      local v = svc.env.KAFKA_BOOTSTRAP_SERVERS or svc.env.KAFKA_BOOTSTRAP_SERVER
      if v then env_boot = resolve_bootstrap_host(v:match("^[^,]+"), all_services); break end
    end
    local boot = app_config_bootstrap(root) or env_boot
    if boot then
      out[#out + 1] = { service = nil, bootstrap = boot, container_port = tonumber(boot:match(":(%d+)$")) or 9092 }
    end
  end
  M._all_services = all_services
  return out
end

-- ---------------------------------------------------------------------------
-- Code scan: Kafka topics + WebSocket endpoints (line-based)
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

local function quoted_strings(s)
  local out = {}
  for v in tostring(s):gmatch('"([^"]*)"') do out[#out + 1] = v end
  return out
end

local function window(lines, i, n)
  local parts = {}
  for j = i, math.min(i + (n or 3), #lines) do parts[#parts + 1] = lines[j] end
  return table.concat(parts, " ")
end

local function scan_file_topics(file, lines, acc)
  local consts = constants_of(lines)
  local function add(name, kind, i, group)
    if not name or name == "" then return end
    local e = acc[name]
    if not e then e = { name = name, file = file, line = i, kinds = {}, groups = {} }; acc[name] = e end
    e.kinds[kind] = true
    if group and group ~= "" then e.groups[group] = true end
  end
  local function group_of(w)
    local g = w:match('groupId%s*=%s*"([^"]+)"')
      or w:match("groupId%s*=%s*([A-Za-z_][%w_]*)")
    if g and not g:match("^%w+$") then return g end
    if g then return resolve_token(g, consts) or g end
    return nil
  end
  for i, line in ipairs(lines) do
    local w = window(lines, i, 4)
    -- @KafkaListener(topics = {...} | "x" | CONST) / shorthand / topicPattern
    if w:find("@KafkaListener", 1, true) then
      local grp = group_of(w)
      -- topics = { "a", "b" } | topics = "a" | topics = CONST
      -- (stop before groupId etc: only take the brace list / first value)
      local brace = w:match('topics%s*=%s*(%b{})')
      local single = w:match('topics%s*=%s*"([^"]+)"')
      local tok = w:match("topics%s*=%s*([A-Za-z_][%w_]*)")
      if brace then
        local got = false
        for _, s in ipairs(quoted_strings(brace)) do add(s, "listener", i, grp); got = true end
        if not got then
          for t2 in brace:gmatch("[A-Za-z_][%w_]*") do
            local v = resolve_token(t2, consts)
            if v then add(v, "listener", i, grp) end
          end
        end
      elseif single then
        add(single, "listener", i, grp)
      elseif tok then
        local v = resolve_token(tok, consts)
        if v then add(v, "listener", i, grp) end
      else
        -- shorthand @KafkaListener("a") / @KafkaListener(value = "a")
        local seg = w:match("@KafkaListener%s*%(%s*\"([^\"]+)\"") or w:match('value%s*=%s*"([^"]+)"')
        if seg then add(seg, "listener", i, grp) end
      end
      local pat = w:match("topicPattern%s*=%s*\"([^\"]+)\"")
      if pat then add(pat, "pattern", i, grp) end
    end
    -- new NewTopic("x", ...) / TopicBuilder.name("x")
    local nt = w:match("NewTopic%s*%(%s*\"([^\"]+)\"") or w:match("TopicBuilder%.name%(%s*\"([^\"]+)\"")
    if nt then add(nt, "declared", i)
    else
      local ct = w:match("NewTopic%s*%(%s*([A-Za-z_][%w_]*)") or w:match("TopicBuilder%.name%(%s*([A-Za-z_][%w_]*)")
      local v = ct and resolve_token(ct, consts)
      if v then add(v, "declared", i) end
    end
    -- producer sends: kafkaTemplate.send("x", ...) / xxxProducer.send(CONST, ...)
    local w2 = window(lines, i, 1)
    for var, dest in w2:gmatch("([A-Za-z_][%w_]*)%.send%(%s*\"([^\"]+)\"") do
      local lv = var:lower()
      if (lv:find("kafka", 1, true) or lv:find("producer", 1, true))
        and not lv:find("simp", 1, true) and not lv:find("messag", 1, true) then
        add(dest, "producer", i)
      end
    end
    for var, tok in w2:gmatch("([A-Za-z_][%w_]*)%.send%(%s*([A-Z_][%w_]*)") do
      local lv = var:lower()
      if lv:find("kafka", 1, true) or lv:find("producer", 1, true) then
        local v = resolve_token(tok, consts)
        if v then add(v, "producer", i) end
      end
    end
  end
end

local function scan_file_websockets(file, lines, acc, app_prefixes, broker_prefixes)
  local function add(entry) acc[#acc + 1] = entry end
  local function call_args(w, fname)
    return w:match(fname .. "%s*%((.-)%)") or ""
  end
  for i, line in ipairs(lines) do
    local w = window(lines, i, 4)
    if w:find("addHandler", 1, true) then
      for _, s in ipairs(quoted_strings(call_args(w, "addHandler"))) do
        if s:sub(1, 1) == "/" then
          add({ path = s, kind = "handler", sockjs = w:find("withSockJS", 1, true) ~= nil or w:find("SockJS", 1, true) ~= nil, file = file, line = i })
        end
      end
    end
    if w:find("enableSimpleBroker", 1, true) then
      for _, s in ipairs(quoted_strings(call_args(w, "enableSimpleBroker"))) do
        if s:sub(1, 1) == "/" then broker_prefixes[#broker_prefixes + 1] = s; add({ path = s, kind = "broker-prefix", file = file, line = i }) end
      end
    end
    if w:find("setApplicationDestinationPrefixes", 1, true) then
      for _, s in ipairs(quoted_strings(call_args(w, "setApplicationDestinationPrefixes"))) do if s:sub(1, 1) == "/" then app_prefixes[#app_prefixes + 1] = s end end
    end
    if line:find("@MessageMapping", 1, true) then
      for _, s in ipairs(quoted_strings(window(lines, i, 1))) do add({ path = s, kind = "message-mapping", file = file, line = i }) end
    end
    if line:find("@SendTo%s*%(") then
      for _, s in ipairs(quoted_strings(window(lines, i, 1))) do add({ path = s, kind = "send-to", file = file, line = i }) end
    end
    for var, dest in window(lines, i, 1):gmatch("([A-Za-z_][%w_]*)%.convertAndSend%(%s*\"([^\"]+)\"") do
      add({ path = dest, kind = "send-destination", file = file, line = i })
    end
    for dest in line:gmatch("%.sendToUser%(%s*\"([^\"]+)\"") do
      add({ path = dest, kind = "send-destination", file = file, line = i })
    end
    local cls = line:match("^%s*[%w ]*class%s+([A-Za-z_][%w_]*)")
    if cls and (line:find("TextWebSocketHandler", 1, true) or line:find("WebSocketHandler", 1, true)) then
      add({ path = nil, name = cls, kind = "handler-class", file = file, line = i })
    end
  end
end

local function build_ws_entries(raw, app_prefixes, root)
  local ok_ports, ports = pcall(require, "spring-tools.ports")
  local port = (ok_ports and ports.get_http_port(root)) or "8080"
  local first_handler = nil
  for _, e in ipairs(raw) do if e.kind == "handler" and not first_handler then first_handler = e end end
  local app_prefix = app_prefixes[1] or ""
  local seen, out = {}, {}
  for _, e in ipairs(raw) do
    local key = e.kind .. "|" .. tostring(e.path or e.name) .. "|" .. e.file
    if not seen[key] then
      seen[key] = true
      local entry = { path = e.path, name = e.name, kind = e.kind, sockjs = e.sockjs or false, file = e.file, line = e.line }
      if e.kind == "handler" then
        entry.url_path = e.path
        if e.sockjs and entry.url_path:sub(-11) ~= "/websocket" then entry.url_path = entry.url_path .. "/websocket" end
      elseif e.kind == "message-mapping" or e.kind == "send-to" or e.kind == "send-destination" or e.kind == "broker-prefix" then
        entry.stomp = true
        entry.destination = e.path
        if e.kind == "message-mapping" and app_prefix ~= "" and e.path:sub(1, 1) == "/" then
          entry.destination = app_prefix .. e.path
        end
        -- STOMP rides on a registered handler endpoint when one exists
        local connect = first_handler
        entry.url_path = connect and (connect.path .. (connect.sockjs and "/websocket" or "")) or e.path
      end
      if entry.url_path then entry.url = "ws://localhost:" .. port .. entry.url_path end
      out[#out + 1] = entry
    end
  end
  table.sort(out, function(a, b) return tostring(a.path or a.name) < tostring(b.path or b.name) end)
  return out
end

-- Cache per root, mtime-validated over java/kt + compose + config files.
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
  local grp = vim.api.nvim_create_augroup("SpringToolsMessagingCache", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = grp,
    pattern = { "*.java", "*.kt", "*.kts", "*.yml", "*.yaml", "*.properties" },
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

--- Scan one project root. Returns { brokers=, broker=first|nil, topics=, websockets= }.
function M.scan_root(root, force)
  root = root or vim.fn.getcwd()
  -- Cache first: validation is mtimes over the stored file list only,
  -- so toggles in the Data tab don't repay the glob/compose parse.
  local cached = not force and root_cache[root] or nil
  if cached and sig_valid(cached.sig) then
    M.brokers, M.topics, M.websockets = cached.result.brokers, cached.result.topics, cached.result.websockets
    return cached.result
  end
  local brokers = M.brokers_for_root(root)
  local compose = docker_files.compose_files(root)
  local java_files = utils.find_java_files(root)
  local cfgs = config_files(root)
  local all_files = {}
  for _, l in ipairs({ java_files, compose, cfgs }) do for _, f in ipairs(l) do all_files[#all_files + 1] = f end end
  local topic_acc, ws_raw, app_prefixes, broker_prefixes = {}, {}, {}, {}
  for _, file in ipairs(java_files) do
    local ok, lines = pcall(vim.fn.readfile, file)
    if ok and lines then
      scan_file_topics(file, lines, topic_acc)
      scan_file_websockets(file, lines, ws_raw, app_prefixes, broker_prefixes)
    end
  end
  local topics = {}
  for _, e in pairs(topic_acc) do
    local kinds = {}
    for k in pairs(e.kinds) do kinds[#kinds + 1] = k end
    table.sort(kinds)
    e.kinds = kinds
    local groups = {}
    for g in pairs(e.groups or {}) do groups[#groups + 1] = g end
    table.sort(groups)
    e.groups = groups
    e.broker = brokers[1]
    topics[#topics + 1] = e
  end
  table.sort(topics, function(a, b) return a.name < b.name end)
  local websockets = build_ws_entries(ws_raw, app_prefixes, root)
  local result = { brokers = brokers, broker = brokers[1], topics = topics, websockets = websockets }
  root_cache[root] = { sig = sig_of(all_files), result = result }
  M.brokers, M.topics, M.websockets = brokers, topics, websockets
  return result
end

function M._scan_file_topics(file, lines)
  local acc = {}
  scan_file_topics(file, lines, acc)
  return acc
end
function M._build_ws_entries(raw, prefixes, root) return build_ws_entries(raw, prefixes or {}, root) end

-- ---------------------------------------------------------------------------
-- Live tails
-- ---------------------------------------------------------------------------

local function pat_escape(s)
  return (tostring(s):gsub("([%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1"))
end

--- Resolve the running broker container. Tiered, so a kafka-ui container
--- (name/image both contain "kafka", listed first by `docker ps`) never
--- wins over the broker: exact container_name > compose naming
--- `<project>-<service>-<n>` > exact broker image > loose kafka-ish match.
function M.find_kafka_container(broker)
  if vim.fn.executable("docker") ~= 1 then return nil end
  local lines = vim.fn.systemlist({ "docker", "ps", "--format", "{{.Names}}\t{{.Image}}" })
  if vim.v.shell_error ~= 0 then return nil end
  local tiers = {}
  local svc_pat = broker and broker.service and pat_escape(broker.service) or nil
  for _, line in ipairs(lines) do
    local name, image = line:match("^([^\t]+)\t(.*)$")
    if name then
      local img = (image or ""):lower()
      local is_ui = name:lower():find("kafka-ui", 1, true) or img:find("kafka-ui", 1, true)
      if broker and broker.container_name and name == broker.container_name then
        tiers[1] = tiers[1] or name
      elseif svc_pat and (name == broker.service or name:match("^.+%-" .. svc_pat .. "%-%d+$")) then
        tiers[2] = tiers[2] or name
      elseif broker and broker.image and (image or "") == broker.image then
        tiers[3] = tiers[3] or name
      elseif not is_ui and img:find("kafka", 1, true) then
        tiers[4] = tiers[4] or name
      end
    end
  end
  return tiers[1] or tiers[2] or tiers[3] or tiers[4]
end

local function kafka_script(broker, leaf)
  local img = broker and broker.image and broker.image:lower() or ""
  if img:find("^bitnami/") then return "/opt/bitnami/kafka/bin/" .. leaf end
  return "/opt/kafka/bin/" .. leaf
end

local function shell_quote(s)
  return "'" .. tostring(s):gsub("'", "'\\''") .. "'"
end

--- Partition count via `kafka-topics --describe` in the broker container.
function M.kafka_partitions(topic, broker, container)
  local name = type(topic) == "table" and topic.name or topic
  container = container or M.find_kafka_container(broker)
  if not container or vim.fn.executable("docker") ~= 1 then return nil end
  local out = vim.fn.systemlist({
    "docker", "exec", container, kafka_script(broker, "kafka-topics.sh"),
    "--bootstrap-server", "localhost:" .. tostring(broker and broker.container_port or 9092),
    "--describe", "--topic", name,
  })
  if vim.v.shell_error ~= 0 then return nil end
  for _, line in ipairs(out) do
    local n = line:match("PartitionCount:%s*(%d+)")
    if n then return tonumber(n) end
  end
  return nil
end

--- Plan a Kafka tail. opts: { max_messages=0, from_beginning=false, container=?, partitions=? }
--- Returns { cmd={...}, bootstrap=, container= } or nil, err.
--- Container mode consumes per-partition (--partition, no consumer group):
--- group consumption needs a __consumer_offsets topic, whose auto-creation
--- fails on single-broker KRaft setups (replication factor 3 > 1 broker),
--- which would stall the tail forever. Bounded modes add --timeout-ms so
--- empty partitions exit instead of blocking --max-messages forever.
function M.kafka_tail_plan(topic, broker, opts)
  opts = opts or {}
  local name = type(topic) == "table" and topic.name or topic
  broker = broker or M.brokers[1]
  local container = opts.container or M.find_kafka_container(broker)
  if container then
    local partitions = opts.partitions or M.kafka_partitions(name, broker, container)
    local boot = "localhost:" .. tostring(broker and broker.container_port or 9092)
    local offset = opts.from_beginning and "earliest" or "latest"
    local function consumer_cmd(p)
      local cmd = {
        kafka_script(broker, "kafka-console-consumer.sh"),
        "--bootstrap-server", boot,
        "--topic", name,
        "--partition", tostring(p),
        "--offset", offset,
        "--formatter-property", "print.partition=true",
      }
      if opts.max_messages and opts.max_messages > 0 then
        cmd[#cmd + 1] = "--max-messages"; cmd[#cmd + 1] = tostring(opts.max_messages)
        cmd[#cmd + 1] = "--timeout-ms"; cmd[#cmd + 1] = "5000"
      end
      return cmd
    end
    if partitions and partitions >= 1 then
      if partitions == 1 then
        local inner = consumer_cmd(0)
        local cmd = { "docker", "exec", container }
        for _, a in ipairs(inner) do cmd[#cmd + 1] = a end
        return { cmd = cmd, bootstrap = broker and broker.bootstrap, container = container, partitions = partitions }
      end
      local parts = {}
      for p = 0, partitions - 1 do
        local q = {}
        for _, a in ipairs(consumer_cmd(p)) do q[#q + 1] = shell_quote(a) end
        parts[#parts + 1] = table.concat(q, " ") .. " &"
      end
      local script = "trap 'kill $(jobs -p) 2>/dev/null; exit 0' TERM INT; " .. table.concat(parts, " ") .. " wait"
      return {
        cmd = { "docker", "exec", container, "sh", "-c", script },
        bootstrap = broker and broker.bootstrap, container = container, partitions = partitions,
      }
    end
    -- Partition count unavailable: fall back to group consumption.
    local cmd = {
      "docker", "exec", container, kafka_script(broker, "kafka-console-consumer.sh"),
      "--bootstrap-server", boot,
      "--topic", name,
      "--consumer-property", "group.id=spring-tools-tail-" .. tostring(os.time()),
    }
    if opts.from_beginning then cmd[#cmd + 1] = "--from-beginning" end
    if opts.max_messages and opts.max_messages > 0 then
      cmd[#cmd + 1] = "--max-messages"; cmd[#cmd + 1] = tostring(opts.max_messages)
      cmd[#cmd + 1] = "--timeout-ms"; cmd[#cmd + 1] = "5000"
    end
    return { cmd = cmd, bootstrap = broker and broker.bootstrap, container = container }
  end
  if vim.fn.executable("kcat") == 1 then
    local boot = (broker and broker.bootstrap) or "localhost:9092"
    local cmd = { "kcat", "-b", boot, "-t", name, "-C" }
    if opts.from_beginning then cmd[#cmd + 1] = "-o"; cmd[#cmd + 1] = "beginning" end
    if opts.max_messages and opts.max_messages > 0 then
      cmd[#cmd + 1] = "-c"; cmd[#cmd + 1] = tostring(opts.max_messages); cmd[#cmd + 1] = "-e"
    end
    return { cmd = cmd, bootstrap = boot }
  end
  return nil, "No running Kafka container found and kcat/kafkac not installed. "
    .. "Start the broker (e.g. docker compose up -d) or install kcat."
end

--- Plan producing one message. opts: { key=?, value=string, container=? }
--- Returns { cmd={...}, stdin="key:value\\n", container=, bootstrap= } or nil, err.
--- The message line goes to the producer's stdin (console producer / kcat).
--- Key parsing uses the reader properties (--property parse.key): verified
--- against apache/kafka:latest (Kafka 4.x) to set a real record key, while
--- --command-property/--producer-property variants silently store the
--- whole line as the value. --property is deprecated there (warning only)
--- and is the canonical spelling on older images.
function M.kafka_produce_plan(topic, broker, opts)
  opts = opts or {}
  local name = type(topic) == "table" and topic.name or topic
  broker = broker or M.brokers[1]
  local value = opts.value or ""
  local key = opts.key and opts.key ~= "" and opts.key or nil
  local line = (key and (key .. ":" .. value) or value) .. "\n"
  local container = opts.container or M.find_kafka_container(broker)
  if container then
    local cmd = {
      "docker", "exec", "-i", container, kafka_script(broker, "kafka-console-producer.sh"),
      "--bootstrap-server", "localhost:" .. tostring(broker and broker.container_port or 9092),
      "--topic", name,
    }
    if key then
      cmd[#cmd + 1] = "--property"; cmd[#cmd + 1] = "parse.key=true"
      cmd[#cmd + 1] = "--property"; cmd[#cmd + 1] = "key.separator=:"
    end
    return { cmd = cmd, stdin = line, container = container, bootstrap = broker and broker.bootstrap }
  end
  if vim.fn.executable("kcat") == 1 then
    local boot = (broker and broker.bootstrap) or "localhost:9092"
    local cmd = { "kcat", "-b", boot, "-t", name, "-P" }
    if key then cmd[#cmd + 1] = "-K"; cmd[#cmd + 1] = ":" end
    return { cmd = cmd, stdin = line, bootstrap = boot }
  end
  return nil, "No running Kafka container found and kcat not installed. "
    .. "Start the broker (e.g. docker compose up -d) or install kcat."
end

--- Plan `list topics`. Returns plan or nil, err.
function M.kafka_list_plan(broker)
  broker = broker or M.brokers[1]
  local container = M.find_kafka_container(broker)
  if container then
    return {
      cmd = {
        "docker", "exec", container, kafka_script(broker, "kafka-topics.sh"),
        "--bootstrap-server", "localhost:" .. tostring(broker and broker.container_port or 9092),
        "--list",
      },
      container = container,
    }
  end
  if vim.fn.executable("kcat") == 1 then
    return { cmd = { "kcat", "-b", (broker and broker.bootstrap) or "localhost:9092", "-L" } }
  end
  return nil, "No running Kafka container found and kcat not installed."
end

-- Dependency-free WebSocket (+STOMP) tail client, stdlib Python 3 only.
local WS_HELPER = [==[
import base64, os, socket, ssl, sys
url = sys.argv[1]
send_text = None; stomp_sub = None; stomp_send_to = None; max_msgs = 0
i = 2
while i < len(sys.argv):
    a = sys.argv[i]
    if a == "--send": send_text = sys.argv[i+1]; i += 2
    elif a == "--stomp-subscribe": stomp_sub = sys.argv[i+1]; i += 2
    elif a == "--stomp-send-to": stomp_send_to = sys.argv[i+1]; i += 2
    elif a == "--max-messages": max_msgs = int(sys.argv[i+1]); i += 2
    else: i += 1
rest = url.split("://", 1)[1]
secure = url.startswith("wss://")
hp, _, path = rest.partition("/")
host, _, port = hp.partition(":")
port = int(port) if port else (443 if secure else 80)
path = "/" + path if path else "/"
sock = socket.create_connection((host, port), timeout=10)
if secure:
    sock = ssl.create_default_context().wrap_socket(sock, server_hostname=host)
key = base64.b64encode(os.urandom(16)).decode()
lines = [f"GET {path} HTTP/1.1", f"Host: {hp}", "Upgrade: websocket", "Connection: Upgrade",
         f"Sec-WebSocket-Key: {key}", "Sec-WebSocket-Version: 13"]
if stomp_sub or stomp_send_to:
    lines.append("Sec-WebSocket-Protocol: v12.stomp, v11.stomp, v10.stomp")
sock.sendall(("\r\n".join(lines) + "\r\n\r\n").encode())
buf = bytearray()
def read_exact(n):
    while len(buf) < n:
        chunk = sock.recv(65536)
        if not chunk: raise EOFError
        buf.extend(chunk)
    out = bytes(buf[:n]); del buf[:n]; return out
head = b""
while b"\r\n\r\n" not in head:
    head += read_exact(1)
status = head.split(b"\r\n")[0].decode("utf-8", "replace")
print("[connected] " + status, flush=True)
if "101" not in status:
    print("[error] handshake failed (SockJS endpoints need a SockJS client,", flush=True)
    print("        raw ws works for plain WebSocketHandler endpoints)", flush=True)
    sys.exit(2)
def send_frame(payload, opcode=1):
    data = payload.encode() if isinstance(payload, str) else payload
    mask = os.urandom(4)
    n = len(data)
    hdr = bytes([0x80 | opcode])
    if n < 126: hdr += bytes([0x80 | n])
    elif n < 65536: hdr += bytes([0x80 | 126]) + n.to_bytes(2, "big")
    else: hdr += bytes([0x80 | 127]) + n.to_bytes(8, "big")
    masked = bytes(b ^ mask[k % 4] for k, b in enumerate(data))
    sock.sendall(hdr + mask + masked)
stomp_ready = False
def stomp_connect():
    global stomp_ready
    send_frame("CONNECT\naccept-version:1.2\nhost:localhost\n\n\x00")
if stomp_sub or stomp_send_to: stomp_connect()
elif send_text is not None: send_frame(send_text)
sock.settimeout(1.0)
received = 0; frag = b""; frag_op = 1
while True:
    try:
        h = read_exact(2)
    except (socket.timeout, TimeoutError):
        continue
    except EOFError:
        break
    fin = h[0] & 0x80; op = h[0] & 0x0F; masked = h[1] & 0x80; ln = h[1] & 0x7F
    if ln == 126: ln = int.from_bytes(read_exact(2), "big")
    elif ln == 127: ln = int.from_bytes(read_exact(8), "big")
    mask = read_exact(4) if masked else None
    payload = read_exact(ln) if ln else b""
    if mask: payload = bytes(b ^ mask[k % 4] for k, b in enumerate(payload))
    if op == 9: send_frame(payload, 10); continue
    if op == 8: break
    if op in (1, 2): frag_op = op
    frag += payload
    if not fin: continue
    msg = frag; frag = b""
    text = msg.decode("utf-8", "replace").rstrip("\x00")
    if (stomp_sub or stomp_send_to) and text.startswith("CONNECTED") and not stomp_ready:
        stomp_ready = True
        if stomp_sub: send_frame("SUBSCRIBE\nid:sub-0\ndestination:%s\n\n\x00" % stomp_sub)
        if stomp_send_to and send_text is not None:
            send_frame("SEND\ndestination:%s\ncontent-type:text/plain\n\n%s\x00" % (stomp_send_to, send_text))
        print("[stomp connected]" + (" subscribed " + stomp_sub if stomp_sub else ""), flush=True)
        continue
    if text.startswith("MESSAGE") or text.startswith("RECEIPT"):
        body = text.split("\n\n", 1)[1] if "\n\n" in text else text
        body = body.rstrip("\x00")
        if body: print(body, flush=True)
        received += 1
    else:
        if text: print(text, flush=True)
        received += 1
    if max_msgs and received >= max_msgs: break
try: send_frame(b"", 8)
except Exception: pass
]==]

function M.ensure_ws_helper()
  local dir = vim.fn.stdpath("cache") .. "/spring-tools"
  vim.fn.mkdir(dir, "p")
  local path = dir .. "/ws_tail.py"
  local f = io.open(path, "r")
  local cur = f and f:read("*a") or nil
  if f then f:close() end
  if cur ~= WS_HELPER then
    local w = io.open(path, "w")
    if not w then return nil end
    w:write(WS_HELPER); w:close()
  end
  return path
end
M._ws_helper_source = WS_HELPER

--- Plan a WebSocket tail. opts: { send=?, max_messages=? }
--- STOMP destinations (entry.stomp) subscribe automatically.
function M.websocket_plan(entry, opts)
  opts = opts or {}
  if not entry or not entry.url then return nil, "No connectable URL for this endpoint (register it with addHandler first)." end
  local url = entry.url:gsub("^http://", "ws://"):gsub("^https://", "wss://")
  if vim.fn.executable("python3") == 1 then
    local helper = M.ensure_ws_helper()
    if helper then
      local cmd = { "python3", helper, url }
      if entry.stomp then
        cmd[#cmd + 1] = "--stomp-subscribe"; cmd[#cmd + 1] = entry.destination or entry.path
        if opts.send and opts.send ~= "" then
          cmd[#cmd + 1] = "--stomp-send-to"; cmd[#cmd + 1] = entry.destination or entry.path
        end
      end
      if opts.send and opts.send ~= "" then cmd[#cmd + 1] = "--send"; cmd[#cmd + 1] = opts.send end
      if opts.max_messages and opts.max_messages > 0 then
        cmd[#cmd + 1] = "--max-messages"; cmd[#cmd + 1] = tostring(opts.max_messages)
      end
      return { cmd = cmd, url = url }
    end
  end
  if vim.fn.executable("websocat") == 1 then
    local cmd = entry.stomp and { "websocat", url } or { "websocat", "-n", "-t", url }
    return { cmd = cmd, url = url }
  end
  return nil, "Neither python3 nor websocat is available for a WebSocket tail."
end

-- ---------------------------------------------------------------------------
-- Consumer-group lag + code-vs-broker drift (#6)
-- ---------------------------------------------------------------------------

--- Consumer groups referenced by @KafkaListener(groupId=...) in a scan.
function M.consumer_groups()
  local seen, out = {}, {}
  for _, t in ipairs(M.topics or {}) do
    for _, g in ipairs(t.groups or {}) do
      if not seen[g] then seen[g] = true; out[#out + 1] = g end
    end
  end
  table.sort(out)
  return out
end

--- Pure: parse `kafka-consumer-groups.sh --describe --group X` output.
--- Columns: GROUP TOPIC PARTITION CURRENT-OFFSET LOG-END-OFFSET LAG CONSUMER-ID HOST CLIENT-ID
function M.parse_lag_output(lines)
  local rows = {}
  for _, line in ipairs(lines or {}) do
    local group, topic, part, cur, endoff, lag, consumer =
      line:match("^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)%s+(%S+)")
    if group and group ~= "GROUP" then
      rows[#rows + 1] = {
        group = group, topic = topic, partition = part,
        current = tonumber(cur), log_end = tonumber(endoff),
        lag = tonumber(lag), consumer = consumer ~= "-" and consumer or nil,
      }
    end
  end
  return rows
end

--- Pure: compare topic names used in code vs topics on the broker.
--- Returns { missing_on_broker = {}, only_on_broker = {} } (sorted).
function M.compare_drift(code_topics, live_topics)
  local code, live = {}, {}
  for _, t in ipairs(code_topics or {}) do code[t] = true end
  for _, t in ipairs(live_topics or {}) do live[t] = true end
  local missing, only = {}, {}
  for t in pairs(code) do if not live[t] then missing[#missing + 1] = t end end
  for t in pairs(live) do if not code[t] then only[#only + 1] = t end end
  table.sort(missing); table.sort(only)
  return { missing_on_broker = missing, only_on_broker = only }
end

--- Plan a lag query for one consumer group (container mode only;
--- kafka-consumer-groups needs broker tooling).
function M.kafka_lag_plan(group, broker, container)
  broker = broker or M.brokers[1]
  container = container or M.find_kafka_container(broker)
  if not container then return nil, "No running Kafka container found. Start the broker (docker compose up -d)." end
  local cmd = {
    "docker", "exec", container, kafka_script(broker, "kafka-consumer-groups.sh"),
    "--bootstrap-server", "localhost:" .. tostring(broker and broker.container_port or 9092),
    "--describe", "--group", group,
  }
  return { cmd = cmd, container = container, group = group }
end

local function show_lines(lines, title)
  require("spring-tools.ui.output").show(lines, title)
end

--- Async lag fetch with loading indicator. cb(rows, err).
function M.run_kafka_lag(group, root, cb)
  local loading_mod = require("spring-tools.ui.loading")
  M.scan_root(root)
  group = group or M.consumer_groups()[1]
  if not group then
    utils.notify("No @KafkaListener groupId found in code (pass a group: :SpringKafkaLag <group>)", vim.log.levels.WARN)
    if cb then cb(nil, "no group") end
    return
  end
  local plan, err = M.kafka_lag_plan(group, M.brokers[1])
  if not plan then
    utils.notify(err, vim.log.levels.WARN)
    if cb then cb(nil, err) end
    return
  end
  local lh = loading_mod.start("Fetching consumer lag for " .. group .. "…")
  local out = {}
  utils.job_start(plan.cmd, {
    on_stdout = function(_, data)
      if data then for _, l in ipairs(data) do out[#out + 1] = l end end
    end,
    on_stderr = function(_, data)
      if data then for _, l in ipairs(data) do if l ~= "" then out[#out + 1] = l end end end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        lh.stop()
        if code ~= 0 and #out == 0 then
          local e = "kafka-consumer-groups failed (exit " .. code .. ")"
          utils.notify(e, vim.log.levels.ERROR)
          if cb then cb(nil, e) end
          return
        end
        local rows = M.parse_lag_output(out)
        local lines = { "Consumer group lag: " .. group, "" }
        local total = 0
        if #rows == 0 then
          lines[#lines + 1] = "(no offsets reported — group may not have consumed yet, or does not exist on the broker)"
          lines[#lines + 1] = ""
          for _, l in ipairs(out) do lines[#lines + 1] = l end
        else
          lines[#lines + 1] = ("%-36s %10s %12s %10s  %s"):format("TOPIC", "PART", "CURRENT", "LAG", "CONSUMER")
          for _, r in ipairs(rows) do
            total = total + (r.lag or 0)
            lines[#lines + 1] = ("%-36s %10s %12s %10s  %s"):format(
              r.topic, tostring(r.partition), tostring(r.current or "?"), tostring(r.lag or "?"), r.consumer or "-")
          end
        end
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Total lag: " .. total
        show_lines(lines, "Kafka lag: " .. group)
        if cb then cb(rows) end
      end)
    end,
  })
end

--- Async drift check: code topics vs live broker topic list.
function M.run_kafka_drift(root, cb)
  local loading_mod = require("spring-tools.ui.loading")
  local result = M.scan_root(root)
  local code_topics = {}
  for _, t in ipairs(result.topics or {}) do code_topics[#code_topics + 1] = t.name end
  local plan, err = M.kafka_list_plan(result.brokers and result.brokers[1] or nil)
  if not plan then
    utils.notify(err, vim.log.levels.WARN)
    if cb then cb(nil, err) end
    return
  end
  local lh = loading_mod.start("Listing broker topics for drift check…")
  local out = {}
  utils.job_start(plan.cmd, {
    on_stdout = function(_, data)
      if data then for _, l in ipairs(data) do out[#out + 1] = l end end
    end,
    on_stderr = function(_, data)
      if data then for _, l in ipairs(data) do if l ~= "" then out[#out + 1] = l end end end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        lh.stop()
        if code ~= 0 then
          local e = "listing broker topics failed (exit " .. code .. ")"
          utils.notify(e, vim.log.levels.ERROR)
          if cb then cb(nil, e) end
          return
        end
        local live = {}
        for _, l in ipairs(out) do
          -- kafka-topics --list: one topic per line. kcat -L: `topic "name" ...`
          local t = l:match('^%s*topic%s+"([^"]+)"') or l:gsub("^%s+", ""):gsub("%s+$", ""):match("^(%S+)")
          if t and t ~= "" and t ~= "topic" then live[#live + 1] = t end
        end
        local drift = M.compare_drift(code_topics, live)
        local lines = { "Kafka topic drift (code vs broker)", "" }
        lines[#lines + 1] = "In code but NOT on broker (missing — app will fail or auto-create may be off):"
        if #drift.missing_on_broker == 0 then lines[#lines + 1] = "  (none)" end
        for _, t in ipairs(drift.missing_on_broker) do lines[#lines + 1] = "  ! " .. t end
        lines[#lines + 1] = ""
        lines[#lines + 1] = "On broker but NOT in code (informational):"
        if #drift.only_on_broker == 0 then lines[#lines + 1] = "  (none)" end
        for _, t in ipairs(drift.only_on_broker) do lines[#lines + 1] = "  - " .. t end
        show_lines(lines, "Kafka drift")
        if cb then cb(drift) end
      end)
    end,
  })
end

return M

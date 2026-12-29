local M = {}

local PRIORITY_NAMES = {
	"docker-compose.yaml",
	"docker-compose.yml",
	"compose.yaml",
	"compose.yml",
}

local KINDS = {
	postgres = { scheme = "postgresql", ports = { 5432 } },
	mysql = { scheme = "mysql", ports = { 3306 } },
	mongo = { scheme = "mongodb", ports = { 27017 } },
	redis = { scheme = "redis", ports = { 6379 } },
	clickhouse = { scheme = "clickhouse", ports = { 9000, 8123 } },
	oracle = { scheme = "oracle", ports = { 1521 } },
	sqlserver = { scheme = "sqlserver", ports = { 1433 } },
	presto = { scheme = "presto", ports = { 8080 } },
	impala = { scheme = "impala", ports = { 21050, 21000 } },
	snowflake = { scheme = "snowflake", ports = {} },
	bigquery = { scheme = "bigquery", ports = {} },
	sqlite = { scheme = "sqlite", ports = {} },
	duckdb = { scheme = "duckdb", ports = {} },
	osquery = { scheme = "osquery", ports = {} },
	jq = { scheme = "jq", ports = {} },
}

local function is_file(path)
	return vim.uv.fs_stat(path) ~= nil
end

local function read_lines(path)
	local f = io.open(path, "r")
	if not f then
		return {}
	end
	local lines = {}
	for line in f:lines() do
		lines[#lines + 1] = line
	end
	f:close()
	return lines
end

local function pct_encode(s)
	return (tostring(s):gsub("([^%w%-%._~])", function(c)
		return string.format("%%%02X", string.byte(c))
	end))
end

local function strip_yaml_value(raw)
	if raw == nil then
		return nil
	end
	raw = raw:gsub("^%s+", ""):gsub("%s+$", "")
	local q = raw:sub(1, 1)
	if q == '"' or q == "'" then
		local close = raw:find(q, 2, true)
		if close then
			return raw:sub(2, close - 1)
		end
		return raw:sub(2)
	end
	return (raw:gsub("%s+#.*$", ""):gsub("%s+$", ""))
end

local function compose_file_in(dir)
	for _, name in ipairs(PRIORITY_NAMES) do
		if is_file(dir .. "/" .. name) then
			return dir .. "/" .. name
		end
	end
	local extra = vim.fn.glob(dir .. "/compose*.y*ml", false, true)
	vim.list_extend(extra, vim.fn.glob(dir .. "/docker-compose*.y*ml", false, true))
	table.sort(extra)
	for _, f in ipairs(extra) do
		if is_file(f) then
			return f
		end
	end
	return nil
end

---@return string|nil dir, string|nil file
function M.find_compose(start)
	local dir = vim.fs.normalize(start or vim.uv.cwd())
	if vim.fn.isdirectory(dir) == 0 then
		dir = vim.fs.dirname(dir)
	end
	local home = vim.uv.os_homedir()
	while dir and dir ~= "" do
		local file = compose_file_in(dir)
		if file then
			return dir, file
		end
		if is_file(dir .. "/.git") or vim.fn.isdirectory(dir .. "/.git") == 1 then
			return nil, nil
		end
		if dir == home then
			return nil, nil
		end
		local parent = vim.fs.dirname(dir)
		if parent == dir then
			return nil, nil
		end
		dir = parent
	end
	return nil, nil
end

local function read_dotenv(dir)
	local env = {}
	for _, line in ipairs(read_lines(dir .. "/.env")) do
		line = line:gsub("^%s*export%s+", "")
		local key, val = line:match("^%s*([%w_%.%-]+)%s*=%s*(.*)$")
		if key then
			env[key] = strip_yaml_value(val)
		end
	end
	return env
end

local function expand_env(str, dotenv)
	if type(str) ~= "string" or not str:find("$", 1, true) then
		return str
	end
	local function lookup(name)
		return os.getenv(name) or dotenv[name]
	end
	str = str:gsub("%${(.-)}", function(inner)
		local name, rest = inner:match("^([%w_%.%-]+)(.*)$")
		if not name then
			return "${" .. inner .. "}"
		end
		local v = lookup(name)
		if rest:sub(1, 2) == ":-" or rest:sub(1, 2) == ":=" then
			if v == nil or v == "" then
				return rest:sub(3)
			end
			return v
		elseif rest:sub(1, 1) == "-" or rest:sub(1, 1) == "=" then
			return v or rest:sub(2)
		elseif rest:sub(1, 2) == ":+" then
			if v ~= nil and v ~= "" then
				return rest:sub(3)
			end
			return ""
		elseif rest:sub(1, 1) == "+" then
			return v and rest:sub(2) or ""
		end
		return v or ""
	end)
	str = str:gsub("%$([%w_][%w_%.%-]*)", function(name)
		return lookup(name) or ""
	end)
	return str
end

local function indent_of(line)
	return #(line:match("^(%s*)") or "")
end

local function parse_port_short(value)
	value = value:gsub("/%a+$", "")
	local parts = {}
	for p in value:gmatch("[^:]+") do
		parts[#parts + 1] = p
	end
	if #parts >= 2 then
		return {
			target = tonumber(parts[#parts]),
			published = tonumber(parts[#parts - 1]),
			host_ip = #parts >= 3 and parts[1] or nil,
		}
	end
	return { target = tonumber(value) }
end

local function parse_volume_short(value)
	local parts = {}
	for p in value:gmatch("[^:]+") do
		parts[#parts + 1] = p
	end
	if #parts >= 2 then
		return { source = parts[1], target = parts[2] }
	end
	return { source = nil, target = value }
end

local function split_flow(s)
	local items, cur, q, depth = {}, {}, nil, 0
	for i = 1, #s do
		local c = s:sub(i, i)
		if q then
			cur[#cur + 1] = c
			if c == q and s:sub(i - 1, i - 1) ~= "\\" then
				q = nil
			end
		elseif c == '"' or c == "'" then
			q = c
			cur[#cur + 1] = c
		elseif c == "{" or c == "[" then
			depth = depth + 1
			cur[#cur + 1] = c
		elseif c == "}" or c == "]" then
			depth = depth - 1
			cur[#cur + 1] = c
		elseif c == "," and depth == 0 then
			items[#items + 1] = table.concat(cur)
			cur = {}
		else
			cur[#cur + 1] = c
		end
	end
	local last = table.concat(cur)
	if last:match("%S") then
		items[#items + 1] = last
	end
	return items
end

local function fallback_parse(dir, file)
	local dotenv = read_dotenv(dir)
	local services, order = {}, {}
	local in_services = false
	local svc_indent, svc = nil, nil
	local section, section_indent = nil, nil
	local cur_port, cur_vol = nil, nil

	local function flush_port()
		if cur_port and svc then
			svc.ports[#svc.ports + 1] = cur_port
		end
		cur_port = nil
	end
	local function flush_vol()
		if cur_vol and svc and cur_vol.target then
			svc.volumes[#svc.volumes + 1] = cur_vol
		end
		cur_vol = nil
	end
	local function flush_all()
		flush_port()
		flush_vol()
	end

	for _, line in ipairs(read_lines(file)) do
		if line:match("^%s*#") or line:match("^%s*$") then
			goto continue
		end
		local indent = indent_of(line)
		local trimmed = line:sub(indent + 1)
		if indent == 0 then
			flush_all()
			in_services = trimmed:match("^services%s*:") ~= nil
			svc, svc_indent, section = nil, nil, nil
			goto continue
		end
		if not in_services then
			goto continue
		end
		if svc_indent == nil then
			svc_indent = indent
		end
		if indent == svc_indent then
			flush_all()
			local name = trimmed:match("^([%w_%.%-]+)%s*:")
			if name then
				svc = { ports = {}, volumes = {}, environment = {} }
				services[name] = svc
				order[#order + 1] = name
			else
				svc = nil
			end
			section = nil
		elseif svc then
			if indent == svc_indent + 2 or section == nil then
				local key, val = trimmed:match("^([%w_%.%-]+)%s*:%s*(.*)$")
				if key == "image" then
					svc.image = expand_env(strip_yaml_value(val), dotenv)
					section = nil
				elseif key == "command" then
					local v = strip_yaml_value(val)
					if v:sub(1, 1) == "[" then
						v = v:gsub("[%[%]]", ""):gsub(",", " "):gsub('"([^"]*)"', "%1"):gsub("'([^']*)'", "%1")
					end
					svc.command = expand_env(v, dotenv)
					section = nil
				elseif key == "environment" then
					if val == nil or val == "" then
						section, section_indent = "environment", indent
					else
						local v = strip_yaml_value(val)
						if v:sub(1, 1) == "{" then
							for _, item in ipairs(split_flow(v:sub(2, -2))) do
								local k, val2 = item:match("^%s*([%w_%.%-]+)%s*:%s*(.*)$")
								if k then
									svc.environment[k] = expand_env(strip_yaml_value(val2), dotenv)
								end
							end
						elseif v:sub(1, 1) == "[" then
							for _, item in ipairs(split_flow(v:sub(2, -2))) do
								item = strip_yaml_value(item)
								local k, val2 = item:match("^([%w_%.%-]+)%s*=%s*(.*)$")
								if k then
									svc.environment[k] = expand_env(strip_yaml_value(val2), dotenv)
								end
							end
						end
						section = nil
					end
				elseif key == "ports" then
					if val == nil or val == "" then
						flush_all()
						section, section_indent = "ports", indent
					else
						local v = strip_yaml_value(val)
						if v:sub(1, 1) == "[" then
							for _, item in ipairs(split_flow(v:sub(2, -2))) do
								item = strip_yaml_value(item)
								if item:match("^%d") or item:find(":", 1, true) then
									svc.ports[#svc.ports + 1] = parse_port_short(expand_env(item, dotenv))
								end
							end
						end
						section = nil
					end
				elseif key == "volumes" then
					if val == nil or val == "" then
						flush_all()
						section, section_indent = "volumes", indent
					else
						local v = strip_yaml_value(val)
						if v:sub(1, 1) == "[" then
							for _, item in ipairs(split_flow(v:sub(2, -2))) do
								svc.volumes[#svc.volumes + 1] =
									parse_volume_short(expand_env(strip_yaml_value(item), dotenv))
							end
						end
						section = nil
					end
				elseif section and indent > section_indent then
					goto deeper
				else
					section = nil
				end
			else
				goto deeper
			end
			goto continue
		end
		::deeper::
		if svc and section and indent > (section_indent or 0) then
			if section == "environment" then
				local item = trimmed:match("^%-%s*(.+)$")
				if item then
					item = strip_yaml_value(item)
					local k, v = item:match("^([%w_%.%-]+)%s*=%s*(.*)$")
					if k then
						svc.environment[k] = expand_env(strip_yaml_value(v), dotenv)
					else
						local k2 = item:match("^([%w_%.%-]+)%s*:")
						if k2 then
							svc.environment[k2] = ""
						end
					end
				else
					local k, v = trimmed:match("^([%w_%.%-]+)%s*:%s*(.*)$")
					if k then
						svc.environment[k] = expand_env(strip_yaml_value(v), dotenv)
					end
				end
			elseif section == "ports" then
				local item = trimmed:match("^%-%s*(.+)$")
				if item then
					flush_port()
					if item:find("target", 1, true) and item:match("^([%w_%.%-]+)%s*:") == "target" then
						cur_port = {}
						local k, v = item:match("^([%w_%.%-]+)%s*:%s*(.+)$")
						cur_port[k] = strip_yaml_value(v)
					else
						cur_port = parse_port_short(expand_env(strip_yaml_value(item), dotenv))
					end
				elseif
					trimmed:match("^target%s*:")
					or trimmed:match("^published%s*:")
					or trimmed:match("^host_ip%s*:")
				then
					cur_port = cur_port or {}
					local k, v = trimmed:match("^([%w_%.%-]+)%s*:%s*(.+)$")
					cur_port[k] = strip_yaml_value(v)
				end
			elseif section == "volumes" then
				local item = trimmed:match("^%-%s*(.+)$")
				if item then
					flush_vol()
					local first_key = item:match("^([%w_%.%-]+)%s*:")
					if first_key == "source" or first_key == "target" then
						cur_vol = {}
						local k, v = item:match("^([%w_%.%-]+)%s*:%s*(.+)$")
						cur_vol[k] = expand_env(strip_yaml_value(v), dotenv)
					else
						cur_vol = parse_volume_short(expand_env(strip_yaml_value(item), dotenv))
					end
				elseif trimmed:match("^source%s*:") or trimmed:match("^target%s*:") then
					cur_vol = cur_vol or {}
					local k, v = trimmed:match("^([%w_%.%-]+)%s*:%s*(.+)$")
					cur_vol[k] = expand_env(strip_yaml_value(v), dotenv)
				end
			end
		end
		::continue::
	end
	flush_all()

	local out = {}
	for _, name in ipairs(order) do
		local s = services[name]
		local ports = {}
		for _, p in ipairs(s.ports) do
			ports[#ports + 1] = {
				target = tonumber(p.target),
				published = p.published ~= nil and tostring(p.published):match("%d+") or nil,
				host_ip = p.host_ip,
				protocol = p.protocol,
			}
		end
		out[name] = {
			image = s.image,
			command = s.command,
			environment = s.environment,
			ports = ports,
			volumes = s.volumes,
		}
	end
	return out
end

local function compose_parse_via_docker(dir, file)
	local cmd
	local docker = vim.fn.exepath("docker")
	local dc = vim.fn.exepath("docker-compose")
	if docker ~= "" then
		cmd = { docker, "compose" }
	elseif dc ~= "" then
		cmd = { dc }
	else
		return nil
	end
	vim.list_extend(cmd, { "-f", file })
	for _, name in ipairs({
		"compose.override.yaml",
		"compose.override.yml",
		"docker-compose.override.yaml",
		"docker-compose.override.yml",
	}) do
		local override = dir .. "/" .. name
		if override ~= file and is_file(override) then
			vim.list_extend(cmd, { "-f", override })
			break
		end
	end
	vim.list_extend(cmd, { "--project-directory", dir, "config", "--format", "json" })

	local res = vim.system(cmd, { text = true }):wait(15000)
	if res.code ~= 0 or not res.stdout or res.stdout == "" then
		return nil
	end
	local ok, data = pcall(vim.json.decode, res.stdout)
	if not ok or type(data) ~= "table" or type(data.services) ~= "table" then
		return nil
	end
	local out = {}
	for name, s in pairs(data.services) do
		local env = {}
		if type(s.environment) == "table" then
			for k, v in pairs(s.environment) do
				env[tostring(k)] = v ~= nil and tostring(v) or ""
			end
		end
		local ports = {}
		for _, p in ipairs(s.ports or {}) do
			ports[#ports + 1] = {
				target = tonumber(p.target),
				published = p.published ~= nil and tostring(p.published):match("%d+") or nil,
				host_ip = p.host_ip,
				protocol = p.protocol,
			}
		end
		local volumes = {}
		for _, v in ipairs(s.volumes or {}) do
			if type(v) == "string" then
				volumes[#volumes + 1] = parse_volume_short(v)
			elseif type(v) == "table" then
				volumes[#volumes + 1] = { source = v.source, target = v.target or v.dst }
			end
		end
		local command = s.command
		if type(command) == "table" then
			command = table.concat(command, " ")
		end
		out[name] = { image = s.image, command = command, environment = env, ports = ports, volumes = volumes }
	end
	return out
end

function M.parse_compose(dir, file)
	return compose_parse_via_docker(dir, file) or fallback_parse(dir, file)
end

local function detect_kind(service_name, service)
	local image = (service.image or ""):lower()
	local env = service.environment or {}
	local name = service_name:lower()
	if image:find("postgres", 1, true) or image:find("postgis", 1, true) then
		return "postgres"
	end
	if image:find("mariadb", 1, true) or image:find("mysql", 1, true) then
		return "mysql"
	end
	if image:find("mongo", 1, true) then
		return "mongo"
	end
	if image:find("clickhouse", 1, true) or name:find("clickhouse", 1, true) then
		return "clickhouse"
	end
	if image:find("oracle", 1, true) then
		return "oracle"
	end
	if image:find("mssql", 1, true) or image:find("sqlserver", 1, true) or image:find("azure%-sql%-edge", 1, true) then
		return "sqlserver"
	end
	if image:find("trino", 1, true) or image:find("presto", 1, true) or name == "trino" or name == "presto" then
		return "presto"
	end
	if image:find("impala", 1, true) then
		return "impala"
	end
	if image:find("bigquery", 1, true) then
		return "bigquery"
	end
	if image:find("snowflake", 1, true) then
		return "snowflake"
	end
	if
		image:find("redis", 1, true)
		or image:find("valkey", 1, true)
		or image:find("dragonfly", 1, true)
		or name == "redis"
		or name == "valkey"
	then
		return "redis"
	end
	if env.POSTGRES_DB or env.POSTGRES_USER or env.POSTGRES_PASSWORD then
		return "postgres"
	end
	if env.MYSQL_DATABASE or env.MYSQL_USER or env.MYSQL_ROOT_PASSWORD then
		return "mysql"
	end
	if env.MONGO_INITDB_DATABASE or env.MONGO_INITDB_ROOT_USERNAME then
		return "mongo"
	end
	if env.CLICKHOUSE_DB or env.CLICKHOUSE_USER or env.CLICKHOUSE_PASSWORD then
		return "clickhouse"
	end
	if env.MSSQL_SA_PASSWORD or env.SA_PASSWORD then
		return "sqlserver"
	end
	if env.ORACLE_PASSWORD or env.ORACLE_DATABASE then
		return "oracle"
	end
	if env.SNOWFLAKE_ACCOUNT then
		return "snowflake"
	end
	if
		(env.BIGQUERY_PROJECT_ID or env.BIGQUERY_PROJECT or env.GOOGLE_CLOUD_PROJECT or env.GCP_PROJECT)
		and (env.BIGQUERY_DATASET or env.BIGQUERY_DATASET_ID)
	then
		return "bigquery"
	end
	return nil
end

local function pick_port(service, kind)
	local wants = KINDS[kind].ports
	if #wants == 0 then
		return "127.0.0.1", nil
	end
	for _, want in ipairs(wants) do
		for _, p in ipairs(service.ports or {}) do
			if p.target == want then
				local host = "127.0.0.1"
				if p.host_ip and p.host_ip ~= "" and p.host_ip ~= "0.0.0.0" and p.host_ip ~= "::" then
					host = p.host_ip
				end
				return host, tonumber(p.published) or want
			end
		end
	end
	for _, p in ipairs(service.ports or {}) do
		if p.published then
			return "127.0.0.1", tonumber(p.published)
		end
	end
	return "127.0.0.1", wants[1]
end

local function auth(user, pass)
	if (not user or user == "") and (not pass or pass == "") then
		return ""
	end
	local a = pct_encode(user or "")
	if pass and pass ~= "" then
		a = a .. ":" .. pct_encode(pass)
	end
	return a .. "@"
end

local function command_flag(command, flag)
	if type(command) ~= "string" then
		return nil
	end
	local v = command:match("%-%-" .. flag .. "[%s=]+(%S+)")
	if v then
		return v:gsub("^['\"]", ""):gsub("['\"]+$", "")
	end
	return nil
end

local function build_server_url(kind, svc_name, svc, host, port)
	local env = svc.environment or {}
	local scheme = KINDS[kind].scheme
	local user, pass, db

	if kind == "postgres" then
		user = env.POSTGRES_USER or "postgres"
		pass = env.POSTGRES_PASSWORD
		db = env.POSTGRES_DB or user
		return db, string.format("%s://%s%s:%d/%s", scheme, auth(user, pass), host, port, pct_encode(db))
	elseif kind == "mysql" then
		if env.MYSQL_USER and env.MYSQL_USER ~= "" then
			user, pass = env.MYSQL_USER, env.MYSQL_PASSWORD
		elseif env.MYSQL_ROOT_PASSWORD then
			user, pass = "root", env.MYSQL_ROOT_PASSWORD
		else
			user = "root"
		end
		db = env.MYSQL_DATABASE or ""
		local path = db ~= "" and ("/" .. pct_encode(db)) or ""
		return db ~= "" and db or svc_name, string.format("%s://%s%s:%d%s", scheme, auth(user, pass), host, port, path)
	elseif kind == "mongo" then
		user = env.MONGO_INITDB_ROOT_USERNAME or env.MONGO_INITDB_USERNAME
		pass = env.MONGO_INITDB_ROOT_PASSWORD or env.MONGO_INITDB_PASSWORD
		db = env.MONGO_INITDB_DATABASE or "admin"
		local url = string.format("%s://%s%s:%d/%s", scheme, auth(user, pass), host, port, pct_encode(db))
		if user then
			url = url .. "?authSource=admin"
		end
		return db, url
	elseif kind == "redis" then
		user = env.REDIS_USERNAME or env.REDIS_USER
		pass = env.REDIS_PASSWORD or command_flag(svc.command, "requirepass")
		db = env.REDIS_DB
		local path = db and db ~= "" and ("/" .. pct_encode(db)) or ""
		return svc_name, string.format("redis://%s%s:%d%s", auth(user, pass), host, port, path)
	elseif kind == "clickhouse" then
		user = env.CLICKHOUSE_USER or "default"
		pass = env.CLICKHOUSE_PASSWORD
		db = env.CLICKHOUSE_DB or "default"
		return db, string.format("%s://%s%s:%d/%s", scheme, auth(user, pass), host, port, pct_encode(db))
	elseif kind == "oracle" then
		user = env.APP_USER or "system"
		pass = env.APP_USER_PASSWORD or env.ORACLE_PASSWORD
		db = env.ORACLE_DATABASE or "FREE"
		return db, string.format("%s://%s%s:%d/%s", scheme, auth(user, pass), host, port, pct_encode(db))
	elseif kind == "sqlserver" then
		user = "sa"
		pass = env.MSSQL_SA_PASSWORD or env.SA_PASSWORD
		db = env.MSSQL_DATABASE or env.DATABASE_NAME or "master"
		return db,
			string.format(
				"%s://%s%s:%d/%s?trustServerCertificate=true",
				scheme,
				auth(user, pass),
				host,
				port,
				pct_encode(db)
			)
	elseif kind == "presto" then
		user = env.PRESTO_USER or env.TRINO_USER
		local catalog = env.PRESTO_CATALOG or env.TRINO_CATALOG or "memory"
		local schema = env.PRESTO_SCHEMA or env.TRINO_SCHEMA or "default"
		return svc_name,
			string.format(
				"%s://%s%s:%d/%s/%s",
				scheme,
				auth(user, nil),
				host,
				port,
				pct_encode(catalog),
				pct_encode(schema)
			)
	elseif kind == "impala" then
		db = env.IMPALA_DATABASE or env.IMPALA_DB or "default"
		return db ~= "default" and db or svc_name, string.format("%s://%s:%d/%s", scheme, host, port, pct_encode(db))
	elseif kind == "snowflake" then
		local account = env.SNOWFLAKE_ACCOUNT or ""
		user = env.SNOWFLAKE_USER or env.SNOWFLAKE_USERNAME
		pass = env.SNOWFLAKE_PASSWORD
		db = env.SNOWFLAKE_DATABASE or env.SNOWFLAKE_DB or ""
		local url = string.format("%s://%s%s/%s", scheme, auth(user, pass), pct_encode(account), pct_encode(db))
		local params = {}
		if env.SNOWFLAKE_WAREHOUSE then
			params[#params + 1] = "warehouse=" .. pct_encode(env.SNOWFLAKE_WAREHOUSE)
		end
		if env.SNOWFLAKE_ROLE then
			params[#params + 1] = "role=" .. pct_encode(env.SNOWFLAKE_ROLE)
		end
		if #params > 0 then
			url = url .. "?" .. table.concat(params, "&")
		end
		return db ~= "" and db or svc_name, url
	elseif kind == "bigquery" then
		local project = env.BIGQUERY_PROJECT_ID
			or env.BIGQUERY_PROJECT
			or env.GOOGLE_CLOUD_PROJECT
			or env.GCP_PROJECT
			or "test"
		local dataset = env.BIGQUERY_DATASET or env.BIGQUERY_DATASET_ID or ""
		local url = "bigquery:" .. project .. (dataset ~= "" and (":" .. dataset) or "")
		return dataset ~= "" and dataset or project, url
	end
	return nil, nil
end

local function resolve_host_path(dir, source)
	if not source or source == "" then
		return nil
	end
	if not source:find("/", 1, true) and not source:find("^%.") and source:sub(1, 1) ~= "~" then
		return nil
	end
	local p = source:gsub("^~", vim.uv.os_homedir())
	if p:sub(1, 1) ~= "/" then
		p = dir .. "/" .. p
	end
	p = vim.fs.normalize(p)
	if is_file(p) then
		return p
	end
	return nil
end

local function has_suffix(s, suf)
	return s:sub(-#suf) == suf
end

local function file_kind_for(svc_name, svc, target)
	local base = target:match("([^/]+)$") or target
	local image = (svc.image or ""):lower()
	if base == "osquery.db" or (image:find("osquery", 1, true) and base:find("^osquery")) then
		return "osquery"
	end
	if has_suffix(base, ".duckdb") or (image:find("duckdb", 1, true) and has_suffix(base, ".db")) then
		return "duckdb"
	end
	if has_suffix(base, ".sqlite") or has_suffix(base, ".sqlite3") or has_suffix(base, ".db") then
		return "sqlite"
	end
	if image:find("jq", 1, true) and has_suffix(base, ".json") then
		return "jq"
	end
	return nil
end

---@param services table<string,table>
---@param dir string compose project dir (for resolving bind-mounted files)
---@return table[] connections ({name=string,url=string})
function M.build_connections(services, dir)
	local out, used, used_urls = {}, {}, {}
	local function add(name, url, svc_name, kind)
		if not name or name == "" or not url or used_urls[url] then
			return
		end
		used_urls[url] = true
		if used[name] then
			name = svc_name
		end
		if used[name] then
			name = svc_name .. "-" .. kind
		end
		local n = 2
		while used[name] do
			name = svc_name .. "-" .. kind .. "-" .. n
			n = n + 1
		end
		used[name] = true
		out[#out + 1] = { name = name, url = url, _service = svc_name, _kind = kind }
	end

	local names = vim.tbl_keys(services)
	table.sort(names)
	for _, svc_name in ipairs(names) do
		local svc = services[svc_name]
		local kind = detect_kind(svc_name, svc)
		if kind then
			local host, port = pick_port(svc, kind)
			local name, url = build_server_url(kind, svc_name, svc, host, port)
			add(name, url, svc_name, kind)
		end
		for _, vol in ipairs(svc.volumes or {}) do
			local host_path = resolve_host_path(dir or "", vol.source)
			if host_path and vol.target then
				local fkind = file_kind_for(svc_name, svc, vol.target)
				if fkind then
					local stem = (vol.target:match("([^/]+)$") or fkind):gsub("%.[^.]*$", "")
					add(stem ~= "" and stem or fkind, KINDS[fkind].scheme .. "://" .. host_path, svc_name, fkind)
				end
			end
		end
	end
	return out
end

---@return string|nil dir, string|nil file, table[] connections
function M.connections_for(start)
	local dir, file = M.find_compose(start)
	if not file then
		return nil, nil, {}
	end
	local services = M.parse_compose(dir, file)
	return dir, file, M.build_connections(services, dir)
end

local state = { managed = {}, signature = nil, setup_done = false, persisted = nil }

-- Discovered compose connections are remembered permanently in
-- compose_connections.json next to dadbod-ui's connections.json, so a
-- database added from one project's compose file stays available when
-- you switch directories or restart nvim. Refreshing a project replaces
-- that project's remembered entries with its current compose definition;
-- entries whose project directory no longer exists are pruned on load.
-- Delete the file (or an entry in it) to forget a remembered database.
local function persist_path()
	local save_loc = vim.g.db_ui_save_location or "~/.local/share/db_ui"
	return vim.fs.normalize(vim.fn.expand(save_loc)) .. "/compose_connections.json"
end

local function load_persisted()
	if state.persisted then
		return state.persisted
	end
	local entries = {}
	local f = io.open(persist_path(), "r")
	if f then
		local content = f:read("*a")
		f:close()
		local ok, data = pcall(vim.json.decode, content or "")
		if ok and type(data) == "table" then
			for _, c in ipairs(data) do
				if type(c) == "table" and c.name and c.url and c.dir and vim.fn.isdirectory(c.dir) == 1 then
					entries[#entries + 1] = { name = c.name, url = c.url, dir = c.dir }
				end
			end
		end
	end
	state.persisted = entries
	return entries
end

local function save_persisted(entries)
	state.persisted = entries
	local path = persist_path()
	vim.fn.mkdir(vim.fs.dirname(path), "p")
	local f = io.open(path, "w")
	if f then
		f:write(vim.json.encode(entries))
		f:close()
	end
end

local function file_connection_names()
	local save_loc = vim.g.db_ui_save_location or "~/.local/share/db_ui"
	local path = vim.fs.normalize(save_loc) .. "/connections.json"
	local names = {}
	local f = io.open(path, "r")
	if f then
		local content = f:read("*a")
		f:close()
		local ok, data = pcall(vim.json.decode, content or "")
		if ok and type(data) == "table" then
			for _, c in ipairs(data) do
				if c.name then
					names[c.name] = c.url
				end
			end
		end
	end
	return names
end

local function normalize_dbs(current)
	local list = {}
	if type(current) == "table" then
		local is_list = #current > 0
		if is_list then
			for _, e in ipairs(current) do
				if type(e) == "table" and e.name then
					list[#list + 1] = { name = e.name, url = e.url }
				end
			end
		else
			for k, v in pairs(current) do
				list[#list + 1] = { name = k, url = v }
			end
		end
	end
	return list
end

local function signature(conns)
	local parts = {}
	for _, c in ipairs(conns) do
		parts[#parts + 1] = c.name .. "=" .. tostring(c.url)
	end
	table.sort(parts)
	return table.concat(parts, "\n")
end

local function dbui_open()
	for _, b in ipairs(vim.api.nvim_list_bufs()) do
		if vim.bo[b].filetype == "dbui" then
			return true
		end
	end
	return false
end

function M.refresh(start)
	local dir, _file, fresh = M.connections_for(start)
	-- union of remembered connections and this directory's compose file;
	-- entries remembered from this directory are superseded by `fresh`
	-- (so compose edits/removals take effect), other projects' entries
	-- are kept permanently
	local union, by_url, by_name = {}, {}, {}
	local function try_add(name, url, entry_dir)
		if by_url[url] then
			return
		end
		local final = name
		if by_name[final] then
			local suffix = entry_dir and vim.fs.basename(entry_dir) or "compose"
			final = name .. "-" .. suffix
			local n = 2
			while by_name[final] do
				final = string.format("%s-%s-%d", name, suffix, n)
				n = n + 1
			end
		end
		local e = { name = final, url = url, dir = entry_dir }
		union[#union + 1] = e
		by_url[url] = e
		by_name[final] = e
	end
	for _, e in ipairs(load_persisted()) do
		if not (dir and e.dir == dir) then
			try_add(e.name, e.url, e.dir)
		end
	end
	for _, c in ipairs(fresh) do
		try_add(c.name, c.url, dir)
	end

	local stored = {}
	for _, e in ipairs(union) do
		stored[#stored + 1] = { name = e.name, url = e.url, dir = e.dir }
	end
	table.sort(stored, function(a, b)
		if a.dir ~= b.dir then
			return (a.dir or "") < (b.dir or "")
		end
		return a.name < b.name
	end)
	if signature(stored) ~= signature(load_persisted()) then
		save_persisted(stored)
	else
		state.persisted = stored
	end

	local from_file = file_connection_names()
	local kept = {}
	for _, c in ipairs(union) do
		if not from_file[c.name] then
			kept[#kept + 1] = c
		end
	end

	local sig = signature(kept)
	local changed = sig ~= state.signature
	state.signature = sig

	if changed then
		local rest = {}
		for _, e in ipairs(normalize_dbs(vim.g.dbs)) do
			if not state.managed[e.name] then
				rest[#rest + 1] = e
			end
		end
		local managed = {}
		for _, c in ipairs(kept) do
			managed[c.name] = true
			rest[#rest + 1] = { name = c.name, url = c.url }
		end
		state.managed = managed
		vim.g.dbs = rest
		if pcall(vim.fn["db_ui#reset_state"]) then
			if dbui_open() then
				vim.schedule(function()
					pcall(vim.cmd.DBUI)
				end)
			end
		end
	end
	return kept
end

function M.setup()
	if state.setup_done then
		return
	end
	state.setup_done = true
	M.refresh(vim.uv.cwd())
	local group = vim.api.nvim_create_augroup("DadbodCompose", { clear = true })
	vim.api.nvim_create_autocmd("DirChanged", {
		group = group,
		callback = function()
			M.refresh(vim.uv.cwd())
		end,
	})
	vim.api.nvim_create_user_command("DadbodComposeRefresh", function()
		local conns = M.refresh(vim.uv.cwd())
		local names = vim.tbl_map(function(c)
			return c.name
		end, conns)
		vim.notify(
			"dadbod-compose: " .. (#names > 0 and table.concat(names, ", ") or "no database services found"),
			vim.log.levels.INFO
		)
	end, { desc = "Refresh DBUI connections from docker compose" })
end

return M

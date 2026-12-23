local config = require("spring-tools.config")
local utils = require("spring-tools.utils")
local sidebar = require("spring-tools.ui.sidebar")
local output = require("spring-tools.ui.output")
local jp = require("spring-tools.java_parser")

local M = {}

function M.setup()
  vim.api.nvim_create_user_command("SpringBoot", function()
    M.open_sidebar("dashboard")
  end, { desc = "Open Spring Boot Dashboard" })

  vim.api.nvim_create_user_command("SpringBeans", function()
    M.open_sidebar("beans")
  end, { desc = "Open Spring Bean Explorer" })

  vim.api.nvim_create_user_command("SpringEndpoints", function()
    M.open_sidebar("endpoints")
  end, { desc = "Open Spring Endpoint Explorer (REST, gRPC, GraphQL)" })

  vim.api.nvim_create_user_command("SpringTest", function()
    M.open_sidebar("tests")
  end, { desc = "Open Java Test Runner" })

  vim.api.nvim_create_user_command("SpringConfig", function()
    M.open_sidebar("config")
  end, { desc = "Open Spring Configuration Explorer" })

  vim.api.nvim_create_user_command("SpringTools", function()
    M.open_sidebar("dashboard")
  end, { desc = "Open Spring Tools" })

  vim.api.nvim_create_user_command("SpringInit", function()
    M.open_sidebar("initializer")
  end, { desc = "Spring Initializr — generate a new Spring Boot project" })

  vim.api.nvim_create_user_command("SpringRefresh", function()
    require("spring-tools.utils").invalidate_cache()
    local build = require("spring-tools.build_completion")
    build.invalidate_cache()
    local project = require("spring-tools.project")
    project._excluded = {}
    sidebar.refresh()
    local state = require("spring-tools.core.state")
    local maven_roots = {}
    local gradle_roots = {}
    for _, proj in ipairs(state.get_projects()) do
      if proj.build_type == "maven" then
        maven_roots[#maven_roots + 1] = proj.root
      elseif proj.build_type == "gradle" then
        gradle_roots[#gradle_roots + 1] = proj.root
      end
    end
    if #maven_roots > 0 then
      build.fetch_dynamic_goals(maven_roots)
    end
    if #gradle_roots > 0 then
      build.fetch_gradle_tasks(gradle_roots)
    end
    pcall(function() require("spring-tools.redis").invalidate_cache() end)
    utils.notify("Spring Tools indexes refreshed")
  end, { desc = "Refresh all Spring Tools indexes" })

  vim.api.nvim_create_user_command("SpringClearCache", function()
    utils.invalidate_cache()
    require("spring-tools.build_completion").invalidate_cache()
    require("spring-tools.project")._excluded = {}
    os.remove(vim.fn.stdpath("data") .. "/spring-tools/projects.json")
    require("spring-tools.project").projects = {}
    pcall(function() require("spring-tools.redis").invalidate_cache() end)
    vim.schedule(function()
      require("spring-tools.ui.sidebar").refresh()
    end)
    utils.notify("Spring Tools caches cleared — sidebar refreshed")
  end, { desc = "Clear all Spring Tools caches (project cache + dynamic goals)" })

  vim.api.nvim_create_user_command("SpringTestClass", function()
    M.run_current_test("class")
  end, { desc = "Run current test class" })

  vim.api.nvim_create_user_command("SpringTestMethod", function()
    M.run_current_test("method")
  end, { desc = "Run current test method" })

  vim.api.nvim_create_user_command("SpringConfigSearch", function(opts)
    local query = opts.args
    if query == "" then
      utils.notify("Usage: SpringConfigSearch <query>", vim.log.levels.WARN)
      return
    end
    local config_mod = require("spring-tools.config_explorer")
    config_mod.build_index()
    local results = {}
    for _, prop in ipairs(config_mod.properties) do
      if prop.key:lower():find(query:lower(), 1, true) or
         (prop.value and prop.value:lower():find(query:lower(), 1, true)) then
        table.insert(results, prop)
      end
    end
    if #results == 0 then
      utils.notify("No matching properties found for: " .. query, vim.log.levels.INFO)
      return
    end
    utils.pick(results, {
      prompt_title = " Search Results (" .. #results .. ") ",
      entry_maker = function(prop)
        return { value = prop, display = prop.key .. " = " .. prop.value .. "  (" .. prop.source .. ")", ordinal = prop.key }
      end,
    }, function(prop)
      if prop.file then vim.cmd("edit " .. prop.file) end
    end)
  end, { nargs = 1, desc = "Search configuration properties" })
  vim.api.nvim_create_user_command("SpringConfigDiff", function()
    require("spring-tools.config_diff").open()
  end, { desc = "Diff two config files side-by-side" })
  vim.api.nvim_create_user_command("SpringSearch", function()
    require("spring-tools.search").open()
  end, { desc = "Search all beans, endpoints, tests, and config properties" })
  vim.api.nvim_create_user_command("SpringCommands", function()
    require("spring-tools.command_history").open()
  end, { desc = "Browse, re-run, and manage saved custom commands" })
  vim.api.nvim_create_user_command("SpringEvents", function()
    M.open_sidebar("events")
  end, { desc = "Open scheduled tasks, messaging listeners, and event listeners" })
  vim.api.nvim_create_user_command("SpringFavorites", function()
    require("spring-tools.favorites").pick()
  end, { desc = "Browse favorite sidebar items" })
  vim.api.nvim_create_user_command("SpringRecent", function()
    require("spring-tools.favorites").pick_recents()
  end, { desc = "Browse recently visited sidebar items" })
  vim.api.nvim_create_user_command("SpringRequests", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.requests").pick(root)
  end, { desc = "Browse saved HTTP requests" })
  vim.api.nvim_create_user_command("SpringProfiles", function()
    require("spring-tools.profiles").pick()
  end, { desc = "Manage Spring profiles" })
  vim.api.nvim_create_user_command("SpringConfigMetadata", function()
    require("spring-tools.config_metadata").pick()
  end, { desc = "Browse Spring configuration metadata" })
  vim.api.nvim_create_user_command("SpringBeanCycles", function()
    local beans = require("spring-tools.beans")
    local root = utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
    beans.build_index(root)
    local cycles = beans.find_cycles()
    if #cycles == 0 then utils.notify("No bean dependency cycles detected", vim.log.levels.INFO); return end
    utils.pick(cycles, { prompt_title = " Bean Dependency Cycles ", entry_maker = function(c)
      return { value = c, display = table.concat(c, " -> "), ordinal = table.concat(c, " ") } end
    }, function(c)
      local b = nil
      for _, bean in ipairs(beans.beans) do if bean.name == c[1] then b = bean; break end end
      if b then sidebar.open_in_main(b.file, b.line) end
    end)
  end, { desc = "Show bean dependency cycles" })
  vim.api.nvim_create_user_command("SpringUnusedBeans", function()
    local beans = require("spring-tools.beans")
    local root = utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
    beans.build_index(root)
    local unused = beans.find_unused()
    if #unused == 0 then utils.notify("No unused beans detected", vim.log.levels.INFO); return end
    utils.pick(unused, { prompt_title = " Possibly Unused Beans ", entry_maker = function(b)
      return { value = b, display = b.name .. "  (" .. b.type .. ")", ordinal = b.name } end
    }, function(b) sidebar.open_in_main(b.file, b.line) end)
  end, { desc = "Show possibly unused beans" })
  vim.api.nvim_create_user_command("SpringLiveSync", function()
    require("spring-tools.ui.views.endpoints").live_sync()
  end, { desc = "Sync runtime actuator mappings" })
  vim.api.nvim_create_user_command("SpringGrpcReflect", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    local port = require("spring-tools.ports").get_grpc_port(root) or "9090"
    require("spring-tools.runtime").reflect_grpc(port, function(list, err)
      if not list then utils.notify(err or "reflection failed", vim.log.levels.WARN); return end
      local em = require("spring-tools.endpoints"); em.runtime_grpc = list
      utils.notify("Reflected " .. #list .. " gRPC methods")
      if sidebar.win then sidebar.refresh() end
    end)
  end, { desc = "Discover gRPC services via reflection (grpcurl)" })
  vim.api.nvim_create_user_command("SpringGraphqlIntrospect", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    local port = require("spring-tools.ports").get_http_port(root) or "8080"
    local path = require("spring-tools.ports").get_graphql_path(root) or "/graphql"
    require("spring-tools.runtime").introspect_graphql(port, path, function(list, err)
      if not list then utils.notify(err or "introspection failed", vim.log.levels.WARN); return end
      local em = require("spring-tools.endpoints"); em.runtime_graphql = list
      utils.notify("Introspected " .. #list .. " GraphQL operations")
      if sidebar.win then sidebar.refresh() end
    end)
  end, { desc = "Discover GraphQL operations via introspection" })
  vim.api.nvim_create_user_command("SpringRuntimeHealth", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    local port = require("spring-tools.ports").get_http_port(root) or "8080"
    require("spring-tools.actuator_live").health(root, port, function(status, details)
      if not status then utils.notify(details or "unreachable", vim.log.levels.WARN); return end
      utils.notify("Health: " .. status .. (#details > 0 and (" (" .. table.concat(details, ", ") .. ")") or ""))
    end)
  end, { desc = "Check live Actuator health" })
  vim.api.nvim_create_user_command("SpringOpenApi", function(opts)
    require("spring-tools.openapi").open(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Open springdoc OpenAPI UI / docs (optional URL)" })
  vim.api.nvim_create_user_command("SpringScaffold", function(opts)
    require("spring-tools.scaffold").scaffold(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Scaffold a Spring component (controller/service/repository/...)" })
  vim.api.nvim_create_user_command("SpringRerunFailed", function()
    require("spring-tools.tests").rerun_failed()
  end, { desc = "Re-run failed tests from the last run" })
  vim.api.nvim_create_user_command("SpringCoverage", function()
    require("spring-tools.tests").run_coverage()
  end, { desc = "Run tests with JaCoCo coverage and load into nvim-coverage" })
  vim.api.nvim_create_user_command("SpringCoverageLoad", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    if require("spring-tools.coverage").load_project(root) then
      pcall(function() require("coverage").summary() end)
    end
  end, { desc = "Load existing JaCoCo report into nvim-coverage" })

  -- Live Actuator console ------------------------------------------------------
  vim.api.nvim_create_user_command("SpringActuator", function()
    M.open_sidebar("actuator")
  end, { desc = "Open live Actuator console (health/beans/conditions/env/loggers/metrics/caches/gateway)" })
  vim.api.nvim_create_user_command("SpringActuatorRefresh", function()
    require("spring-tools.ui.views.actuator").refresh_all()
  end, { desc = "Refetch all live Actuator sections" })
  vim.api.nvim_create_user_command("SpringActuatorProfile", function(opts)
    if opts.args == "" then
      local profiles = require("spring-tools.config").options.actuator.profiles or {}
      local names = {}
      for k in pairs(profiles) do names[#names + 1] = k end
      table.sort(names)
      if #names == 0 then utils.notify("No actuator.profiles configured (see :help spring-tools-config)", vim.log.levels.WARN); return end
      utils.pick(names, { prompt_title = " Actuator base URL " }, function(choice)
        if choice then
          require("spring-tools.config").options.actuator.base_url = profiles[choice]
          utils.notify("Actuator base URL set to profile '" .. choice .. "'")
          require("spring-tools.ui.views.actuator").refresh_all()
        end
      end)
    else
      require("spring-tools.config").options.actuator.base_url = opts.args
      utils.notify("Actuator base URL set to " .. opts.args)
      require("spring-tools.ui.views.actuator").refresh_all()
    end
  end, { nargs = "?", desc = "Set Actuator base URL (or pick a configured profile)" })

  -- Eureka discovery -----------------------------------------------------------
  vim.api.nvim_create_user_command("SpringEureka", function(opts)
    if opts.args ~= nil and opts.args ~= "" then
      require("spring-tools.config").options.eureka.url = opts.args
      local v = require("spring-tools.ui.views.eureka")
      v._fetched = nil
      v.refresh()
    end
    M.open_sidebar("eureka")
  end, { nargs = "?", desc = "Open Eureka discovery view (optional server URL)" })
  vim.api.nvim_create_user_command("SpringEurekaRefresh", function()
    require("spring-tools.ui.views.eureka").refresh()
  end, { desc = "Refetch Eureka applications" })

  vim.api.nvim_create_user_command("SpringStartAll", function()
    require("spring-tools.startup").start_all()
  end, { desc = "Start all workspace services in order (eureka first, gateway last), waiting for each to respond" })

  -- Debugging ------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringDebug", function()
    require("spring-tools.debug_launch").debug_main()
  end, { desc = "Debug the Spring Boot main class (nvim-dap)" })
  vim.api.nvim_create_user_command("SpringDebugTest", function()
    require("spring-tools.debug_launch").debug_test("class")
  end, { desc = "Debug current test class (nvim-dap)" })
  vim.api.nvim_create_user_command("SpringDebugTestMethod", function()
    require("spring-tools.debug_launch").debug_test("method")
  end, { desc = "Debug test method at cursor (nvim-dap)" })
  vim.api.nvim_create_user_command("SpringDebugAttach", function()
    require("spring-tools.debug_launch").debug_attach()
  end, { desc = "Attach debugger to a remote JVM (JDWP)" })
  vim.api.nvim_create_user_command("SpringDebugFlags", function()
    require("spring-tools.debug_launch").show_remote_flags()
  end, { desc = "Copy JDWP agent flags for remote debugging" })

  -- Diagnostics ----------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringDoctor", function()
    require("spring-tools.doctor").run()
  end, { desc = "Check Java/build/tools/LSP setup" })

  -- Effective config -------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringConfigEffective", function(opts)
    require("spring-tools.config_effective").open(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Show effective config for a profile (merged, origins, resolved)" })
  vim.api.nvim_create_user_command("SpringConfigUsages", function(opts)
    require("spring-tools.config_effective").pick_usages(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Find @Value usages (optionally filtered by key)" })

  -- Dependencies -----------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringDependencies", function()
    require("spring-tools.dependencies").open()
  end, { desc = "Declared dependencies + duplicate coordinates" })
  vim.api.nvim_create_user_command("SpringDependencyTree", function()
    require("spring-tools.dependencies").run_kind("tree")
  end, { desc = "Dependency tree (mvn dependency:tree / gradle dependencies)" })
  vim.api.nvim_create_user_command("SpringOutdated", function()
    require("spring-tools.dependencies").run_kind("outdated")
  end, { desc = "Outdated dependencies (versions plugin / gradle dependencyUpdates)" })
  vim.api.nvim_create_user_command("SpringUnusedDeps", function()
    require("spring-tools.dependencies").run_kind("unused")
  end, { desc = "Possibly unused dependencies (dependency:analyze)" })

  -- Persistence ------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringEntities", function()
    require("spring-tools.persistence").pick()
  end, { desc = "Entities, repositories and migrations" })
  vim.api.nvim_create_user_command("SpringData", function()
    M.open_sidebar("data")
  end, { desc = "Open persistence (data) view" })

  -- Redis ---------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringRedis", function()
    M.open_sidebar("data")
  end, { desc = "Open Data view (Redis section)" })
  vim.api.nvim_create_user_command("SpringRedisPing", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.redis").ping(root)
  end, { desc = "Ping the configured Redis/Valkey (docker exec or host redis-cli)" })
  vim.api.nvim_create_user_command("SpringRedisInfo", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.redis").show_info(root)
  end, { desc = "Show Redis INFO (server/memory/keyspace/...)" })
  vim.api.nvim_create_user_command("SpringRedisKeys", function(opts)
    local root = utils.find_project_root(vim.fn.getcwd())
    local pattern = opts.args ~= "" and opts.args or nil
    if not pattern then
      vim.ui.input({ prompt = "Key pattern (SCAN MATCH): ", default = "*" }, function(p)
        if p ~= nil and p ~= "" then require("spring-tools.redis").show_keys(root, p) end
      end)
    else
      require("spring-tools.redis").show_keys(root, pattern)
    end
  end, { nargs = "?", desc = "List Redis keys matching a SCAN pattern (with type/TTL)" })
  vim.api.nvim_create_user_command("SpringRedisGet", function(opts)
    local root = utils.find_project_root(vim.fn.getcwd())
    local key = opts.args ~= "" and opts.args or nil
    if not key then
      vim.ui.input({ prompt = "Key: " }, function(k)
        if k ~= nil and k ~= "" then require("spring-tools.redis").show_get(root, k) end
      end)
    else
      require("spring-tools.redis").show_get(root, key)
    end
  end, { nargs = "?", desc = "Show a Redis key's value (type-aware: hash/list/set/zset/stream/string)" })

  -- OpenAPI (static) ---------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringOpenApiEndpoints", function()
    require("spring-tools.openapi").pick()
  end, { desc = "Browse OpenAPI spec endpoints (local file or live /v3/api-docs)" })
  vim.api.nvim_create_user_command("SpringOpenApiDrift", function()
    require("spring-tools.openapi").show_drift()
  end, { desc = "Compare OpenAPI spec against scanned endpoints" })
  vim.api.nvim_create_user_command("SpringOpenApiImport", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    local spec_file = require("spring-tools.openapi").find_spec_file(root)
    local function do_import(eps)
      if eps then require("spring-tools.openapi").import_requests(eps, root) end
    end
    if spec_file then
      local eps, err = require("spring-tools.openapi").parse_file(spec_file)
      if err then utils.notify(err, vim.log.levels.WARN); return end
      do_import(eps)
    else
      require("spring-tools.openapi").fetch_live(root, function(eps, err)
        if err then utils.notify(err, vim.log.levels.WARN); return end
        do_import(eps)
      end)
    end
  end, { desc = "Import OpenAPI endpoints as saved requests" })

  -- Bean graph -----------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringBeanGraph", function(opts)
    local fmt, dest = opts.args:match("^(%S+)%s*(%S*)$")
    require("spring-tools.beans").export_graph(fmt ~= "" and fmt or nil, dest ~= "" and dest or nil)
  end, { nargs = "?", desc = "Export bean dependency graph (mermaid|plantuml|dot) [file]" })

  -- Hidden behavior (aspects) ----------------------------------------------------------
  vim.api.nvim_create_user_command("SpringAspects", function()
    require("spring-tools.aspects").pick()
  end, { desc = "@Transactional/@Cacheable/@Async/@Retryable/security annotations map" })

  -- Test tags / history ------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringTestTag", function(opts)
    require("spring-tools.tests").run_by_tag(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Run tests with a JUnit tag (-Dgroups)" })
  vim.api.nvim_create_user_command("SpringTestFlaky", function()
    require("spring-tools.test_history").pick("flaky")
  end, { desc = "Tests that have both passed and failed across runs" })
  vim.api.nvim_create_user_command("SpringTestSlow", function()
    require("spring-tools.test_history").pick("slow")
  end, { desc = "Slowest tests by average duration" })

  -- Requests history / protocols ------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringRequestHistory", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.requests").pick_history(root)
  end, { desc = "Browse HTTP request history (status/time/size)" })
  vim.api.nvim_create_user_command("SpringGraphqlInvoke", function(opts)
    local query = opts.args ~= "" and opts.args or nil
    if not query then
      vim.ui.input({ prompt = "GraphQL query: ", default = "query { __typename }" }, function(q)
        if q and q ~= "" then require("spring-tools.http_client").send_graphql({}, q) end
      end)
    else
      require("spring-tools.http_client").send_graphql({}, query)
    end
  end, { nargs = "?", desc = "Invoke a GraphQL operation" })
  vim.api.nvim_create_user_command("SpringGrpcInvoke", function(opts)
    local rest = opts.args
    local service, method = rest:match("^(%S+)/(%S+)$")
    if not service then utils.notify("Usage: SpringGrpcInvoke <fully.qualified.Service>/<method>", vim.log.levels.WARN); return end
    vim.ui.input({ prompt = "gRPC payload (JSON): ", default = "{}" }, function(payload)
      if payload == nil then return end
      require("spring-tools.http_client").send_grpc({ full_service = service, rpc = method, path = "/" .. service .. "/" .. method }, payload)
    end)
  end, { nargs = 1, desc = "Invoke a gRPC method via grpcurl: SpringGrpcInvoke pkg.Service/method" })
  vim.api.nvim_create_user_command("SpringWebSocket", function(opts)
    local url = opts.args ~= "" and opts.args or nil
    vim.ui.input({ prompt = "Message: ", default = "hello" }, function(msg)
      if msg == nil then return end
      require("spring-tools.http_client").send_websocket(url, msg)
    end)
  end, { nargs = "?", desc = "Send a WebSocket message (websocat): SpringWebSocket [ws://host:port/path]" })

  -- Keycloak / OAuth2 ----------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringKeycloakToken", function(opts)
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.keycloak").get_token_interactive({ root = root, force = opts.args == "force" or nil })
  end, { nargs = "?", desc = "Fetch/cache a Keycloak access token and attach it to requests (arg: force)" })
  vim.api.nvim_create_user_command("SpringKeycloakStatus", function()
    utils.notify(require("spring-tools.keycloak").status())
  end, { desc = "Show Keycloak token status (expiry, refresh token present)" })
  vim.api.nvim_create_user_command("SpringKeycloakClear", function()
    require("spring-tools.keycloak").clear()
    utils.notify("Keycloak token cleared")
  end, { desc = "Clear cached Keycloak token" })

  -- Security map / schema drift / gateway trace ------------------------------------------
  vim.api.nvim_create_user_command("SpringSecurityMap", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.security_map").pick(root)
  end, { desc = "Endpoint -> required role/authority (annotations + SecurityFilterChain)" })
  vim.api.nvim_create_user_command("SpringSchemaDrift", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.schema_drift").pick(root)
  end, { desc = "Entity fields missing from SQL migrations (and vice versa tables)" })
  vim.api.nvim_create_user_command("SpringGatewayTrace", function(opts)
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.gateway_trace").trace(opts.args ~= "" and opts.args or nil, root)
  end, { nargs = "?", desc = "Trace a request path through Spring Cloud Gateway routes (live actuator)" })

  -- Kafka lag / drift ---------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringKafkaLag", function(opts)
    local root = utils.find_project_root(vim.fn.getcwd())
    local group = opts.args ~= "" and opts.args or nil
    if group then
      require("spring-tools.messaging").run_kafka_lag(group, root)
    else
      local groups = require("spring-tools.messaging").consumer_groups()
      if #groups == 0 then
        require("spring-tools.messaging").scan_root(root)
        groups = require("spring-tools.messaging").consumer_groups()
      end
      if #groups == 0 then
        utils.notify("No @KafkaListener groupId found — usage: :SpringKafkaLag <group>", vim.log.levels.WARN)
      elseif #groups == 1 then
        require("spring-tools.messaging").run_kafka_lag(groups[1], root)
      else
        utils.pick(groups, { prompt_title = " Kafka consumer group " }, function(g)
          if g then require("spring-tools.messaging").run_kafka_lag(g, root) end
        end)
      end
    end
  end, { nargs = "?", desc = "Consumer-group lag per topic/partition (arg: groupId)" })
  vim.api.nvim_create_user_command("SpringKafkaDrift", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.messaging").run_kafka_drift(root)
  end, { desc = "Code topics vs broker topics: missing/extra topics" })
  vim.api.nvim_create_user_command("SpringKafkaGroups", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.messaging").scan_root(root)
    local groups = require("spring-tools.messaging").consumer_groups()
    if #groups == 0 then utils.notify("No @KafkaListener groupId found in code", vim.log.levels.WARN); return end
    utils.pick(groups, { prompt_title = " Kafka consumer groups in code " }, function(g)
      if g then require("spring-tools.messaging").run_kafka_lag(g, root) end
    end)
  end, { desc = "List @KafkaListener groupIds found in code" })

  -- Background index warm-up ---------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringWarmIndex", function()
    local root = utils.find_project_root(vim.fn.getcwd())
    require("spring-tools.indexer").warm_async(root, { label = "Indexing Java/Kotlin" }, function(files)
      utils.notify(("Index warmed: %d files parsed and cached"):format(#files))
    end)
  end, { desc = "Scan+parse all Java/Kotlin files in the background (loading spinner shown)" })

  -- Scaffold v2 --------------------------------------------------------------------------------
  vim.api.nvim_create_user_command("SpringScaffoldFeature", function(opts)
    require("spring-tools.scaffold").scaffold_feature(opts.args ~= "" and opts.args or nil)
  end, { nargs = "?", desc = "Scaffold a vertical slice: entity+repository+service+controller+DTO+test" })
  vim.api.nvim_create_user_command("SpringScaffoldTest", function()
    require("spring-tools.scaffold").scaffold_test_for_current()
  end, { desc = "Create a mirror test class for the current class" })
end

function M.open_sidebar(view)
  require("spring-tools.ui.components").setup_highlights()
  require("spring-tools.ui.views")
  if sidebar.win and vim.api.nvim_win_is_valid(sidebar.win) then
    sidebar.close()
    return
  end
  if view then sidebar.switch_view(view) end
  sidebar.open()
end

function M.setup_keymaps()
  if not config.options.keymaps.enable then return end
  local km = config.options.keymaps
  if km.boot and km.boot ~= "" then
    vim.keymap.set("n", km.boot, function() M.open_sidebar("dashboard") end, { desc = "Spring Boot Dashboard" })
  end
  if km.beans and km.beans ~= "" then
    vim.keymap.set("n", km.beans, function() M.open_sidebar("beans") end, { desc = "Spring Bean Explorer" })
  end
  if km.endpoints and km.endpoints ~= "" then
    vim.keymap.set("n", km.endpoints, function() M.open_sidebar("endpoints") end, { desc = "Spring Endpoint Explorer" })
  end
  if km.tests and km.tests ~= "" then
    vim.keymap.set("n", km.tests, function() M.open_sidebar("tests") end, { desc = "Spring Test Runner" })
  end
  if km.config and km.config ~= "" then
    vim.keymap.set("n", km.config, function() M.open_sidebar("config") end, { desc = "Spring Config Explorer" })
  end
  if km.init and km.init ~= "" then
    vim.keymap.set("n", km.init, function() M.open_sidebar("initializer") end, { desc = "Spring Initializr" })
  end
  if km.search and km.search ~= "" then
    vim.keymap.set("n", km.search, function() require("spring-tools.search").open() end, { desc = "Spring Search" })
  end
end

function M.setup_autocommands()
  local group = vim.api.nvim_create_augroup("SpringTools", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = group,
    pattern = { "*.java", "*.kt", "*.kts", "pom.xml", "build.gradle", "build.gradle.kts" },
    callback = function()
      if require("spring-tools.config").options.auto_refresh then
        require("spring-tools.utils").mark_dirty()
        sidebar.schedule_refresh(200)
      end
      require("spring-tools.ui.views.dashboard").auto_restart(vim.fn.expand("<afile>:p"))
    end,
  })
  pcall(function() require("spring-tools.config_metadata").setup_autocommands() end)
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      require("spring-tools.utils").save_cache()
    end,
  })
end

function M.run_current_test(type)
  local buf = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(buf)
  local is_kt = file:match("%.kts?$") ~= nil
  if not file:match("%.java$") and not is_kt then
    utils.notify("Not a Java/Kotlin file", vim.log.levels.WARN)
    return
  end

  local cursor = vim.api.nvim_win_get_cursor(0)
  local content = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local proj_mod = require("spring-tools.project")

  local parsed = jp.parse_lines(content, is_kt and "kotlin" or "java")
  if not parsed then
    utils.notify("Could not parse Java file", vim.log.levels.WARN)
    return
  end

  local class_name = jp.find_class_name(parsed)
  local package_name = jp.find_package_name(parsed)
  local method_name = nil

  if type == "method" then
    local method = jp.get_test_method_at_or_after(parsed, cursor[1])
    if method then
      method_name = method.name
    end
  end

  parsed:cleanup()

  if not class_name then
    utils.notify("Could not determine class name", vim.log.levels.WARN)
    return
  end

  local full_class = package_name and (package_name .. "." .. class_name) or class_name
  local proj = proj_mod.get_active_project()
  if not proj then
    utils.notify("No project found", vim.log.levels.WARN)
    return
  end

  local be = proj_mod.get_backend_for_project(proj)
  if not be then return end

  local cmd
  if type == "method" and method_name then
    cmd = be:get_test_command(proj, full_class, method_name)
    utils.notify("Running test: " .. full_class .. "#" .. method_name)
  else
    cmd = be:get_test_command(proj, full_class, nil)
    utils.notify("Running tests: " .. full_class)
  end

  if not cmd then return end

  output.open()
  local tests_view = require("spring-tools.ui.views.tests")
  tests_view:run_test(cmd, proj.root)
end

return M
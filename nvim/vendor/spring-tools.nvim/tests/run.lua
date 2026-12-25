-- Headless parser test suite.
-- Run: nvim --headless -u NONE -i NONE -n -c "luafile tests/run.lua" -c "qa!"
local script = debug.getinfo(1, "S").source:gsub("^@", "")
local repo = vim.fn.fnamemodify(script, ":h:h")
vim.opt.rtp:append(repo)
local site = vim.fn.stdpath("data") .. "/site"
if vim.fn.isdirectory(site) == 1 then vim.opt.rtp:append(site) end

local failures = 0
local function check(name, cond, extra)
  if cond then
    print("PASS " .. name)
  else
    failures = failures + 1
    print("FAIL " .. name .. (extra and (" -- " .. tostring(extra)) or ""))
  end
end

local jp = require("spring-tools.java_parser")
local fixtures = repo .. "/tests/fixtures"

-- Java endpoints + details
local parsed = jp.parse_file(fixtures .. "/java/com/example/UserController.java")
check("java parsed", parsed ~= nil)
if parsed then
  check("java package", jp.find_package_name(parsed) == "com.example")
  local eps = jp.find_endpoints(parsed, fixtures .. "/java/com/example/UserController.java")
  check("java endpoints count", #eps == 3, #eps)
  local by_path = {}
  for _, ep in ipairs(eps) do by_path[ep.method .. " " .. ep.path] = ep end
  check("java GET list", by_path["GET /api/users"] ~= nil)
  check("java GET by id", by_path["GET /api/users/{id}"] ~= nil)
  local create = by_path["POST /api/users"]
  check("java POST", create ~= nil, vim.inspect(vim.tbl_keys(by_path)))
  if create and create.details then
    check("java POST body type", create.details.request_body == "UserDto", create.details.request_body)
    check("java consumes", create.details.consumes[1] == "application/json", vim.inspect(create.details.consumes))
  end
  local get = by_path["GET /api/users/{id}"]
  if get and get.details then
    check("java roles", get.details.roles[1] ~= nil and get.details.roles[1]:find("ADMIN") ~= nil, vim.inspect(get.details.roles))
    check("java path var", get.details.path_vars[1] == "id", vim.inspect(get.details.path_vars))
  end
  parsed:cleanup()
end

-- Java events via events module (scheduled/messaging/listener detection)
local ok_ev, events = pcall(require, "spring-tools.events")
check("events module loads", ok_ev)
if ok_ev then
  local all = events.all(fixtures .. "/java")
  local kinds = {}
  for _, e in ipairs(all) do kinds[e.kind] = (kinds[e.kind] or 0) + 1 end
  check("events scheduled", (kinds.scheduled or 0) >= 1, vim.inspect(kinds))
  check("events messaging", (kinds.messaging or 0) >= 1, vim.inspect(kinds))
  check("events listeners", (kinds.event or 0) >= 1, vim.inspect(kinds))
end

-- Java tests detection
local ok_tests, tests = pcall(require, "spring-tools.tests")
check("tests module loads", ok_tests)
if ok_tests then
  local found = tests.find_test_methods(fixtures .. "/java")
  local has = false
  for _, t in ipairs(found) do if t.class == "UserTest" then has = true end end
  check("java test class found", has, #found)
  check("surefire xml parser exposed", type(tests._parse_surefire_xml) == "function")
  check("rerun_failed exposed", type(tests.rerun_failed) == "function")
  check("run_coverage exposed", type(tests.run_coverage) == "function")
end

-- Kotlin endpoints (line-based parser, no treesitter needed)
local kparsed = jp.parse_file(fixtures .. "/kotlin/com/example/KtController.kt")
check("kotlin parsed", kparsed ~= nil)
if kparsed then
  check("kotlin language tag", kparsed.language == "kotlin")
  local eps = jp.find_endpoints(kparsed, fixtures .. "/kotlin/com/example/KtController.kt")
  local paths = {}
  for _, ep in ipairs(eps) do paths[ep.method .. " " .. ep.path] = ep end
  check("kotlin GET", paths["GET /api/items"] ~= nil, vim.inspect(vim.tbl_keys(paths)))
  check("kotlin POST", paths["POST /api/items"] ~= nil, vim.inspect(vim.tbl_keys(paths)))
  local create = paths["POST /api/items"]
  if create and create.details then
    check("kotlin body type", create.details.request_body == "UserDto", create.details.request_body)
  end
  kparsed:cleanup()
end

-- Kotlin scheduled
if ok_ev then
  local all = events.all(fixtures .. "/kotlin")
  local found = false
  for _, e in ipairs(all) do if e.kind == "scheduled" and e.name == "poll" then found = true end end
  check("kotlin scheduled", found)
end

-- Module load smoke tests for the remaining feature modules
for _, name in ipairs({
  "spring-tools.ports", "spring-tools.config_metadata", "spring-tools.samples",
  "spring-tools.actuator_live", "spring-tools.runtime", "spring-tools.favorites",
  "spring-tools.requests", "spring-tools.profiles", "spring-tools.openapi",
  "spring-tools.scaffold", "spring-tools.beans", "spring-tools.search",
}) do
  local ok, _ = pcall(require, name)
  check("loads " .. name, ok)
end

-- Actuator mapping parser (unit)
local ok_al, al = pcall(require, "spring-tools.actuator_live")
if ok_al and al._collect_mappings then
  local data = { contexts = { app = { mappings = { dispatch = { { predicate = "{GET [/api/users], produces [application/json]}", handler = "UserController#list" } } } } } }
  local mapped = al._collect_mappings(data)
  check("actuator mappings parsed", #mapped == 1 and mapped[1].path == "/api/users" and mapped[1].method == "GET", vim.inspect(mapped))
end

-- Samples JSON generation (Java fixture DTO)
local ok_s, samples = pcall(require, "spring-tools.samples")
if ok_s then
  local body = samples.endpoint_body(fixtures .. "/java", { details = { request_body = "UserDto" } })
  check("sample json body", body ~= nil and body:find('"name"') ~= nil and body:find('"age"') ~= nil, body)
end

-- WebFlux functional endpoints (Java + Kotlin)
local rparsed = jp.parse_file(fixtures .. "/java/com/example/RouterConfig.java")
check("functional router parsed", rparsed ~= nil)
if rparsed then
  local eps = jp.find_endpoints(rparsed, fixtures .. "/java/com/example/RouterConfig.java")
  local paths = {}
  for _, e in ipairs(eps) do paths[e.method .. " " .. e.path] = e end
  check("functional GET", paths["GET /functional/items"] ~= nil, vim.inspect(vim.tbl_keys(paths)))
  check("functional POST", paths["POST /functional/items"] ~= nil, vim.inspect(vim.tbl_keys(paths)))
  check("functional source tag", paths["GET /functional/items"] ~= nil and paths["GET /functional/items"].source == "functional")
  rparsed:cleanup()
end
local krt = jp.parse_file(fixtures .. "/kotlin/com/example/KtRouter.kt")
if krt then
  local eps = jp.find_endpoints(krt, fixtures .. "/kotlin/com/example/KtRouter.kt")
  local found = false
  for _, e in ipairs(eps) do if e.method == "GET" and e.path == "/kt/functional" then found = true end end
  check("kotlin functional GET", found, vim.inspect(eps))
  krt:cleanup()
else
  check("kotlin functional GET", false, "parse nil")
end

-- Feign clients (Java)
local fparsed = jp.parse_file(fixtures .. "/java/com/example/UserClient.java")
check("feign parsed", fparsed ~= nil)
if fparsed then
  local clients = jp.find_feign_clients(fparsed, fixtures .. "/java/com/example/UserClient.java")
  check("feign client count", #clients == 1, #clients)
  if clients[1] then
    check("feign service", clients[1].service == "user-service", clients[1].service)
    check("feign base path", clients[1].base_path == "/api/users", clients[1].base_path)
    check("feign method", #clients[1].methods == 1 and clients[1].methods[1].method == "GET"
      and clients[1].methods[1].path == "/api/users/{id}", vim.inspect(clients[1].methods))
  end
  fparsed:cleanup()
end

-- Persistence: entity + repository + trace
local ok_per, persistence = pcall(require, "spring-tools.persistence")
check("persistence loads", ok_per)
if ok_per then
  persistence.build_index(fixtures .. "/java")
  local ent, repo = nil, nil
  for _, e in ipairs(persistence.entities) do if e.name == "Product" then ent = e end end
  for _, r in ipairs(persistence.repositories) do if r.name == "ProductRepository" then repo = r end end
  check("persistence entity", ent ~= nil)
  check("persistence entity table", ent ~= nil and ent.table == "products", ent and ent.table)
  check("persistence entity id", ent ~= nil and ent.id_field == "id", ent and ent.id_field)
  check("persistence repository", repo ~= nil and repo.entity == "Product", repo and repo.entity)
  local trace = persistence.trace("Product", { root = fixtures .. "/java" })
  local trace_text = table.concat(trace, "\n")
  check("persistence trace lists repo", trace_text:find("ProductRepository") ~= nil, trace_text)

  -- Workspace index: aggregator parent + child service, opened from root.
  -- Parent scan recurses into the child; entries must be deduped and
  -- attributed to the child (longest matching root), not double-counted.
  local tmp = vim.fn.tempname()
  local child = tmp .. "/svc-a"
  vim.fn.mkdir(child .. "/src/main/java/com/example", "p")
  vim.fn.writefile({ "<project></project>" }, tmp .. "/pom.xml")
  vim.fn.writefile({ "<project></project>" }, child .. "/pom.xml")
  vim.fn.writefile({
    "package com.example;", "", "import jakarta.persistence.Entity;", "",
    "@Entity", "public class Widget {", "  @jakarta.persistence.Id private Long id;", "}",
  }, child .. "/src/main/java/com/example/Widget.java")
  local groups = persistence.build_workspace_index({
    { root = tmp, name = "root" }, { root = child, name = "svc-a" },
  })
  check("persistence workspace dedupes parent/child", #persistence.entities == 1, #persistence.entities)
  check("persistence workspace owner is child",
    persistence.entities[1] ~= nil and persistence.entities[1].project_root == child
      and groups[child] ~= nil and #groups[child].entities == 1
      and groups[tmp] ~= nil and #groups[tmp].entities == 0,
    vim.inspect(persistence.entities[1]))
end

-- Bean graph export (pure builders on a synthetic index)
local ok_beans, beans_mod = pcall(require, "spring-tools.beans")
check("beans graph loads", ok_beans)
if ok_beans then
  local saved = beans_mod.beans
  beans_mod.beans = {
    { name = "OrderService", type = "services", dependencies = { "ProductRepository" }, annotation_names = { "Service", "Lazy" } },
    { name = "ProductRepository", type = "repositories", dependencies = {} },
  }
  local mm = beans_mod.graph_mermaid()
  check("bean graph mermaid edge", mm:find("OrderService --> ProductRepository", 1, true) ~= nil, mm)
  check("bean graph mermaid lazy attr", mm:find("@Lazy") ~= nil, mm)
  local pu = beans_mod.graph_plantuml()
  check("bean graph plantuml", pu:find("@startuml") ~= nil and pu:find("OrderService --> ProductRepository", 1, true) ~= nil, pu)
  local dot = beans_mod.graph_dot()
  check("bean graph dot", dot:find("digraph") ~= nil and dot:find("OrderService -> ProductRepository", 1, true) ~= nil, dot)
  beans_mod.beans = saved
end

-- Effective config: precedence, placeholders, masking, @Value usages
local ok_ce, ce = pcall(require, "spring-tools.config_effective")
check("config_effective loads", ok_ce)
if ok_ce then
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src/main/resources", "p")
  vim.fn.writefile({ "server.port=8080", "app.name=${APP_NAME:fallback}", "db.password=secret1", "only.base=x" },
    tmp .. "/src/main/resources/application.properties")
  vim.fn.writefile({ "server.port=9090", "db.password=secret2" },
    tmp .. "/src/main/resources/application-prod.properties")
  vim.fn.writefile({ "@Value(\"${app.name:demo}\") String name;" }, tmp .. "/Foo.java")
  local eff = ce.effective(tmp, { profile = "prod", env_extra = {} })
  local by_key = {}
  for _, e in ipairs(eff) do by_key[e.key] = e end
  check("effective profile wins", by_key["server.port"] ~= nil and by_key["server.port"].value == "9090", vim.inspect(by_key["server.port"]))
  check("effective placeholder default", by_key["app.name"] ~= nil and by_key["app.name"].value == "fallback", vim.inspect(by_key["app.name"]))
  check("effective secret masked", by_key["db.password"] ~= nil and by_key["db.password"].display == "******", vim.inspect(by_key["db.password"]))
  check("effective base key kept", by_key["only.base"] ~= nil and by_key["only.base"].value == "x")
  local usages = ce.value_usages(tmp)
  check("config @Value usage", #usages == 1 and usages[1].key == "app.name", vim.inspect(usages))
end

-- Config metadata: field_doc over Javadoc (*/ */) and // comments.
-- Regression: gsub's 2nd return (count) expanded into table.insert
-- (E5108 "wrong number of arguments to 'insert'" on tab 5).
do
  local ok_cm, cm = pcall(require, "spring-tools.config_metadata")
  check("config_metadata loads", ok_cm)
  if ok_cm then
    local tmp = vim.fn.tempname()
    local src = tmp .. "/src/main/java/com/example"
    vim.fn.mkdir(src, "p")
    vim.fn.writefile({ "<project></project>" }, tmp .. "/pom.xml")
    vim.fn.writefile({
      "package com.example;",
      "import org.springframework.boot.context.properties.ConfigurationProperties;",
      "@ConfigurationProperties(prefix = \"app\")",
      "public class AppProps {",
      "    /**",
      "     * The display name.",
      "     * Shown in UI.",
      "     */",
      "    private String displayName;",
      "    // The retry count.",
      "    private int retries;",
      "}",
    }, src .. "/AppProps.java")
    local ok, entries = pcall(cm.build_index, tmp)
    local by = {}
    if ok then for _, e in ipairs(entries) do by[e.name] = e end end
    check("config_metadata javadoc field_doc",
      ok and by["app.display-name"] ~= nil
        and by["app.display-name"].description == "The display name. Shown in UI.",
      ok and vim.inspect(by["app.display-name"]) or entries)
    check("config_metadata // field_doc",
      ok and by["app.retries"] ~= nil and by["app.retries"].description == "The retry count.",
      ok and vim.inspect(by["app.retries"]) or entries)
  end
end

-- OpenAPI static: JSON spec -> endpoints, YAML spec -> endpoints, drift
local ok_oa, openapi = pcall(require, "spring-tools.openapi")
check("openapi loads", ok_oa)
if ok_oa then
  local spec = { paths = { ["/api/users"] = { get = { operationId = "listUsers" }, post = { operationId = "createUser" } },
    ["/api/users/{id}"] = { get = { operationId = "getUser" } } } }
  local eps = openapi._from_spec(spec, "test.json")
  check("openapi endpoints", #eps == 3, #eps)
  local yaml_eps = openapi._parse_yaml_spec({
    "openapi: 3.0.0", "paths:", "  /api/things:", "    get:", "      operationId: listThings",
    "    post:", "      operationId: createThing", "  /api/things/{id}:", "    delete:", "      operationId: deleteThing",
  })
  local yeps = openapi._from_spec(yaml_eps, "test.yaml")
  check("openapi yaml endpoints", #yeps == 3 and yeps[3].operation_id == "deleteThing", vim.inspect(yeps))
  local drift = openapi._drift({ { method = "GET", path = "/nope" } }, fixtures .. "/java")
  check("openapi drift missing", #drift.missing_in_code == 1 and drift.missing_in_code[1].path == "/nope", vim.inspect(drift))
  check("openapi drift extra found", #drift.extra_in_code > 0, vim.inspect(drift.extra_in_code))
end

-- HTTP env substitution + auth profiles
local ok_he, http_env = pcall(require, "spring-tools.http_env")
check("http_env loads", ok_he)
if ok_he then
  local out, missing = http_env.substitute("Bearer {{token}} ${HOST}", { token = "abc", HOST = "localhost" })
  check("http_env substitute", out == "Bearer abc localhost" and #missing == 0, out)
  local out2, m2 = http_env.substitute("{{nope}}", {})
  check("http_env missing tracked", #m2 == 1 and out2 == "{{nope}}", out2)
  require("spring-tools.config").options.http_client.auth_profiles = {
    dev = { bearer = "tok123" }, basicp = { username = "u", password = "p" },
  }
  local h = http_env.auth_headers("dev", {})
  check("http_env bearer header", h ~= nil and h[1] == "Authorization: Bearer tok123", vim.inspect(h))
  local h2 = http_env.auth_headers("basicp", {})
  check("http_env basic header", h2 ~= nil and h2[1]:find("^Authorization: Basic ") ~= nil, vim.inspect(h2))
end

-- Runtime invoke builders exist (no network)
local ok_rt, runtime = pcall(require, "spring-tools.runtime")
check("runtime invoke fns", ok_rt and type(runtime.invoke_graphql) == "function"
  and type(runtime.invoke_grpc) == "function" and type(runtime.websocket_send) == "function")

-- Test history: record -> flaky + slowest
local ok_th, th = pcall(require, "spring-tools.test_history")
check("test_history loads", ok_th)
if ok_th then
  local saved_cache = require("spring-tools.config").options.cache_dir
  local tmpcache = vim.fn.tempname()
  vim.fn.mkdir(tmpcache, "p")
  require("spring-tools.config").options.cache_dir = tmpcache
  th.record({ FooTest = { a = "passed", b = "failed" } }, { ["FooTest#a"] = 1.5, ["FooTest#b"] = 4.0 }, "/tmp/proj")
  th.record({ FooTest = { b = "passed" } }, { ["FooTest#b"] = 3.0 }, "/tmp/proj")
  local flaky = th.flaky_list("/tmp/proj")
  check("test_history flaky detected", #flaky == 1 and flaky[1].key == "FooTest#b", vim.inspect(flaky))
  local slow = th.slowest("/tmp/proj")
  check("test_history slowest", #slow >= 1 and slow[1].key == "FooTest#b", vim.inspect(slow))
  check("tests run_by_tag exposed", type(tests.run_by_tag) == "function")
  require("spring-tools.config").options.cache_dir = saved_cache
end

-- Scaffold v2: templates render, feature slice writes files in a temp project
local ok_sc, scaffold = pcall(require, "spring-tools.scaffold")
check("scaffold v2 loads", ok_sc)
if ok_sc then
  for _, kind in ipairs({ "entity", "feign", "advice", "configprops", "kafka_producer", "kafka_consumer", "dto", "test" }) do
    local ok_r, lines = pcall(scaffold._render, kind, "Widget", false)
    check("scaffold render " .. kind, ok_r and type(lines) == "table" and #lines > 3, ok_r and vim.inspect(lines) or lines)
  end
  local klines = scaffold._render("feign", "Widget", true)
  local ktext = table.concat(klines, "\n")
  check("scaffold kotlin feign interface", ktext:find("interface WidgetClient") ~= nil, ktext)
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src/main/java/com/example", "p")
  vim.fn.writefile({ "<project></project>" }, tmp .. "/pom.xml")
  vim.fn.writefile({ "package com.example;", "", "public class Existing {}" }, tmp .. "/src/main/java/com/example/Existing.java")
  local created = scaffold.scaffold_feature("Order", tmp, false)
  check("scaffold feature files", #created == 6, vim.inspect(created))
  local all_exist = true
  for _, f in ipairs(created) do if vim.fn.filereadable(f) ~= 1 then all_exist = false end end
  check("scaffold feature on disk", all_exist)
end

-- Dependencies: pom parsing + duplicates
local ok_dep, deps = pcall(require, "spring-tools.dependencies")
check("dependencies loads", ok_dep)
if ok_dep then
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp, "p")
  vim.fn.writefile({
    "<project><dependencies>",
    "<dependency><groupId>org.a</groupId><artifactId>lib</artifactId><version>1.0</version></dependency>",
    "<dependency><groupId>org.a</groupId><artifactId>lib</artifactId><version>2.0</version></dependency>",
    "<dependency><groupId>org.b</groupId><artifactId>other</artifactId></dependency>",
    "</dependencies></project>",
  }, tmp .. "/pom.xml")
  local list = deps._parse_pom(tmp)
  check("deps pom parsed", #list == 3, #list)
  local dups = deps.duplicates(list)
  check("deps duplicates found", #dups == 1 and dups[1].artifact == "lib", vim.inspect(dups))
end

-- Aspects (hidden behavior) scan
local ok_asp, aspects = pcall(require, "spring-tools.aspects")
check("aspects loads", ok_asp)
if ok_asp then
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src/main/java/com/example", "p")
  vim.fn.writefile({ "<project></project>" }, tmp .. "/pom.xml")
  vim.fn.writefile({
    "package com.example;",
    "import org.springframework.transaction.annotation.Transactional;",
    "import org.springframework.cache.annotation.Cacheable;",
    "public class Demo {",
    "    @Transactional",
    "    public void save() {}",
    "    @Cacheable",
    "    public String find() { return \"\"; }",
    "}",
  }, tmp .. "/src/main/java/com/example/Demo.java")
  local items = aspects.build_index(tmp)
  local kinds = {}
  for _, it in ipairs(items) do kinds[it.annotation] = true end
  check("aspects transactional", kinds.Transactional == true, vim.inspect(items))
  check("aspects cacheable", kinds.Cacheable == true, vim.inspect(items))
end

-- Actuator live: secret masking + metric sparkline + base url profiles
local ok_al2, al2 = pcall(require, "spring-tools.actuator_live")
check("actuator_live helpers", ok_al2 and type(al2._is_secret_key) == "function" and type(al2.base_url) == "function")
if ok_al2 then
  check("actuator secret key", al2._is_secret_key("db.password") == true and al2._is_secret_key("server.port") == false)
  check("actuator mask", al2._mask("api.token", "xyz") == "******")
  local ok_av, aview = pcall(require, "spring-tools.ui.views.actuator")
  check("actuator view loads + sparkline", ok_av and aview._metric_sparkline({ 0, 5, 10 }):find("▁") ~= nil)
end

-- Actuator: context-path in base URL + multi-project grouping from a root
local ok_al3, al3 = pcall(require, "spring-tools.actuator_live")
if ok_al3 then
  local tmp = vim.fn.tempname()
  vim.fn.mkdir(tmp .. "/src/main/resources", "p")
  vim.fn.writefile({ "server:", "  port: 18081", "  servlet:", "    context-path: /api/svc" },
    tmp .. "/src/main/resources/application.yaml")
  local base = al3.base_url(tmp)
  check("actuator base_url includes context-path", base == "http://localhost:18081/api/svc", base)

  local ok_av2, aview2 = pcall(require, "spring-tools.ui.views.actuator")
  local proj_mod = require("spring-tools.project")
  local saved_projects, saved_ws, saved_active = proj_mod.projects, proj_mod.workspace_root, proj_mod.active_project_root
  local root_a, root_b = tmp .. "-a", tmp .. "-b"
  proj_mod.projects = {
    { name = "svc-a", root = root_a, is_top_level = true },
    { name = "svc-b", root = root_b, is_top_level = true },
  }
  proj_mod.workspace_root = tmp
  proj_mod.active_project_root = root_a
  require("spring-tools.config").options.workspace_filter = false
  aview2._by_root = {
    [root_a] = { root = root_a, name = "svc-a", data = { health = { status = "UP", components = { { name = "db", status = "UP" } } } }, errors = {} },
    [root_b] = { root = root_b, name = "svc-b", data = { health = { status = "DOWN", components = { { name = "mongo", status = "DOWN" } } } }, errors = {} },
  }
  aview2._fetched = true
  aview2:fold_all(true)
  local ok_load, load_err = pcall(function() aview2:load_items() end)
  local headers, health_items = 0, 0
  for _, it in ipairs(aview2.items) do
    if it.type == "project_header" then headers = headers + 1 end
    if it.type == "health" and it.project_root then health_items = health_items + 1 end
  end
  check("actuator multi: loads from workspace root", ok_load, load_err)
  check("actuator multi: one header per service", headers == 2, headers)
  check("actuator multi: health items carry project_root", health_items == 2, health_items)
  proj_mod.projects, proj_mod.workspace_root, proj_mod.active_project_root =
    saved_projects, saved_ws, saved_active
  aview2._by_root, aview2._fetched, aview2.items = nil, nil, {}
end

-- Actuator poll lifecycle (no tick waits: far-future interval)
local ok_av3, aview3 = pcall(require, "spring-tools.ui.views.actuator")
if ok_av3 then
  local cfg = require("spring-tools.config")
  local saved_poll = cfg.options.actuator.poll_seconds
  cfg.options.actuator.poll_seconds = 3600
  aview3._start_poll()
  check("actuator poll starts timer", aview3._poll_timer ~= nil and aview3._poll_seconds() == 3600)
  aview3:on_hide()
  check("actuator poll stops on hide", aview3._poll_timer == nil)
  cfg.options.actuator.poll_seconds = 0
  aview3._start_poll()
  check("actuator poll off at 0", aview3._poll_timer == nil)
  cfg.options.actuator.poll_seconds = saved_poll
end

-- Actuator auth headers + HTTP status splitting
local ok_al4, al4 = pcall(require, "spring-tools.actuator_live")
if ok_al4 then
  local cfg4 = require("spring-tools.config")
  local saved_profiles = cfg4.options.http_client.auth_profiles
  local saved_aprof = cfg4.options.actuator.auth_profile
  cfg4.options.http_client.auth_profiles = { testprof = { token_env = "ST_TEST_TOKEN_XYZ" } }
  vim.env.ST_TEST_TOKEN_XYZ = "sekret"
  cfg4.options.actuator.auth_profile = "testprof"
  local args = al4._auth_args("/tmp", {})
  check("actuator auth_args from profile", #args == 2 and args[1] == "-H"
    and args[2] == "Authorization: Bearer sekret", vim.inspect(args))
  cfg4.options.actuator.auth_profile = nil
  check("actuator auth_args empty without profile", #al4._auth_args("/tmp", {}) == 0)
  cfg4.options.http_client.auth_profiles = saved_profiles
  cfg4.options.actuator.auth_profile = saved_aprof
  vim.env.ST_TEST_TOKEN_XYZ = nil
  local code, body = al4._split_http_code('{"status":"UP"}\n__ST_HTTP__:200')
  check("actuator split_http_code ok", code == 200 and body == '{"status":"UP"}', body)
  local code2, body2 = al4._split_http_code("\n__ST_HTTP__:401")
  check("actuator split_http_code 401 empty body", code2 == 401 and body2 == "", body2)
  local ds = aview3._display_status
  check("actuator display_status UP", ds({ data = { health = { status = "UP" } }, errors = {} }) == "UP")
  check("actuator display_status 401 = responding",
    ds({ data = {}, errors = { health = "HTTP 401 for http://localhost:8081/actuator/health" } }) == "401")
  check("actuator display_status conn-refused = DOWN",
    ds({ data = {}, errors = { health = "curl exited 7 for http://localhost:9999/x" } }) == "DOWN")
  check("actuator display_status empty = nil", ds({ data = {}, errors = {} }) == nil)
  local slot = { name = "svc" }
  check("actuator note_status baseline silent", aview3._note_status(slot, "UP") == nil)
  check("actuator note_status unchanged silent", aview3._note_status(slot, "UP") == nil)
  check("actuator note_status change message", aview3._note_status(slot, "401") == "svc: UP → 401",
    aview3._note_status({ name = "x" }, "UP"))
  local saved_base = cfg4.options.actuator.base_url
  cfg4.options.actuator.base_url = nil
  al4.set_base_override("/tmp/rootX", "http://inst-host:9999/ctx/")
  check("actuator base override used", al4.base_url("/tmp/rootX") == "http://inst-host:9999/ctx",
    al4.base_url("/tmp/rootX"))
  cfg4.options.actuator.base_url = "http://global:1"
  check("actuator global base_url wins over override", al4.base_url("/tmp/rootX") == "http://global:1",
    al4.base_url("/tmp/rootX"))
  cfg4.options.actuator.base_url = saved_base
  al4.set_base_override("/tmp/rootX", nil)
end

-- Eureka: parse (single-object arrays), server URL, project matching
local ok_eu, eureka = pcall(require, "spring-tools.eureka")
check("eureka module loads", ok_eu)
if ok_eu then
  local apps = eureka.parse_apps({ applications = { application = {
    name = "USER-SERVICE",
    instance = { instanceId = "h1:user-service:8081", hostName = "h1", ipAddr = "127.0.0.1",
      app = "USER-SERVICE", status = "UP", port = { ["$"] = 8081, ["@enabled"] = "true" },
      vipAddress = "user-service", homePageUrl = "http://h1:8081/api/user-service/" },
  } } })
  check("eureka parse single-object app/instance",
    #apps == 1 and apps[1].name == "USER-SERVICE" and #apps[1].instances == 1
      and apps[1].instances[1].port == 8081 and apps[1].instances[1].status == "UP",
    vim.inspect(apps))
  check("eureka redact credentials",
    eureka.redact("http://admin:admin@localhost:8761/eureka") == "http://***@localhost:8761/eureka",
    eureka.redact("http://admin:admin@localhost:8761/eureka"))
  check("eureka normalize base", eureka._normalize_base("http://localhost:8761/eureka/")
    == "http://localhost:8761/eureka" and eureka._normalize_base("http://localhost:8761")
    == "http://localhost:8761/eureka")

  local proj_mod2 = require("spring-tools.project")
  local saved_p, saved_w, saved_a = proj_mod2.projects, proj_mod2.workspace_root, proj_mod2.active_project_root
  local saved_url = require("spring-tools.config").options.eureka.url
  require("spring-tools.config").options.eureka.url = nil
  local tmp = vim.fn.tempname()
  local ra, rb = tmp .. "-a", tmp .. "-b"
  vim.fn.mkdir(rb .. "/src/main/resources", "p")
  vim.fn.writefile({ "server:", "  port: 18082", "eureka:", "  client:", "    serviceUrl:",
    "      defaultZone: ${EUREKA_TEST_ZONE_UNSET:http://admin:admin@localhost:18761/eureka/}" },
    rb .. "/src/main/resources/application.yaml")
  proj_mod2.projects = {
    { name = "svc-a", root = ra, is_top_level = true },
    { name = "svc-b", root = rb, is_top_level = true },
  }
  proj_mod2.workspace_root = tmp
  proj_mod2.active_project_root = ra
  require("spring-tools.config").options.workspace_filter = false
  local url = eureka.server_url()
  check("eureka server_url from defaultZone (placeholder resolved)", url == "http://admin:admin@localhost:18761/eureka", url)
  local by_name = eureka.match_project("SVC-A", "http://localhost:9999/")
  local by_port = eureka.match_project("OTHER", "http://localhost:18082/x")
  check("eureka match by name", by_name ~= nil and by_name.root == ra, by_name and by_name.root)
  check("eureka match by port", by_port ~= nil and by_port.root == rb, by_port and by_port.root)
  proj_mod2.projects, proj_mod2.workspace_root, proj_mod2.active_project_root = saved_p, saved_w, saved_a
  require("spring-tools.config").options.eureka.url = saved_url

  -- Eureka poll lifecycle (mirrors Actuator)
  local ok_ev2, eview = pcall(require, "spring-tools.ui.views.eureka")
  if ok_ev2 then
    local cfg_e = require("spring-tools.config")
    local saved_epoll = cfg_e.options.eureka.poll_seconds
    cfg_e.options.eureka.poll_seconds = 3600
    eview._start_poll()
    check("eureka poll starts timer", eview._poll_timer ~= nil and eview._poll_seconds() == 3600)
    eview:on_hide()
    check("eureka poll stops on hide", eview._poll_timer == nil)
    cfg_e.options.eureka.poll_seconds = 0
    eview._start_poll()
    check("eureka poll off at 0", eview._poll_timer == nil)
    cfg_e.options.eureka.poll_seconds = saved_epoll
    local msgs0 = eview._diff_instances(nil, { { name = "A", instances = { { id = "h1", status = "UP" } } } })
    check("eureka diff baseline silent", #msgs0 == 0, vim.inspect(msgs0))
    local msgs, nxt = eview._diff_instances({ h1 = "UP", h2 = "UP" }, { { name = "A", instances = {
      { id = "h1", status = "DOWN" }, { id = "h3", status = "UP" } } } })
    check("eureka diff change + disappearance, new instance silent",
      #msgs == 2 and nxt.h1 == "DOWN" and nxt.h3 == "UP", vim.inspect(msgs))
  end
end

-- Startup chain: ordering + health classification (pure)
local ok_su, startup = pcall(require, "spring-tools.startup")
check("startup module loads", ok_su)
if ok_su then
  local ordered = startup.ordered({
    { name = "gateway" }, { name = "user-service" }, { name = "eureka-service" },
    { name = "api-gateway" }, { name = "automation-service" },
  })
  local names = vim.tbl_map(function(p) return p.name end, ordered)
  check("startup order eureka first, gateway last",
    names[1] == "eureka-service" and names[4] == "api-gateway" and names[5] == "gateway"
      and names[2] == "automation-service" and names[3] == "user-service", table.concat(names, ","))
  check("startup classify UP ready", startup.classify("UP", nil) == "ready")
  check("startup classify DOWN ready (responding)", startup.classify("DOWN", nil) == "ready")
  check("startup classify HTTP 401 ready", startup.classify(nil, "HTTP 401 for http://x") == "ready")
  check("startup classify conn-refused waits", startup.classify(nil, "curl exited 7 for http://x") == "wait")
  -- stop_all candidates: only actually-running compose files, across
  -- workspace root + project roots (not every sibling file on disk).
  local sroot = vim.fn.tempname()
  local ssvc = sroot .. "/svc"
  vim.fn.mkdir(ssvc, "p")
  for _, d in ipairs({ sroot, ssvc }) do
    vim.fn.writefile({ "services: {}" }, d .. "/compose.yaml")
    vim.fn.writefile({ "services: {}" }, d .. "/compose2.yaml")
    vim.fn.writefile({ "services: {}" }, d .. "/docker-compose2.yml")
  end
  local running_set = { [sroot .. "/compose.yaml"] = true, [ssvc .. "/docker-compose2.yml"] = true }
  local downs = startup._running_compose_files({ sroot, ssvc, sroot }, function(f) return running_set[f] == true end)
  check("startup stop_all downs only running compose files (incl. workspace root)",
    #downs == 2 and downs[1] == sroot .. "/compose.yaml" and downs[2] == ssvc .. "/docker-compose2.yml",
    vim.inspect(downs))
end

-- Docker files: compose/Dockerfile discovery + root-context build detection
local ok_df, docker_files = pcall(require, "spring-tools.docker_files")
check("docker_files module loads", ok_df)
if ok_df then
  local ws = vim.fn.tempname()
  local svc = ws .. "/svc-a"
  vim.fn.mkdir(svc, "p")
  vim.fn.writefile({ "<project></project>" }, ws .. "/pom.xml")
  vim.fn.writefile({ "services: {}" }, svc .. "/compose.yaml")
  vim.fn.writefile({ "services: {}" }, svc .. "/compose2.yaml")
  vim.fn.writefile({ "FROM x", "COPY . .", "RUN mvn -pl svc-a -am package -DskipTests" }, svc .. "/Dockerfile")
  local files = docker_files.compose_files(svc)
  check("docker_files compose discovery",
    #files == 2 and files[1]:find("compose%.yaml$") and files[2]:find("compose2%.yaml$")
      and docker_files.first_compose(svc) == files[1], vim.inspect(files))
  check("docker_files dockerfile found", docker_files.dockerfile(svc) == svc .. "/Dockerfile")
  local spec = docker_files.build_command(svc, ws)
  check("docker_files root-context build",
    spec ~= nil and spec.cwd == ws and spec.cmd[3] == "-f" and spec.cmd[4] == "svc-a/Dockerfile"
      and spec.cmd[6] == "svc-a", vim.inspect(spec))
  local spec_local = docker_files.build_command(svc, svc)
  check("docker_files local build fallback",
    spec_local ~= nil and spec_local.cwd == svc and spec_local.cmd[#spec_local.cmd] == ".",
    vim.inspect(spec_local))
  check("docker_files running(missing file) false", docker_files.running(ws .. "/nope.yaml") == false)
  check("docker_files invalidate works", pcall(docker_files.invalidate)
    and docker_files.running(ws .. "/nope.yaml") == false)
  -- Sibling compose files share one Compose project (dir basename), so
  -- running-from-labels must key on config_files, not <project>-<svc> names.
  -- Lines mimic real `docker ps --format '{{.Names}}<US>{{.Labels}}'`
  -- output: .Labels is a slice rendered comma-joined `k=v,k=v,...`.
  local US = "\31"
  local function psline(name, cfg)
    return name .. US .. "com.docker.compose.project.config_files=" .. cfg
      .. ",com.docker.compose.project.working_dir=" .. svc
      .. ",com.docker.compose.project=svc-a,com.docker.compose.service=kafka"
  end
  local ps_lines = {
    psline("svc-a-kafka-1", svc .. "/compose.yaml"),
    psline("svc-a-kafka-ui-1", svc .. "/compose.yaml"),
    "plain-1" .. US,
  }
  check("docker_files running-labels compose.yaml running",
    docker_files._running_from_ps(ps_lines, svc .. "/compose.yaml") == true)
  local sib_running, sib_saw = docker_files._running_from_ps(ps_lines, svc .. "/compose2.yaml")
  check("docker_files running-labels sibling compose2.yaml not running",
    sib_running == false and sib_saw == true)
  local both_lines = { psline("svc-a-kafka-1", svc .. "/compose.yaml," .. svc .. "/compose2.yaml") }
  check("docker_files running-labels multi-file compose2.yaml running",
    docker_files._running_from_ps(both_lines, svc .. "/compose2.yaml") == true)
  check("docker_files running-labels extract stops at next label",
    docker_files._extract_config_files(psline("x-1", svc .. "/compose.yaml")) == svc .. "/compose.yaml")
  local legacy_lines = { "svc-a-kafka-1" .. US .. "com.docker.compose.project=svc-a", "plain-1" .. US }
  local legacy_running, legacy_saw = docker_files._running_from_ps(legacy_lines, svc .. "/compose.yaml")
  check("docker_files running-labels legacy no-label signals fallback",
    legacy_running == false and legacy_saw == false)
  check("docker_files has_docker", docker_files.has_docker(svc) and not docker_files.has_docker(ws .. "/nope"))
end

-- Dashboard poll lifecycle (mirrors Actuator/Eureka)
local ok_db, dash = pcall(require, "spring-tools.ui.views.dashboard")
check("dashboard module loads", ok_db)
if ok_db then
  local cfgd = require("spring-tools.config")
  cfgd.options.dashboard = cfgd.options.dashboard or {}
  local saved_dpoll = cfgd.options.dashboard.poll_seconds
  cfgd.options.dashboard.poll_seconds = 3600
  dash._start_poll()
  check("dashboard poll starts timer", dash._poll_timer ~= nil and dash._poll_seconds() == 3600)
  dash:on_hide()
  check("dashboard poll stops on hide", dash._poll_timer == nil)
  cfgd.options.dashboard.poll_seconds = 0
  dash._start_poll()
  check("dashboard poll off at 0", dash._poll_timer == nil)
  cfgd.options.dashboard.poll_seconds = saved_dpoll
  local out_mod = require("spring-tools.ui.output")
  check("output focus_sidebar helper exists", type(out_mod._focus_sidebar) == "function")
end

-- Dashboard status checks are non-blocking: ss parsing is pure, the
-- port/docker lookups return a stale snapshot instantly (never a
-- subprocess on the UI thread), and config reads are TTL-cached.
do
  local ok_sb, sb = pcall(require, "spring-tools.backends.spring_boot")
  check("spring_boot backend loads", ok_sb)
  if ok_sb then
    local sample = table.concat({
      "State Recv-Q Send-Q Local Address:Port Peer Address:Port Process",
      "LISTEN 0 4096 0.0.0.0:8080 0.0.0.0:* users:((\"java\",pid=1,fd=1))",
      "LISTEN 0 4096 [::]:80801 [::]:* users:((\"java\",pid=2,fd=1))",
      "LISTEN 0 4096 127.0.0.1:6379 0.0.0.0:*",
      "ESTAB  0 0 127.0.0.1:8080 127.0.0.1:9999",
    }, "\n")
    local parsed = sb._parse_ss_ports(sample)
    check("ss parse: local ports only, 80801 != 8080",
      parsed["8080"] == true and parsed["80801"] == true and parsed["6379"] == true
        and parsed["9999"] == nil and parsed["80"] == nil, vim.inspect(parsed))
    local t0 = vim.uv.now()
    local listening = sb:_port_listening("65001") -- never checked: must not block on ss
    check("port check non-blocking (stale snapshot)",
      type(listening) == "boolean" and (vim.uv.now() - t0) < 1000, listening)
    check("port check nil-safe", sb:_port_listening(nil) == false)
  end
  local ok_ports2, ports2 = pcall(require, "spring-tools.ports")
  check("ports module reloads", ok_ports2)
  if ok_ports2 then
    local tmp = vim.fn.tempname()
    vim.fn.mkdir(tmp .. "/src/main/resources", "p")
    vim.fn.writefile({ "server.port=18083" }, tmp .. "/src/main/resources/application.properties")
    local c1 = ports2.read_config(tmp)
    local c2 = ports2.read_config(tmp)
    check("ports config cached (same table, port read)",
      c1 == c2 and c1["server.port"] == "18083" and ports2.get_http_port(tmp) == "18083")
    ports2.invalidate_config_cache(tmp)
    check("ports cache invalidates per-root",
      ports2._config_cache[tmp] == nil and ports2.read_config(tmp)["server.port"] == "18083")
    ports2.invalidate_config_cache()
  end
  local ok_df2, df2 = pcall(require, "spring-tools.docker_files")
  if ok_df2 then
    df2.invalidate()
    local t0 = vim.uv.now()
    local names = df2._ps_names() -- cold cache: returns instantly, refreshes in bg
    check("docker ps snapshot non-blocking", type(names) == "table" and (vim.uv.now() - t0) < 1000)
  end
end

-- Doctor + debug config builders (no side effects)
local ok_doc, doctor = pcall(require, "spring-tools.doctor")
check("doctor loads", ok_doc)
if ok_doc then
  local results = doctor.checks(fixtures .. "/java")
  local has_java, has_curl = false, false
  for _, r in ipairs(results) do if r.item == "java" then has_java = true end; if r.item == "curl" then has_curl = true end end
  check("doctor checks java+curl", has_java and has_curl, vim.inspect(results))
end
local ok_dbg, dbg = pcall(require, "spring-tools.debug_launch")
check("debug_launch loads", ok_dbg)
if ok_dbg then
  local cfg = dbg.launch_config({ root = "/tmp/p", name = "p" }, { mainClass = "com.example.App" })
  check("debug launch config", cfg.type == "java" and cfg.mainClass == "com.example.App" and cfg.request == "launch", vim.inspect(cfg))
  local att = dbg.attach_config({ port = 6006 })
  check("debug attach config", att.request == "attach" and att.port == 6006, vim.inspect(att))
  check("debug jdwp flags", dbg.jdwp_agent({ port = 5005 }):find("address=%*:5005") ~= nil, dbg.jdwp_agent({ port = 5005 }))
end

-- Messaging (Data tab): compose broker + topic/ws scan + live tail builders
local ok_msg, messaging = pcall(require, "spring-tools.messaging")
check("messaging loads", ok_msg)
if ok_msg then
  local tmp = vim.fn.tempname()
  local src = tmp .. "/src/main/java/com/example/ws"
  vim.fn.mkdir(src, "p")
  vim.fn.mkdir(tmp .. "/src/main/resources", "p")
  vim.fn.writefile({ "<project></project>" }, tmp .. "/pom.xml")
  vim.fn.writefile({ "server:", "  port: 8081", "spring:", "  kafka:", "    bootstrap-servers: ${KAFKA_BOOTSTRAP_SERVERS:localhost:29092}" },
    tmp .. "/src/main/resources/application.yaml")
  vim.fn.writefile({
    "services:", "  kafka:", "    image: apache/kafka:latest", "    ports:", "      - 29092:29092",
    "    environment:", "      KAFKA_LISTENERS: INTERNAL://:9092,EXTERNAL://:29092",
    "      KAFKA_ADVERTISED_LISTENERS: INTERNAL://kafka:9092,EXTERNAL://localhost:29092",
    "  app:", "    environment:", "      - KAFKA_BOOTSTRAP_SERVERS=kafka:9092",
  }, tmp .. "/compose.yaml")
  vim.fn.writefile({
    "package com.example;", "import org.apache.kafka.clients.admin.NewTopic;",
    "public class Cfg { String ORDERS = \"orders\";",
    "  NewTopic a() { return new NewTopic(\"userTopic\", 3, (short) 1); }",
    "  NewTopic b() { return new NewTopic(ORDERS, 1, (short) 1); } }",
  }, tmp .. "/src/main/java/com/example/Cfg.java")
  vim.fn.writefile({
    "package com.example;",
    "public class L {",
    "  @KafkaListener(topics = {\"orders\", \"payments\"}) void onMsg(String m) {}",
    "  @KafkaListener(topicPattern = \"audit-.*\") void onAudit(String m) {}",
    "  void send() { kafkaTemplate.send(\"userTopic\", \"hi\"); } }",
  }, tmp .. "/src/main/java/com/example/L.java")
  vim.fn.writefile({
    "package com.example.ws;",
    "public class WsCfg {",
    "  void reg() { r.addHandler(h, \"/ws\").withSockJS(); }",
    "  void broker() { r.enableSimpleBroker(\"/topic\", \"/queue\"); r.setApplicationDestinationPrefixes(\"/app\"); } }",
  }, src .. "/WsCfg.java")
  vim.fn.writefile({
    "package com.example.ws;",
    "public class Chat {",
    "  @MessageMapping(\"/chat\") @SendTo(\"/topic/chat\") String chat(String m) { return m; }",
    "  void n() { t.convertAndSend(\"/topic/alerts\", \"x\"); } }",
  }, src .. "/Chat.java")

  local mdata = messaging.scan_root(tmp, true)
  check("messaging broker from compose", mdata.broker ~= nil and mdata.broker.bootstrap == "localhost:29092" and mdata.broker.container_port == 9092, vim.inspect(mdata.broker))
  local byname = {}
  for _, t in ipairs(mdata.topics) do byname[t.name] = t end
  local function has_kind(n, k) return byname[n] ~= nil and vim.tbl_contains(byname[n].kinds, k) end
  check("messaging topic userTopic declared+producer", has_kind("userTopic", "declared") and has_kind("userTopic", "producer"), vim.inspect(byname["userTopic"]))
  check("messaging topic orders const+listener", has_kind("orders", "declared") and has_kind("orders", "listener"), vim.inspect(byname["orders"]))
  check("messaging topic payments listener", has_kind("payments", "listener"), "")
  check("messaging topic pattern", has_kind("audit-.*", "pattern"), "")
  local wsby = {}
  for _, e in ipairs(mdata.websockets) do wsby[e.kind .. "|" .. tostring(e.path)] = e end
  check("messaging ws handler url", wsby["handler|/ws"] ~= nil and wsby["handler|/ws"].url == "ws://localhost:8081/ws/websocket", vim.inspect(wsby["handler|/ws"]))
  check("messaging ws stomp mapping dest", wsby["message-mapping|/chat"] ~= nil and wsby["message-mapping|/chat"].destination == "/app/chat", vim.inspect(wsby["message-mapping|/chat"]))
  check("messaging ws send destination", wsby["send-destination|/topic/alerts"] ~= nil, "")

  local plan = messaging.kafka_tail_plan(byname["userTopic"], mdata.broker, { container = "x-kafka-1", from_beginning = true, max_messages = 5 })
  local cs = plan and table.concat(plan.cmd, " ") or ""
  check("messaging kafka tail argv", cs:find("kafka%-console%-consumer.sh") ~= nil and cs:find("%-%-bootstrap%-server localhost:9092") ~= nil and cs:find("%-%-topic userTopic") ~= nil, cs)
  -- Per-partition mode (no consumer group): wrapper shells out per partition
  local pplan = messaging.kafka_tail_plan(byname["userTopic"], mdata.broker, { container = "x-kafka-1", partitions = 3, from_beginning = true, max_messages = 5 })
  local ps = pplan and table.concat(pplan.cmd, " ") or ""
  check("messaging kafka tail per-partition wrapper", ps:find("sh %-c") ~= nil and ps:find("%-%-partition' '2'") ~= nil and ps:find("%-%-offset' 'earliest'") ~= nil and ps:find("%-%-timeout%-ms' '5000'") ~= nil, ps)
  -- Produce plan: stdin line + key parsing only when a key is given
  local prod = messaging.kafka_produce_plan(byname["userTopic"], mdata.broker, { container = "x-kafka-1", key = "k1", value = "v1" })
  local prod_cs = prod and table.concat(prod.cmd, " ") or ""
  check("messaging produce plan with key", prod ~= nil and prod.stdin:gsub("\n", "") == "k1:v1" and prod_cs:find("docker exec %-i x%-kafka%-1") ~= nil and prod_cs:find("kafka%-console%-producer.sh") ~= nil and prod_cs:find("parse%.key=true") ~= nil, prod_cs .. " stdin=" .. tostring(prod and prod.stdin))
  local prod2 = messaging.kafka_produce_plan(byname["userTopic"], mdata.broker, { container = "x-kafka-1", value = "plain" })
  check("messaging produce plan without key", prod2 ~= nil and prod2.stdin:gsub("\n", "") == "plain" and table.concat(prod2.cmd, " "):find("parse%.key") == nil, prod2 and table.concat(prod2.cmd, " "))
  local lplan = messaging.kafka_list_plan(mdata.broker)
  check("messaging kafka list plan w/o docker falls back or errors cleanly", lplan == nil or table.concat(lplan.cmd, " "):find("kafka%-topics") ~= nil, "")

  -- Container resolution must prefer the broker over kafka-ui (both match
  -- "kafka"); regression: tail once exec'd into samaritan-kafka-ui-1.
  do
    local fakebin = tmp .. "/fakebin"
    vim.fn.mkdir(fakebin, "p")
    vim.fn.writefile({
      "#!/bin/sh",
      "if [ \"$1\" = \"ps\" ]; then",
      "  printf 'samaritan-kafka-ui-1\\tprovectuslabs/kafka-ui:latest\\n'",
      "  printf 'samaritan-kafka-1\\tapache/kafka:latest\\n'",
      "  exit 0; fi",
      "exit 0",
    }, fakebin .. "/docker")
    vim.fn.system({ "chmod", "+x", fakebin .. "/docker" })
    local oldpath = vim.env.PATH
    vim.env.PATH = fakebin .. ":" .. oldpath
    local found = messaging.find_kafka_container(mdata.broker)
    local ui_brokers = messaging.brokers_from_compose(tmp .. "/compose.yaml")
    vim.env.PATH = oldpath
    check("messaging container is broker not kafka-ui", found == "samaritan-kafka-1", found)
    check("messaging kafka-ui not a broker candidate", #ui_brokers == 1 and ui_brokers[1].service == "kafka", #ui_brokers)
  end

  -- Live WebSocket echo through the embedded python helper
  local srv_py = tmp .. "/echo.py"
  vim.fn.writefile({
    "import socket, hashlib, base64, struct, sys",
    "s=socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.bind(('127.0.0.1',18766)); s.listen(1)",
    "open(sys.argv[1],'w').write('r')",
    "c,_=s.accept(); d=b''",
    "while b'\\r\\n\\r\\n' not in d: d+=c.recv(4096)",
    "k=[l.split(':',1)[1].strip() for l in d.decode().splitlines() if l.lower().startswith('sec-websocket-key')][0]",
    "a=base64.b64encode(hashlib.sha1((k+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()",
    "c.sendall(('HTTP/1.1 101 Switching Protocols\\r\\nUpgrade: websocket\\r\\nConnection: Upgrade\\r\\nSec-WebSocket-Accept: '+a+'\\r\\n\\r\\n').encode())",
    "def rd(n):",
    " b=b''",
    " while len(b)<n: b+=c.recv(n-len(b))",
    " return b",
    "h=rd(2); ln=h[1]&0x7f",
    "m=rd(4); p=bytes(x^m[i%4] for i,x in enumerate(rd(ln)))",
    "msg=b'echo:'+p; c.sendall(bytes([0x81,len(msg)])+msg); c.close()",
  }, srv_py)
  local ready_f = tmp .. "/ready"
  local srv = vim.fn.jobstart({ "python3", srv_py, ready_f })
  vim.wait(3000, function() return vim.fn.filereadable(ready_f) == 1 end)
  local wplan = messaging.websocket_plan({ url = "ws://127.0.0.1:18766/echo" }, { send = "hello-ws", max_messages = 1 })
  local chunks, done = {}, false
  if wplan then
    vim.fn.jobstart(wplan.cmd, {
      on_stdout = function(_, d) for _, l in ipairs(d or {}) do chunks[#chunks + 1] = l end end,
      on_stderr = function(_, d) for _, l in ipairs(d or {}) do chunks[#chunks + 1] = l end end,
      on_exit = function() done = true end,
    })
    vim.wait(8000, function() return done end)
  end
  check("messaging ws live echo", table.concat(chunks, "\n"):find("echo:hello%-ws") ~= nil, table.concat(chunks, ";"))
  pcall(vim.fn.jobstop, srv)
end

-- Redis: compose/config resolution + code scan + live plan builders (no network)
local ok_red, redis = pcall(require, "spring-tools.redis")
check("redis loads", ok_red)
if ok_red then
  local tmp = vim.fn.tempname()
  local src = tmp .. "/src/main/java/com/example"
  vim.fn.mkdir(src, "p")
  vim.fn.mkdir(tmp .. "/src/main/resources", "p")
  vim.fn.writefile({
    "<project><dependencies>",
    "<dependency><artifactId>spring-boot-starter-data-redis-reactive</artifactId></dependency>",
    "<dependency><artifactId>spring-boot-starter-cache</artifactId></dependency>",
    "</dependencies></project>",
  }, tmp .. "/pom.xml")
  vim.fn.writefile({
    "services:",
    "  redis:",
    "    image: redis:8-alpine",
    "    container_name: redis_cache",
    "    ports:",
    "      - \"6380:6379\"",
    "    command: [\"redis-server\", \"--appendonly\", \"yes\", \"--requirepass\", \"secret123\"]",
    "  redis-commander:",
    "    image: rediscommander/redis-commander:latest",
  }, tmp .. "/compose.yaml")
  vim.fn.writefile({
    "spring:", "  data:", "    redis:",
    "      host: ${REDIS_HOST:localhost}",
    "      port: ${REDIS_PORT:6380}",
    "      password: ${REDIS_PASSWORD:secret123}",
  }, tmp .. "/src/main/resources/application.yaml")
  vim.fn.writefile({
    "package com.example;",
    "import org.springframework.data.redis.core.RedisHash;",
    "@RedisHash(\"product\")",
    "public class Product { private String id; }",
  }, src .. "/Product.java")
  vim.fn.writefile({
    "package com.example;",
    "import org.springframework.data.repository.CrudRepository;",
    "public interface ProductRepository extends CrudRepository<Product, String> {}",
  }, src .. "/ProductRepository.java")
  vim.fn.writefile({
    "package com.example;",
    "import org.springframework.data.redis.core.RedisTemplate;",
    "import org.springframework.data.redis.cache.RedisCacheManager;",
    "public class RedisConfig {",
    "  RedisTemplate<String, Object> redisTemplate() { return null; }",
    "  RedisCacheManager cacheManager() { return RedisCacheManager.builder(null).withCacheConfiguration(\"users\", null).build(); } }",
  }, src .. "/RedisConfig.java")
  vim.fn.writefile({
    "package com.example;",
    "import org.springframework.cache.annotation.Cacheable;",
    "public class CacheService { @Cacheable(\"users\") public String find() { return \"\"; } }",
  }, src .. "/CacheService.java")
  vim.fn.writefile({
    "package com.example;",
    "import org.springframework.data.redis.listener.ChannelTopic;",
    "public class ListenerCfg { Object t = new ChannelTopic(\"events\"); }",
  }, src .. "/ListenerCfg.java")

  vim.env.REDIS_HOST = nil; vim.env.REDIS_PORT = nil; vim.env.REDIS_PASSWORD = nil
  local rdata = redis.scan_root(tmp, true)
  check("redis deps reactive+cache", vim.tbl_contains(rdata.dependencies, "data-redis-reactive") and vim.tbl_contains(rdata.dependencies, "cache"), vim.inspect(rdata.dependencies))
  check("redis server from compose (commander excluded)",
    #rdata.servers == 1 and rdata.server.container_name == "redis_cache"
      and rdata.server.port == 6380 and rdata.server.password == "secret123", vim.inspect(rdata.servers))
  check("redis connection resolved from config", rdata.connection.host == "localhost"
    and rdata.connection.port == 6380 and rdata.connection.password == "secret123", vim.inspect(rdata.connection))
  check("redis display masks password", redis.display(rdata.connection):find("localhost:6380") ~= nil
    and redis.display(rdata.connection):find("secret123") == nil and redis.display(rdata.connection):find("(auth)") ~= nil,
    redis.display(rdata.connection))
  local hash = rdata.hashes[1]
  check("redis @RedisHash found", hash ~= nil and hash.name == "Product" and hash.value == "product", vim.inspect(rdata.hashes))
  check("redis repository found", #rdata.repositories == 1 and rdata.repositories[1].entity == "Product", vim.inspect(rdata.repositories))
  local tmpl_types = {}
  for _, t in ipairs(rdata.templates) do tmpl_types[t.type] = true end
  check("redis templates detected", tmpl_types.RedisTemplate == true and tmpl_types["cache-manager"] == true, vim.inspect(rdata.templates))
  local cache_names = {}
  for _, c in ipairs(rdata.caches) do cache_names[c.name] = true end
  check("redis cache names (manager + annotation)", cache_names.users == true, vim.inspect(rdata.caches))
  check("redis listener channel", #rdata.listeners >= 1 and rdata.listeners[1].channel == "events", vim.inspect(rdata.listeners))
  check("redis has_redis true", redis.has_redis(rdata) == true)
  local empty = vim.fn.tempname(); vim.fn.mkdir(empty, "p")
  vim.fn.writefile({ "<project></project>" }, empty .. "/pom.xml")
  check("redis has_redis false on empty project", redis.has_redis(redis.scan_root(empty, true)) == false)

  local prof = redis.parse_profile_url("redis://:pw123@cachehost:6380/2")
  check("redis profile url parsed", prof ~= nil and prof.host == "cachehost" and prof.port == 6380
    and prof.database == 2 and prof.password == "pw123", vim.inspect(prof))
  check("redis placeholder default", redis.resolve_placeholder("${REDIS_HOST:localhost}") == "localhost")
  vim.env.REDIS_HOST = "envhost"
  check("redis placeholder env wins", redis.resolve_placeholder("${REDIS_HOST:localhost}") == "envhost")
  vim.env.REDIS_HOST = nil

  local plan = redis.cli_plan(rdata.connection, { "PING" }, { container = "redis_cache" })
  local pcs = plan and table.concat(plan.cmd, " ") or ""
  check("redis docker exec plan", pcs:find("docker exec redis_cache redis%-cli") ~= nil
    and pcs:find("%-%-no%-auth%-warning") ~= nil and pcs:find("%-a secret123") ~= nil and pcs:find("PING") ~= nil, pcs)
  check("redis redact hides password", redis.redact(plan.cmd, rdata.connection):find("secret123") == nil
    and redis.redact(plan.cmd, rdata.connection):find("%*%*%*%*") ~= nil, redis.redact(plan.cmd, rdata.connection))

  do
    local fakebin = tmp .. "/fakebin"
    vim.fn.mkdir(fakebin, "p")
    vim.fn.writefile({
      "#!/bin/sh",
      "if [ \"$1\" = \"ps\" ]; then",
      "  printf 'other-redis-1\\tredis:7-alpine\\n'",
      "  printf 'redis_cache\\tredis:8-alpine\\n'",
      "  exit 0; fi",
      "exit 0",
    }, fakebin .. "/docker")
    vim.fn.system({ "chmod", "+x", fakebin .. "/docker" })
    local oldpath = vim.env.PATH
    vim.env.PATH = fakebin .. ":" .. oldpath
    local found = redis.find_container(rdata.server)
    vim.env.PATH = oldpath
    check("redis container exact container_name wins", found == "redis_cache", found)
  end

  local parsed_keys = redis.parse_keys_output({ "users::1", "string", "60", "users::2", "hash", "-1", "trailing" })
  check("redis keys triples parsed", #parsed_keys == 2 and parsed_keys[1].ttl == 60 and parsed_keys[2].type == "hash", vim.inspect(parsed_keys))
  local kplan = redis.keys_plan(rdata.connection, "users::*", { container = "redis_cache" })
  local kcs = kplan and table.concat(kplan.cmd, " ") or ""
  check("redis keys plan is SCAN-by-EVAL with pattern", kplan ~= nil and kcs:find("EVAL") ~= nil
    and kplan.script:find("SCAN") ~= nil and kplan.script:find("MATCH") ~= nil and kcs:find("users::%*") ~= nil, kcs)
  check("redis value_args dispatch", redis.value_args("hash", "k")[1] == "HGETALL"
    and redis.value_args("zset", "k")[1] == "ZRANGE" and redis.value_args("stream", "k")[1] == "XRANGE"
    and redis.value_args("string", "k")[1] == "GET" and redis.value_args(nil, "k")[1] == "GET")

  -- Live exec path through a fake docker (ps + exec redis-cli emulation)
  do
    local fakebin = tmp .. "/fakebin2"
    vim.fn.mkdir(fakebin, "p")
    vim.fn.writefile({
      "#!/bin/sh",
      "case \"$1\" in",
      "  ps) printf 'redis_cache\\tredis:8-alpine\\n'; exit 0;;",
      "  exec) shift; shift;;",
      "esac",
      "case \"$*\" in",
      "  *redis-cli*) ;;",
      "esac",
      "case \"$*\" in",
      "  *EVAL*) printf 'users::1\\nstring\\n60\\n';;",
      "  *PING*) echo PONG;;",
      "  *TYPE*) echo hash;;",
      "  *HGETALL*) printf 'field1\\nvalue1\\n';;",
      "esac",
      "exit 0",
    }, fakebin .. "/docker")
    vim.fn.system({ "chmod", "+x", fakebin .. "/docker" })
    local oldpath = vim.env.PATH
    vim.env.PATH = fakebin .. ":" .. oldpath
    local plines = redis.run_cli(rdata.connection, { "PING" }, {})
    local ok_ping = plines ~= nil and table.concat(plines, "\n"):find("PONG") ~= nil
    local vlines, vok = redis.get_value(rdata.connection, "users::1")
    local ok_get = vok and vlines ~= nil and table.concat(vlines, "\n"):find("field1") ~= nil
    local kentries, kok = redis.scan_keys(rdata.connection, "users::*", {})
    local ok_keys = kok and kentries ~= nil and #kentries == 1 and kentries[1].key == "users::1" and kentries[1].ttl == 60
    vim.env.PATH = oldpath
    check("redis live ping via fake docker exec", ok_ping, vim.inspect(plines))
    check("redis live type-aware get via fake docker exec", ok_get, vim.inspect(vlines))
    check("redis live scan keys via fake docker exec", ok_keys, vim.inspect(kentries))
  end

  local ok_pv, pview = pcall(require, "spring-tools.ui.views.persistence")
  check("persistence view loads", ok_pv)
  if ok_pv then
    pview._sections.collapsed["redis"] = false -- sections default to collapsed
    local items = {}
    pview._append_redis(items, rdata, 0, "")
    local types = {}
    for _, it in ipairs(items) do types[it.type] = true end
    check("redis Data-tab items built", types.redis_server_item == true and types.redis_hash_item == true
      and types.redis_repo_item == true and types.redis_cache_item == true and pview._redis_count(rdata) > 0, vim.inspect(types))
  end
  if ok_doc then
    local has_redis_check = false
    for _, r in ipairs(doctor.checks(tmp)) do if r.item == "redis" then has_redis_check = true end end
    check("doctor reports redis", has_redis_check)
  end
end

-- New features: shared parse cache, loading, Keycloak, security map,
-- Kafka lag/drift, gateway trace, schema drift
do
  local ok_idx, indexer = pcall(require, "spring-tools.indexer")
  check("indexer loads (shared parse)", ok_idx)
  if ok_idx then
    local f = fixtures .. "/java/com/example/UserController.java"
    local p1 = indexer.parsed(f)
    local p2 = indexer.parsed(f)
    check("shared parse returns same object", p1 ~= nil and p1 == p2)
    indexer.invalidate(f)
    local p3 = indexer.parsed(f)
    check("shared parse re-parses after invalidate", p3 ~= nil and p3 ~= p1)
    if p3 then jp.find_package_name(p3) end
  end

  local ok_load, loading = pcall(require, "spring-tools.ui.loading")
  check("loading module loads", ok_load)
  if ok_load then
    local lh = loading.start("testing…")
    check("loading active after start", loading.active() == true)
    lh.set("still testing…")
    lh.stop()
    lh.stop() -- idempotent
    check("loading inactive after stop", loading.active() == false)
  end

  local ok_kc, kc = pcall(require, "spring-tools.keycloak")
  check("keycloak module loads", ok_kc)
  if ok_kc then
    check("keycloak realm_of", kc.realm_of("http://localhost:8180/realms/myrealm") == "myrealm")
    check("keycloak token_url_of", kc.token_url_of("http://h:1/realms/r")
      == "http://h:1/realms/r/protocol/openid-connect/token")
    local payload = vim.base64.encode('{"exp":9999999999,"sub":"u1"}'):gsub("+", "-"):gsub("/", "_"):gsub("=+$", "")
    local tok = "aaa." .. payload .. ".ccc"
    local dec = kc.decode_jwt(tok)
    check("keycloak jwt decode", dec ~= nil and dec.exp == 9999999999 and dec.sub == "u1", vim.inspect(dec))
    check("keycloak token_valid far future", kc.token_valid({ access_token = tok, expires_at = 9999999999 }) == true)
    check("keycloak token_valid expired", kc.token_valid({ access_token = tok, expires_at = 1 }) == false)
    local cmd, err = kc.build_token_args({
      token_url = "http://h/realms/r/protocol/openid-connect/token",
      grant_type = "password", username = "alice", password = "secret", client_id = "app",
    })
    local joined = cmd and table.concat(cmd, " ") or ""
    check("keycloak password grant args", cmd ~= nil and joined:find("grant_type=password", 1, true) ~= nil
      and joined:find("username=alice", 1, true) ~= nil and joined:find("client_id=app", 1, true) ~= nil, tostring(err))
    local cmd2 = kc.build_token_args({
      token_url = "http://h/t", grant_type = "client_credentials", client_id = "svc", client_secret = "shh",
    })
    local j2 = cmd2 and table.concat(cmd2, " ") or ""
    check("keycloak client_credentials args", j2:find("grant_type=client_credentials", 1, true) ~= nil
      and j2:find("client_secret=shh", 1, true) ~= nil)
    local _, err3 = kc.build_token_args({ token_url = "http://h/t", client_id = "x" })
    check("keycloak no-grant error", err3 ~= nil)
    kc.clear()
    check("keycloak clear", kc._token == nil)
    check("keycloak status empty", kc.status():find("No Keycloak token") ~= nil)
  end

  local ok_sm, sm = pcall(require, "spring-tools.security_map")
  check("security_map loads", ok_sm)
  if ok_sm then
    local rules = sm.scan_chain_lines({
      ".requestMatchers(\"/api/admin/**\")",
      ".hasRole(\"ADMIN\")",
      ".requestMatchers(\"/public/**\").permitAll()",
      ".anyRequest().authenticated()",
    }, "C.java")
    check("security chain rules parsed", #rules == 3, #rules)
    local r1 = sm.chain_requirement("/api/admin/users", rules)
    check("security chain admin match", r1 ~= nil and r1.requirement == "hasRole('ADMIN')", vim.inspect(r1))
    local r2 = sm.chain_requirement("/public/x", rules)
    check("security chain permitAll", r2 ~= nil and r2.requirement == "permitAll")
    local r3 = sm.chain_requirement("/other", rules)
    check("security chain fallback authenticated", r3 ~= nil and r3.requirement == "authenticated")
    local items = sm.build(fixtures .. "/java")
    local has_role = false
    for _, it in ipairs(items) do
      if it.label:find("GET /api/users/%{id}") and it.requirement and it.requirement:find("ADMIN") then has_role = true end
    end
    check("security map joins endpoint roles", has_role, vim.inspect(items[1] and items[1].label))
  end

  local ok_msg, msg = pcall(require, "spring-tools.messaging")
  check("messaging loads with lag/drift", ok_msg and msg.parse_lag_output ~= nil and msg.compare_drift ~= nil)
  if ok_msg then
    local rows = msg.parse_lag_output({
      "GROUP           TOPIC           PARTITION  CURRENT-OFFSET  LOG-END-OFFSET  LAG  CONSUMER-ID  HOST  CLIENT-ID",
      "orders-group    orders          0          120             125             5    consumer-1   /x    c1",
      "orders-group    orders          1          50              50              0    -            /x    c1",
    })
    check("kafka lag parse", #rows == 2 and rows[1].lag == 5 and rows[1].topic == "orders"
      and rows[2].consumer == nil, vim.inspect(rows))
    local drift = msg.compare_drift({ "orders", "ghost" }, { "orders", "extra" })
    check("kafka drift compare", #drift.missing_on_broker == 1 and drift.missing_on_broker[1] == "ghost"
      and #drift.only_on_broker == 1 and drift.only_on_broker[1] == "extra", vim.inspect(drift))
    local plan = msg.kafka_lag_plan("g1", { container_port = 9092, image = "apache/kafka" }, "fake-broker")
    check("kafka lag plan in container", plan ~= nil and plan.cmd[1] == "docker"
      and table.concat(plan.cmd, " "):find("kafka%-consumer%-groups") ~= nil, vim.inspect(plan and plan.cmd))
    local found_groups = msg.scan_root(fixtures .. "/java")
    check("kafka scan still works", found_groups ~= nil and found_groups.topics ~= nil)
  end

  local ok_gt, gt = pcall(require, "spring-tools.gateway_trace")
  check("gateway_trace loads", ok_gt)
  if ok_gt then
    check("gateway path wildcards", gt.path_matches("/api/orders/**", "/api/orders/42")
      and gt.path_matches("/api/*/detail", "/api/x/detail")
      and not gt.path_matches("/api/orders/**", "/api/users"))
    local routes = {
      { id = "orders", uri = "lb://orders-service", predicates = { { name = "Path", args = { values = { "/api/orders/**" } } } } },
      { id = "all", uri = "lb://fallback", predicates = { { name = "Path", args = { values = { "/**" } } } } },
    }
    local r, pat = gt.match_route("/api/orders/9", routes)
    check("gateway match longest", r ~= nil and r.id == "orders" and pat == "/api/orders/**", vim.inspect(r))
    check("gateway service_of_uri", gt.service_of_uri("lb://orders-service") == "orders-service")
    local r2 = gt.match_route("/nope", { routes[1] })
    check("gateway no match", r2 == nil)
  end

  local ok_sd, sd = pcall(require, "spring-tools.schema_drift")
  check("schema_drift loads", ok_sd)
  if ok_sd then
    check("schema snake_case", sd.snake("createdAt") == "created_at" and sd.snake("UserOrder") == "user_order")
    local schema = sd.parse_sql_columns([[
CREATE TABLE users (
  id bigint PRIMARY KEY,
  email varchar(255) NOT NULL,
  created_at timestamp,
  PRIMARY KEY (id)
);
ALTER TABLE users ADD COLUMN nickname varchar(50);
]])
    check("schema parse create+alter", schema.users ~= nil and schema.users.email == true
      and schema.users.created_at == true and schema.users.nickname == true
      and schema.users.primary == nil, vim.inspect(schema))
    local issues, okd = sd.compare({
      { name = "User", table = "users", fields = { { name = "id", relation = "id" }, { name = "email" }, { name = "age" } } },
      { name = "Ghost", fields = {} },
    }, schema)
    local kinds = {}
    for _, i in ipairs(issues) do kinds[i.kind .. ":" .. (i.column or i.table)] = true end
    check("schema drift compare", okd == true and kinds["missing_column:age"] == true
      and kinds["missing_table:ghost"] == true, vim.inspect(issues))
  end

  -- commands registered (needs a real setup() first)
  local ok_setup = pcall(function() require("spring-tools").setup({}) end)
  check("setup() runs", ok_setup)
  for _, c in ipairs({ "SpringKeycloakToken", "SpringKeycloakStatus", "SpringKeycloakClear",
    "SpringSecurityMap", "SpringSchemaDrift", "SpringGatewayTrace",
    "SpringKafkaLag", "SpringKafkaDrift", "SpringKafkaGroups", "SpringWarmIndex" }) do
    check("command exists: " .. c, vim.fn.exists(":" .. c) == 2)
  end
end

-- Lazy startup (#3): no Init tab, debounced cache writes
do
  local ok_sb, sidebar = pcall(require, "spring-tools.ui.sidebar")
  check("sidebar loads", ok_sb)
  if ok_sb then
    local has_init = false
    for _, t in ipairs(sidebar.tab_order) do if t == "initializer" then has_init = true end end
    check("Init tab removed from sidebar", not has_init, table.concat(sidebar.tab_order, ","))
    check("SpringInit command removed", vim.fn.exists(":SpringInit") == 0)
  end
  local utils = require("spring-tools.utils")
  local cfg = require("spring-tools.config")
  local old_dir = cfg.options.cache_dir
  local old_data = utils.cache.data
  local cdir = vim.fn.tempname() .. "/cachetest"
  vim.fn.mkdir(cdir, "p")
  cfg.options.cache_dir = cdir
  utils.load_cache()
  utils.cache.data = { sentinel_one = 1 }
  utils.mark_dirty()
  utils.flush_cache()
  local f1 = table.concat(vim.fn.readfile(utils.get_cache_path()), "\n")
  utils.cache.data.sentinel_two = 2
  utils.mark_dirty()
  utils.save_cache() -- debounced: should NOT be on disk yet
  local f2 = table.concat(vim.fn.readfile(utils.get_cache_path()), "\n")
  check("cache write debounced (not immediate)", f1:find("sentinel_one", 1, true) ~= nil
    and f2:find("sentinel_two", 1, true) == nil, f2)
  utils.flush_cache()
  local f3 = table.concat(vim.fn.readfile(utils.get_cache_path()), "\n")
  check("cache flush writes coalesced changes", f3:find("sentinel_two", 1, true) ~= nil, f3)
  cfg.options.cache_dir = old_dir
  utils.cache.data = old_data
  utils.load_cache()
end

-- Tab numbering + has-info dot indicator
do
  local cfg = require("spring-tools.config")
  local km = cfg.options.sidebar.keymaps
  local seq = { km.switch_dashboard, km.switch_beans, km.switch_endpoints, km.switch_tests,
    km.switch_config, km.switch_events, km.switch_actuator, km.switch_data, km.switch_eureka }
  check("tab keys numbered 1-9 sequentially", table.concat(seq, ",") == "1,2,3,4,5,6,7,8,9",
    table.concat(seq, ","))

  local sidebar = require("spring-tools.ui.sidebar")
  local saved = {}
  for _, n in ipairs(sidebar.tab_order) do saved[n] = sidebar.views[n] end
  for _, n in ipairs(sidebar.tab_order) do
    if not sidebar.views[n] then sidebar.views[n] = { items = {} } end
  end

  local tabs = sidebar.render_tabs()
  local row = function(idx)
    local parts = {}
    for _, seg in ipairs((tabs.lines[idx] or {}).segments or {}) do parts[#parts + 1] = seg[1] end
    return table.concat(parts)
  end
  local numrow, labelrow = row(1), row(2)
  local nums_in_order = true
  local pos = 0
  for i = 1, 9 do
    local p = numrow:find(tostring(i), pos + 1, true)
    if not p then nums_in_order = false break end
    pos = p
  end
  check("render_tabs numbers are 1..9 in order", nums_in_order, numrow)
  check("render_tabs has no dot indicator", labelrow:find("•", 1, true) == nil, labelrow)
  for _, n in ipairs(sidebar.tab_order) do sidebar.views[n] = saved[n] end
end

-- Sidebar selection: identity preserved across refresh/loading states,
-- and activate() syncs from the real cursor row. Regression: expanding
-- in Endpoints/Tests toggled the wrong row and snapped the cursor to
-- the top because a transient 1-item loading state clamped selected.
do
  local sidebar2 = require("spring-tools.ui.sidebar")
  local saved_view, saved_name = sidebar2.views[sidebar2.view], sidebar2.view
  local fake_items = {
    { type = "header", label = "one", section_key = "one" },
    { type = "header", label = "two", section_key = "two" },
    { type = "header", label = "three", section_key = "three" },
  }
  local activated = nil
  local fake = {
    title = "Fake",
    items = fake_items,
    header = function() return { { "Fake", "SpringToolsHeader" } } end,
    load_items = function(self) self.items = fake_items end,
    render_item = function(_, item) return { { item.label, "" } } end,
    on_activate = function(_, idx) activated = idx end,
  }
  sidebar2.views[saved_name] = fake
  local ok_open, open_err = pcall(sidebar2.open)
  check("sidebar opens headless for selection tests", ok_open, open_err)
  if ok_open then
    sidebar2.selected = 2
    sidebar2.refresh()
    check("refresh keeps selection by identity", sidebar2.selected == 2, sidebar2.selected)
    -- transient loading state must not destroy the selection
    fake_items = { { type = "loading", label = "Indexing..." } }
    sidebar2.refresh()
    check("loading refresh preserves selected", sidebar2.selected == 2, sidebar2.selected)
    -- real items return with a new row inserted above: follow identity
    fake_items = {
      { type = "header", label = "zero", section_key = "zero" },
      { type = "header", label = "one", section_key = "one" },
      { type = "header", label = "two", section_key = "two" },
      { type = "header", label = "three", section_key = "three" },
    }
    sidebar2.refresh()
    check("selection follows identity after insertion", sidebar2.selected == 3, sidebar2.selected)
    -- stale selected + real cursor on row of item 4: activate must
    -- sync from the cursor, not dispatch the stale index
    sidebar2.selected = 1
    local row4 = sidebar2.item_rows[4] and sidebar2.item_rows[4].first
    if row4 then vim.api.nvim_win_set_cursor(sidebar2.win, { row4, 0 }) end
    sidebar2.activate()
    check("activate syncs from cursor row", activated == 4, activated)
    sidebar2.close()
  end
  sidebar2.views[saved_name] = saved_view
  -- Sibling compose rows share type/root/label; identity must
  -- distinguish them by file or selection snaps to the first match.
  local id1 = sidebar2.item_identity({ type = "docker_cmd", label = "docker compose up -d",
    project_root = "/x", compose_file = "/x/compose.yaml" })
  local id2 = sidebar2.item_identity({ type = "docker_cmd", label = "docker compose up -d",
    project_root = "/x", compose_file = "/x/compose2.yaml" })
  check("sidebar identity distinguishes sibling compose rows", id1 ~= id2, id1 .. " vs " .. id2)
end

-- Endpoints async: overlapping scans for different roots each deliver
-- their own snapshot (previously both accumulated into shared globals
-- and reset each other, yielding empty/wrong per-project sections).
do
  local ok_ep, epmod = pcall(require, "spring-tools.endpoints")
  check("endpoints module loads for async test", ok_ep)
  if ok_ep then
    local function mkroot(tag, path)
      local r = vim.fn.tempname() .. "-" .. tag
      local d = r .. "/src/main/java/com/example"
      vim.fn.mkdir(d, "p")
      vim.fn.writefile({ "<project></project>" }, r .. "/pom.xml")
      vim.fn.writefile({
        "package com.example;",
        "import org.springframework.web.bind.annotation.*;",
        "@RestController",
        "public class C" .. tag .. " {",
        "    @GetMapping('" .. path .. "') public String x() { return \"\"; }",
        "}",
      }, d .. "/C" .. tag .. ".java")
      return r
    end
    local ra, rb = mkroot("Aaa", "/aaa"), mkroot("Bbb", "/bbb")
    local got = {}
    epmod.scan_endpoints_async(ra, function(res) got.a = res end)
    epmod.scan_endpoints_async(rb, function(res) got.b = res end)
    local done = vim.wait(10000, function() return got.a ~= nil and got.b ~= nil end, 50)
    local pa = got.a and got.a.rest and got.a.rest[1] and got.a.rest[1].path
    local pb = got.b and got.b.rest and got.b.rest[1] and got.b.rest[1].path
    check("concurrent endpoint scans keep own snapshots",
      done and pa == "/aaa" and pb == "/bbb", vim.inspect({ a = pa, b = pb }))
    check("no pending endpoint scans left", not epmod._has_pending())
  end
end

print(failures == 0 and "ALL TESTS PASSED" or ("FAILURES: " .. failures))
if failures > 0 then vim.cmd("cq 1") end

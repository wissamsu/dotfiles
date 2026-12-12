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

print(failures == 0 and "ALL TESTS PASSED" or ("FAILURES: " .. failures))
if failures > 0 then vim.cmd("cq 1") end

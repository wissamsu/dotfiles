local project = require("spring-tools.project")
local ui = require("spring-tools.ui")
local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local jp = require("spring-tools.java_parser")
local indexer = require("spring-tools.indexer")

local M = {}

M.results = {}
M.current_job = nil
M.class_results = {}
M.method_results = {}

local function parse_surefire_per_class(output)
  local classes = {}
  for line in output:gmatch("([^\n]+)") do
    local run, failures, errors, skipped, full_class = line:match("Tests run: (%d+), Failures: (%d+), Errors: (%d+), Skipped: (%d+).*in (%S+)")
    if not run then
      run, failures, errors, skipped, full_class = line:match("%[INFO%]%s*Tests run: (%d+), Failures: (%d+), Errors: (%d+), Skipped: (%d+).*in (%S+)")
    end
    if run then
      local simple_name = full_class:match("([%w]+)$")
      local failed = tonumber(failures) + tonumber(errors)
      classes[simple_name] = {
        passed = tonumber(run) - failed - tonumber(skipped),
        failed = failed,
        skipped = tonumber(skipped),
        total = tonumber(run),
      }
    end
  end
  return classes
end

local function parse_junit_xml_dir(reports_dir)
  local method_results = {}
  -- Guard first: readdir() on a missing dir prints E484 even inside pcall.
  if vim.fn.isdirectory(reports_dir) ~= 1 then return {} end
  local ok, files = pcall(vim.fn.readdir, reports_dir)
  if not ok or not files then return {} end
  for _, file in ipairs(files) do
    if file:match("%.xml$") then
      local ok2, lines = pcall(vim.fn.readfile, reports_dir .. "/" .. file)
      if ok2 and lines then
        local content = table.concat(lines, "\n")
        local classname = content:match('<testsuite%s+name="([^"]+)"')
          or content:match('classname="([^"]+)"')
        if classname then
          local simple_class = classname:match("([%w]+)$")
          method_results[simple_class] = method_results[simple_class] or {}
          for tc in content:gmatch('<testcase(.-)</testcase>') do
            local method = tc:match('name="([^"]+)"')
            if method then
              local failed = (tc:find('<failure') or tc:find('<error')) and true or false
              method_results[simple_class][method] = failed and "failed" or "passed"
            end
          end
          for tc in content:gmatch('<testcase(.-)/>') do
            local method = tc:match('name="([^"]+)"')
            if method and not method_results[simple_class][method] then
              method_results[simple_class][method] = "passed"
            end
          end
        end
      end
    end
  end
  return method_results
end


local function parse_surefire_xml(proj_root)
  local merged = {}
  for _, dir in ipairs({ proj_root .. "/target/surefire-reports", proj_root .. "/build/test-results/test", proj_root .. "/build/test-results" }) do
    for cls, methods in pairs(parse_junit_xml_dir(dir)) do
      merged[cls] = merged[cls] or {}
      for m, s in pairs(methods) do merged[cls][m] = s end
    end
  end
  return merged
end

local function parse_gradle_per_class(output)
  local classes = {}
  for line in output:gmatch("([^\n]+)") do
    local status, full_name = line:match("^%s*%w+%s+(%w+)%s+(%S+)")
    if status then
      local simple_name = full_name:match("^(.+)%.[^%.]+$") or full_name
      if not classes[simple_name] then
        classes[simple_name] = { passed = 0, failed = 0, skipped = 0, total = 0 }
      end
      local c = classes[simple_name]
      c.total = c.total + 1
      if status == "PASSED" then c.passed = c.passed + 1
      elseif status == "FAILED" then c.failed = c.failed + 1
      elseif status == "SKIPPED" then c.skipped = c.skipped + 1 end
    end
  end
  return classes
end

local function parse_gradle_per_method(output)
  local method_results = {}
  for line in output:gmatch("([^\n]+)") do
    local full_class, method_name, status = line:match("^%s*(%S+)%s+>%s+(%S+)%s+(%w+)")
    if full_class and method_name and status then
      local simple_class = full_class:match("([%w]+)$")
      if simple_class then
        method_results[simple_class] = method_results[simple_class] or {}
        if status == "PASSED" then
          method_results[simple_class][method_name] = "passed"
        elseif status == "FAILED" then
          method_results[simple_class][method_name] = "failed"
        end
      end
    end
  end
  return method_results
end

local function parse_junit5_output(output)
  local results = {
    tests = {},
    passed = 0,
    failed = 0,
    skipped = 0,
    duration = 0,
    stack_traces = {},
  }

  local tests_run = output:match("Tests run:%s*(%d+)")
  local failures = output:match("Failures:%s*(%d+)")
  local errors = output:match("Errors:%s*(%d+)")
  local skipped = output:match("Skipped:%s*(%d+)")
  local elapsed = output:match("Time elapsed:%s*([%d%.]+)%s*s")

  if not tests_run then
    tests_run = output:match("%[INFO%]%s*Tests%srun:%s*(%d+)")
  end

  results.duration = elapsed and (tonumber(elapsed) * 1000) or 0

  local failed_count = (tonumber(failures) or 0) + (tonumber(errors) or 0)
  results.failed = failed_count
  results.passed = (tonumber(tests_run) or 0) - failed_count - (tonumber(skipped) or 0)

  if results.failed > 0 then
    for line in output:gmatch("([^\n]+)") do
      if line:find("ERROR") or line:find("FAILURE") or line:find("AssertionError") or line:find("expected:") then
        table.insert(results.stack_traces, line)
      end
      local stack_file = line:match("%((%w+%.java:%d+)%)")
      if stack_file then
        table.insert(results.stack_traces, "  at " .. stack_file)
      end
    end
  end

  return results
end

local function parse_gradle_output(output)
  local results = {
    tests = {},
    passed = 0,
    failed = 0,
    skipped = 0,
    duration = 0,
    stack_traces = {},
  }

  local duration_match = output:match("Execution finished in ([%d%.]+)s")
  if duration_match then
    results.duration = tonumber(duration_match) * 1000
  end

  for line in output:gmatch("([^\n]+)") do
    local test_passed = line:match("^%s*%w+%s+PASSED%s+(%S+)")
    local test_failed = line:match("^%s*%w+%s+FAILED%s+(%S+)")
    local test_skipped = line:match("^%s*%w+%s+SKIPPED%s+(%S+)")

    if test_passed then
      results.passed = results.passed + 1
      table.insert(results.tests, { name = test_passed, status = "passed" })
    elseif test_failed then
      results.failed = results.failed + 1
      table.insert(results.tests, { name = test_failed, status = "failed" })
    elseif test_skipped then
      results.skipped = results.skipped + 1
      table.insert(results.tests, { name = test_skipped, status = "skipped" })
    end

    if line:find("expected:") or line:find("but was:") or line:find("AssertionError") then
      table.insert(results.stack_traces, line)
    end
  end

  return results
end

M._test_cache = {}

function M.invalidate_test_cache(project_root)
  if project_root then
    M._test_cache[project_root] = nil
    if utils.cache.data then
      utils.cache.data["test_index:" .. project_root] = nil
      utils.mark_dirty()
    end
  else
    M._test_cache = {}
  end
end

local function disk_cache_lookup(project_root)
  local cache_key = "test_index:" .. project_root
  if utils.cache.data and utils.cache.data[cache_key] then
    local cached = utils.cache.data[cache_key]
    if cached.mtimes then
      local valid = true
      for file, mtime in pairs(cached.mtimes) do
        if utils.file_modified_since(file, mtime) then
          valid = false
          break
        end
      end
      if valid then
        M._test_cache[project_root] = cached.tests
        return cached.tests
      end
    end
  end
  return nil
end

local function new_state()
  return { tests = {}, mtimes = {} }
end

local function process_file(state, file)
  local mtime = vim.fn.getftime(file)
  local parsed = jp.parse_file_cached(file)
  if not parsed then return end

  local test_methods = jp.find_test_methods_in_file(parsed)
  if #test_methods == 0 then
    -- shared parse: cache owns cleanup (indexer)
    return
  end

  local class_name = jp.find_class_name(parsed)
  local package_name = jp.find_package_name(parsed)
  local full_class = package_name and (package_name .. "." .. class_name) or class_name

  local methods = {}
  for _, tm in ipairs(test_methods) do
    table.insert(methods, { name = tm.name, line = tm.line })
  end

  table.insert(state.tests, {
    class = class_name,
    full_class = full_class,
    file = file,
    package = package_name,
    methods = methods,
  })
  state.mtimes[file] = mtime
  -- shared parse: cache owns cleanup (indexer)
end

local function finish(state, project_root)
  M._test_cache[project_root] = state.tests
  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data["test_index:" .. project_root] = { tests = state.tests, mtimes = state.mtimes }
  utils.mark_dirty()
  utils.save_cache()
  return state.tests
end

function M.find_test_methods(dir)
  dir = dir or vim.fn.getcwd()
  local project_root = utils.find_project_root(dir)
  if not project_root then return {} end

  if M._test_cache[project_root] then
    return M._test_cache[project_root]
  end

  local cached = disk_cache_lookup(project_root)
  if cached then return cached end

  local state = new_state()
  for _, file in ipairs(utils.find_java_files(project_root)) do
    process_file(state, file)
  end
  return finish(state, project_root)
end

-- Non-blocking variant: background file discovery + time-sliced chunked
-- processing (see spring-tools.indexer.each_chunked). cb(tests) fires on
-- the main loop when done. Concurrent calls for the same root share a
-- run; different roots run independently (pending keyed by root — the
-- old single slot lost track of other roots' scans, causing duplicate
-- rescans and flickering "Indexing..." states).
M._async_pending = {}
function M.find_test_methods_async(dir, cb)
  cb = cb or function() end
  local project_root = utils.find_project_root(dir or vim.fn.getcwd())
  if not project_root then cb({}); return end
  if M._test_cache[project_root] then cb(M._test_cache[project_root]); return end
  local pending = M._async_pending[project_root]
  if pending then
    pending.cbs[#pending.cbs + 1] = cb
    return
  end
  pending = { root = project_root, cbs = { cb } }
  M._async_pending[project_root] = pending
  local function drain(result)
    if M._async_pending[project_root] == pending then
      M._async_pending[project_root] = nil
    end
    for _, fn in ipairs(pending.cbs) do fn(result) end
  end
  utils.find_files_async(project_root, { "*.java", "*.kt" }, function(files)
    local cached = disk_cache_lookup(project_root)
    if cached then drain(cached); return end
    local state = new_state()
    indexer.each_chunked(files, function(f) process_file(state, f) end,
      { label = "Indexing tests" },
      function() drain(finish(state, project_root)) end)
  end)
end

function M.run_test_class(test_class)
  local proj = project.get_active_project()
  if not proj then
    utils.notify("No project found", vim.log.levels.WARN)
    return
  end

  local be = project.get_backend_for_project(proj)
  local cmd = be and be:get_test_command(proj, test_class, nil)
  if not cmd then return end

  utils.notify("Running tests: " .. test_class)
  M.run_test_process(cmd, proj.root)
end

function M.run_test_method(test_class, test_method)
  local proj = project.get_active_project()
  if not proj then
    utils.notify("No project found", vim.log.levels.WARN)
    return
  end

  local be = project.get_backend_for_project(proj)
  local cmd = be and be:get_test_command(proj, test_class, test_method)
  if not cmd then return end

  utils.notify("Running test: " .. test_class .. "#" .. test_method)
  M.run_test_process(cmd, proj.root)
end

function M.run_all_tests()
  local proj = project.get_active_project()
  if not proj then
    utils.notify("No project found", vim.log.levels.WARN)
    return
  end

  local be = project.get_backend_for_project(proj)
  local build = be and be:get_build_command(proj)
  if not build then utils.notify("Could not resolve build command", vim.log.levels.WARN); return end
  local cmd = vim.deepcopy(build)
  table.insert(cmd, "test")

  utils.notify("Running all tests...")
  M.run_test_process(cmd, proj.root)
end

local function maybe_instrument(cmd, cwd)
  if M._coverage_pending then return cmd end
  local cov = require("spring-tools.coverage")
  if not cov.available() then return cmd end
  local is_test = false
  for _, a in ipairs(cmd) do if a == "test" then is_test = true; break end end
  if not is_test then return cmd end
  local proj = project.get_active_project()
  if not proj or proj.build_type ~= "maven" then return cmd end
  local agent = cov.ensure_jars()
  if not agent then return cmd end
  local exec = (cwd or proj.root) .. "/target/jacoco/spring-tools.exec"
  vim.fn.mkdir(vim.fs.dirname(exec), "p")
  local out = vim.deepcopy(cmd)
  out[#out + 1] = "-DargLine=" .. cov.agent_arg(exec)
  M._coverage_pending = { root = cwd or proj.root, exec = exec, gradle = false }
  return out
end

M._maybe_instrument = maybe_instrument

function M.run_test_process(cmd, cwd)
  cmd = maybe_instrument(cmd, cwd)
  local output_lines = {}

  M.current_job = utils.job_start(cmd, {
    cwd = cwd,
    on_stdout = function(_, data)
      if data then
        for _, line in ipairs(data) do
          table.insert(output_lines, line)
        end
      end
    end,
    on_stderr = function(_, data)
      if data then
        for _, line in ipairs(data) do
          table.insert(output_lines, line)
        end
      end
    end,
    on_exit = function(_, exit_code)
      vim.schedule(function()
        M.handle_test_results(output_lines, exit_code)
      end)
    end,
  })

  if M.current_job <= 0 then
    utils.notify("Failed to start test process", vim.log.levels.ERROR)
  end
end

function M.handle_test_results(output_lines, exit_code)
  M.method_results = {}
  local raw_output = table.concat(output_lines, "\n")
  local results
  local proj = project.get_active_project()

  if proj and proj.build_type == "gradle" then
    results = parse_gradle_output(raw_output)
    M.class_results = parse_gradle_per_class(raw_output)
    M.method_results = parse_gradle_per_method(raw_output)
    local xml_results = proj and proj.root and parse_surefire_xml(proj.root) or {}
    for cls, methods in pairs(xml_results) do
      M.method_results[cls] = M.method_results[cls] or {}
      for m, s in pairs(methods) do M.method_results[cls][m] = s end
    end
  else
    results = parse_junit5_output(raw_output)
    M.class_results = parse_surefire_per_class(raw_output)
    M.method_results = proj and proj.root and parse_surefire_xml(proj.root) or {}
  end

  M.results = results
  pcall(function()
    local th = require("spring-tools.test_history")
    local durations = proj and proj.root and th.durations_from_xml(proj.root) or {}
    th.record(M.method_results, durations, proj and proj.root)
  end)
  M.show_results(results)
  vim.schedule(function() M.place_status_signs(proj and proj.root) end)
  if M._coverage_pending then
    local pending = M._coverage_pending
    M._coverage_pending = nil
    require("spring-tools.coverage").generate_and_load(pending.root, pending.exec, pending.gradle)
  end
  vim.schedule(function()
    require("spring-tools.ui.sidebar").refresh()
  end)
end

function M.show_results(results)
  local buf, win = ui.create_float_win({
    width = 80,
    height = 20,
    title = " Test Results ",
  })

  local lines = {}
  local summary_color = results.failed > 0 and "FAIL" or "PASS"

  table.insert(lines, " Results: " .. summary_color)
  table.insert(lines, " Duration: " .. math.floor(results.duration) .. "ms")
  table.insert(lines, " Passed: " .. results.passed .. " | Failed: " .. results.failed .. " | Skipped: " .. results.skipped)
  table.insert(lines, "")

  if results.failed > 0 then
    table.insert(lines, " Failures:")
    for _, trace in ipairs(results.stack_traces) do
      table.insert(lines, "  " .. trace)
    end
    table.insert(lines, "")
  end

  table.insert(lines, " Actions:")
  table.insert(lines, "  q - close    f - jump to first failure    r - rerun failed")

  ui.set_lines(buf, lines)

  vim.api.nvim_buf_set_keymap(buf, "n", "q", "<cmd>close<CR>", { noremap = true, silent = true, nowait = true })
  vim.api.nvim_buf_set_keymap(buf, "n", "r", ":lua require('spring-tools.tests').rerun_failed()<CR>", { noremap = true, silent = true, nowait = true })
  if results.stack_traces and #results.stack_traces > 0 then
    vim.api.nvim_buf_set_keymap(buf, "n", "f", ":lua require('spring-tools.tests').jump_to_failure()<CR>", { noremap = true, silent = true, nowait = true })
  end
end

function M.jump_to_failure()
  if not M.results or #M.results.stack_traces == 0 then
    utils.notify("No failures to jump to", vim.log.levels.INFO)
    return
  end

  for _, trace in ipairs(M.results.stack_traces) do
    local file_path, line_num = trace:match("%((.-):(%d+)%)")
    if file_path then
      local full_path = vim.fn.findfile(file_path)
      if full_path ~= "" then
        vim.cmd("edit " .. full_path)
        vim.api.nvim_win_set_cursor(0, { tonumber(line_num), 0 })
        vim.cmd("normal! zz")
        return
      end
    end
  end
  utils.notify("Could not locate failure source file", vim.log.levels.WARN)
end

function M.test_explorer()
  local dir = vim.fn.getcwd()
  local tests = M.find_test_methods(dir)

  if #tests == 0 then
    utils.notify("No test classes found", vim.log.levels.INFO)
    return
  end

  local items = {}
  table.insert(items, { label = "[Run all tests]", type = "all" })

  for _, test in ipairs(tests) do
    table.insert(items, { label = test.class, type = "class", test = test })
    for _, method in ipairs(test.methods) do
      table.insert(items, { label = "  " .. method.name, type = "method", test = test, method = method })
    end
  end

  utils.pick(items, {
    prompt_title = " Java Tests ",
    entry_maker = function(item)
      return { value = item, display = item.label, ordinal = item.label }
    end,
  }, function(item)
    if item.type == "all" then
      M.run_all_tests()
    elseif item.type == "class" then
      M.run_test_class(item.test.full_class)
    elseif item.type == "method" then
      M.run_test_method(item.test.full_class, item.method.name)
    end
  end)
end

function M.run_current_method()
  local buf = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(buf)
  if not file:match("%.java$") and not file:match("%.kts?$") then
    utils.notify("Not a Java/Kotlin file", vim.log.levels.WARN)
    return
  end
  local is_kt = file:match("%.kts?$") ~= nil

  local cursor = vim.api.nvim_win_get_cursor(0)
  local content = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local class_match = nil
  local method_match = nil

  for i = cursor[1] - 1, 1, -1 do
    if content[i] and content[i]:find("@Test") then
      for j = i, math.min(i + 3, #content) do
        local m = content[j]:match("void%s+(%w+)%s*%(") or content[j]:match("fun%s+(%w+)%s*%(")
        if m then
          method_match = m
          break
        end
      end
      break
    end
  end

  for i = 1, cursor[1] - 1 do
    local c = content[i]:match("class%s+(%w+)")
    if c then class_match = c end
  end

  if not method_match then
    utils.notify("No @Test method found at cursor", vim.log.levels.WARN)
    return
  end

  local project_root = utils.find_project_root(file)
  local tests = M.find_test_methods(project_root)
  local full_class = nil

  for _, test in ipairs(tests) do
    if test.class == class_match then
      full_class = test.full_class
      break
    end
  end

  if full_class then
    M.run_test_method(full_class, method_match)
  else
    utils.notify("Could not resolve full class name", vim.log.levels.WARN)
  end
end

function M.run_current_class()
  local buf = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(buf)
  if not file:match("%.java$") and not file:match("%.kts?$") then
    utils.notify("Not a Java/Kotlin file", vim.log.levels.WARN)
    return
  end

  local content = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local class_match = nil
  local package_match = nil

  for _, line in ipairs(content) do
    local p = line:match("package%s+([%w%.]+)")
    if p then package_match = p end
    local c = line:match("class%s+(%w+)") or line:match("object%s+(%w+)")
    if c then class_match = c end
  end

  if class_match then
    local full_class = package_match and (package_match .. "." .. class_match) or class_match
    M.run_test_class(full_class)
  else
    utils.notify("Could not determine class name", vim.log.levels.WARN)
  end
end


function M.failed_list()
  local failed = {}
  for cls, methods in pairs(M.method_results or {}) do
    for method, status in pairs(methods) do
      if status == "failed" then failed[#failed + 1] = { class = cls, method = method } end
    end
  end
  table.sort(failed, function(a, b)
    if a.class ~= b.class then return a.class < b.class end
    return a.method < b.method
  end)
  return failed
end

local function resolve_full_class(simple)
  local proj = project.get_active_project()
  if not proj then return simple end
  for _, test in ipairs(M.find_test_methods(proj.root)) do
    if test.class == simple then return test.full_class end
  end
  return simple
end

--- Run tests carrying a JUnit tag (@Tag("...")): Maven -Dgroups=<tag>, Gradle --tests "*".
function M.run_by_tag(tag)
  local proj = project.get_active_project()
  if not proj then utils.notify("No project found", vim.log.levels.WARN); return end
  local be = project.get_backend_for_project(proj)
  local build = be and be:get_build_command(proj)
  if not build then utils.notify("Could not resolve build command", vim.log.levels.WARN); return end
  tag = tag or ""
  if tag == "" then
    vim.ui.input({ prompt = "JUnit tag: " }, function(t)
      if t and t ~= "" then M.run_by_tag(t) end
    end)
    return
  end
  local cmd = vim.deepcopy(build)
  if proj.build_type == "maven" then
    cmd[#cmd + 1] = "test"
    cmd[#cmd + 1] = "-Dgroups=" .. tag
  else
    cmd[#cmd + 1] = "test"
    cmd[#cmd + 1] = "--tests"
    cmd[#cmd + 1] = "*" -- Gradle tag filtering needs a task config; --tests "*" is a no-op anchor,
    -- users with JUnit-platform tag tasks can extend this. Fall back to -Dspring.test.tag via system prop:
    cmd[#cmd] = "*"
    cmd[#cmd + 1] = "-Dspring.test.tag=" .. tag
  end
  utils.notify("Running tests with tag: " .. tag)
  M.run_test_process(cmd, proj.root)
end

function M.rerun_failed()
  local failed = M.failed_list()
  if #failed == 0 then
    utils.notify("No failed tests from the last run", vim.log.levels.INFO)
    return
  end
  local proj = project.get_active_project()
  if not proj then utils.notify("No project found", vim.log.levels.WARN); return end
  local build = project.get_build_command and project.get_build_command(proj) or nil
  if not build then
    local be = project.get_backend_for_project(proj)
    build = be and be:get_build_command(proj)
  end
  if not build then utils.notify("Could not resolve build command", vim.log.levels.WARN); return end
  local cmd = vim.deepcopy(build)
  cmd[#cmd + 1] = "test"
  if proj.build_type == "maven" then
    local refs = {}
    for _, f in ipairs(failed) do refs[#refs + 1] = resolve_full_class(f.class) .. "#" .. f.method end
    cmd[#cmd + 1] = "-Dtest=" .. table.concat(refs, ",")
  else
    for _, f in ipairs(failed) do
      cmd[#cmd + 1] = "--tests"
      cmd[#cmd + 1] = resolve_full_class(f.class) .. "." .. f.method
    end
  end
  utils.notify("Re-running " .. #failed .. " failed test(s)...")
  M.run_test_process(cmd, proj.root)
end

function M.run_coverage()
  local proj = project.get_active_project()
  if not proj then utils.notify("No project found", vim.log.levels.WARN); return end
  local be = project.get_backend_for_project(proj)
  local build = be and be:get_build_command(proj)
  if not build then utils.notify("Could not resolve build command", vim.log.levels.WARN); return end
  local cov = require("spring-tools.coverage")
  local cmd = vim.deepcopy(build)
  if proj.build_type == "maven" then
    local agent = cov.ensure_jars()
    local exec = proj.root .. "/target/jacoco/spring-tools.exec"
    vim.fn.mkdir(vim.fs.dirname(exec), "p")
    cmd[#cmd + 1] = "test"
    if agent then
      cmd[#cmd + 1] = "-DargLine=" .. cov.agent_arg(exec)
      M._coverage_pending = { root = proj.root, exec = exec, gradle = false }
    else
      -- Fall back to the jacoco-maven-plugin if it is configured.
      cmd[#cmd + 1] = "jacoco:report"
      M._coverage_pending = { root = proj.root, gradle = true }
    end
  else
    cmd[#cmd + 1] = "test"
    cmd[#cmd + 1] = "jacocoTestReport"
    M._coverage_pending = { root = proj.root, gradle = true }
  end
  utils.notify("Running tests with coverage (JaCoCo agent -> nvim-coverage)...")
  M._coverage_root = proj.root
  M.run_test_process(cmd, proj.root)
end

function M.open_coverage_report()
  local root = M._coverage_root or (project.get_active_project() or {}).root
  if not root then return end
  for _, rel in ipairs({ "target/site/jacoco/index.html", "build/reports/jacoco/test/html/index.html" }) do
    local path = root .. "/" .. rel
    if vim.fn.filereadable(path) == 1 then
      if vim.fn.has("mac") == 1 then vim.fn.system({ "open", path })
      elseif vim.fn.has("unix") == 1 then vim.fn.system({ "xdg-open", path }) end
      utils.notify("Opened coverage report")
      return
    end
  end
  utils.notify("No JaCoCo report found (is the jacoco plugin configured?)", vim.log.levels.WARN)
end

M._parse_surefire_xml = parse_surefire_xml
M._parse_junit5 = parse_junit5_output


-- Gutter status signs in test files (✓ passed / ✗ failed / ⊘ skipped)

M._status_ns = M._status_ns or vim.api.nvim_create_namespace("spring_tools_test_status")

local status_signs = {
  passed = { text = "✓", hl = "DiagnosticOk" },
  failed = { text = "✗", hl = "DiagnosticError" },
  skipped = { text = "⊘", hl = "DiagnosticWarn" },
}

local function place_signs_for_test(buf, test)
  local results = M.method_results and M.method_results[test.class]
  if not results then return end
  pcall(vim.api.nvim_buf_clear_namespace, buf, M._status_ns, 0, -1)
  for _, method in ipairs(test.methods or {}) do
    local status = results[method.name]
    local sign = status and status_signs[status]
    if sign and method.line and method.line >= 1 then
      pcall(vim.api.nvim_buf_set_extmark, buf, M._status_ns, method.line - 1, 0, {
        sign_text = sign.text,
        sign_hl_group = sign.hl,
        priority = 20,
      })
    end
  end
end

local function ensure_status_autocmds()
  if M._status_autocmds then return end
  M._status_autocmds = true
  local group = vim.api.nvim_create_augroup("SpringToolsTestStatus", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWinEnter" }, {
    group = group,
    pattern = { "*.java", "*.kt" },
    callback = function(args)
      M._place_for_buffer(args.buf)
    end,
  })
end

function M._place_for_buffer(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then return end
  if not M.method_results or vim.tbl_isempty(M.method_results) then return end
  local file = vim.api.nvim_buf_get_name(buf)
  if file == "" then return end
  local root = utils.find_project_root(vim.fn.fnamemodify(file, ":h"))
  if not root then
    local proj = project.get_active_project()
    root = proj and proj.root
  end
  if not root then return end
  for _, test in ipairs(M.find_test_methods(root)) do
    if test.file == file then
      place_signs_for_test(buf, test)
      return
    end
  end
end

--- Place ✓/✗/⊘ gutter signs for all loaded test buffers of a project
--- (and remember to do so for buffers opened later).
function M.place_status_signs(root)
  ensure_status_autocmds()
  root = root or (project.get_active_project() or {}).root or utils.find_project_root(vim.fn.getcwd())
  if not root then return end
  for _, test in ipairs(M.find_test_methods(root)) do
    local buf = vim.fn.bufnr(test.file)
    if buf and buf ~= -1 and vim.api.nvim_buf_is_loaded(buf) then
      place_signs_for_test(buf, test)
    end
  end
end

M._place_signs_for_test = place_signs_for_test

return M

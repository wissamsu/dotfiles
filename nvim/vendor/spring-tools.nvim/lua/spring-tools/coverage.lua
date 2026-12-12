local utils = require("spring-tools.utils")

local M = {}

local JACOCO_VERSION = "0.8.16"
local JACOCO_BASE = "https://repo1.maven.org/maven2/org/jacoco"

local function data_dir()
  -- Shared with config.test.java-coverage / neotest-java jar cache.
  return vim.fn.stdpath("data") .. "/neotest-java/jacoco"
end

local function agent_jar()
  return data_dir() .. "/org.jacoco.agent-" .. JACOCO_VERSION .. "-runtime.jar"
end

local function cli_jar()
  return data_dir() .. "/org.jacoco.cli-" .. JACOCO_VERSION .. "-nodeps.jar"
end

local function exists(path)
  return path ~= nil and vim.fn.filereadable(path) == 1
end

local function is_dir(path)
  return path ~= nil and vim.fn.isdirectory(path) == 1
end

local notified = {}
local function notify_once(key, msg, level)
  if notified[key] then return end
  notified[key] = true
  utils.notify(msg, level or vim.log.levels.WARN)
end

--- The user's own coverage glue (if any), e.g. config.test.java-coverage.
function M.user_module()
  local ok, mod = pcall(require, "config.test.java-coverage")
  return ok and mod or nil
end

function M.available()
  if M.user_module() then return true end
  local ok = pcall(require, "coverage.config")
  return ok
end

--- Ensure nvim-coverage is loaded and set up (delegating to the user's
--- coverage module when present).
function M.ensure_plugin()
  local jc = M.user_module()
  if jc then
    if jc.ensure_plugin then jc.ensure_plugin() end
    return true
  end
  local ok, config = pcall(require, "coverage.config")
  if not ok then return false end
  if config.opts and config.opts.sign_group == nil then
    local ok_cov, coverage = pcall(require, "coverage")
    if ok_cov and coverage.setup then coverage.setup({}) end
  end
  return true
end

local function download(url, path)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local tmp = path .. ".part"
  local res = vim.system({ "curl", "-fsSL", "--retry", "2", "-o", tmp, url }, { text = true }):wait(120000)
  if res.code ~= 0 or not exists(tmp) then
    pcall(os.remove, tmp)
    return nil
  end
  local ok = os.rename(tmp, path)
  return ok and path or nil
end

--- Ensure the JaCoCo agent + CLI jars exist (downloading if needed).
--- Returns agent_path, cli_path (either may be nil).
function M.ensure_jars()
  local agent, cli = agent_jar(), cli_jar()
  if not exists(agent) then
    agent = download(JACOCO_BASE .. "/org.jacoco.agent/" .. JACOCO_VERSION .. "/org.jacoco.agent-" .. JACOCO_VERSION .. "-runtime.jar", agent)
    if not agent then notify_once("agent-download", "spring-tools: failed to download JaCoCo agent") end
  end
  if not exists(cli) then
    cli = download(JACOCO_BASE .. "/org.jacoco.cli/" .. JACOCO_VERSION .. "/org.jacoco.cli-" .. JACOCO_VERSION .. "-nodeps.jar", cli)
    if not cli then notify_once("cli-download", "spring-tools: failed to download JaCoCo CLI") end
  end
  return agent, cli
end

function M.agent_arg(exec_file)
  return ("-javaagent:%s=destfile=%s,append=false"):format(agent_jar(), exec_file)
end

local function source_dirs(root)
  local dirs = {}
  for _, sub in ipairs({ "/src/main/java", "/src/main/kotlin", "/src/test/java", "/src/test/kotlin" }) do
    if is_dir(root .. sub) then dirs[#dirs + 1] = root .. sub end
  end
  return dirs
end
M.source_dirs = source_dirs

--- Locate an existing JaCoCo XML report for a project root.
function M.find_xml(root)
  if not root then return nil end
  local candidates = {
    root .. "/target/site/jacoco/jacoco.xml",
    root .. "/build/reports/jacoco/test/jacocoTestReport.xml",
    root .. "/build/reports/jacoco/jacocoTestReport.xml",
    data_dir() .. "/xml/" .. vim.fn.sha256(root):sub(1, 12) .. ".xml",
  }
  for _, path in ipairs(candidates) do
    if exists(path) then return path end
  end
  return nil
end

--- nvim-coverage's Java parser (and config.test.java-coverage) need
--- neotest.lib.xml; make sure neotest is loadable even if it has not run yet.
local function ensure_neotest_xml()
  local ok = pcall(require, "neotest.lib.xml")
  if ok then return true end
  local ok_lazy, lazy = pcall(require, "lazy")
  if ok_lazy and lazy.load then
    pcall(lazy.load, { plugins = { "neotest" } })
    ok = pcall(require, "neotest.lib.xml")
    if ok then return true end
  end
  local dir = vim.fn.stdpath("data") .. "/lazy/neotest"
  if vim.fn.isdirectory(dir) == 1 then
    vim.opt.rtp:append(dir)
    ok = pcall(require, "neotest.lib.xml")
    if ok then return true end
  end
  return false
end

--- Load a JaCoCo XML report into nvim-coverage (signs + summary data).
function M.load_xml(xml, root)
  if not xml or not exists(xml) then
    utils.notify("spring-tools: no JaCoCo report at " .. tostring(xml), vim.log.levels.WARN)
    return false
  end
  if not M.ensure_plugin() then
    utils.notify("spring-tools: nvim-coverage is not available", vim.log.levels.WARN)
    return false
  end
  ensure_neotest_xml()
  local jc = M.user_module()
  if jc and jc.load then
    jc.load(xml, root and source_dirs(root) or {})
    return true
  end
  -- Generic nvim-coverage path: point its Java language at our XML and
  -- load through coverage.languages.java (works regardless of buffer ft).
  local ok_cfg, cfg = pcall(require, "coverage.config")
  if not ok_cfg then return false end
  cfg.opts.lang = cfg.opts.lang or {}
  cfg.opts.lang.java = cfg.opts.lang.java or {}
  cfg.opts.lang.java.coverage_file = function() return xml end
  local sources = root and source_dirs(root) or {}
  cfg.opts.lang.java.dir_prefix = sources[1] or root or vim.fn.getcwd()
  local ok_lang, lang = pcall(require, "coverage.languages.java")
  if not ok_lang then return false end
  lang.load(function(result)
    if not result then return end
    pcall(function() require("coverage.report").cache(result, "java") end)
    pcall(function()
      local signs = require("coverage.signs")
      signs.clear()
      signs.place(lang.sign_list(result))
    end)
    local line = result.totals and result.totals.line or {}
    local total = (line.covered or 0) + (line.missed or 0)
    if total > 0 then
      local pct = math.floor((line.covered / total) * 100 + 0.5)
      utils.notify(("spring-tools: %d%% lines covered (%d/%d)"):format(pct, line.covered or 0, total))
    end
  end)
  return true
end

--- Load coverage for a project (delegates to the user's module first).
function M.load_project(root)
  root = root or utils.find_project_root(vim.fn.expand("%:p:h")) or utils.find_project_root(vim.fn.getcwd())
  if not root then return false end
  local jc = M.user_module()
  if jc and jc.load_project then
    local ok, loaded = pcall(jc.load_project)
    if ok and loaded then return true end
  end
  local xml = M.find_xml(root)
  if xml then return M.load_xml(xml, root) end
  utils.notify("spring-tools: no JaCoCo report found for " .. root .. " (run :SpringCoverage first)", vim.log.levels.INFO)
  return false
end

local function java_bin()
  local exe = vim.fn.exepath("java")
  return exe ~= "" and exe or "java"
end

--- After a coverage test run: turn the .exec file into jacoco.xml and load it.
function M.generate_and_load(root, exec_file, is_gradle)
  M.ensure_plugin()
  if is_gradle then
    local xml = M.find_xml(root)
    if xml then return M.load_xml(xml, root) end
    utils.notify("spring-tools: no JaCoCo XML found (is the jacoco Gradle plugin applied?)", vim.log.levels.WARN)
    return false
  end
  if not exec_file or not exists(exec_file) then
    -- Fall back to a report the build itself may have produced.
    local xml = M.find_xml(root)
    if xml then return M.load_xml(xml, root) end
    utils.notify("spring-tools: no JaCoCo exec data produced", vim.log.levels.WARN)
    return false
  end
  local _, cli = M.ensure_jars()
  if not cli then return false end
  local xml = root .. "/target/site/jacoco/jacoco.xml"
  vim.fn.mkdir(vim.fs.dirname(xml), "p")
  local cmd = { java_bin(), "-jar", cli, "report", exec_file }
  for _, dir in ipairs({ root .. "/target/classes", root .. "/target/test-classes", root .. "/build/classes/java/main", root .. "/build/classes/kotlin/main" }) do
    if is_dir(dir) then
      cmd[#cmd + 1] = "--classfiles"
      cmd[#cmd + 1] = dir
    end
  end
  for _, dir in ipairs(source_dirs(root)) do
    cmd[#cmd + 1] = "--sourcefiles"
    cmd[#cmd + 1] = dir
  end
  cmd[#cmd + 1] = "--xml"
  cmd[#cmd + 1] = xml
  vim.system(cmd, { text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0 then
        utils.notify("spring-tools: JaCoCo report failed: " .. vim.trim(res.stderr or ""), vim.log.levels.WARN)
        return
      end
      M.load_xml(xml, root)
    end)
  end)
  return true
end

M.setup = M.ensure_plugin
M._agent_jar = agent_jar
M._cli_jar = cli_jar

return M

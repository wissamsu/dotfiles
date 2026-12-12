local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local project_mod = require("spring-tools.project")

local M = {}

local function dap()
  local ok, d = pcall(require, "dap")
  return ok and d or nil
end

local function ensure_java_dap()
  local d = dap()
  if not d then return nil end
  d.adapters = d.adapters or {}
  if not d.adapters.java then
    -- java-debug adapter is normally registered by nvim-jdtls / java-dap setup
    -- in the user's config. If absent, launch attempts will report clearly.
    return d
  end
  return d
end

--- Build an nvim-dap launch config for a Spring Boot main class.
--- opts: { mainClass=, args=, vmArgs=, env=, cwd=, justMyCode= }
function M.launch_config(proj, opts)
  opts = opts or {}
  local cfg = config.options.debug or {}
  local profile = nil
  pcall(function() profile = require("spring-tools.ports").get_active_profile(proj and proj.root) end)
  local env = vim.deepcopy(opts.env or {})
  if profile and profile ~= "default" and env.SPRING_PROFILES_ACTIVE == nil then
    env.SPRING_PROFILES_ACTIVE = profile
  end
  return {
    type = "java",
    name = opts.name or "Spring Boot (debug)",
    request = "launch",
    mainClass = opts.mainClass,
    projectName = proj and proj.name or nil,
    args = opts.args or "",
    vmArgs = opts.vmArgs or cfg.vm_args or "",
    cwd = (proj and proj.root) or vim.fn.getcwd(),
    env = env,
    justMyCode = opts.justMyCode ~= false,
  }
end

--- Attach config for a remotely-running JVM started with:
---   -agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=*:5005
function M.attach_config(opts)
  opts = opts or {}
  local cfg = config.options.debug or {}
  return {
    type = "java",
    name = opts.name or "Remote JVM attach",
    request = "attach",
    hostName = opts.host or cfg.host or "localhost",
    port = tonumber(opts.port or cfg.port) or 5005,
  }
end

--- JVM agent flags to add to a normal `spring-boot:run` / bootRun launch.
function M.jdwp_agent(opts)
  opts = opts or {}
  local cfg = config.options.debug or {}
  local port = opts.port or cfg.port or 5005
  local suspend = opts.suspend and ",suspend=y" or ",suspend=n"
  return ("-agentlib:jdwp=transport=dt_socket,server=y%s,address=*:%s"):format(suspend, tostring(port))
end
M.remote_agent_flags = M.jdwp_agent

local function find_main_class(root)
  for _, file in ipairs(utils.find_java_files(root)) do
    local parsed = require("spring-tools.java_parser").parse_file(file)
    if parsed then
      local ok = pcall(function() return require("spring-tools.java_parser").has_spring_boot_application(parsed) end)
      local has = ok and require("spring-tools.java_parser").has_spring_boot_application(parsed)
      local pkg = require("spring-tools.java_parser").find_package_name(parsed)
      local cls = require("spring-tools.java_parser").find_class_name(parsed)
      parsed:cleanup()
      if has and cls then return pkg and (pkg .. "." .. cls) or cls end
    end
  end
  return nil
end
M._find_main_class = find_main_class

local function test_target_at_cursor(kind)
  local buf = vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(buf)
  if not file:match("%.java$") and not file:match("%.kts?$") then return nil end
  local jp = require("spring-tools.java_parser")
  local parsed = jp.parse_lines(vim.api.nvim_buf_get_lines(buf, 0, -1, false),
    file:match("%.kts?$") and "kotlin" or "java")
  if not parsed then return nil end
  local pkg, cls = jp.find_package_name(parsed), jp.find_class_name(parsed)
  local method = nil
  if kind == "method" then
    local m = jp.get_test_method_at_or_after(parsed, vim.api.nvim_win_get_cursor(0)[1])
    method = m and m.name
  end
  parsed:cleanup()
  if not cls then return nil end
  return { class = pkg and (pkg .. "." .. cls) or cls, method = method }
end
M._test_target_at_cursor = test_target_at_cursor

--- Register (or refresh) configurations in nvim-dap for the active project.
--- Returns the list of configs created. Safe to call repeatedly.
function M.register(proj, main_class)
  local d = ensure_java_dap()
  if not d then return nil, "nvim-dap is not installed" end
  proj = proj or project_mod.get_active_project()
  if not proj then return nil, "no active project" end
  main_class = main_class or find_main_class(proj.root)
  if not main_class then return nil, "no @SpringBootApplication class found" end
  d.configurations = d.configurations or {}
  d.configurations.java = d.configurations.java or {}
  local main_cfg = M.launch_config(proj, { mainClass = main_class })
  local attach_cfg = M.attach_config()
  local replaced = {}
  local out = {}
  for _, c in ipairs(d.configurations.java) do
    if c.name ~= main_cfg.name and c.name ~= attach_cfg.name then out[#out + 1] = c end
  end
  out[#out + 1] = main_cfg
  out[#out + 1] = attach_cfg
  d.configurations.java = out
  return out[1]
end

local function run_dap(cfg, fallback_msg)
  local d = dap()
  if not d then
    utils.notify("nvim-dap not available. Add this to your dap config:\n" .. vim.inspect(cfg), vim.log.levels.WARN)
    return false
  end
  d.configurations = d.configurations or {}
  d.configurations.java = d.configurations.java or {}
  local replaced = false
  for i, c in ipairs(d.configurations.java) do
    if c.name == cfg.name then d.configurations.java[i] = cfg; replaced = true end
  end
  if not replaced then d.configurations.java[#d.configurations.java + 1] = cfg end
  local ok, err = pcall(d.run, vim.deepcopy(cfg))
  if not ok then
    utils.notify("Debug launch failed: " .. tostring(err) .. (fallback_msg and (" — " .. fallback_msg) or ""), vim.log.levels.ERROR)
    return false
  end
  return true
end

function M.debug_main()
  local proj = project_mod.get_active_project()
  if not proj then utils.notify("No project found", vim.log.levels.WARN); return end
  if not dap() then
    local main = find_main_class(proj.root)
    utils.notify("nvim-dap not installed. Suggested config:\n" .. vim.inspect(M.launch_config(proj, { mainClass = main })), vim.log.levels.WARN)
    return
  end
  local _, err = M.register(proj)
  if err then utils.notify(err, vim.log.levels.WARN); return end
  local main = find_main_class(proj.root)
  run_dap(M.launch_config(proj, { mainClass = main }), "is a java debug adapter (nvim-jdtls/java-dap) configured?")
end

function M.debug_test(kind)
  kind = kind or "class"
  local proj = project_mod.get_active_project()
  if not proj then utils.notify("No project found", vim.log.levels.WARN); return end
  local target = test_target_at_cursor(kind)
  if not target then utils.notify("Not inside a test class/method", vim.log.levels.WARN); return end
  if not dap() then
    utils.notify("nvim-dap not installed. Test target: " .. target.class .. (target.method and ("#" .. target.method) or ""), vim.log.levels.WARN)
    return
  end
  local d = dap()
  d.configurations = d.configurations or {}
  d.configurations.java = d.configurations.java or {}
  local cfg = {
    type = "java",
    name = "Debug test " .. target.class .. (target.method and ("#" .. target.method) or ""),
    request = "launch",
    mainClass = target.class,
    projectName = proj.name,
    cwd = proj.root,
    testMethod = target.method, -- honored by java test-debug adapters (nvim-jdtls)
    args = target.method and ("--test-method " .. target.method) or "",
    justMyCode = true,
  }
  run_dap(cfg, "test debugging needs the java-debug + java-test bundles from nvim-jdtls")
end

function M.debug_attach()
  run_dap(M.attach_config(), ("start the app with: java %s …"):format(M.jdwp_agent({ suspend = true })))
end

--- Show the agent flags (for copy-paste into any run command).
function M.show_remote_flags()
  local flags = M.jdwp_agent({ suspend = true })
  vim.fn.setreg("+", flags)
  utils.notify("JDWP agent flags copied: " .. flags)
end

return M

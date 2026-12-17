local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local ui = require("spring-tools.ui")

local M = {}

local function first_line(cmd)
  local ok, out = pcall(vim.fn.systemlist, cmd)
  if not ok or not out then return nil end
  for _, l in ipairs(out) do if l and l ~= "" then return l end end
  return nil
end

local function exe(name)
  local p = vim.fn.exepath(name)
  return p ~= "" and p or nil
end

--- Run all checks. Returns list of { status="ok|warn|err", item, detail }.
function M.checks(root)
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local out = {}
  local function add(status, item, detail) out[#out + 1] = { status = status, item = item, detail = detail } end

  -- Java
  local java = exe(config.options.java_command or "java")
  if java then
    local v = first_line({ java, "-version" }) or "?"
    -- java -version prints to stderr; systemlist captures stdout only on some builds
    add("ok", "java", ("%s (%s)"):format(java, v:match("version%s+\"([^\"]+)\"") or v))
  else
    add("err", "java", "not found — install a JDK (17+ recommended)")
  end

  -- Build tools
  local is_maven = utils.is_maven_project(root)
  local is_gradle = utils.is_gradle_project(root)
  if is_maven then
    if vim.fn.executable(root .. "/mvnw") == 1 then add("ok", "maven wrapper", root .. "/mvnw")
    elseif exe("mvn") then add("ok", "maven", exe("mvn"))
    else add("err", "maven", "no mvnw and no mvn on PATH") end
  end
  if is_gradle then
    if vim.fn.executable(root .. "/gradlew") == 1 then add("ok", "gradle wrapper", root .. "/gradlew")
    elseif exe("gradle") then add("ok", "gradle", exe("gradle"))
    else add("err", "gradle", "no gradlew and no gradle on PATH") end
  end
  if not is_maven and not is_gradle then
    add("warn", "project", "no pom.xml / build.gradle found at " .. root)
  else
    add("ok", "project root", root .. " (" .. (is_maven and "maven" or "gradle") .. ")")
  end

  -- Spring Boot detection
  local has_boot = false
  pcall(function()
    local be = require("spring-tools.backends.spring_boot")
    has_boot = be.detect(root) or false
  end)
  if has_boot then add("ok", "@SpringBootApplication", "found in project")
  else add("warn", "@SpringBootApplication", "not detected (library module? or non-Spring project)") end

  -- Optional tools
  add(exe("curl") and "ok" or "err", "curl", exe("curl") or "missing — needed for Actuator/HTTP features (:MasonInstall / your package manager)")
  add(exe("grpcurl") and "ok" or "warn", "grpcurl", exe("grpcurl") or "optional — needed for gRPC reflection (:SpringGrpcReflect)")
  add(exe("jq") and "ok" or "warn", "jq", exe("jq") or "optional — pretty-prints JSON responses")
  add(exe("websocat") and "ok" or "warn", "websocat", exe("websocat") or "optional — needed for WebSocket testing")

  -- Tree-sitter java parser
  local ts_ok, ts_err = pcall(function()
    local parser = vim.treesitter.get_parser(0, "java")
    return parser ~= nil
  end)
  -- get_parser on a non-java buffer may error; test with a scratch buffer instead
  local ts_detail
  do
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "class A {}" })
    vim.bo[buf].filetype = "java"
    local ok, parser = pcall(vim.treesitter.get_parser, buf, "java")
    ts_detail = ok and parser ~= nil
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    ts_ok = ts_detail
  end
  add(ts_ok and "ok" or "warn", "treesitter java parser",
    ts_ok and "available" or "missing — Java parsing falls back / may fail (:TSInstall java)")

  -- Spring LS jar (Mason)
  local jar_pattern = vim.fn.stdpath("data") .. "/mason/packages/vscode-spring-boot-tools/extension/language-server/*-exec.jar"
  local jars = vim.fn.glob(jar_pattern, false, true)
  if #jars > 0 then add("ok", "spring-boot language server", jars[1])
  else add("warn", "spring-boot language server", "jar not found — run :MasonInstall vscode-spring-boot-tools") end

  -- jdtls client attached?
  local has_jdtls = false
  for _, c in ipairs(vim.lsp.get_clients()) do if c.name == "jdtls" then has_jdtls = true end end
  add(has_jdtls and "ok" or "warn", "jdtls (Java LS)", has_jdtls and "attached" or "not attached (completion/diagnostics from jdtls unavailable)")

  -- springls client attached?
  local has_springls = false
  for _, c in ipairs(vim.lsp.get_clients()) do if c.name == "springls" then has_springls = true end end
  add(has_springls and "ok" or "warn", "springls", has_springls and "attached" or "not attached (config completion/hover unavailable)")

  -- telescope (optional)
  add(utils.has_telescope() and "ok" or "warn", "telescope.nvim",
    utils.has_telescope() and "available" or "optional — pickers fall back to vim.ui.select")

  -- nvim-dap (optional, for debugging)
  local has_dap = pcall(require, "dap")
  add(has_dap and "ok" or "warn", "nvim-dap", has_dap and "available" or "optional — :SpringDebug needs it")

  -- Neovim version
  local v = vim.version()
  add(v.minor >= 10 and "ok" or "warn", "neovim", ("0.%d.%d"):format(v.minor, v.patch) .. (v.minor >= 10 and "" or " — 0.10+ recommended"))

  -- Redis (detection only: no network probe here, :SpringRedisPing does that)
  do
    local ok_r, redis = pcall(require, "spring-tools.redis")
    if ok_r then
      local data = redis.scan_root(root, true)
      if redis.has_redis(data) then
        local via = nil
        local container = redis.find_container(data.server)
        local cli = redis.host_cli()
        if container then via = "docker exec " .. container .. " redis-cli"
        elseif cli then via = cli .. " @ " .. redis.display(data.connection)
        else via = "no running Redis container and no redis-cli/valkey-cli on PATH" end
        local deps = (#data.dependencies > 0) and (" [" .. table.concat(data.dependencies, ", ") .. "]") or ""
        add((container or cli) and "ok" or "warn", "redis",
          redis.display(data.connection) .. deps .. " — live via " .. via)
      end
    end
  end

  -- Actuator exposure (static hint from config)
  local props = {}
  pcall(function() props = require("spring-tools.ports").read_config(root) end)
  local exposure = props["management.endpoints.web.exposure.include"]
  if exposure then add("ok", "actuator exposure", exposure)
  else add("warn", "actuator exposure", "management.endpoints.web.exposure.include not set — live features may return 404") end

  return out
end

function M.run()
  local root = utils.find_project_root(vim.fn.getcwd())
  local results = M.checks(root)
  local lines = { "Spring Tools Doctor", ("Project: %s"):format(root or "(none)"), "" }
  local errs, warns = 0, 0
  for _, r in ipairs(results) do
    local icon = r.status == "ok" and "✓" or (r.status == "warn" and "!" or "✗")
    if r.status == "err" then errs = errs + 1 elseif r.status == "warn" then warns = warns + 1 end
    lines[#lines + 1] = ("  %s %-28s %s"):format(icon, r.item, r.detail or "")
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = ("Summary: %d error(s), %d warning(s)"):format(errs, warns)
  local buf, _ = ui.create_float_win({ width = 100, height = math.min(#lines + 4, 40), title = " Spring Doctor " })
  ui.set_lines(buf, lines)
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "<Esc>", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
  return results
end

M._checks = M.checks

return M

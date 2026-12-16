local M = {}

local function adapter_path()
  local path = vim.fn.stdpath("data")
    .. "/mason/packages/js-debug-adapter/js-debug/src/dapDebugServer.js"
  if vim.uv.fs_stat(path) then return path end
  return nil
end

local function project_root(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)
  local found = name ~= "" and vim.fs.root(vim.fs.dirname(name), {
    "angular.json",
    "package.json",
    ".git",
  }) or nil
  return found or vim.fs.root(0, {
    "angular.json",
    "package.json",
    ".git",
  })
end

-- Angular dev-server port from angular.json (serve architect options),
-- falling back to the Angular CLI default of 4200.
local function angular_port(root)
  local f = io.open(root .. "/angular.json")
  if not f then return 4200 end
  local text = f:read("*a")
  f:close()
  if not text then return 4200 end
  local ok, decoded = pcall(vim.json.decode, text)
  if not ok or type(decoded) ~= "table" or type(decoded.projects) ~= "table" then
    return 4200
  end
  for _, project in pairs(decoded.projects) do
    local serve = project and project.architect and project.architect.serve
    local options = serve and serve.options
    if options and type(options.port) == "number" then
      return options.port
    end
  end
  return 4200
end

local function read_file(path)
  local f = io.open(path)
  if not f then return nil end
  local text = f:read("*a")
  f:close()
  return text
end

local function find_first(root, patterns)
  for _, pat in ipairs(patterns) do
    local hits = vim.fn.glob(root .. "/" .. pat, false, true)
    if #hits > 0 then return hits[1] end
  end
  return nil
end

local function package_json(root)
  local text = read_file(root .. "/package.json")
  if not text then return nil end
  local ok, decoded = pcall(vim.json.decode, text)
  if not ok or type(decoded) ~= "table" then return nil end
  return decoded
end

local function pkg_has_dep(pkg, name)
  if not pkg then return false end
  for _, field in ipairs({ "dependencies", "devDependencies", "peerDependencies" }) do
    local deps = pkg[field]
    if type(deps) == "table" and deps[name] ~= nil then return true end
  end
  return false
end

-- Framework detection. Angular keeps its historical behaviour; the order
-- below only decides the browser URL label/port and which extra configs
-- (Next server, Jest, Vitest) are offered.
local function detect_framework(root)
  local pkg = package_json(root)
  local fw = { pkg = pkg }
  fw.angular = vim.uv.fs_stat(root .. "/angular.json") ~= nil
  fw.next = find_first(root, { "next.config.js", "next.config.mjs", "next.config.ts", "next.config.mts", "next.config.cjs" }) ~= nil
    or pkg_has_dep(pkg, "next")
  fw.vite = find_first(root, { "vite.config.js", "vite.config.mjs", "vite.config.ts", "vite.config.mts", "vite.config.cjs", "vite.config.cts" }) ~= nil
    or pkg_has_dep(pkg, "vite")
  fw.astro = find_first(root, { "astro.config.js", "astro.config.mjs", "astro.config.ts", "astro.config.mts" }) ~= nil
    or pkg_has_dep(pkg, "astro")
  fw.cra = pkg_has_dep(pkg, "react-scripts")
  fw.jest = fw.cra
    or find_first(root, { "jest.config.js", "jest.config.mjs", "jest.config.ts", "jest.config.mts", "jest.config.cjs", "jest.config.cts", "jest.config.json" }) ~= nil
    or (pkg ~= nil and pkg.jest ~= nil)
    or pkg_has_dep(pkg, "jest")
    or pkg_has_dep(pkg, "@jest/core")
  fw.vitest = find_first(root, { "vitest.config.js", "vitest.config.mjs", "vitest.config.ts", "vitest.config.mts", "vitest.config.cjs", "vitest.workspace.js", "vitest.workspace.ts" }) ~= nil
    or pkg_has_dep(pkg, "vitest")
  return fw
end

local function script_port(pkg)
  if not pkg or type(pkg.scripts) ~= "table" then return nil end
  for _, name in ipairs({ "dev", "start", "serve" }) do
    local script = pkg.scripts[name]
    if type(script) == "string" then
      local port = script:match("%-%-port[%s=]+(%d+)") or script:match("%s%-p[%s=]+(%d+)")
      if port then return tonumber(port) end
    end
  end
  return nil
end

local function env_port(root)
  local text = read_file(root .. "/.env")
  if text then
    local port = text:match("\nPORT%s*=%s*(%d+)") or text:match("^PORT%s*=%s*(%d+)")
    if port then return tonumber(port) end
  end
  return nil
end

-- Dev-server port: framework defaults, overridden by explicit config
-- (vite.config server.port / angular.json serve port / `--port` in the
-- package.json dev script / PORT= in .env).
local function dev_port(root, fw)
  if fw.angular then return angular_port(root) end
  if fw.vite then
    local cfg = find_first(root, { "vite.config.js", "vite.config.mjs", "vite.config.ts", "vite.config.mts", "vite.config.cjs", "vite.config.cts" })
    local text = cfg and read_file(cfg)
    if text then
      local port = text:match("server%s*[:{][^}]-port%s*:%s*(%d+)") or text:match("port%s*:%s*(%d+)")
      if port then return tonumber(port) end
    end
    return env_port(root) or script_port(fw.pkg) or 5173
  end
  if fw.astro then return env_port(root) or script_port(fw.pkg) or 4321 end
  -- Next.js, CRA, Remix and generic React dev servers all default to 3000.
  return env_port(root) or script_port(fw.pkg) or 3000
end

function M.setup()
  local dap = require("dap")
  local server = adapter_path()
  if not server then
    return
  end

  dap.adapters["pwa-node"] = {
    type = "server",
    -- js-debug binds via "localhost", which resolves to ::1 (IPv6) on
    -- this system; forcing 127.0.0.1 gives ECONNREFUSED.
    host = "localhost",
    port = "${port}",
    executable = {
      command = "node",
      args = { server, "${port}" },
    },
  }
  dap.adapters["pwa-chrome"] = dap.adapters["pwa-node"]
  dap.adapters["chrome"] = dap.adapters["pwa-node"]
  dap.adapters["node"] = dap.adapters["pwa-node"]

  dap.configurations.javascript = {}
  dap.configurations.javascriptreact = dap.configurations.javascript
  dap.configurations.typescript = dap.configurations.javascript
  dap.configurations.typescriptreact = dap.configurations.javascript

  -- Show the DapStopped arrow (➜) on the stopped line for JS sessions.
  -- nvim-dap only places it when it jumps to the frame; when js-debug
  -- sends preserveFocusHint it is skipped and the (possibly unverified,
  -- red) breakpoint dot is all that shows. Priority 23 keeps the arrow
  -- above the breakpoint sign (21) on the same line, matching Java.
  local stopped_group = "js-dap-stopped"
  local function is_js(session)
    local typ = session and session.config and session.config.type or ""
    return typ:match("^pwa%-") or typ == "chrome" or typ == "node"
  end
  dap.listeners.after.event_stopped["js-stopped-sign"] = function(session)
    if not is_js(session) then return end
    -- current_frame is set asynchronously (stackTrace response), which
    -- may land after this listener runs; retry briefly until it appears.
    local function place(tries)
      local frame = session.current_frame
      local path = frame and frame.source and frame.source.path
      if not path or not frame.line or frame.line < 1 then
        if tries > 0 then
          vim.defer_fn(function() place(tries - 1) end, 100)
        end
        return
      end
      local bufnr = nil
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_get_name(b) == path then
          bufnr = b
          break
        end
      end
      if not bufnr then
        if tries > 0 then
          vim.defer_fn(function() place(tries - 1) end, 100)
        end
        return
      end
      vim.fn.sign_unplace(stopped_group)
      pcall(vim.fn.sign_place, 0, stopped_group, "DapStopped", bufnr,
        { lnum = frame.line, priority = 23 })
    end
    vim.schedule(function() place(20) end)
  end
  local clear_stopped_sign = function(session)
    if is_js(session) then vim.fn.sign_unplace(stopped_group) end
  end
  dap.listeners.after.event_continued["js-stopped-sign"] = clear_stopped_sign
  dap.listeners.after.event_terminated["js-stopped-sign"] = clear_stopped_sign
  dap.listeners.after.event_exited["js-stopped-sign"] = clear_stopped_sign
end

local function configurations_for(bufnr)
  local root = project_root(bufnr) or vim.fn.getcwd()
  local fw = detect_framework(root)
  local port = dev_port(root, fw)

  local browser_name = "Chrome: dev server"
  if fw.angular then
    browser_name = "Chrome: ng serve"
  elseif fw.vite then
    browser_name = ("Chrome: Vite dev (%d)"):format(port)
  elseif fw.next then
    browser_name = ("Chrome: Next.js dev (%d)"):format(port)
  elseif fw.cra then
    browser_name = ("Chrome: CRA dev (%d)"):format(port)
  elseif fw.astro then
    browser_name = ("Chrome: Astro dev (%d)"):format(port)
  end

  local configs = {
    {
      type = "pwa-chrome",
      request = "launch",
      name = browser_name,
      url = ("http://localhost:%d/"):format(port),
      webRoot = root,
      sourceMaps = true,
    },
  }

  -- Next.js runs a Node server next to the browser app; browser
  -- breakpoints never hit server components/API routes without this.
  if fw.next then
    local next_bin = root .. "/node_modules/next/dist/bin/next"
    if vim.uv.fs_stat(next_bin) then
      table.insert(configs, {
        type = "pwa-node",
        request = "launch",
        name = "Node: Next.js server",
        program = next_bin,
        args = { "dev" },
        cwd = root,
        console = "internalConsole",
        skipFiles = { "<node_internals>/**" },
      })
    end
  end

  if fw.vitest then
    local vitest_entry = root .. "/node_modules/vitest/vitest.mjs"
    if vim.uv.fs_stat(vitest_entry) then
      table.insert(configs, {
        type = "pwa-node",
        request = "launch",
        name = "Node: Vitest (current file)",
        program = vitest_entry,
        args = { "run", "${file}" },
        cwd = root,
        console = "internalConsole",
        skipFiles = { "<node_internals>/**" },
      })
    end
  end

  if fw.jest then
    -- CRA runs Jest through react-scripts; everything else via jest itself.
    local jest_program, jest_args = nil, { "--runInBand", "${file}" }
    if fw.cra and not (fw.pkg and fw.pkg.jest ~= nil)
      and not find_first(root, { "jest.config.js", "jest.config.mjs", "jest.config.ts", "jest.config.mts", "jest.config.cjs", "jest.config.cts", "jest.config.json" }) then
      jest_program = root .. "/node_modules/react-scripts/scripts/test.js"
      jest_args = { "--watchAll=false", "${file}" }
    else
      jest_program = root .. "/node_modules/jest/bin/jest.js"
    end
    if jest_program and vim.uv.fs_stat(jest_program) then
      table.insert(configs, {
        type = "pwa-node",
        request = "launch",
        name = "Node: Jest (current file)",
        program = jest_program,
        args = jest_args,
        cwd = root,
        console = "internalConsole",
        skipFiles = { "<node_internals>/**" },
      })
    end
  end

  table.insert(configs, {
    type = "pwa-node",
    request = "launch",
    name = "Node: current file",
    program = "${file}",
    cwd = root,
    console = "internalConsole",
    skipFiles = { "<node_internals>/**" },
  })
  table.insert(configs, {
    type = "pwa-node",
    request = "attach",
    name = "Node: attach 9229",
    port = 9229,
    cwd = root,
    restart = true,
    skipFiles = { "<node_internals>/**" },
  })
  return configs
end

-- Exported for headless verification/tests; not used at runtime.
M.configurations_for = configurations_for
M.detect_framework = detect_framework
M.dev_port = dev_port

-- Resume the active session without ever falling through to nvim-dap's
-- configuration picker (which would offer the launch.json "ng serve" /
-- "ng test" configs mid-debugging). Returns true if a session was handled.
function M.resume()
  local dap = require("dap")
  local s = dap.session()
  if not s then
    local _, first = next(dap.sessions())
    if first then
      dap.set_session(first)
      s = first
    end
  end
  if not s then return false end

  if not s.stopped_thread_id then
    for id, t in pairs(s.threads or {}) do
      if t.stopped then
        s.stopped_thread_id = t.id or id
        break
      end
    end
  end

  if s.stopped_thread_id then
    -- Step the session directly instead of dap.continue(): continue()
    -- can fall back to its configuration picker (launch.json names) when
    -- its session/stopped-thread bookkeeping disagrees with reality.
    s:_step("continue")
  else
    vim.notify("Debug session running (not stopped at a breakpoint)", vim.log.levels.INFO)
  end
  return true
end

function M.launch()
  local dap = require("dap")

  if M.resume() then
    return
  end

  M.setup()
  if not adapter_path() then
    vim.notify("js-debug-adapter not installed (Mason: js-debug-adapter)", vim.log.levels.ERROR)
    return
  end

  local bufnr = vim.api.nvim_get_current_buf()
  local configs = configurations_for(bufnr)
  dap.configurations[vim.bo[bufnr].filetype] = configs

  vim.ui.select(configs, {
    prompt = "Debug configuration: ",
    format_item = function(c) return c.name end,
  }, function(choice)
    if not choice then return end
    local dapui = package.loaded["dapui"] and require("dapui") or nil
    if dapui then pcall(function() dapui.open() end) end
    dap.run(choice, { new = true })
  end)
end

return M

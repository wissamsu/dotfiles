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
  return {
    {
      type = "pwa-chrome",
      request = "launch",
      name = "Chrome: ng serve",
      url = ("http://localhost:%d/"):format(angular_port(root)),
      webRoot = root,
      sourceMaps = true,
    },
    {
      type = "pwa-node",
      request = "launch",
      name = "Node: current file",
      program = "${file}",
      cwd = root,
      console = "internalConsole",
      skipFiles = { "<node_internals>/**" },
    },
    {
      type = "pwa-node",
      request = "attach",
      name = "Node: attach 9229",
      port = 9229,
      cwd = root,
      restart = true,
      skipFiles = { "<node_internals>/**" },
    },
  }
end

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

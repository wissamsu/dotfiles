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

  if not dap.adapters["pwa-node"] then
    dap.adapters["pwa-node"] = {
      type = "server",
      host = "127.0.0.1",
      port = "${port}",
      executable = {
        command = "node",
        args = { server, "${port}" },
      },
    }
  end
  dap.adapters["pwa-chrome"] = dap.adapters["pwa-node"]
  dap.adapters["chrome"] = dap.adapters["pwa-node"]
  dap.adapters["node"] = dap.adapters["pwa-node"]

  dap.configurations.javascript = {}
  dap.configurations.javascriptreact = dap.configurations.javascript
  dap.configurations.typescript = dap.configurations.javascript
  dap.configurations.typescriptreact = dap.configurations.javascript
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

function M.launch()
  local dap = require("dap")

  if dap.session() then
    dap.continue()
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

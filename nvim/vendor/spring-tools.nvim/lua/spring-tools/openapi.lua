local utils = require("spring-tools.utils")

local M = {}

local function open_url(url)
  if vim.fn.has("mac") == 1 then
    vim.fn.system({ "open", url })
  elseif vim.fn.has("unix") == 1 then
    vim.fn.system({ "xdg-open", url })
  elseif vim.fn.has("win32") == 1 then
    vim.fn.system({ "cmd", "/c", "start", url })
  end
end

function M.default_url(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  local ports = require("spring-tools.ports")
  local port = "8080"
  local context = ""
  if root then
    port = ports.get_http_port(root) or port
    local props = ports.read_config(root)
    context = props["server.servlet.context-path"] or ""
  end
  return "http://localhost:" .. port .. context .. "/swagger-ui/index.html"
end

function M.docs_url(root)
  local url = M.default_url(root)
  return url:gsub("/swagger%-ui/index%.html$", "/v3/api-docs")
end

function M.open(url)
  url = url or M.default_url()
  open_url(url)
  utils.notify("Opening: " .. url)
end

function M.copy_docs_url()
  local url = M.docs_url()
  vim.fn.setreg("+", url)
  utils.notify("Copied: " .. url)
end

return M

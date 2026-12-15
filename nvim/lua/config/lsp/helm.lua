local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('helm_ls', {
  cmd = { resolve_command('helm_ls'), 'serve' },
  filetypes = { 'helm' },
  root_markers = { 'Chart.yaml', '.git' },
  capabilities = {
    workspace = {
      didChangeWatchedFiles = { dynamicRegistration = true },
    },
  },
  settings = {
    ['helm-ls'] = {
      yamlls = {
        path = resolve_command('yaml-language-server'),
      },
    },
  },
})

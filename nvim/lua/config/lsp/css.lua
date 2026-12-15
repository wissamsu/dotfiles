local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('cssls', {
  cmd = { resolve_command('vscode-css-language-server'), '--stdio' },
  filetypes = { 'css', 'scss', 'less' },
  root_markers = { 'package.json', '.git' },
  init_options = { provideFormatter = true },
  settings = {
    css = { validate = true },
    scss = { validate = true },
    less = { validate = true },
  },
})

local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('ts_ls', {
  cmd = { resolve_command('typescript-language-server'), '--stdio' },
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' },
  root_markers = { 'tsconfig.json', 'jsconfig.json', 'package.json', '.git' },
  init_options = { hostInfo = 'neovim' },
})

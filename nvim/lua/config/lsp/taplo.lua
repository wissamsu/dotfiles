local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('taplo', {
  cmd = { resolve_command('taplo'), 'lsp', 'stdio' },
  filetypes = { 'toml' },
  root_markers = { '.taplo.toml', 'taplo.toml', '.git' },
})

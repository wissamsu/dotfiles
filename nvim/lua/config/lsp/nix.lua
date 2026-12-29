local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('nil', {
  cmd = { resolve_command('nil') },
  filetypes = { 'nix' },
  root_markers = { 'flake.nix', 'shell.nix', 'default.nix', '.git' },
  settings = {
    ['nil'] = {
      formatting = { command = { 'nixfmt' } },
    },
  },
})

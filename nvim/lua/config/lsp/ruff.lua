local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
-- Ruff: Python linting + formatting (basedpyright does not format).
-- Formatting on save goes through the generic handler in config.lsp.
vim.lsp.config('ruff', {
  cmd = { resolve_command('ruff'), 'server' },
  filetypes = { 'python' },
  root_markers = {
    'pyproject.toml',
    'ruff.toml',
    '.ruff.toml',
    'setup.cfg',
    '.git',
  },
  settings = {
    organizeImports = true,
  },
})

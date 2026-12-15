local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('autotools_ls', {
  cmd = { resolve_command('autotools-language-server') },
  filetypes = { 'make', 'automake', 'config' },
  root_markers = { 'Makefile', 'makefile', 'GNUmakefile', 'Makefile.am', 'configure.ac', '.git' },
})

local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('neocmakelsp', {
  cmd = { resolve_command('neocmakelsp'), 'stdio' },
  filetypes = { 'cmake' },
  root_markers = {
    'CMakePresets.json',
    'CMakeLists.txt',
    '.git',
  },
  init_options = {
    format = { enable = true },
    lint = { enable = true },
    scan_cmake_in_package = true,
  },
})

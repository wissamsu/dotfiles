local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('emmet', {
  cmd = { resolve_command('emmet-language-server'), '--stdio' },
  filetypes = { 'html', 'htmlangular', 'css', 'scss', 'less', 'javascriptreact', 'typescriptreact', 'vue' },
  root_markers = { 'package.json', '.git' },
  init_options = {
    includeLanguages = {
      vue = 'html',
      htmlangular = 'html',
      javascriptreact = 'javascriptreact',
      typescriptreact = 'typescriptreact',
    },
  },
})

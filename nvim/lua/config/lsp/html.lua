local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('html', {
  cmd = { resolve_command('vscode-html-language-server'), '--stdio' },
  filetypes = { 'html', 'htmlangular' },
  root_markers = { 'package.json', '.git' },
  init_options = {
    provideFormatter = true,
    embeddedLanguages = { css = true, javascript = true },
    configurationSection = { 'html', 'css', 'javascript' },
  },
})

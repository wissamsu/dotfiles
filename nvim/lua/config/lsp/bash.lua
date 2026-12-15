vim.lsp.config('bashls', {
  cmd = { vim.fn.stdpath('data') .. '/mason/bin/bash-language-server', 'start' },
  filetypes = { 'sh', 'bash' },
  root_markers = { '.git' },
  settings = {
    bashIde = {
      globPattern = '*@(.sh|.inc|.bash|.command)',
      shellcheckPath = vim.fn.stdpath('data') .. '/mason/bin/shellcheck',
      shfmt = { path = vim.fn.stdpath('data') .. '/mason/bin/shfmt', },
    },
  },
})

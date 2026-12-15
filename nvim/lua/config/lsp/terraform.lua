local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('terraformls', {
  cmd = { resolve_command('terraform-ls'), 'serve' },
  filetypes = { 'terraform', 'terraform-vars', 'tf', 'tfvars' },
  get_language_id = function(_, filetype)
    if filetype == 'tf' then return 'terraform' end
    if filetype == 'tfvars' then return 'terraform-vars' end
    return filetype
  end,
  root_markers = { '.terraform', '.git' },
})

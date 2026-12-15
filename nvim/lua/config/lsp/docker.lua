local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('dockerls', {
  cmd = { resolve_command('docker-langserver'), '--stdio' },
  filetypes = { 'dockerfile' },
  root_markers = { 'Dockerfile', '.git' },
})


vim.lsp.config('docker_compose_ls', {
  cmd = { resolve_command('docker-compose-langserver'), '--stdio' },
  filetypes = { 'yaml.docker-compose' },
  root_markers = { 'docker-compose.yaml', 'docker-compose.yml', 'compose.yaml', 'compose.yml', '.git' },
})

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('DockerComposeCodeLens', { clear = true }),
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.name == 'docker_compose_ls' then
      client.server_capabilities.codeLensProvider = nil
    end
  end,
})

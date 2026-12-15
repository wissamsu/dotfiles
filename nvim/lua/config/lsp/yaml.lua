local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('YamlLspLazySetup', { clear = true }),
  pattern = { 'yaml', 'yaml.docker-compose' },
  once = true,
  callback = function()
    local yaml_companion = require('yaml-companion')
    local yamlls_config = yaml_companion.setup({
      formatting = false,
      lspconfig = {
        settings = {
          redhat = { telemetry = { enabled = false } },
          yaml = {
            validate = true,
            hover = true,
            format = { enable = false },
            schemaStore = { enable = true },
            schemaDownload = { enable = true },
            kubernetesCRDStore = { enable = true },
            schemas = {},
          },
        },
      },
    })

    vim.lsp.config('yamlls', vim.tbl_deep_extend('force', yamlls_config, {
      cmd = { resolve_command('yaml-language-server'), '--stdio' },
      filetypes = { 'yaml', 'yaml.gitlab', 'yaml.helm-values', 'yaml.docker-compose' },
      root_markers = { '.git' },
    }))
    vim.lsp.enable('yamlls')
  end,
})

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('YamllsComposeCapabilities', { clear = true }),
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.name == 'yamlls' and vim.bo[args.buf].filetype == 'yaml.docker-compose' then
      client.server_capabilities.completionProvider = nil
    end
  end,
})

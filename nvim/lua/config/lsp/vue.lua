local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
-- Vue language server (standalone, hybrid mode off so it also handles the
-- <script> block). Formatting on save is left to Prettier (options.lua).
local bundled_tsdk = vim.fn.stdpath('data')
  .. '/mason/packages/vue-language-server/node_modules/typescript/lib'
vim.lsp.config('vue_ls', {
  cmd = { resolve_command('vue-language-server'), '--stdio' },
  filetypes = { 'vue' },
  root_markers = { 'package.json', '.git' },
  init_options = {
    typescript = { tsdk = bundled_tsdk },
    vue = { hybridMode = false },
  },
  before_init = function(params, config)
    -- Prefer the project's own TypeScript when present.
    local root = config.root_dir
    if root then
      local proj_tsdk = root .. '/node_modules/typescript/lib'
      if vim.uv.fs_stat(proj_tsdk .. '/tsserverlibrary.js') then
        params.initializationOptions = params.initializationOptions or {}
        params.initializationOptions.typescript = { tsdk = proj_tsdk }
        params.initializationOptions.vue = { hybridMode = false }
      end
    end
  end,
})

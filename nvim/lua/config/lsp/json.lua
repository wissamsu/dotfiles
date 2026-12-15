vim.lsp.config('jsonls', {
  cmd = { vim.fn.stdpath("data") .. "/mason/bin/vscode-json-language-server", '--stdio' },
  filetypes = { 'json', 'jsonc' },
  root_markers = { '.git', 'package.json' },
  settings = {
    json = {
      format = {
        enable = true,
      },
      schemas = {
        {
          fileMatch = { 'package.json' },
          url = 'https://json.schemastore.org/package.json',
        },
        {
          fileMatch = { 'tsconfig*.json' },
          url = 'https://json.schemastore.org/tsconfig.json',
        },
        {
          fileMatch = { '*-realm.json' },
          url = 'https://jirutka.github.io/keycloak-json-schema/keycloak-realm-26.json',
        },
      },
      validate = { enable = true },
    },
  },
})

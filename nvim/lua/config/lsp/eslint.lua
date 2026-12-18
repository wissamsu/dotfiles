local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('eslint', {
  cmd = { resolve_command('vscode-eslint-language-server'), '--stdio' },
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue' },
  -- Only attach where an ESLint config actually exists; with a bare
  -- package.json/.git root the server starts and fails every diagnostic
  -- request when eslint is not installed in the project.
  root_markers = {
    'eslint.config.js', 'eslint.config.mjs', 'eslint.config.cjs', 'eslint.config.ts', 'eslint.config.mts', 'eslint.config.cts',
    '.eslintrc.js', '.eslintrc.cjs', '.eslintrc.yaml', '.eslintrc.yml', '.eslintrc.json', '.eslintrc',
  },
  workspace_required = true,
  -- The extracted server expects the full VS Code configuration defaults
  -- (validate/nodePath/problems/rulesCustomizations/...); without them it
  -- crashes on the first diagnostic request ("path argument must be of
  -- type string", then undefined-field errors). These mirror VS Code's
  -- contributed defaults for the ESLint extension.
  settings = {
    validate = 'probe',
    problems = { shortenToSingleLine = false },
    rulesCustomizations = {},
    quiet = false,
    run = 'onType',
    onIgnoredFiles = 'off',
    options = {},
    -- Prettier (options.lua) is the single formatter on save for web files;
    -- eslint fix-on-save would format/edit the same buffer a second time.
    codeActionOnSave = { enable = false },
    codeAction = { showDocumentation = { enable = true } },
    nodePath = '',
    workingDirectory = { mode = 'location' },
    experimental = { useFlatConfig = true },
  },
})

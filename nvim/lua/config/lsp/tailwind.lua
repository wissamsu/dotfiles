local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('tailwind', {
  cmd = { resolve_command('tailwindcss-language-server'), '--stdio' },
  filetypes = {
    'html', 'htmlangular', 'css', 'scss', 'less',
    'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue',
  },
  -- Only start in Tailwind projects; no .git/package.json fallback.
  root_markers = {
    'tailwind.config.js', 'tailwind.config.ts', 'tailwind.config.mjs', 'tailwind.config.mts',
    'tailwind.config.cjs', 'tailwind.config.cts',
    'postcss.config.js', 'postcss.config.ts', 'postcss.config.mjs', 'postcss.config.cjs',
  },
  workspace_required = true,
  settings = {
    tailwindCSS = {
      validate = true,
      lint = {
        cssConflict = 'warning',
        invalidApply = 'error',
        invalidConfigPath = 'error',
        invalidScreen = 'error',
        invalidTailwindDirective = 'error',
        invalidVariant = 'error',
        recommendedVariantOrder = 'warning',
      },
    },
  },
})

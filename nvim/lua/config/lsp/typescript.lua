local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
local inlay_hints = {
  includeInlayParameterNameHints = 'all',
  includeInlayParameterNameHintsWhenArgumentMatchesName = false,
  includeInlayFunctionParameterTypeHints = true,
  includeInlayVariableTypeHints = true,
  includeInlayVariableTypeHintsWhenTypeMatchesName = false,
  includeInlayPropertyDeclarationTypeHints = true,
  includeInlayFunctionLikeReturnTypeHints = true,
  includeInlayEnumMemberValueHints = true,
}
vim.lsp.config('ts_ls', {
  cmd = { resolve_command('typescript-language-server'), '--stdio' },
  filetypes = { 'javascript', 'javascriptreact', 'typescript', 'typescriptreact' },
  root_markers = {
    'tsconfig.json', 'jsconfig.json', 'angular.json', 'nx.json',
    'vite.config.js', 'vite.config.mjs', 'vite.config.ts', 'vite.config.mts', 'vite.config.cjs', 'vite.config.cts',
    'next.config.js', 'next.config.mjs', 'next.config.ts', 'next.config.mts', 'next.config.cjs',
    'astro.config.js', 'astro.config.mjs', 'astro.config.ts', 'astro.config.mts',
    'pnpm-workspace.yaml', 'turbo.json', 'lerna.json',
    'package.json', '.git',
  },
  init_options = { hostInfo = 'neovim' },
  handlers = {
    -- checkJs (below) makes tsserver report unresolved-module errors for
    -- asset imports (png/svg/css/...) that Vite resolves at build time.
    -- In tsconfig projects `vite/client` types silence these; inferred
    -- projects have no way to load those types, so drop exactly those
    -- diagnostics editor-side. Everything else passes through untouched.
    ['textDocument/publishDiagnostics'] = function(err, result, ctx)
      if result and result.diagnostics then
        local asset_exts = {
          png = true, jpg = true, jpeg = true, gif = true, svg = true, webp = true,
          avif = true, ico = true, bmp = true, css = true, scss = true, sass = true,
          less = true, styl = true, mp3 = true, mp4 = true, webm = true, ogg = true,
          wav = true, woff = true, woff2 = true, ttf = true, otf = true, eot = true,
        }
        result = vim.deepcopy(result)
        result.diagnostics = vim.tbl_filter(function(d)
          local msg = d.message or ""
          local ext = msg:match("'[^']*%.(%w+)'")
          if ext and asset_exts[ext] and msg:find("Cannot find module", 1, true) then
            return false
          end
          return true
        end, result.diagnostics)
      end
      return vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx)
    end,
  },
  settings = {
    typescript = { inlayHints = inlay_hints },
    javascript = { inlayHints = inlay_hints },
    -- Projects without tsconfig/jsconfig (plain Vite/CRA JS templates)
    -- fall back to tsserver's inferred project, which defaults to
    -- checkJs=false: semantic errors in .js/.jsx (wrong argument types,
    -- undefined names) are then silently dropped. Projects that ship
    -- their own tsconfig/jsconfig are unaffected (this only configures
    -- the inferred project).
    implicitProjectConfiguration = { checkJs = true },
  },
})

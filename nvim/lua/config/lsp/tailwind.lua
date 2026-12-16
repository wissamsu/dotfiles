local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('tailwind', {
  cmd = { resolve_command('tailwindcss-language-server'), '--stdio' },
  filetypes = {
    'html', 'htmlangular', 'css', 'scss', 'less',
    'javascript', 'javascriptreact', 'typescript', 'typescriptreact', 'vue',
  },
  -- Only start in Tailwind projects; no bare .git fallback.
  -- v3: tailwind.config.*/postcss.config.* markers.
  -- v4: no config file -- detected via a `tailwindcss`/`@tailwindcss/*`
  -- dependency in the nearest package.json, or a CSS entry containing
  -- `@import "tailwindcss"` / `@tailwind` directives.
  root_dir = function(bufnr, on_dir)
    local name = vim.api.nvim_buf_get_name(bufnr)
    local dir = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
    local markers = {
      'tailwind.config.js', 'tailwind.config.ts', 'tailwind.config.mjs', 'tailwind.config.mts',
      'tailwind.config.cjs', 'tailwind.config.cts',
      'postcss.config.js', 'postcss.config.ts', 'postcss.config.mjs', 'postcss.config.cjs',
    }
    local v3_root = vim.fs.root(dir, markers)
    if v3_root then return on_dir(v3_root) end

    local pkg_path = vim.fs.find('package.json', { path = dir, upward = true })[1]
    local pkg_root = pkg_path and vim.fs.dirname(pkg_path) or nil
    if pkg_path then
      local f = io.open(pkg_path)
      local text = f and f:read("*a")
      if f then f:close() end
      local ok, pkg = pcall(vim.json.decode, text or "")
      if ok and type(pkg) == "table" then
        for _, field in ipairs({ "dependencies", "devDependencies" }) do
          local deps = pkg[field]
          if type(deps) == "table" and (deps["tailwindcss"] ~= nil or deps["@tailwindcss/vite"] ~= nil
            or deps["@tailwindcss/postcss"] ~= nil or deps["@tailwindcss/cli"] ~= nil) then
            return on_dir(pkg_root)
          end
        end
      end
    end

    -- CSS entry with v4/v3 directives (covers setups without a dep entry
    -- the check above can see, e.g. pnpm catalogs).
    local function css_has_directive(path)
      local f = io.open(path)
      if not f then return false end
      local found = false
      for _ = 1, 200 do
        local line = f:read("*l")
        if not line then break end
        if line:match("^%s*@import%s+[\"']tailwindcss[\"']") or line:match("^%s*@tailwind%s+") then
          found = true
          break
        end
      end
      f:close()
      return found
    end
    if name:match("%.css$") and css_has_directive(name) then
      return on_dir(pkg_root or dir)
    end
    if pkg_root then
      for _, pat in ipairs({ "*.css", "src/*.css", "app/*.css" }) do
        for _, path in ipairs(vim.fn.glob(pkg_root .. "/" .. pat, false, true)) do
          if css_has_directive(path) then return on_dir(pkg_root) end
        end
      end
    end
    -- No Tailwind markers: never start (workspace_required semantics).
  end,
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

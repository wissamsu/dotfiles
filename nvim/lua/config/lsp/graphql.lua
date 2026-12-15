local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
vim.lsp.config('graphql', {
  filetypes = { 'graphql' },
  root_dir = function(bufnr, on_dir)
    local root = vim.fs.root(bufnr, {
      '.graphqlrc', '.graphqlrc.yml', '.graphqlrc.yaml', '.graphqlrc.json',
      'graphql.config.js', 'graphql.config.ts', 'graphql.config.yml',
      'pom.xml', 'build.gradle', 'build.gradle.kts', 'package.json', '.git',
    })
    on_dir(root or vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)))
  end,
  cmd = function(dispatchers, config)
    local root = config.root_dir
    local cmd = { resolve_command('graphql-lsp'), 'server', '-m', 'stream' }

    local has_config = vim.fn.glob(root .. '/.graphqlrc*') ~= ''
        or vim.fn.glob(root .. '/graphql.config.*') ~= ''
    if not has_config then
      local dir = vim.fn.stdpath('cache') .. '/graphql-lsp/' .. vim.fn.sha256(root):sub(1, 12)
      vim.fn.mkdir(dir, 'p')
      vim.fn.writefile(
        { "schema: '" .. root .. "/src/**/*.{graphql,graphqls}'" },
        dir .. '/.graphqlrc.yml'
      )
      vim.list_extend(cmd, { '-c', dir })
    end

    return vim.lsp.rpc.start(cmd, dispatchers, { cwd = root })
  end,
})

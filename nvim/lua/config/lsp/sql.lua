local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command

vim.lsp.config('postgres_ls', {
  cmd = { resolve_command('postgres-language-server'), 'lsp-proxy' },
  filetypes = { 'sql' },
  root_dir = function(bufnr, on_dir)
    local name = vim.api.nvim_buf_get_name(bufnr)
    local root = vim.fs.root(bufnr, { 'postgres-language-server.jsonc', '.git' })
    on_dir(root or (name ~= '' and vim.fs.dirname(name)) or vim.fn.getcwd())
  end,
})

local function sql_keyword_db()
  if vim.fn.executable('sqlite3') == 0 then
    return nil
  end

  local path = vim.fn.stdpath('cache') .. '/sql-keywords.db'
  if vim.fn.filereadable(path) == 0 then
    vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
    vim.fn.system({ 'sqlite3', path, 'PRAGMA user_version;' })
  end

  return vim.fn.filereadable(path) == 1 and path or nil
end

vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('SqlKeywordCompletion', { clear = true }),
  pattern = { 'sql', 'mysql', 'plsql' },
  callback = function(args)
    local buf = args.buf
    local current = vim.b[buf].db
    if current ~= nil and current ~= '' then
      return
    end
    if vim.g.db ~= nil and vim.g.db ~= '' then
      return
    end
    if vim.env.DATABASE_URL ~= nil and vim.env.DATABASE_URL ~= '' then
      return
    end

    local path = sql_keyword_db()
    if path then
      vim.b[buf].db = 'sqlite:' .. path
    end
  end,
})

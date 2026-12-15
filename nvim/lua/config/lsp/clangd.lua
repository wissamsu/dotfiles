local _shared = require('config.lsp.shared')
local mason_bin = _shared.mason_bin
local resolve_command = _shared.resolve_command
local clangd_xdg = vim.fn.stdpath('config') .. '/clangd-xdg'
local function ensure_clangd_config()
  local dir = clangd_xdg .. '/clangd'
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({
    'Diagnostics:',
    '  UnusedIncludes: Strict',
    '  MissingIncludes: Strict',
  }, dir .. '/config.yaml')
end

local clangd_args = {
  resolve_command('clangd'),
  '--enable-config',
  '--log=error',
  '--header-insertion=iwyu',
  '--completion-style=detailed',
  '--function-arg-placeholders=false',
}

local function is_file(path)
  return vim.fn.filereadable(path) == 1
end

local function cdb_dir(path)
  return is_file(path .. '/compile_commands.json') and path or nil
end

local function project_compilation_database(root)
  if not root or root == '' then
    return nil
  end

  if cdb_dir(root) then
    return root
  end

  local dir = root
  for _ = 1, 16 do
    local build = dir .. '/build'
    if cdb_dir(build) then
      return build
    end
    for _, cfg in ipairs({ 'Debug', 'Release', 'RelWithDebInfo', 'MinSizeRel' }) do
      if cdb_dir(build .. '/' .. cfg) then
        return build .. '/' .. cfg
      end
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir or parent == '' then
      break
    end
    dir = parent
  end

  local names = {}
  for name, kind in vim.fs.dir(root) do
    if kind == 'directory' then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  for _, name in ipairs(names) do
    local path = root .. '/' .. name
    if cdb_dir(path) then
      return path
    end
    for _, cfg in ipairs({ 'Debug', 'Release', 'RelWithDebInfo', 'MinSizeRel' }) do
      if cdb_dir(path .. '/' .. cfg) then
        return path .. '/' .. cfg
      end
    end
  end

  return nil
end

local function project_selects_compilation_database(root)
  local dir = root
  while dir and dir ~= '' do
    local config_file = dir .. '/.clangd'
    if is_file(config_file) then
      local ok, lines = pcall(vim.fn.readfile, config_file, '', 400)
      if ok then
        for _, line in ipairs(lines) do
          if line:match('^%s*CompilationDatabase%s*:') then
            return true
          end
        end
      end
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir then
      break
    end
    dir = parent
  end
  return false
end

--clangd_lsp
vim.lsp.config('clangd', {
  cmd = function(dispatchers, config)
    ensure_clangd_config()
    local root = config.root_dir
    local args = vim.deepcopy(clangd_args)
    if root and not project_selects_compilation_database(root) then
      local compile_commands_dir = project_compilation_database(root)
      if compile_commands_dir then
        args[#args + 1] = '--compile-commands-dir=' .. compile_commands_dir
      end
    end
    return vim.lsp.rpc.start(args, dispatchers, {
      cwd = root,
      env = { XDG_CONFIG_HOME = clangd_xdg },
    })
  end,
  filetypes = { 'c', 'cpp', 'objc', 'objcpp', 'cuda' },
  root_markers = {
    '.clangd',
    '.clang-tidy',
    '.clang-format',
    'compile_commands.json',
    'compile_flags.txt',
    'configure.ac',
    'CMakeLists.txt',
    'Makefile',
    '.git',
  },
  capabilities = vim.tbl_deep_extend(
    'force',
    vim.lsp.protocol.make_client_capabilities(),
    { offsetEncoding = { 'utf-16' } }
  ),
})

local clang_format_fallback =
'{BasedOnStyle: LLVM, AllowShortFunctionsOnASingleLine: None}'

local function clangd_format_and_write(_, bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local name = vim.api.nvim_buf_get_name(bufnr)

  local has_file = vim.fs.root(bufnr, { '.clang-format', '_clang-format' }) ~= nil
  local style = has_file and 'file' or clang_format_fallback

  local input = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n'

  vim.system({
    resolve_command('clang-format'),
    '--style=' .. style,
    '--assume-filename=' .. name,
  }, { stdin = input, text = true }, function(res)
    vim.schedule(function()
      if res.code ~= 0
          or not vim.api.nvim_buf_is_valid(bufnr)
          or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
        return
      end
      local out = (res.stdout:gsub('\n$', ''))
      local new_lines = vim.split(out, '\n', { plain = true })

      vim.api.nvim_buf_call(bufnr, function()
        if not vim.deep_equal(new_lines, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) then
          local view = vim.fn.winsaveview()
          vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
          vim.fn.winrestview(view)
        end
        if vim.bo[bufnr].modified then
          vim.cmd('silent noautocmd write')
        end
      end)
    end)
  end)
end

local function clangd_fix_includes(client, bufnr, done)
  if not vim.api.nvim_buf_is_valid(bufnr) then return end
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)

  local ns = vim.lsp.diagnostic.get_namespace(client.id)
  local diags = {}
  for _, d in ipairs(vim.diagnostic.get(bufnr, { namespace = ns })) do
    local lsp = d.user_data and d.user_data.lsp
    if lsp then diags[#diags + 1] = lsp end
  end
  if #diags == 0 then return done() end

  local params = {
    textDocument = vim.lsp.util.make_text_document_params(bufnr),
    range = {
      start = { line = 0, character = 0 },
      ['end'] = { line = vim.api.nvim_buf_line_count(bufnr), character = 0 },
    },
    context = { only = { 'quickfix' }, diagnostics = diags },
  }

  client:request('textDocument/codeAction', params, function(err, actions)
    vim.schedule(function()
      if err or not actions
          or not vim.api.nvim_buf_is_valid(bufnr)
          or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
        return done()
      end

      local has_all_missing, has_all_unused = false, false
      for _, a in ipairs(actions) do
        local t = (a.title or ''):lower()
        if t:find('add all missing includes', 1, true) then has_all_missing = true end
        if t:find('remove all unused includes', 1, true) then has_all_unused = true end
      end

      local picked, symbols = {}, {}
      for _, a in ipairs(actions) do
        local t = (a.title or ''):lower()
        local keep = false
        if t:find('^include ') then
          local sym = t:match('for symbol (.+)$') or t
          if not symbols[sym] then
            symbols[sym] = true
            keep = true
          end
        elseif t:find('add all missing includes', 1, true)
            or t:find('remove all unused includes', 1, true) then
          keep = true
        elseif t:find('^#include ') then
          keep = not has_all_missing
        elseif t:find('^remove #include') then
          keep = not has_all_unused
        end
        if keep then picked[#picked + 1] = a end
      end

      local uri = vim.uri_from_bufnr(bufnr)
      local edits, seen = {}, {}
      for _, action in ipairs(picked) do
        local e = action.edit
        if e then
          local list = {}
          vim.list_extend(list, (e.changes and e.changes[uri]) or {})
          for _, dc in ipairs(e.documentChanges or {}) do
            if dc.textDocument and dc.textDocument.uri == uri then
              vim.list_extend(list, dc.edits or {})
            end
          end
          for _, edit in ipairs(list) do
            local r = edit.range
            local key = string.format('%d:%d-%d:%d:%s',
              r.start.line, r.start.character, r['end'].line, r['end'].character, edit.newText)
            if not seen[key] then
              seen[key] = true
              edits[#edits + 1] = edit
            end
          end
        end
      end

      if #edits > 0 then
        vim.lsp.util.apply_text_edits(edits, bufnr, client.offset_encoding)
      end
      done()
    end)
  end, bufnr)
end

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('ClangdOnSave', { clear = true }),
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client or client.name ~= 'clangd' then return end

    vim.api.nvim_create_autocmd('BufWritePost', {
      group = vim.api.nvim_create_augroup('ClangdOnSave' .. args.buf, { clear = true }),
      buffer = args.buf,
      callback = function(event)
        if not vim.b[event.buf]._save_had_changes then return end
        clangd_fix_includes(client, args.buf, function()
          clangd_format_and_write(client, args.buf)
        end)
      end,
    })
  end,
})



vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('LspFormatOnSave', { clear = true }),
  callback = function(args)
    local bufnr = args.buf
    local group = vim.api.nvim_create_augroup('LspFormat' .. bufnr, { clear = true })

    vim.api.nvim_create_autocmd('BufWritePost', {
      group = group,
      buffer = bufnr,
      callback = function()
        if not vim.b[bufnr]._save_had_changes then return end
        local client = vim.lsp.get_clients({
          bufnr = bufnr,
          method = 'textDocument/formatting',
        })[1]
        if not client or client.name == 'clangd' or client.name == 'jdtls' then return end
        local tick = vim.api.nvim_buf_get_changedtick(bufnr)

        local params = vim.lsp.util.make_formatting_params()
        params.textDocument = vim.lsp.util.make_text_document_params(bufnr)

        client:request('textDocument/formatting', params, function(err, edits)
          if err or not edits or #edits == 0 then return end
          if not vim.api.nvim_buf_is_valid(bufnr) then return end
          if vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then return end

          vim.api.nvim_buf_call(bufnr, function()
            local view = vim.fn.winsaveview()
            vim.lsp.util.apply_text_edits(edits, bufnr, client.offset_encoding)
            vim.fn.winrestview(view)
            vim.cmd('silent noautocmd write')
          end)
        end, bufnr)
      end,
    })
  end,
})

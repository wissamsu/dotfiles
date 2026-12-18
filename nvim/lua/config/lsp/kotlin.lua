local _shared = require('config.lsp.shared')
local mason_bin = _shared.mason_bin

local kotlin_completion_warmed = {}
local kotlin_progress_titles = {}

local ktlint_pending = {}
local function ktlint_format(bufnr, on_done)
  on_done = on_done or function() end
  if ktlint_pending[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
    return on_done()
  end
  local exe = mason_bin .. 'ktlint'
  if vim.fn.executable(exe) == 0 then
    exe = vim.fn.exepath('ktlint')
  end
  if exe == '' then
    return on_done()
  end
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)
  local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), '\n') .. '\n'
  ktlint_pending[bufnr] = true
  vim.system({ exe, '-F', '--stdin', '--log-level=none' }, { stdin = text, text = true }, function(res)
    vim.schedule(function()
      ktlint_pending[bufnr] = nil
      if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
        return on_done()
      end
      local out = res.stdout
      if out and out ~= '' and out ~= text then
        local lines = vim.split(out:gsub('\n$', ''), '\n', { plain = true })
        vim.api.nvim_buf_call(bufnr, function()
          local view = vim.fn.winsaveview()
          vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
          vim.fn.winrestview(view)
          vim.cmd('silent noautocmd write')
        end)
      end
      on_done()
    end)
  end)
end

local function seed_kotlin_completion_cache(client, source_buf)
  if not client.server_capabilities.completionProvider then
    return
  end
  if not vim.api.nvim_buf_is_valid(source_buf) or not vim.lsp.buf_is_attached(source_buf, client.id) then
    return
  end

  local lines = vim.api.nvim_buf_get_lines(source_buf, 0, -1, false)
  local line, character
  for i, text in ipairs(lines) do
    local at = text:find('@', 1, true)
    if at then
      line = i - 1
      character = at
      break
    end
  end
  if line == nil then
    line = math.max(#lines - 1, 0)
    character = #(lines[#lines] or '')
  end

  local params = {
    textDocument = vim.lsp.util.make_text_document_params(source_buf),
    position = { line = line, character = character },
  }
  client:request('textDocument/completion', params, function(err, res)
    if err or not res then
      return
    end
    local items = res.items or res
    if type(items) ~= 'table' then
      return
    end
    _G._kotlin_prefetch_cache = _G._kotlin_prefetch_cache or {}
    _G._kotlin_prefetch_cache[source_buf] = { items = vim.deepcopy(items) }
  end, source_buf)
end

-- local function start_kotlin_warmup(client, source_buf)
--   if not client.server_capabilities.completionProvider then
--     return
--   end
--   if not vim.api.nvim_buf_is_valid(source_buf) or not vim.lsp.buf_is_attached(source_buf, client.id) then
--     return
--   end
--
--   local source_name = vim.api.nvim_buf_get_name(source_buf)
--   local dir = source_name ~= '' and vim.fs.dirname(source_name) or client.root_dir
--   if not dir or dir == '' then
--     return
--   end
--
--   local package
--   for _, line in ipairs(vim.api.nvim_buf_get_lines(source_buf, 0, -1, false)) do
--     local found = line:match('^%s*package%s+([%w_%.]+)')
--     if found then
--       package = 'package ' .. found
--       break
--     end
--   end
--
--   local warm_buf = vim.api.nvim_create_buf(false, true)
--   local warm_path = vim.fs.joinpath(dir, '__kotlin_lsp_warmup_' .. tostring(vim.uv.hrtime()) .. '.kt')
--   vim.api.nvim_buf_set_name(warm_buf, warm_path)
--   local lines = { 'class KotlinLspWarmup' }
--   if package then
--     lines = { package, '', 'class KotlinLspWarmup' }
--   end
--   vim.api.nvim_buf_set_lines(warm_buf, 0, -1, false, lines)
--   vim.api.nvim_buf_call(warm_buf, function()
--     vim.cmd('noautocmd set filetype=kotlin')
--   end)
--   if not vim.lsp.buf_is_attached(warm_buf, client.id) then
--     vim.lsp.buf_attach_client(warm_buf, client.id)
--   end
--
--   local stopped = false
--   local function stop()
--     if stopped then
--       return
--     end
--     stopped = true
--     if kotlin_warmup_stops[client.id] == stop then
--       kotlin_warmup_stops[client.id] = nil
--     end
--     if vim.api.nvim_buf_is_valid(warm_buf) then
--       pcall(vim.api.nvim_buf_delete, warm_buf, { force = true })
--     end
--   end
--   kotlin_warmup_stops[client.id] = stop
--
--   local remaining = 30
--   local function step()
--     if stopped or remaining <= 0 or not vim.api.nvim_buf_is_valid(warm_buf)
--         or not vim.lsp.buf_is_attached(warm_buf, client.id) then
--       stop()
--       return
--     end
--     remaining = remaining - 1
--     local line = vim.api.nvim_buf_line_count(warm_buf)
--     vim.api.nvim_buf_set_lines(warm_buf, line, line, false, { 'a' })
--     client:request('textDocument/completion', {
--       textDocument = vim.lsp.util.make_text_document_params(warm_buf),
--       position = { line = line, character = 1 },
--     }, function()
--       if stopped or not vim.api.nvim_buf_is_valid(warm_buf) then
--         return
--       end
--       vim.api.nvim_buf_set_lines(warm_buf, line, line + 1, false, {})
--       vim.schedule(step)
--     end, warm_buf)
--   end
--   step()
-- end

vim.api.nvim_create_autocmd('LspProgress', {
  group = vim.api.nvim_create_augroup('KotlinCompletionWarmup', { clear = true }),
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client or client.name ~= 'kotlin_lsp' or kotlin_completion_warmed[client.id] then
      return
    end
    local value = args.data.params.value or {}
    local token = args.data.params.token
    local by_token = kotlin_progress_titles[client.id] or {}
    kotlin_progress_titles[client.id] = by_token
    if value.kind == 'begin' then
      by_token[token] = value.title
      return
    end
    if value.kind ~= 'end' then
      return
    end
    local title = by_token[token] or value.title
    by_token[token] = nil
    if title ~= 'Indexing' then
      return
    end
    local mode = vim.fn.mode()
    if mode:sub(1, 1) == 'i' or mode:sub(1, 1) == 'R' then
      return
    end
    local buf = vim.api.nvim_get_current_buf()
    if vim.bo[buf].filetype ~= 'kotlin' or not vim.lsp.buf_is_attached(buf, client.id) then
      buf = nil
      for _, candidate in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_loaded(candidate)
            and vim.bo[candidate].filetype == 'kotlin'
            and vim.lsp.buf_is_attached(candidate, client.id) then
          buf = candidate
          break
        end
      end
    end
    if not buf then
      return
    end
    kotlin_completion_warmed[client.id] = true
    vim.schedule(function()
      seed_kotlin_completion_cache(client, buf)
      -- start_kotlin_warmup(client, buf)
    end)
  end,
})

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('KotlinCompletionSeedOnAttach', { clear = true }),
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if client and client.name == 'kotlin_lsp' and kotlin_completion_warmed[client.id] then
      vim.schedule(function()
        seed_kotlin_completion_cache(client, args.buf)
      end)
    end
  end,
})
local function kotlin_organize_imports(client, bufnr)
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.b[bufnr].kotlin_organize_pending then
    return
  end
  vim.b[bufnr].kotlin_organize_pending = true
  local tick = vim.api.nvim_buf_get_changedtick(bufnr)

  local function save()
    vim.b[bufnr].kotlin_organize_pending = false
    if not vim.api.nvim_buf_is_valid(bufnr) then
      return
    end
    ktlint_format(bufnr, function()
      if vim.api.nvim_buf_is_valid(bufnr) and vim.bo[bufnr].modified then
        vim.api.nvim_buf_call(bufnr, function()
          vim.cmd('silent noautocmd update')
        end)
      end
    end)
  end

  local function apply(action)
    if not vim.api.nvim_buf_is_valid(bufnr)
        or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
      vim.b[bufnr].kotlin_organize_pending = false
      return
    end
    if action.edit then
      vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
    end
    if action.command then
      local cmd = type(action.command) == 'table' and action.command or action
      client:exec_cmd(cmd, { bufnr = bufnr }, function()
        vim.schedule(save)
      end)
    else
      save()
    end
  end

  local params = {
    textDocument = vim.lsp.util.make_text_document_params(bufnr),
    range = {
      start = { line = 0, character = 0 },
      ['end'] = { line = vim.api.nvim_buf_line_count(bufnr), character = 0 },
    },
    context = { only = { 'source.organizeImports' }, diagnostics = {} },
  }

  client:request('textDocument/codeAction', params, function(err, actions)
    vim.schedule(function()
      local action
      for _, a in ipairs(actions or {}) do
        local kind = a.kind or ''
        if not a.disabled and (kind == 'source.organizeImports'
              or vim.startswith(kind, 'source.organizeImports.')) then
          action = a
          break
        end
      end
      if err or not action then
        vim.b[bufnr].kotlin_organize_pending = false
        ktlint_format(bufnr)
        return
      end
      if not action.edit and not action.command and client:supports_method('codeAction/resolve') then
        client:request('codeAction/resolve', action, function(_, resolved)
          vim.schedule(function() apply(resolved or action) end)
        end, bufnr)
      else
        apply(action)
      end
    end)
  end, bufnr)
end

vim.api.nvim_create_autocmd('LspAttach', {
  group = vim.api.nvim_create_augroup('KotlinOrganizeImportsOnSave', { clear = true }),
  callback = function(args)
    local client = vim.lsp.get_client_by_id(args.data.client_id)
    if not client or client.name ~= 'kotlin_lsp' then return end

    vim.api.nvim_create_autocmd('BufWritePost', {
      group = vim.api.nvim_create_augroup('KotlinOrganizeImports' .. args.buf, { clear = true }),
      buffer = args.buf,
      callback = function(event)
        if not vim.b[event.buf]._save_had_changes then return end
        kotlin_organize_imports(client, args.buf)
      end,
    })
  end,
})
vim.api.nvim_create_autocmd('BufWritePost', {
  group = vim.api.nvim_create_augroup('KotlinFormatOnSave', { clear = true }),
  pattern = { '*.kt', '*.kts' },
  callback = function(args)
    if not vim.b[args.buf]._save_had_changes then
      return
    end
    if #vim.lsp.get_clients({ bufnr = args.buf, name = 'kotlin_lsp' }) > 0 then
      return
    end
    ktlint_format(args.buf)
  end,
})
vim.lsp.config('kotlin_lsp', {
  cmd = { '/home/wiss/src/kotlin-language-server/server/build/install/server/bin/kotlin-language-server' },
  filetypes = { 'kotlin' },
  root_markers = { 'settings.gradle', 'settings.gradle.kts', 'build.gradle', 'build.gradle.kts', 'pom.xml', 'build.xml', '.git' },
  single_file_support = true,
  settings = {
    kotlin = {
      compiler = { jvm = { target = '21' } },
      externalSources = {
        useKlsScheme = false,
        autoConvertToKotlin = false,
      },
    },
  },
})

-- Blink source: Angular component selectors in htmlangular buffers.
-- angularls only completes element tags after '<', so this source also
-- offers selectors from plain text (e.g. typing `app-dash` or `dash`),
-- expanding to a full `<app-dashboard></app-dashboard>` pair.
local api = vim.api
local uv = vim.uv or vim.loop

local TTL_MS = 5 * 60 * 1000 -- backup, for changes made outside Neovim
local cache = {}

api.nvim_create_autocmd('BufWritePost', {
  group = api.nvim_create_augroup('angular_tags_cache', { clear = true }),
  pattern = '*.ts',
  callback = function()
    for _, entry in pairs(cache) do entry.stale = true end
  end,
})

local function empty(callback)
  callback({ items = {}, is_incomplete_forward = false, is_incomplete_backward = false })
end

local function angular_root(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  local dir = name ~= '' and vim.fs.dirname(name) or vim.fn.getcwd()
  local found = vim.fs.find({ 'angular.json', 'nx.json' }, { path = dir, upward = true })
  if #found == 0 then return nil end
  return vim.fs.dirname(found[1])
end

local function scan_selectors(root, done)
  local files, selectors, seen, i = nil, {}, {}, 1

  local function step()
    files = files or vim.fs.find(function(n)
      return n:match('%.ts$') and not n:match('%.spec%.ts$')
    end, { path = root .. '/src', type = 'file', limit = 2000 })

    for _ = 1, 50 do -- 50 files, then let Neovim breathe
      local file = files[i]
      if not file then
        table.sort(selectors, function(a, b) return a.selector < b.selector end)
        return done(selectors)
      end
      i = i + 1
      if not file:find('/node_modules/', 1, true) then
        local ok, lines = pcall(vim.fn.readfile, file)
        if ok then
          local text = table.concat(lines, '\n')
          for sel in text:gmatch("selector%s*:%s*['\"]([%w%-]+)['\"]") do
            if not seen[sel] then
              seen[sel] = true
              selectors[#selectors + 1] = { selector = sel, file = file }
            end
          end
        end
      end
    end
    vim.defer_fn(step, 1)
  end

  vim.defer_fn(step, 1)
end

local function selectors_for(root)
  local entry = cache[root]
  if not entry then
    entry = { selectors = {}, at = 0, stale = true }
    cache[root] = entry
  end
  if not entry.scanning and (entry.stale or uv.now() - entry.at > TTL_MS) then
    entry.scanning, entry.stale = true, false
    scan_selectors(root, function(selectors)
      entry.selectors, entry.at = selectors, uv.now()
      entry.scanning, entry.loaded = false, true
    end)
  end
  return entry.selectors, not entry.loaded
end

local source = {}

-- Bracket state before the cursor in an htmlangular buffer:
-- 'tag'  -> inside `<...` (tag name or attributes)
-- 'text' -> after a `>` (element content), or before any bracket
-- '{{' after the last '>' counts as 'tag' (interpolation expression).
local function compute_bracket_state()
  local bufnr = api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= 'htmlangular' then return 'text' end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local lines = api.nvim_buf_get_lines(bufnr, math.max(0, row - 30), row, false)
  if #lines == 0 then return 'text' end
  lines[#lines] = lines[#lines]:sub(1, col)
  local text = table.concat(lines, '\n')
  local last_lt, last_gt = -1, -1
  for i = 1, #text do
    local c = text:sub(i, i)
    if c == '<' then
      last_lt = i
    elseif c == '>' then
      last_gt = i
    end
  end
  if last_lt > last_gt then return 'tag' end
  if last_gt > 0 and text:sub(last_gt + 1):find('{{', 1, true) then return 'tag' end
  return 'text'
end

local last_key, last_state

function source.bracket_state()
  local bufnr = api.nvim_get_current_buf()
  local row, col = unpack(api.nvim_win_get_cursor(0))
  local key = table.concat({ bufnr, api.nvim_buf_get_changedtick(bufnr), row, col }, ':')
  if key ~= last_key then
    last_key, last_state = key, compute_bracket_state()
  end
  return last_state
end

-- True when the cursor is in element text content. Used by the other
-- blink providers' `enabled` to suppress popups between tags.
function source.in_text_content()
  local bufnr = api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= 'htmlangular' then return false end
  return source.bracket_state() == 'text'
end

function source.new(_)
  return setmetatable({}, { __index = source })
end

function source:enabled()
  return vim.bo[api.nvim_get_current_buf()].filetype == 'htmlangular'
end

function source:get_trigger_characters()
  return { '<' }
end

function source:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= 'htmlangular' then
    empty(callback)
    return
  end
  local bounds = ctx.bounds
  if not bounds then
    empty(callback)
    return
  end

  local row = ctx.cursor[1] - 1
  local start_col = bounds.start_col - 1 -- 0-indexed, for textEdit ranges
  local end_col = start_col + bounds.length
  local keyword = (ctx.line or ''):sub(bounds.start_col, bounds.start_col + bounds.length - 1)
  -- Inside a tag (`<app-dashb`): bounds include the '<'. Replace it with
  -- `<app-dashboard` and let the closing tag be added by autotag/'<CR>'.
  -- Plain text (`app-dashb` / `dashb`): expand to the full element pair.
  local after_lt = keyword:sub(1, 1) == '<'
  if after_lt then
    -- ok regardless of bracket state
  elseif source.bracket_state() == 'tag' then
    -- Typing an attribute name/value inside a tag: leave it to angularls.
    empty(callback)
    return
  end
  if bounds.length == 0 and (not ctx.trigger or ctx.trigger.kind ~= 'manual') then
    -- e.g. entering insert mode with the cursor on the '<' of `</body>`:
    -- blink queries on that trigger character, but don't pop up a menu.
    empty(callback)
    return
  end

  local root = angular_root(bufnr)
  if not root then
    empty(callback)
    return
  end

  local kinds = require('blink.cmp.types').CompletionItemKind
  local items = {}
    local selectors, loading = selectors_for(root)
  for _, entry in ipairs(selectors) do
    local sel = entry.selector
    items[#items + 1] = {
      label = sel,
      detail = 'component',
      kind = kinds.Class,
      labelDetails = { description = vim.fs.relpath(root, entry.file) },
      insertTextFormat = after_lt and vim.lsp.protocol.InsertTextFormat.PlainText
        or vim.lsp.protocol.InsertTextFormat.Snippet,
      textEdit = {
        newText = after_lt and ('<' .. sel) or ('<' .. sel .. '>$0</' .. sel .. '>'),
        range = {
          start = { line = row, character = start_col },
          ['end'] = { line = row, character = end_col },
        },
      },
    }
  end
  callback({ items = items, is_incomplete_forward = loading, is_incomplete_backward = false })
end

return source

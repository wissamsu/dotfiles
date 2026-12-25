local config = require("spring-tools.config")
local state = require("spring-tools.core.state")

local M = {}

M.buf = nil
M.win = nil
M.view = "dashboard"
M.items = {}
M.item_rows = {}
M.selected = 1
M.selected_row = nil
M.views = {}
M.ns = vim.api.nvim_create_namespace("spring_tools_sidebar")

M.tab_order = { "dashboard", "beans", "endpoints", "tests", "config", "events", "actuator", "data", "eureka" }
M.tab_labels = {
  dashboard = "Dashboard",
  beans = "Beans",
  endpoints = "Endpoints",
  tests = "Tests",
  config = "Config",
  events = "Events",
  actuator = "Actuator",
  data = "Data",
  eureka = "Eureka",
}

-- Short labels shown under each tab number in the tab grid.
M.tab_short_labels = {
  dashboard = "Dash",
  beans = "Beans",
  endpoints = "Endp",
  tests = "Tests",
  config = "Conf",
  events = "Evts",
  actuator = "Actr",
  data = "Data",
  eureka = "Eurka",
}

-- Sidebar keymap option that selects each tab (displayed as its number).
M.tab_keymap_names = {
  dashboard = "switch_dashboard",
  beans = "switch_beans",
  endpoints = "switch_endpoints",
  tests = "switch_tests",
  config = "switch_config",
  events = "switch_events",
  actuator = "switch_actuator",
  data = "switch_data",
  eureka = "switch_eureka",
}

local function buf_is_valid()
  return M.buf and vim.api.nvim_buf_is_valid(M.buf)
end

local function win_is_valid()
  return M.win and vim.api.nvim_win_is_valid(M.win)
end

function M.get_tab_index()
  for i, name in ipairs(M.tab_order) do
    if name == M.view then return i end
  end
  return 1
end

function M.render_tabs()
  local km = config.options.sidebar.keymaps or {}
  local width = config.options.sidebar.width or 48

  local tabs = {}
  for i, name in ipairs(M.tab_order) do
    if M.views[name] then
      local key = km[M.tab_keymap_names[name] or ""]
      tabs[#tabs + 1] = {
        name = name,
        num = (key and #key == 1) and key or tostring(i),
        label = M.tab_short_labels[name] or M.tab_labels[name] or name,
        active = name == M.view,
      }
    end
  end
  if #tabs == 0 then return { lines = {} } end

  -- Size each cell as one leading space + its widest text, so every tab
  -- name is separated from the previous one (labels that filled their
  -- old fixed-width cell ran together, e.g. "BeansTests"). Fall back to
  -- uniform truncated cells when that would exceed the sidebar width.
  local cell_widths, needed = {}, 0
  for i, tab in ipairs(tabs) do
    local label_w = vim.fn.strdisplaywidth(tab.label)
    cell_widths[i] = math.max(vim.fn.strdisplaywidth(tab.num), label_w) + 1
    needed = needed + cell_widths[i]
  end
  if needed > width then
    local colw = math.max(4, math.floor((width - 1) / #tabs))
    for i = 1, #tabs do cell_widths[i] = colw end
  end

  local function cell(text, hl, colw)
    local maxw = math.max(colw - 1, 0) -- reserve the leading space
    if vim.fn.strdisplaywidth(text) > maxw then
      text = vim.fn.strcharpart(text, 0, maxw)
    end
    local dw = vim.fn.strdisplaywidth(text)
    local left = math.max(1, math.floor((colw - dw) / 2))
    local right = math.max(0, colw - dw - left)
    return { string.rep(" ", left) .. text .. string.rep(" ", right), hl }
  end

  local num_segments, label_segments = {}, {}
  for i, tab in ipairs(tabs) do
    local colw = cell_widths[i]
    num_segments[#num_segments + 1] = cell(tab.num, tab.active and "SpringToolsSelected" or "SpringToolsDim", colw)
    label_segments[#label_segments + 1] = cell(tab.label, tab.active and "SpringToolsAccent" or "SpringToolsDim", colw)
  end

  return { lines = { { segments = num_segments }, { segments = label_segments } } }
end

function M.register_view(name, view)
  M.views[name] = view
end

function M.get_view()
  return M.views[M.view]
end

-- Views may release per-view resources (timers, jobs) when hidden.
local function notify_hidden(name)
  local v = name and M.views[name]
  if v and v.on_hide then pcall(v.on_hide, v) end
end
M._notify_hidden = notify_hidden

function M.switch_view(name)
  if not M.views[name] then return end
  if name ~= M.view then notify_hidden(M.view) end
  M.view = name
  M.selected = 1
  M.refresh()
end

local close_output_panel

function M.open()
  if win_is_valid() then
    vim.api.nvim_set_current_win(M.win)
    return
  end

  local pos = config.options.sidebar.position
  if pos == "left" then
    vim.cmd("topleft vsplit")
  else
    local rightmost = nil
    local right = 0
    for _, w in ipairs(vim.api.nvim_list_wins()) do
      local _, col = unpack(vim.api.nvim_win_get_position(w))
      if col > right then right = col; rightmost = w end
    end
    if rightmost then vim.api.nvim_set_current_win(rightmost) end
    vim.cmd("botright vsplit")
  end

  M.win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_width(M.win, config.options.sidebar.width)
  vim.wo[M.win].winfixwidth = true

  M.buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(M.win, M.buf)
  vim.bo[M.buf].buftype = "nofile"
  vim.bo[M.buf].modifiable = false
  vim.bo[M.buf].filetype = "springtools"

  M.setup_keymaps()
  M.refresh()

  -- Sync the selection with the real cursor so native motions (gg, G, mouse,
  -- arrows) and the custom j/k navigation always agree.
  local group = vim.api.nvim_create_augroup("SpringToolsSidebarCursor", { clear = true })
  -- Closing the sidebar window directly (:q, :close) also quits the
  -- test output panel.
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    callback = function(args)
      if tonumber(args.match) == M.win and not M._closing then
        notify_hidden(M.view)
        close_output_panel()
      end
    end,
  })
  vim.api.nvim_create_autocmd("CursorMoved", {
    group = group,
    buffer = M.buf,
    callback = function()
      if not win_is_valid() or vim.api.nvim_win_get_buf(M.win) ~= M.buf then return end
      local row = vim.api.nvim_win_get_cursor(M.win)[1]
      local idx = M.item_at_row(row)
      if idx and (idx ~= M.selected or row ~= M.selected_row) then
        M.selected = idx
        M.render()
      end
    end,
  })
end

function M.item_at_row(row)
  local rows = M.item_rows
  if not rows or #rows == 0 then return nil end
  if row < rows[1].first then return rows[1].idx end
  for _, r in ipairs(rows) do
    if row <= r.last then return r.idx end
  end
  return rows[#rows].idx
end

close_output_panel = function()
  pcall(function()
    local out = require("spring-tools.ui.output")
    out.stop_job()
    out.close()
  end)
end

function M.close()
  if M._closing then return end
  M._closing = true
  notify_hidden(M.view)
  close_output_panel()
  if win_is_valid() then
    pcall(vim.api.nvim_win_close, M.win, true)
  end
  if buf_is_valid() then
    pcall(vim.api.nvim_buf_delete, M.buf, { force = true })
  end
  M.win = nil
  M.buf = nil
  M._closing = false
end

local refresh_gen = 0

function M.schedule_refresh(delay)
  if not win_is_valid() then return end
  refresh_gen = refresh_gen + 1
  local gen = refresh_gen
  vim.defer_fn(function()
    if gen ~= refresh_gen then return end
    if win_is_valid() then M.refresh() end
  end, delay or 200)
end

-- Stable identity for one row across rebuilds (load_items creates fresh
-- item tables every refresh), used to keep the cursor/selection on the
-- same row when async scans finish or sections expand/collapse.
function M.item_identity(item)
  if not item then return nil end
  local ep = item.endpoint
  return table.concat({
    tostring(item.type),
    tostring(item.section_key or item.key or ""),
    tostring(item.project_root or (item.project and item.project.root) or ""),
    -- compose_file/dockerfile distinguish sibling rows that share a
    -- label (e.g. "docker compose up -d" under compose.yaml vs
    -- compose2.yaml); without them selection snaps to the first match.
    tostring(item.compose_file or ""),
    tostring(item.dockerfile or ""),
    tostring(item.label or ""),
    ep and (tostring(ep.method or "") .. " " .. tostring(ep.path or "")) or tostring(item.path or ""),
    item.test and tostring(item.test.class) or "",
    item.method and tostring(item.method.name) or "",
  }, "\30")
end
M._item_identity = M.item_identity

function M.refresh(force)
  if not win_is_valid() then return end
  local view = M.get_view()
  local prev_item = M.items[M.selected]
  local prev_id = M.item_identity(prev_item)
  if prev_item and prev_item.type ~= "loading" then M._last_identity = prev_id end
  -- While a loading placeholder is shown, prev_item may be nil (the
  -- numeric index points past the single row): fall back to the last
  -- real row's identity so selection survives the loading state.
  if not prev_id then prev_id = M._last_identity end
  local prev_index = M.selected
  if view and view.load_items then view:load_items(force) end
  M.items = (view and view.items) or {}
  local loading_only = #M.items == 1 and M.items[1].type == "loading"
  if not loading_only then
    -- Restore selection to the same row (by identity) when it still
    -- exists; otherwise keep the numeric index, clamped. Previously a
    -- transient 1-item loading state clamped selected to 1 and the
    -- cursor jumped to the top once real items arrived.
    local restored = nil
    if prev_id then
      for i, item in ipairs(M.items) do
        if M.item_identity(item) == prev_id then restored = i; break end
      end
    end
    if restored then
      M.selected = restored
    elseif not prev_id then
      -- First load (no previous row): jump to the active item if any.
      for i, item in ipairs(M.items) do
        if item.is_active then M.selected = i; break end
      end
    end
    -- Otherwise keep the previous numeric index (clamped below) so the
    -- cursor stays in place when the selected row disappears.
    if M.selected > #M.items then M.selected = #M.items end
    if M.selected < 1 then M.selected = #M.items > 0 and 1 or 0 end
  end
  M.render()
  M.setup_keymaps()
end

function M.render()
  if not buf_is_valid() then return end
  local view = M.get_view()
  if not view then return end

  vim.bo[M.buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(M.buf, M.ns, 0, -1)

  local lines = {}
  -- Tabs (may span multiple rows: number pills + legend)
  local tabs = M.render_tabs()
  if tabs.lines then
    for _, tl in ipairs(tabs.lines) do table.insert(lines, tl) end
  else
    table.insert(lines, tabs)
  end
  -- View header
  local sep_len = config.options.sidebar.width - 2
  local header = view.header and view:header() or { { " " .. view.title, "" } }
  for _, l in ipairs(header) do
    table.insert(lines, M.render_line(l))
  end

  local selected_row = nil
  M.item_rows = {}
  for idx, item in ipairs(M.items) do
    -- Optional thin rule separator before this item (render-only; not a
    -- selectable item, so j/k movement is unaffected).
    if item._blank_before and idx > 1 then
      table.insert(lines, { text = " " .. string.rep("─", sep_len), hl = "SpringToolsDim" })
    end
    local is_sel = idx == M.selected
    local start_row = #lines + 1
    if is_sel then selected_row = start_row end
    local rendered = view:render_item(item, is_sel, idx)
    for _, l in ipairs(rendered) do
      table.insert(lines, M.render_line(l, is_sel))
    end
    M.item_rows[#M.item_rows + 1] = {
      first = start_row,
      last = math.max(#lines, start_row),
      idx = idx,
    }
  end

  -- Build flat text lines
  local lines_flat = {}
  for _, l in ipairs(lines) do
    if l.segments then
      local text = ""
      for _, seg in ipairs(l.segments) do
        text = text .. seg[1]
      end
      table.insert(lines_flat, text)
    else
      table.insert(lines_flat, l.text)
    end
  end

  vim.api.nvim_buf_set_lines(M.buf, 0, -1, false, lines_flat)
  vim.bo[M.buf].modifiable = false

  -- Apply highlights
  for idx, l in ipairs(lines) do
    if l.segments then
      local col = 0
      for _, seg in ipairs(l.segments) do
        if seg[2] then
          vim.api.nvim_buf_set_extmark(M.buf, M.ns, idx - 1, col, {
            end_col = col + #seg[1],
            hl_group = seg[2],
            priority = 100,
          })
        end
        col = col + #seg[1]
      end
    elseif l.hl then
      vim.api.nvim_buf_add_highlight(M.buf, M.ns, l.hl, idx - 1, 0, -1)
    end
  end

  -- Keep the real cursor on the selected item so the window scrolls as the
  -- selection moves (nvim_win_set_cursor scrolls to reveal the cursor).
  M.selected_row = selected_row
  if selected_row and win_is_valid() and vim.api.nvim_win_get_buf(M.win) == M.buf then
    local max_row = vim.api.nvim_buf_line_count(M.buf)
    if selected_row > max_row then
      selected_row = max_row
      M.selected_row = max_row
    end
    local ok, cur = pcall(vim.api.nvim_win_get_cursor, M.win)
    if ok and cur[1] ~= selected_row then
      pcall(vim.api.nvim_win_set_cursor, M.win, { selected_row, 0 })
    end
  end
end

function M.render_line(l, selected)
  if type(l) == "string" then
    return { text = " " .. l, hl = nil }
  end
  if l.segments then
    return l
  end
  if type(l) == "table" then
    local text, hl = unpack(l)
    if selected and (hl == "" or hl == nil) then hl = "SpringToolsSelected" end
    return { text = " " .. text, hl = hl }
  end
  return { text = "", hl = nil }
end

function M.setup_keymaps()
  if not buf_is_valid() then return end
  local km = config.options.sidebar.keymaps

  local function bmap(key, rhs)
    vim.api.nvim_buf_set_keymap(M.buf, "n", key, rhs, {
      silent = true,
      nowait = true,
      noremap = true,
    })
  end

  bmap(km.move_down, [[:lua require('spring-tools.ui.sidebar').move_down()<CR>]])
  if km.move_down_alt then
    bmap(km.move_down_alt, [[:lua require('spring-tools.ui.sidebar').move_down()<CR>]])
  end
  bmap(km.move_up, [[:lua require('spring-tools.ui.sidebar').move_up()<CR>]])
  if km.move_up_alt then
    bmap(km.move_up_alt, [[:lua require('spring-tools.ui.sidebar').move_up()<CR>]])
  end
  bmap(km.activate, [[:lua require('spring-tools.ui.sidebar').activate()<CR>]])
  bmap(km.close, [[:lua require('spring-tools.ui.sidebar').close()<CR>]])
  bmap(km.refresh, [[:lua require('spring-tools.ui.sidebar').refresh(true)<CR>]])
  bmap(km.remove, [[:lua require('spring-tools.ui.sidebar').remove_item()<CR>]])
  bmap(km.switch_dashboard, [[:lua require('spring-tools.ui.sidebar').switch_view('dashboard')<CR>]])
  bmap(km.switch_beans, [[:lua require('spring-tools.ui.sidebar').switch_view('beans')<CR>]])
  bmap(km.switch_endpoints, [[:lua require('spring-tools.ui.sidebar').switch_view('endpoints')<CR>]])
  bmap(km.switch_tests, [[:lua require('spring-tools.ui.sidebar').switch_view('tests')<CR>]])
  bmap(km.switch_config, [[:lua require('spring-tools.ui.sidebar').switch_view('config')<CR>]])
  if km.switch_events then
    bmap(km.switch_events, [[:lua require('spring-tools.ui.sidebar').switch_view('events')<CR>]])
  end
  if km.switch_actuator then
    bmap(km.switch_actuator, [[:lua require('spring-tools.ui.sidebar').switch_view('actuator')<CR>]])
  end
  if km.switch_data then
    bmap(km.switch_data, [[:lua require('spring-tools.ui.sidebar').switch_view('data')<CR>]])
  end
  if km.switch_eureka then
    bmap(km.switch_eureka, [[:lua require('spring-tools.ui.sidebar').switch_view('eureka')<CR>]])
  end
  if km.tab_next then
    bmap(km.tab_next, [[:lua require('spring-tools.ui.sidebar').tab_next()<CR>]])
  end
  if km.tab_prev then
    bmap(km.tab_prev, [[:lua require('spring-tools.ui.sidebar').tab_prev()<CR>]])
  end
  if km.show_help then
    bmap(km.show_help, [[:lua require('spring-tools.ui.sidebar').show_help()<CR>]])
  end
  bmap(km.preview, [[:lua require('spring-tools.ui.sidebar').preview_value()<CR>]])
  if km.search then
    bmap(km.search, [[:lua require('spring-tools.search').open()<CR>]])
  end
  if km.toggle_output then
    bmap(km.toggle_output, [[:lua require('spring-tools.ui.output').toggle()<CR>]])
  end
  bmap("D", [[:lua require('spring-tools.config_diff').open()<CR>]])
  bmap("t", [[:lua require('spring-tools.ui.sidebar').test_endpoint()<CR>]])
  bmap("L", [[:lua require('spring-tools.ui.sidebar').live_sync()<CR>]])
  bmap("f", [[:lua require('spring-tools.ui.sidebar').toggle_favorite()<CR>]])
  if km.collapse_fold then
    bmap(km.collapse_fold, [[:lua require('spring-tools.ui.sidebar').collapse_parent()<CR>]])
  end
  if km.expand_fold then
    bmap(km.expand_fold, [[:lua require('spring-tools.ui.sidebar').expand_child()<CR>]])
  end
  if km.jump_fold_prev then
    bmap(km.jump_fold_prev, [[:lua require('spring-tools.ui.sidebar').jump_fold('prev')<CR>]])
  end
  if km.jump_fold_next then
    bmap(km.jump_fold_next, [[:lua require('spring-tools.ui.sidebar').jump_fold('next')<CR>]])
  end
  if km.collapse_all then
    bmap(km.collapse_all, [[:lua require('spring-tools.ui.sidebar').collapse_all()<CR>]])
  end
  if km.expand_all then
    bmap(km.expand_all, [[:lua require('spring-tools.ui.sidebar').expand_all()<CR>]])
  end
end

function M.show_help()
  if M.help_win and vim.api.nvim_win_is_valid(M.help_win) then
    pcall(vim.api.nvim_win_close, M.help_win, true)
    M.help_win = nil
    return
  end

  local lines = {
    { "", "" },
    { "  Navigation", "SpringToolsAccent" },
    { "    j/k     Move selection", "" },
    { "    h/l     Switch tabs", "" },
    { "    1-9     Jump to tab", "" },
    { "    </>     Jump foldable headers", "" },
    { "", "" },
    { "  Folds", "SpringToolsAccent" },
    { "    Enter   Toggle fold open/close", "" },
    { "    c       Collapse nearest open parent", "" },
    { "    O       Expand nearest closed child", "" },
    { "    C       Collapse all folds in view", "" },
    { "    E       Expand all folds in view", "" },
    { "", "" },
    { "  Actions", "SpringToolsAccent" },
    { "    Enter   Open nested action menu", "" },
    { "    o       Toggle output panel", "" },
    { "    /       Search all artifacts", "" },
    { "    p       Preview value (config)", "" },
    { "    d       Remove from cache", "" },
    { "    D       Config diff viewer", "" },
    { "    t       Test endpoint (curl)", "" },
    { "    L       Sync live actuator mappings", "" },
    { "    f       Toggle favorite", "" },
    { "    R       Refresh current tab", "" },
    { "    q       Close sidebar", "" },
    { "", "" },
    { "  Auto-refresh on save (BufWritePost)", "SpringToolsDim" },
    { "    auto_refresh = true  (enabled by default)", "SpringToolsDim" },
    { "", "" },
    { "  Global", "SpringToolsAccent" },
    { "    :SpringSearch  Unified fuzzy search", "" },
    { "    :SpringFavorites / :SpringRecent", "" },
    { "    :SpringProfiles / :SpringConfigMetadata", "" },
    { "", "" },
    { "  Custom Run", "SpringToolsAccent" },
    { "    Enter on stopped -> picker", "" },
    { "    Tab       Trigger / cycle completions", "" },
    { "    Ctrl+j/k  Navigate completions", "" },
    { "    Enter     Submit command", "" },
    { "    Esc / q   Close", "" },
    { "", "" },
    { "  ? / q / Esc  Close this window", "SpringToolsDim" },
    { "", "" },
  }

  local width = 46
  local height = #lines + 2
  local row = math.max(0, math.floor((vim.o.lines - height) / 2))
  local col = math.floor((vim.o.columns - width) / 2)

  M.help_buf = vim.api.nvim_create_buf(false, true)
  M.help_win = vim.api.nvim_open_win(M.help_buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "single",
    title = " Keybindings ",
    title_pos = "center",
  })

  vim.bo[M.help_buf].buftype = "nofile"
  vim.bo[M.help_buf].modifiable = true

  local flat = {}
  for _, l in ipairs(lines) do table.insert(flat, l[1]) end
  vim.api.nvim_buf_set_lines(M.help_buf, 0, -1, false, flat)

  local ns = vim.api.nvim_create_namespace("spring_tools_help")
  for i, l in ipairs(lines) do
    if l[2] and l[2] ~= "" then
      vim.api.nvim_buf_add_highlight(M.help_buf, ns, l[2], i - 1, 0, -1)
    end
  end

  vim.bo[M.help_buf].modifiable = false
  vim.bo[M.help_buf].filetype = "springtools-help"

  vim.keymap.set("n", "?", function() M.show_help() end, { buffer = M.help_buf, silent = true, nowait = true })
  vim.keymap.set("n", "q", function() M.show_help() end, { buffer = M.help_buf, silent = true, nowait = true })
  vim.keymap.set("n", "<Esc>", function() M.show_help() end, { buffer = M.help_buf, silent = true, nowait = true })
end

function M.tab_next()
  local idx = M.get_tab_index()
  local next = idx < #M.tab_order and (idx + 1) or 1
  M.switch_view(M.tab_order[next])
end

function M.tab_prev()
  local idx = M.get_tab_index()
  local prev = idx > 1 and (idx - 1) or #M.tab_order
  M.switch_view(M.tab_order[prev])
end

-- Sync M.selected from the window's real cursor row. The CursorMoved
-- autocmd normally keeps them in step, but a move whose notification
-- was missed (mouse/native motion racing a re-render, programmatic
-- cursor moves) would otherwise make Enter activate the wrong row —
-- e.g. expanding a test class toggled whatever row selection was
-- stuck on, and the following render snapped the cursor back there.
function M._sync_selected_from_cursor()
  if not win_is_valid() or vim.api.nvim_win_get_buf(M.win) ~= M.buf then return end
  local row = vim.api.nvim_win_get_cursor(M.win)[1]
  local idx = M.item_at_row(row)
  if idx then M.selected = idx end
end

function M.activate()
  M._sync_selected_from_cursor()
  local view = M.get_view()
  if view and view.on_activate then view:on_activate(M.selected) end
end

function M.remove_item()
  local view = M.get_view()
  if view and view.on_remove then view:on_remove(M.selected) end
end

function M.preview_value()
  local view = M.get_view()
  if view and view.toggle_preview then view:toggle_preview(M.selected) end
end

function M.test_endpoint()
  local view = M.get_view()
  if view and view.test_endpoint then view:test_endpoint(M.selected) end
end

function M.live_sync()
  local view = M.get_view()
  if view and view.live_sync then view:live_sync(M.selected) end
end

function M.toggle_favorite()
  require("spring-tools.favorites").toggle_selected()
end

local function is_foldable(item)
  if not item then return false end
  if not (item.section_key or item.key) then return false end
  local t = item.type
  return t == "header" or t == "section_header" or t == "project_header" or t == "parent_header"
      or t == "project" or t == "docker"
      or t == "file_section" or t == "section" or t == "class" or t == "run_header" or t == "common_header"
end

local function do_fold_action(direction)
  if direction == "collapse" then
    local item = M.items[M.selected]
    if item and is_foldable(item) and not item.collapsed then
      local view = M.get_view()
      if view and view.on_activate then view:on_activate(M.selected) end
      return
    end
    for i = M.selected - 1, 1, -1 do
      local item = M.items[i]
      if item and is_foldable(item) then
        if not item.collapsed then
          local view = M.get_view()
          if view and view.on_activate then
            M.selected = i
            view:on_activate(i)
          end
          return
        end
      end
    end
  else
    for _, offset in ipairs({ 0, 1, -1 }) do
      local dir = offset
      if offset == 0 then
        local item = M.items[M.selected]
        if item and is_foldable(item) and item.collapsed then
          local view = M.get_view()
          if view and view.on_activate then view:on_activate(M.selected) end
          return
        end
      else
        local i = M.selected + dir
        while i >= 1 and i <= #M.items do
          local item = M.items[i]
          if item and is_foldable(item) then
            if item.collapsed then
              local view = M.get_view()
              if view and view.on_activate then
                M.selected = i
                view:on_activate(i)
              end
              return
            end
          end
          i = i + dir
        end
      end
    end
  end
end

function M.collapse_parent()
  local now = vim.fn.reltimefloat(vim.fn.reltime())
  if M._last_fold_action and now - M._last_fold_action < 0.15 then return end
  M._last_fold_action = now
  do_fold_action("collapse")
end

function M.expand_child()
  local now = vim.fn.reltimefloat(vim.fn.reltime())
  if M._last_fold_action and now - M._last_fold_action < 0.15 then return end
  M._last_fold_action = now
  do_fold_action("expand")
end

function M.collapse_all()
  local view = M.get_view()
  if view and view.fold_all then view:fold_all(false) end
end

function M.expand_all()
  local view = M.get_view()
  if view and view.fold_all then view:fold_all(true) end
end

function M.jump_fold(dir)
  local step = dir == "next" and 1 or -1
  local start = M.selected + step
  local i = start
  while i >= 1 and i <= #M.items do
    local item = M.items[i]
    if item and (item.type == "project_header" or item.type == "parent_header" or item.type == "header" or item.type == "section_header") then
      M.selected = i
      M.render()
      return
    end
    i = i + step
  end
end

function M.move_down()
  if M.selected < #M.items then
    M.selected = M.selected + 1
    M.render()
  end
end

function M.move_up()
  if M.selected > 1 then
    M.selected = M.selected - 1
    M.render()
  end
end

function M.get_selected()
  if #M.items == 0 then return nil end
  return M.items[M.selected]
end

function M.open_in_main(file, line)
  if not file then return end
  pcall(function() require("spring-tools.favorites").record_selected() end)
  if not win_is_valid() then
    vim.cmd("edit " .. file)
    if line then vim.api.nvim_win_set_cursor(0, { line, 0 }); vim.cmd("normal! zz") end
    return
  end

  local target_win = nil
  local sidebar_row = nil
  pcall(function() sidebar_row = select(1, vim.api.nvim_win_get_position(M.win)) end)

  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if win ~= M.win and vim.api.nvim_win_is_valid(win) then
      local ok, pos = pcall(vim.api.nvim_win_get_position, win)
      if ok and sidebar_row and pos[1] == sidebar_row then
        target_win = win
        break
      end
    end
  end

  if not target_win then
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= M.win and vim.api.nvim_win_is_valid(win) then
        target_win = win
        break
      end
    end
  end

  if target_win then
    vim.api.nvim_set_current_win(target_win)
    vim.cmd("edit " .. file)
    if line then
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd("normal! zz")
    end
  else
    vim.api.nvim_set_current_win(M.win)
    vim.cmd("vsplit")
    vim.cmd("edit " .. file)
    if line then
      vim.api.nvim_win_set_cursor(0, { line, 0 })
      vim.cmd("normal! zz")
    end
  end
end

vim.api.nvim_create_autocmd("VimResized", {
  group = vim.api.nvim_create_augroup("SpringToolsSidebar", { clear = true }),
  callback = function()
    if win_is_valid() then
  vim.api.nvim_win_set_width(M.win, config.options.sidebar.width)
    end
  end,
})

return M

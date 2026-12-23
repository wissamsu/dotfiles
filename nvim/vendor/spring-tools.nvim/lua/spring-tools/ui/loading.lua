-- Visible loading indicator for async work. Usage:
--   local lh = require("spring-tools.ui.loading").start("Fetching Kafka lag…")
--   utils.job_start(cmd, { on_exit = function() lh.stop() end })
-- A small spinner floats bottom-right; it never takes focus, and stop()
-- is idempotent. Only one indicator is shown at a time (start() replaces
-- the text of a running one and keeps the original handle valid).
local M = {}

local frames = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local cur = nil -- { buf, win, timer, text, stopped }

local function close_cur()
  if not cur then return end
  local c = cur
  cur = nil
  c.stopped = true
  if c.timer then pcall(function() c.timer:stop(); c.timer:close() end) end
  if c.win and vim.api.nvim_win_is_valid(c.win) then
    pcall(vim.api.nvim_win_close, c.win, true)
  end
  if c.buf and vim.api.nvim_buf_is_valid(c.buf) then
    pcall(vim.api.nvim_buf_delete, c.buf, { force = true })
  end
end

local function render(text, frame)
  if not cur or not vim.api.nvim_buf_is_valid(cur.buf) then return end
  local line = frame .. " " .. text
  pcall(vim.api.nvim_buf_set_lines, cur.buf, 0, -1, false, { line })
  if cur.win and vim.api.nvim_win_is_valid(cur.win) then
    local w = math.min(math.max(#line + 2, 20), math.floor(vim.o.columns * 0.6))
    pcall(vim.api.nvim_win_set_config, cur.win, {
      relative = "editor", anchor = "SE",
      row = vim.o.lines - 2, col = vim.o.columns - 1, width = w, height = 1,
    })
  end
end

function M.start(text)
  text = text or "Loading…"
  if cur and not cur.stopped then
    cur.text = text
    cur.frame = (cur.frame or 1)
    render(text, frames[cur.frame])
    local handle = { _held = cur }
    function handle.stop() if not handle._done then handle._done = true; M.stop() end end
    function handle.set(t)
      if cur then cur.text = t; render(t, frames[cur.frame or 1]) end
    end
    return handle
  end
  close_cur()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = "nofile"
  vim.bo[buf].modifiable = true
  local line = frames[1] .. " " .. text
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { line })
  local width = math.min(math.max(#line + 2, 20), math.floor(vim.o.columns * 0.6))
  local ok, win = pcall(vim.api.nvim_open_win, buf, false, {
    relative = "editor", anchor = "SE",
    row = vim.o.lines - 2, col = vim.o.columns - 1,
    width = width, height = 1, style = "minimal", focusable = false, zindex = 200,
  })
  if not ok then
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
    vim.notify("[spring-tools] " .. text, vim.log.levels.INFO)
    local done = false
    return { stop = function() done = true end, set = function() end, is_mock = function() return done end }
  end
  cur = { buf = buf, win = win, text = text, frame = 1, stopped = false }
  local timer = vim.uv.new_timer()
  cur.timer = timer
  if timer then
    timer:start(90, 90, function()
      vim.schedule(function()
        if not cur or cur.stopped then return end
        cur.frame = (cur.frame % #frames) + 1
        render(cur.text, frames[cur.frame])
      end)
    end)
  end
  local handle = { _held = cur }
  function handle.stop() if not handle._done then handle._done = true; M.stop() end end
  function handle.set(t)
    if cur then cur.text = t; render(t, frames[cur.frame or 1]) end
  end
  return handle
end

function M.stop()
  close_cur()
end

function M.active()
  return cur ~= nil and not cur.stopped
end

return M

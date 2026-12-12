local eureka = require("spring-tools.eureka")
local config = require("spring-tools.config")
local project = require("spring-tools.project")
local sidebar = require("spring-tools.ui.sidebar")
local utils = require("spring-tools.utils")
local ui = require("spring-tools.ui")
local sections = require("spring-tools.ui.sections").new("eureka")

local M = {}
M.title = "Eureka"
M.items = {}
M.apps = nil
M.error = nil
M._gen = 0

local function poll_seconds()
  local p = config.options.eureka and config.options.eureka.poll_seconds
  if type(p) == "number" then return p end
  return 1
end

local function status_hl(status)
  if status == "UP" then return "SpringToolsRunning" end
  if status == "DOWN" or status == "OUT_OF_SERVICE" then return "SpringToolsError" end
  return "SpringToolsLogWarn"
end

function M.header()
  local n_apps, n_inst, n_up = 0, 0, 0
  for _, app in ipairs(M.apps or {}) do
    n_apps = n_apps + 1
    for _, inst in ipairs(app.instances or {}) do
      n_inst = n_inst + 1
      if inst.status == "UP" then n_up = n_up + 1 end
    end
  end
  local status = M.error and "unreachable" or (M.loading and "loading…" or (M.apps and "ok" or "not fetched — press R"))
  return {
    { "Eureka Discovery", "SpringToolsHeader" },
    { segments = {
      { "   server: ", "SpringToolsDim" },
      { eureka.redact(eureka.server_url()) .. "   ", "SpringToolsDim" },
      { n_up .. "/" .. n_inst .. " UP  ", "SpringToolsRunning" },
      { n_apps .. " apps   ", "SpringToolsDim" },
      { "(" .. status .. ")", status_hl(status == "ok" and "UP" or status == "unreachable" and "DOWN" or "?") },
      { poll_seconds() > 0 and ("  ↻ " .. tostring(poll_seconds()) .. "s") or "", "SpringToolsDim" },
    } },
  }
end

--- Diff new apps against previous instance statuses ({id=status}).
--- Returns { messages = {...}, next = new_map }. Instances disappearing
--- count as DOWN. Pure — also used by tests.
local function diff_instances(prev, apps)
  local next_map, messages = {}, {}
  local present = {}
  for _, app in ipairs(apps or {}) do
    for _, inst in ipairs(app.instances or {}) do
      local id = tostring(inst.id or (inst.host or "?"))
      next_map[id] = inst.status
      present[id] = true
      if prev and prev[id] ~= nil and prev[id] ~= inst.status then
        messages[#messages + 1] = id .. ": " .. tostring(prev[id]) .. " → " .. tostring(inst.status)
      end
    end
  end
  if prev then
    for id, st in pairs(prev) do
      if not present[id] then
        messages[#messages + 1] = id .. ": " .. tostring(st) .. " → DOWN (unregistered)"
      end
    end
  end
  table.sort(messages)
  return messages, next_map
end
M._diff_instances = diff_instances

function M.refresh()
  M._gen = M._gen + 1
  local gen = M._gen
  M.loading = true
  eureka.fetch_apps(function(apps, err)
    if gen ~= M._gen then return end
    M.loading = false
    if apps then
      local messages, next_map = diff_instances(M._prev_instances, apps)
      for _, msg in ipairs(messages) do
        local lvl = msg:find("→ DOWN", 1, true) and vim.log.levels.ERROR or vim.log.levels.INFO
        if msg:find("→ UP", 1, true) then lvl = vim.log.levels.INFO end
        utils.notify("[eureka] " .. msg, lvl)
      end
      M._prev_instances = next_map
    end
    M.apps, M.error = apps, err
    if sidebar.win and sidebar.view == "eureka" then sidebar.refresh() end
  end)
end

local function show_lines(title, lines)
  local buf, _ = ui.create_float_win({ width = 100, height = 30, title = " " .. title .. " " })
  ui.set_lines(buf, lines)
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
  return buf
end

local function instance_lines(inst)
  local lines = {
    "Instance: " .. tostring(inst.id or "?"),
    "  app:        " .. tostring(inst.app or "?"),
    "  status:     " .. tostring(inst.status or "?"),
    "  host:       " .. tostring(inst.host or "?"),
    "  ip:         " .. tostring(inst.ip or "?"),
    "  port:       " .. tostring(inst.port or "?"),
    "  vip:        " .. tostring(inst.vip or "?"),
    "  home:       " .. tostring(inst.home or "?"),
    "  health:     " .. tostring(inst.health or "?"),
    "  statusPage: " .. tostring(inst.status_page or "?"),
  }
  local lease = inst.lease
  if type(lease) == "table" then
    lines[#lines + 1] = "  lease:      renewalInterval=" .. tostring(lease.renewalIntervalInSecs or "?")
      .. "s duration=" .. tostring(lease.durationInSecs or "?") .. "s"
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = "  [Enter] open in Actuator tab (matching project)   [o] open home page   [q] close"
  return lines
end

function M:load_items()
  M.items = {}

  if M.error then
    M.items[#M.items + 1] = { type = "section_header", section_key = "error", label = "Eureka server", collapsed = false }
    M.items[#M.items + 1] = { type = "error", label = "  ! " .. tostring(M.error):sub(1, 60) }
    M.items[#M.items + 1] = { type = "action", action = "refresh", label = "  ↻ Refresh" }
    return
  end

  for _, app in ipairs(M.apps or {}) do
    local key = "app:" .. tostring(app.name)
    local collapsed = sections:is_collapsed(key)
    local n_up = 0
    for _, inst in ipairs(app.instances or {}) do
      if inst.status == "UP" then n_up = n_up + 1 end
    end
    M.items[#M.items + 1] = {
      type = "section_header", section_key = key,
      label = tostring(app.name) .. "  (" .. #app.instances .. ")", collapsed = collapsed,
      up = n_up, total = #app.instances,
    }
    if not collapsed then
      for _, inst in ipairs(app.instances or {}) do
        M.items[#M.items + 1] = { type = "instance", instance = inst, app = app.name }
      end
    end
  end

  local actions_key = "actions"
  local act_collapsed = sections:is_collapsed(actions_key)
  M.items[#M.items + 1] = { type = "section_header", section_key = actions_key, label = "Actions", collapsed = act_collapsed }
  if not act_collapsed then
    M.items[#M.items + 1] = { type = "action", action = "refresh", label = "  ↻ Refresh" }
  end
end

function M:render_item(item, selected)
  local sel = selected and "SpringToolsSelected" or nil
  local function seg(text, hl) return { text, sel or hl or "" } end

  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    if item.up ~= nil then
      return { { segments = {
        seg("   " .. icon .. " " .. item.label .. "  ", "SpringToolsSectionHeader"),
        seg(tostring(item.up) .. "/" .. tostring(item.total) .. " UP", status_hl(item.up == item.total and "UP" or item.up == 0 and "DOWN" or "?")),
      } } }
    end
    return { seg("  " .. icon .. " " .. item.label, "SpringToolsSectionHeader") }
  end

  if item.type == "error" then
    local msg = (item.label or ""):gsub("^%s*%!%s*", "")
    return { { segments = { seg("     ! ", "SpringToolsError"), seg(msg, "SpringToolsDim") } } }
  end

  if item.type == "instance" and item.instance then
    local inst = item.instance
    local where = tostring(inst.host or "?")
    if inst.port then where = where .. ":" .. tostring(inst.port) end
    return { { segments = {
      seg("     ", ""),
      seg("● ", status_hl(inst.status)),
      seg(tostring(inst.id or inst.host or "?") .. "  ", "SpringToolsBeanName"),
      seg(tostring(inst.status or "?"), status_hl(inst.status)),
      seg("  " .. where, "SpringToolsDim"),
    } } }
  end

  if item.type == "action" then
    local icon, rest = (item.label or ""):gsub("^%s+", ""):match("^(%S+)%s+(.+)$")
    if icon then
      return { { segments = { seg("     ", ""), seg(icon .. " ", "SpringToolsAccent"), seg(rest, "") } } }
    end
  end

  return { seg("    " .. ((item.label or ""):gsub("^%s+", "")), "") }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "section_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  if item.type == "action" and item.action == "refresh" then
    M.refresh()
    return
  end
  if item.type == "instance" and item.instance then
    local inst = item.instance
    local buf = show_lines(tostring(inst.app or item.app or "instance"), instance_lines(inst))
    local close_float = function()
      local wins = vim.fn.win_findbuf(buf)
      for _, w in ipairs(wins) do pcall(vim.api.nvim_win_close, w, true) end
      if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    end
    vim.keymap.set("n", "o", function()
      if inst.home and vim.ui.open then pcall(vim.ui.open, inst.home) end
    end, { buffer = buf, silent = true, nowait = true })
    local jump_actuator = function()
      local proj = eureka.match_project(inst.app or item.app, inst.home)
      close_float()
      if not proj then
        utils.notify("No workspace project matches " .. tostring(inst.app or item.app), vim.log.levels.WARN)
        return
      end
      -- Use the instance's own reported address (works for Docker/containers
      -- where the local port guess would be wrong).
      if inst.home then
        local base = tostring(inst.home):gsub("/index%.html$", ""):gsub("/+$", "")
        require("spring-tools.actuator_live").set_base_override(proj.root, base)
        utils.notify("Actuator base for " .. tostring(proj.name) .. " -> " .. base)
      end
      project.set_active_project(proj)
      sidebar.switch_view("actuator")
      require("spring-tools.ui.views.actuator").refresh_all()
    end
    vim.keymap.set("n", "a", jump_actuator, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set("n", "<CR>", jump_actuator, { buffer = buf, silent = true, nowait = true })
  end
end

function M:fold_all(open)
  if open then sections._expand_all = true; sidebar.refresh(); vim.defer_fn(function() sections._expand_all = false end, 50)
  else sections:collapse_all(); sidebar.refresh() end
end

-- Auto-poll while visible: eureka.poll_seconds (default 1, 0 = off),
-- mirroring the Actuator view. Ticks skip while a fetch is in flight;
-- stopped via on_hide (sidebar switch/close).
M._poll_seconds = poll_seconds

function M._stop_poll()
  if M._poll_timer then
    pcall(function() M._poll_timer:stop(); M._poll_timer:close() end)
    M._poll_timer = nil
  end
end

function M._start_poll()
  M._stop_poll()
  local secs = poll_seconds()
  if secs <= 0 then return end
  local timer = vim.uv.new_timer()
  if not timer then return end
  M._poll_timer = timer
  timer:start(math.floor(secs * 1000), math.floor(secs * 1000), function()
    vim.schedule(function()
      if sidebar.win and sidebar.view == "eureka" and not M.loading then
        M.refresh()
      end
    end)
  end)
end

function M:on_hide()
  M._stop_poll()
end

-- First-open fetch, like the Actuator view.
local orig_load = M.load_items
function M:load_items()
  if not M._fetched then
    M._fetched = true
    vim.schedule(function() M.refresh() end)
  end
  if not M._poll_timer then M._start_poll() end
  return orig_load(self)
end

return M

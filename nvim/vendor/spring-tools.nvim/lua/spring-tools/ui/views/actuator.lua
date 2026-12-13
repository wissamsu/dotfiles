local live = require("spring-tools.actuator_live")
local config = require("spring-tools.config")
local project = require("spring-tools.project")
local sidebar = require("spring-tools.ui.sidebar")
local utils = require("spring-tools.utils")
local ui = require("spring-tools.ui")
local sections = require("spring-tools.ui.sections").new("actuator")

local M = {}
M.title = "Actuator (Live)"
M.items = {}
M.data = {}
M.errors = {}
M._gen = 0

local function root()
  local proj = project.get_active_project()
  return proj and proj.root or vim.fn.getcwd()
end

--- Leaf workspace projects to query. In multi-project mode (opened from an
--- aggregator/microservices root) every non-virtual project that is not an
--- ancestor of another project is queried on its own port; the aggregator
--- parent itself serves no actuator. Single-project mode: active project.
local function workspace_roots()
  if project.is_multi_project() then
    local projs = {}
    for _, p in ipairs(project.get_workspace_projects()) do
      if not p.is_virtual then projs[#projs + 1] = { root = p.root, name = p.name } end
    end
    local leaves = {}
    for _, a in ipairs(projs) do
      local is_ancestor = false
      for _, b in ipairs(projs) do
        if a.root ~= b.root and b.root:sub(1, #a.root + 1) == a.root .. "/" then
          is_ancestor = true
          break
        end
      end
      if not is_ancestor then leaves[#leaves + 1] = a end
    end
    if #leaves > 0 then return leaves end
  end
  local r = root()
  return { { root = r, name = vim.fn.fnamemodify(r, ":t") } }
end

local function is_multi()
  return #workspace_roots() > 1
end

local function poll_seconds()
  local p = config.options.actuator and config.options.actuator.poll_seconds
  if type(p) == "number" then return p end
  return 2
end

--- Best-known display status for a slot: actuator health status when
--- reachable; otherwise derived from the health error — an HTTP response
--- (401/403/404…) proves the process is responding on the right port/path
--- ("401"), connection-refused means DOWN. No security change needed just
--- to tell running services from stopped ones.
local function display_status(slot)
  if not slot then return nil end
  local st = slot.data and slot.data.health and slot.data.health.status
  if st then return st end
  local err = tostring((slot.errors and slot.errors.health) or "")
  local code = err:match("^HTTP (%d+)")
  if code then return code end
  if err:find("curl exited 7", 1, true) then return "DOWN" end
  return nil
end
M._display_status = display_status

--- Record a slot's new display status; returns a notification message
--- when it changed since the previous fetch (first sighting: baseline,
--- no message). Stored on slot._prev_status.
local function note_status(slot, new_status)
  if not slot or not new_status then return nil end
  local old = slot._prev_status
  slot._prev_status = new_status
  if old ~= nil and old ~= new_status then
    return tostring(slot.name or slot.root or "service") .. ": " .. old .. " → " .. new_status
  end
  return nil
end
M._note_status = note_status

local function status_hl(status)
  if status == "UP" then return "SpringToolsRunning" end
  if status == "DOWN" or status == "OUT_OF_SERVICE" then return "SpringToolsError" end
  return "SpringToolsLogWarn"
end

function M.header()
  if is_multi() then
    local up, down, auth, unknown = 0, 0, 0, 0
    for _, info in ipairs(workspace_roots()) do
      local slot = M._by_root and M._by_root[info.root]
      local st = display_status(slot)
      if st == "UP" then up = up + 1
      elseif st == "DOWN" or st == "OUT_OF_SERVICE" then down = down + 1
      elseif st == "401" or st == "403" then auth = auth + 1
      else unknown = unknown + 1 end
    end
    local status = M.loading and "loading…" or "not fetched — press R"
    return {
      { "Actuator Live", "SpringToolsHeader" },
      { segments = {
        { "   health: ", "SpringToolsDim" },
        { up .. " UP   ", "SpringToolsRunning" },
        { down .. " DOWN   ", "SpringToolsError" },
        { auth .. " auth   ", "SpringToolsLogWarn" },
        { unknown .. " unknown   ", "SpringToolsLogWarn" },
        { "(" .. status .. ")", "SpringToolsDim" },
        { poll_seconds() > 0 and ("  ↻ " .. tostring(poll_seconds()) .. "s") or "", "SpringToolsDim" },
      } },
    }
  end
  local h = M.data.health
  local status = display_status({ data = M.data, errors = M.errors })
    or (M.loading and "loading…" or "not fetched — press R")
  return {
    { "Actuator Live", "SpringToolsHeader" },
    { segments = {
      { "   health: ", "SpringToolsDim" },
      { tostring(status) .. "   ", status_hl(status) },
      { "base: " .. live.base_url(root()), "SpringToolsDim" },
      { poll_seconds() > 0 and ("   ↻ " .. tostring(poll_seconds()) .. "s") or "", "SpringToolsDim" },
    } },
  }
end

local function show_lines(title, lines)
  local buf, _ = ui.create_float_win({ width = 100, height = 30, title = " " .. title .. " ", fullscreen = true })
  ui.set_lines(buf, lines)
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
end

local function metric_sparkline(values)
  if not values or #values == 0 then return "" end
  local blocks = { "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
  local minv, maxv = math.huge, -math.huge
  for _, v in ipairs(values) do
    local n = tonumber(v)
    if n then minv = math.min(minv, n); maxv = math.max(maxv, n) end
  end
  local out = {}
  for _, v in ipairs(values) do
    local n = tonumber(v)
    if n then
      local idx = maxv == minv and 1 or math.floor((n - minv) / (maxv - minv) * 7) + 1
      out[#out + 1] = blocks[idx]
    end
  end
  return table.concat(out)
end
M._metric_sparkline = metric_sparkline

--- Fetch all sections for one project root into its slot. `finish` runs
--- when this root's requests have all completed.
local function fetch_root(r, slot, gen, finish)
  local pending = 0
  local function done(key)
    pending = pending + 1
    return function(result, err)
      if gen ~= M._gen then return end
      slot.errors[key] = err
      slot.data[key] = result
      pending = pending - 1
      if pending <= 0 and finish then finish() end
      if sidebar.win and sidebar.view == "actuator" then sidebar.refresh() end
    end
  end
  live.health(r, nil, function(status, details, components)
    if gen ~= M._gen then return end
    slot.data.health = { status = status, details = details, components = components }
    -- On failure live.health passes (nil, err); on success without details
    -- (show-details off) status is set and components nil — not an error.
    slot.errors.health = (status == nil) and tostring(details) or nil
    local msg = note_status(slot, display_status(slot))
    if msg then
      local st = slot._prev_status
      local lvl = st == "UP" and vim.log.levels.INFO
        or (st == "DOWN" or st == "OUT_OF_SERVICE") and vim.log.levels.ERROR
        or vim.log.levels.WARN
      utils.notify("[actuator] " .. msg, lvl)
    end
    pending = pending - 1
    if pending <= 0 and finish then finish() end
    if sidebar.win and sidebar.view == "actuator" then sidebar.refresh() end
  end)
  pending = pending + 1
  live.beans(r, done("beans"))
  live.conditions(r, done("conditions"))
  live.env(r, function(rows, err) done("env")(rows, err) end)
  live.configprops(r, done("configprops"))
  live.loggers(r, function(rows, err) done("loggers")(rows, err) end)
  live.metrics(r, done("metrics"))
  live.caches(r, done("caches"))
  live.gateway_routes(r, done("gateway"))
  live.scheduledtasks(r, done("scheduled"))
end

--- Refetch live data. With `only_root`, only that project is refetched
--- (used after per-service actions like logger/clear-cache); without,
--- every workspace root is refetched (all leaf services in multi mode).
function M.refresh_all(only_root)
  if type(only_root) ~= "string" then only_root = nil end
  M._gen = M._gen + 1
  local gen = M._gen
  local roots = workspace_roots()
  M._roots = roots
  M._by_root = M._by_root or {}
  local targets = {}
  for _, info in ipairs(roots) do
    if not only_root or info.root == only_root then targets[#targets + 1] = info end
  end
  if #targets == 0 and only_root then targets = { { root = only_root, name = vim.fn.fnamemodify(only_root, ":t") } } end
  M.loading = true
  local remaining = #targets
  for _, info in ipairs(targets) do
    local slot = M._by_root[info.root]
    if not slot then
      slot = { root = info.root, name = info.name, data = {}, errors = {} }
      M._by_root[info.root] = slot
    end
    if #roots == 1 and #targets == 1 then
      M.data, M.errors = slot.data, slot.errors
    end
    fetch_root(info.root, slot, gen, function()
      remaining = remaining - 1
      if remaining <= 0 then M.loading = false end
    end)
  end
  if #targets == 0 then M.loading = false end
end

-- ctx: { errors=, suffix=, level=, project_root= } for multi-project mode.
local function section(items, key, label, entries, extra, ctx)
  ctx = ctx or {}
  local skey = key .. (ctx.suffix or "")
  local collapsed = sections:is_collapsed(skey)
  local header = { type = "section_header", section_key = skey, label = label, collapsed = collapsed,
    _indent = ctx.level or 0, project_root = ctx.project_root }
  if extra then for k, v in pairs(extra) do header[k] = v end end
  items[#items + 1] = header
  if collapsed then return end
  local errs = ctx.errors or M.errors
  if errs[key] then
    items[#items + 1] = { type = "error", label = "  ! " .. tostring(errs[key]):sub(1, 44),
      _indent = ctx.level or 0, project_root = ctx.project_root }
    return
  end
  for _, e in ipairs(entries or {}) do
    e._section = skey
    e._indent = ctx.level or 0
    e.project_root = ctx.project_root
    items[#items + 1] = e
  end
end

local function build_project_items(slot, proj_root, level, suffix)
  local d = slot.data or {}
  local ctx = { errors = slot.errors or {}, suffix = suffix, level = level, project_root = proj_root }

  -- Health components
  local hentries = {}
  local health_pad = 0
  if d.health and d.health.components then
    for _, c in ipairs(d.health.components) do
      health_pad = math.max(health_pad, #tostring(c.name))
    end
    for _, c in ipairs(d.health.components) do
      hentries[#hentries + 1] = { type = "health", label = "  " .. c.name .. "  " .. c.status, component = c, _pad = health_pad }
    end
  end
  local health_status = display_status(slot) or "?"
  section(M.items, "health", "Health: " .. health_status, hentries,
    { status = health_status, count = #hentries }, ctx)

  -- Beans (live) + static/live diff
  local bentries = {}
  local live_names = {}
  for _, b in ipairs(d.beans or {}) do
    live_names[b.name] = true
    bentries[#bentries + 1] = { type = "live_bean", label = "  " .. b.name .. (b.scope and (" (" .. b.scope .. ")") or ""), bean = b }
  end
  section(M.items, "beans", "Beans (live)  (" .. #bentries .. ")", bentries, nil, ctx)
  do
    local ok, beans_mod = pcall(require, "spring-tools.beans")
    if ok and d.beans then
      -- Static scan reads every Java file; cache names 30s per root so
      -- section expands/poll re-renders don't repeat it every load.
      local cache = M._diff_cache
      if not cache or cache.root ~= proj_root or os.time() - cache.time > 30 then
        pcall(beans_mod.build_index, proj_root)
        local names = {}
        for _, b in ipairs(beans_mod.beans or {}) do if b.type ~= "beans" then names[b.name] = true end end
        cache = { root = proj_root, time = os.time(), names = names }
        M._diff_cache = cache
      end
      local static_names = cache.names
      local only_live, only_static = {}, {}
      for n in pairs(live_names) do if not static_names[n] then only_live[#only_live + 1] = n end end
      for n in pairs(static_names) do if not live_names[n] then only_static[#only_static + 1] = n end end
      table.sort(only_live); table.sort(only_static)
      local diff = {}
      for _, n in ipairs(only_live) do diff[#diff + 1] = { type = "bean_diff", label = "  only live: " .. n } end
      for _, n in ipairs(only_static) do diff[#diff + 1] = { type = "bean_diff", label = "  only static: " .. n } end
      if #diff > 0 then section(M.items, "beans_diff", "Beans static↔live diff  (" .. #diff .. ")", diff, nil, ctx) end
    end
  end

  -- Conditions
  local centries = {}
  if d.conditions then
    for _, c in ipairs(d.conditions.negative or {}) do
      centries[#centries + 1] = { type = "condition_neg", label = "  ✗ " .. c.bean, cond = c }
    end
    for _, c in ipairs(d.conditions.positive or {}) do
      centries[#centries + 1] = { type = "condition_pos", label = "  ✓ " .. c.bean, cond = c }
    end
  end
  section(M.items, "conditions", "Conditions (why beans exist/don't)  (" .. #centries .. ")", centries, nil, ctx)

  local function kv_section(key, label, rows)
    local entries = {}
    for _, r in ipairs(rows or {}) do
      entries[#entries + 1] = { type = key .. "_row", label = "  " .. r.key .. " = " .. tostring(r.value), row = r }
    end
    section(M.items, key, label .. "  (" .. #entries .. ")", entries, nil, ctx)
  end
  kv_section("env", "Environment", d.env)
  kv_section("configprops", "Config Properties (live)", d.configprops)

  local lentries = {}
  for _, l in ipairs(d.loggers or {}) do
    lentries[#lentries + 1] = { type = "logger", label = "  " .. l.name .. "  " .. tostring(l.effective or "?") .. (l.configured and (" (cfg " .. l.configured .. ")") or ""), logger = l }
  end
  section(M.items, "loggers", "Loggers  (" .. #lentries .. ")", lentries, nil, ctx)

  local mentries = {}
  for _, n in ipairs(d.metrics or {}) do
    mentries[#mentries + 1] = { type = "metric", label = "  " .. n, name = n }
  end
  section(M.items, "metrics", "Metrics  (" .. #mentries .. ")", mentries, nil, ctx)

  local cent = {}
  for _, c in ipairs(d.caches or {}) do
    cent[#cent + 1] = { type = "cache", label = "  " .. c.name .. (c.target and ("  " .. tostring(c.target)) or ""), cache = c }
  end
  section(M.items, "caches", "Caches  (" .. #cent .. ")", cent, nil, ctx)

  local gentries = {}
  for _, g in ipairs(d.gateway or {}) do
    gentries[#gentries + 1] = { type = "gateway_route", label = "  " .. tostring(g.id) .. " -> " .. tostring(g.uri), route = g }
  end
  section(M.items, "gateway", "Gateway Routes  (" .. #gentries .. ")", gentries, nil, ctx)

  local sentries = {}
  for _, s in ipairs(d.scheduled or {}) do
    sentries[#sentries + 1] = { type = "scheduled_live", label = "  [" .. tostring(s.kind) .. "] " .. tostring(s.target) .. (s.expression and ("  " .. tostring(s.expression)) or "") }
  end
  section(M.items, "scheduled", "Scheduled Tasks (live)  (" .. #sentries .. ")", sentries, nil, ctx)

  local actions = {
    { type = "action", label = "  ↻ Refresh all sections", action = "refresh" },
    { type = "action", label = "  ▦ Thread dump", action = "threaddump" },
    { type = "action", label = "  ⬇ Heap dump (download)…", action = "heapdump" },
    { type = "action", label = "  ⏱ Startup timeline", action = "threaddump_startup" },
  }
  section(M.items, "actions", "Actions", actions, nil, ctx)
end

function M:load_items()
  M.items = {}
  local roots = workspace_roots()
  M._roots = roots
  if #roots > 1 then
    M._by_root = M._by_root or {}
    for _, info in ipairs(roots) do
      local slot = M._by_root[info.root]
        or { root = info.root, name = info.name, data = {}, errors = {} }
      M._by_root[info.root] = slot
      -- Expand project headers by default (once) so services are visible
      -- without drilling through every header; sections stay collapsed.
      local psk = "proj:" .. info.root
      if sections.collapsed[psk] == nil then sections.collapsed[psk] = false end
      local collapsed = sections:is_collapsed(psk)
      M.items[#M.items + 1] = {
        type = "project_header", section_key = psk, label = info.name,
        project_root = info.root, collapsed = collapsed, _indent = 0,
        status = display_status(slot),
        base = live.base_url(info.root),
      }
      if not collapsed then
        build_project_items(slot, info.root, 1, ":" .. info.root)
      end
    end
    return
  end
  local info = roots[1]
  build_project_items({ data = M.data, errors = M.errors }, info.root, 0, "")
end

local function level_hl(level)
  return ({
    ERROR = "SpringToolsLogError", WARN = "SpringToolsLogWarn", INFO = "SpringToolsLogInfo",
    DEBUG = "SpringToolsLogDebug", TRACE = "SpringToolsLogTrace",
  })[level] or "SpringToolsDim"
end

function M:render_item(item, selected)
  local sel = selected and "SpringToolsSelected" or nil
  local function seg(text, hl) return { text, sel or hl or "" } end
  -- Segment lines don't get the sidebar's automatic leading space (single-
  -- segment lines do), so pad one extra space to align with other views.
  local lvl = item._indent or 0
  local indent = string.rep(" ", 5 + 2 * lvl)

  if item.type == "project_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local out = { seg("   " .. icon .. " " .. tostring(item.label), "SpringToolsProjectHeader") }
    if item.status then out[#out + 1] = seg("  " .. tostring(item.status), status_hl(item.status)) end
    if item.base then out[#out + 1] = seg("  " .. tostring(item.base), "SpringToolsDim") end
    return { { segments = out } }
  end

  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    if item.section_key and item.section_key:sub(1, 6) == "health" and item.status then
      local out = {
        seg("   " .. string.rep("  ", lvl) .. icon .. " Health: ", "SpringToolsSectionHeader"),
        seg(tostring(item.status), status_hl(item.status)),
      }
      if item.count and item.count > 0 then
        out[#out + 1] = seg("  (" .. tostring(item.count) .. ")", "SpringToolsDim")
      end
      return { { segments = out } }
    end
    return { seg(string.rep("  ", lvl + 1) .. icon .. " " .. item.label, "SpringToolsSectionHeader") }
  end

  if item.type == "error" then
    local msg = (item.label or ""):gsub("^%s*%!%s*", "")
    return { { segments = { seg(indent .. "! ", "SpringToolsError"), seg(msg, "SpringToolsDim") } } }
  end

  if item.type == "health" and item.component then
    local c = item.component
    local name = string.format("%-" .. tostring(item._pad or M._health_pad or #tostring(c.name)) .. "s", tostring(c.name))
    return { { segments = {
      seg(indent, ""),
      seg("● ", status_hl(c.status)),
      seg(name .. "  ", "SpringToolsBeanName"),
      seg(tostring(c.status), status_hl(c.status)),
    } } }
  end

  if item.type == "condition_pos" or item.type == "condition_neg" then
    local ok = item.type == "condition_pos"
    return { { segments = {
      seg(indent, ""),
      seg(ok and "✓ " or "✗ ", ok and "SpringToolsRunning" or "SpringToolsError"),
      seg(item.cond and tostring(item.cond.bean) or "", "SpringToolsBeanName"),
    } } }
  end

  if item.type == "env_row" or item.type == "configprops_row" then
    local r = item.row or {}
    return { { segments = {
      seg(indent, ""),
      seg(tostring(r.key or ""), "SpringToolsConfigKey"),
      seg(" = ", "SpringToolsDim"),
      seg(tostring(r.value or ""), r.masked and "SpringToolsDim" or "SpringToolsConfigValue"),
    } } }
  end

  if item.type == "logger" and item.logger then
    local l = item.logger
    local out = {
      seg(indent, ""),
      seg(tostring(l.name) .. "  ", "SpringToolsBeanName"),
      seg(tostring(l.effective or "?"), level_hl(l.effective)),
    }
    if l.configured then out[#out + 1] = seg("  (cfg " .. tostring(l.configured) .. ")", "SpringToolsDim") end
    return { { segments = out } }
  end

  if item.type == "live_bean" and item.bean then
    local out = { seg(indent, ""), seg(tostring(item.bean.name), "SpringToolsBeanName") }
    if item.bean.scope then out[#out + 1] = seg("  (" .. tostring(item.bean.scope) .. ")", "SpringToolsDim") end
    return { { segments = out } }
  end

  if item.type == "bean_diff" then
    local prefix, name = (item.label or ""):match("^%s*(only live:)%s*(.*)$")
    if not prefix then prefix, name = (item.label or ""):match("^%s*(only static:)%s*(.*)$") end
    if prefix then
      return { { segments = { seg(indent, ""), seg(prefix .. " ", "SpringToolsDim"), seg(name or "", "SpringToolsBeanName") } } }
    end
  end

  if item.type == "cache" and item.cache then
    local out = { seg(indent, ""), seg(tostring(item.cache.name), "SpringToolsBeanName") }
    if item.cache.target then out[#out + 1] = seg("  " .. tostring(item.cache.target), "SpringToolsDim") end
    return { { segments = out } }
  end

  if item.type == "gateway_route" and item.route then
    return { { segments = {
      seg(indent, ""),
      seg(tostring(item.route.id), "SpringToolsBeanName"),
      seg(" -> " .. tostring(item.route.uri), "SpringToolsDim"),
    } } }
  end

  if item.type == "metric" then
    return { { segments = { seg(indent, ""), seg(tostring(item.name or ""), "SpringToolsBeanName") } } }
  end

  local text = (item.label or ""):gsub("^%s+", "")

  if item.type == "scheduled_live" then
    local kind, target, expr = text:match("^%[(.-)%]%s+(%S+)%s+(.+)$")
    if kind then
      return { { segments = {
        seg(indent, ""),
        seg("[" .. kind .. "] ", "SpringToolsScheduled"),
        seg(target .. "  ", "SpringToolsBeanName"),
        seg(expr, "SpringToolsDim"),
      } } }
    end
  end

  if item.type == "action" then
    local icon, rest = text:match("^(%S+)%s+(.+)$")
    if icon then
      return { { segments = { seg(indent, ""), seg(icon .. " ", "SpringToolsAccent"), seg(rest, "") } } }
    end
  end

  -- Fallback: re-indent the plain label (single-segment line: sidebar adds
  -- its own leading space, so use one less than the segment indent).
  return { seg(string.rep("  ", lvl + 2) .. text, "") }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "section_header" or item.type == "project_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  local r = item.project_root or root()
  if item.type == "logger" then
    local name = item.logger.name
    vim.ui.select({ "DEBUG", "INFO", "WARN", "ERROR", "TRACE", "OFF", "(reset)" }, { prompt = "Level for " .. name .. ": " },
      function(choice)
        if not choice then return end
        if choice == "(reset)" then
          live.reset_logger(r, name, function(ok, err) utils.notify(ok and ("Reset logger " .. name) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.WARN); M.refresh_all(r) end)
        else
          live.set_logger_level(r, name, choice, function(ok, err) utils.notify(ok and ("Set " .. name .. " = " .. choice) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.WARN); M.refresh_all(r) end)
        end
      end)
  elseif item.type == "cache" then
    live.clear_cache(r, item.cache.name, function(ok, err)
      utils.notify(ok and ("Cleared cache " .. item.cache.name) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.WARN)
      M.refresh_all(r)
    end)
  elseif item.type == "metric" then
    live.metric_detail(r, item.name, function(data, err)
      if not data then utils.notify(err or "metric fetch failed", vim.log.levels.WARN); return end
      local lines = { "Metric: " .. item.name, "  description: " .. tostring(data.description or "-"),
        "  base unit: " .. tostring(data.baseUnit or "-"), "" }
      for _, m in ipairs(data.measurements or {}) do
        lines[#lines + 1] = ("  %-20s %s"):format(tostring(m.statistic), tostring(m.value))
      end
      local values = {}
      for _, m in ipairs(data.measurements or {}) do values[#values + 1] = m.value end
      local spark = metric_sparkline(values)
      if spark ~= "" then lines[#lines + 1] = ""; lines[#lines + 1] = "  " .. spark end
      if data.availableTags then
        lines[#lines + 1] = ""
        for _, t in ipairs(data.availableTags) do
          lines[#lines + 1] = "  tag " .. tostring(t.tag) .. ": " .. table.concat(t.values or {}, ", ")
        end
      end
      show_lines(item.name, lines)
    end)
  elseif item.type == "live_bean" then
    local b = item.bean
    show_lines(b.name, {
      "Bean: " .. b.name, "  type: " .. tostring(b.type or "-"), "  scope: " .. tostring(b.scope or "-"),
      "  resource: " .. tostring(b.resource or "-"),
      "  aliases: " .. table.concat(b.aliases or {}, ", "),
    })
  elseif item.type == "condition_neg" or item.type == "condition_pos" then
    local c = item.cond
    local lines = { "Bean: " .. c.bean, "" }
    for _, m in ipairs(c.matched or {}) do lines[#lines + 1] = "  ✓ " .. tostring(m.message or m) end
    for _, m in ipairs(c.not_matched or {}) do lines[#lines + 1] = "  ✗ " .. tostring(m.message or m) end
    if #lines == 2 then lines[#lines + 1] = "  (no outcome detail returned)" end
    show_lines(c.bean, lines)
  elseif item.type == "health" then
    local c = item.component
    local lines = { c.name .. ": " .. c.status, "" }
    for k, v in pairs(c.details or {}) do lines[#lines + 1] = ("  %s = %s"):format(k, type(v) == "table" and vim.json.encode(v) or tostring(v)) end
    show_lines(c.name, lines)
  elseif item.type == "gateway_route" then
    local g = item.route
    local lines = { tostring(g.id) .. " -> " .. tostring(g.uri), "", "Predicates:" }
    for _, p in ipairs(g.predicates or {}) do lines[#lines + 1] = "  " .. vim.json.encode(p) end
    lines[#lines + 1] = ""; lines[#lines + 1] = "Filters:"
    for _, f in ipairs(g.filters or {}) do lines[#lines + 1] = "  " .. vim.json.encode(f) end
    show_lines(tostring(g.id), lines)
  elseif item.type == "action" then
    if item.action == "refresh" then
      M.refresh_all(r)
    elseif item.action == "threaddump" then
      live.threaddump(r, function(lines, err)
        if err then utils.notify(err, vim.log.levels.WARN); return end
        show_lines("Thread dump", lines)
      end)
    elseif item.action == "threaddump_startup" then
      live.startup(r, function(lines, err)
        if err then utils.notify(err, vim.log.levels.WARN); return end
        show_lines("Startup timeline", lines)
      end)
    elseif item.action == "heapdump" then
      vim.ui.input({ prompt = "Heap dump destination: ", default = r .. "/heapdump.hprof" }, function(dest)
        if not dest or dest == "" then return end
        utils.notify("Downloading heap dump…")
        live.heapdump(r, dest, function(ok, err)
          utils.notify(ok and ("Heap dump saved: " .. dest) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.ERROR)
        end)
      end)
    end
  elseif item.type == "env_row" or item.type == "configprops_row" then
    local row = item.row
    show_lines(row.key, { row.key .. " = " .. tostring(row.value), "", "origin: " .. tostring(row.origin or "?") })
  end
end

-- Auto-poll while visible: actuator.poll_seconds (default 2, 0 = off).
-- Ticks are skipped while a fetch is in flight; stopped via on_hide
-- (sidebar switch/close) so no polling happens in the background.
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
      if sidebar.win and sidebar.view == "actuator" and not M.loading then
        M.refresh_all()
      end
    end)
  end)
end

function M:on_hide()
  M._stop_poll()
end

-- The sidebar's global R refresh only re-renders; refetch live data too.
local orig_load = M.load_items
function M:load_items()
  if not M._fetched then
    M._fetched = true
    vim.schedule(function() M.refresh_all() end)
  end
  if not M._poll_timer then M._start_poll() end
  return orig_load(self)
end

function M:fold_all(open)
  if open then sections._expand_all = true; sidebar.refresh(); vim.defer_fn(function() sections._expand_all = false end, 50)
  else sections:collapse_all(); sidebar.refresh() end
end

return M

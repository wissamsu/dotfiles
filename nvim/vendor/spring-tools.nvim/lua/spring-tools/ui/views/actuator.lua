local live = require("spring-tools.actuator_live")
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

function M.header()
  local h = M.data.health
  local status = h and h.status or (M.loading and "loading…" or "not fetched — press R")
  return {
    { "Actuator Live", "SpringToolsHeader" },
    { "  health: " .. status .. "   base: " .. live.base_url(root()), "SpringToolsDim" },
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

function M.refresh_all()
  M._gen = M._gen + 1
  local gen, r = M._gen, root()
  M.loading = true
  local function done(key)
    return function(result, err)
      if gen ~= M._gen then return end
      M.errors[key] = err
      M.data[key] = result
      M.loading = false
      if sidebar.win and sidebar.view == "actuator" then sidebar.refresh() end
    end
  end
  live.health(r, nil, function(status, details, components)
    if gen ~= M._gen then return end
    M.data.health = { status = status, details = details, components = components }
    M.errors.health = components == nil and status or nil
    M.loading = false
    if sidebar.win and sidebar.view == "actuator" then sidebar.refresh() end
  end)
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

local function section(items, key, label, entries)
  local collapsed = sections:is_collapsed(key)
  items[#items + 1] = { type = "section_header", section_key = key, label = label, collapsed = collapsed }
  if collapsed then return end
  if M.errors[key] then
    items[#items + 1] = { type = "error", label = "  ! " .. tostring(M.errors[key]):sub(1, 44) }
    return
  end
  for _, e in ipairs(entries or {}) do
    e._section = key
    items[#items + 1] = e
  end
end

function M:load_items()
  M.items = {}
  local d = M.data

  -- Health components
  local hentries = {}
  if d.health and d.health.components then
    for _, c in ipairs(d.health.components) do
      hentries[#hentries + 1] = { type = "health", label = "  " .. c.name .. "  " .. c.status, component = c }
    end
  end
  section(M.items, "health", "Health: " .. (d.health and d.health.status or "?"), hentries)

  -- Beans (live) + static/live diff
  local bentries = {}
  local live_names = {}
  for _, b in ipairs(d.beans or {}) do
    live_names[b.name] = true
    bentries[#bentires + 1] = { type = "live_bean", label = "  " .. b.name .. (b.scope and (" (" .. b.scope .. ")") or ""), bean = b }
  end
  section(M.items, "beans", "Beans (live)", bentries)
  do
    local ok, beans_mod = pcall(require, "spring-tools.beans")
    if ok and d.beans then
      pcall(beans_mod.build_index, root())
      local static_names = {}
      for _, b in ipairs(beans_mod.beans or {}) do if b.type ~= "beans" then static_names[b.name] = true end end
      local only_live, only_static = {}, {}
      for n in pairs(live_names) do if not static_names[n] then only_live[#only_live + 1] = n end end
      for n in pairs(static_names) do if not live_names[n] then only_static[#only_static + 1] = n end end
      table.sort(only_live); table.sort(only_static)
      local diff = {}
      for _, n in ipairs(only_live) do diff[#diff + 1] = { type = "bean_diff", label = "  only live: " .. n } end
      for _, n in ipairs(only_static) do diff[#diff + 1] = { type = "bean_diff", label = "  only static: " .. n } end
      if #diff > 0 then section(M.items, "beans_diff", "Beans static↔live diff", diff) end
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
  section(M.items, "conditions", "Conditions (why beans exist/don't)", centries)

  local function kv_section(key, label, rows)
    local entries = {}
    for _, r in ipairs(rows or {}) do
      entries[#entries + 1] = { type = key .. "_row", label = "  " .. r.key .. " = " .. tostring(r.value), row = r }
    end
    section(M.items, key, label, entries)
  end
  kv_section("env", "Environment", d.env)
  kv_section("configprops", "Config Properties (live)", d.configprops)

  local lentries = {}
  for _, l in ipairs(d.loggers or {}) do
    lentries[#lentries + 1] = { type = "logger", label = "  " .. l.name .. "  " .. tostring(l.effective or "?") .. (l.configured and (" (cfg " .. l.configured .. ")") or ""), logger = l }
  end
  section(M.items, "loggers", "Loggers", lentries)

  local mentries = {}
  for _, n in ipairs(d.metrics or {}) do
    mentries[#mentries + 1] = { type = "metric", label = "  " .. n, name = n }
  end
  section(M.items, "metrics", "Metrics", mentries)

  local cent = {}
  for _, c in ipairs(d.caches or {}) do
    cent[#cent + 1] = { type = "cache", label = "  " .. c.name .. (c.target and ("  " .. tostring(c.target)) or ""), cache = c }
  end
  section(M.items, "caches", "Caches", cent)

  local gentries = {}
  for _, g in ipairs(d.gateway or {}) do
    gentries[#gentries + 1] = { type = "gateway_route", label = "  " .. tostring(g.id) .. " -> " .. tostring(g.uri), route = g }
  end
  section(M.items, "gateway", "Gateway Routes", gentries)

  local sentries = {}
  for _, s in ipairs(d.scheduled or {}) do
    sentries[#sentries + 1] = { type = "scheduled_live", label = "  [" .. tostring(s.kind) .. "] " .. tostring(s.target) .. (s.expression and ("  " .. tostring(s.expression)) or "") }
  end
  section(M.items, "scheduled", "Scheduled Tasks (live)", sentries)

  local actions = {
    { type = "action", label = "  ↻ Refresh all sections", action = "refresh" },
    { type = "action", label = "  ▦ Thread dump", action = "threaddump" },
    { type = "action", label = "  ⬇ Heap dump (download)…", action = "heapdump" },
    { type = "action", label = "  ⏱ Startup timeline", action = "threaddump_startup" },
  }
  section(M.items, "actions", "Actions", actions)
end

function M:render_item(item, selected)
  local hl = selected and "SpringToolsSelected" or nil
  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    return { { "  " .. icon .. " " .. item.label, selected and "SpringToolsSelected" or "SpringToolsSectionHeader" } }
  end
  if item.type == "env_row" or item.type == "configprops_row" then
    return { { item.label, hl or (item.row.masked and "SpringToolsDim" or "") } }
  end
  return { { item.label or "", hl or "" } }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "section_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  local r = root()
  if item.type == "logger" then
    local name = item.logger.name
    vim.ui.select({ "DEBUG", "INFO", "WARN", "ERROR", "TRACE", "OFF", "(reset)" }, { prompt = "Level for " .. name .. ": " },
      function(choice)
        if not choice then return end
        if choice == "(reset)" then
          live.reset_logger(r, name, function(ok, err) utils.notify(ok and ("Reset logger " .. name) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.WARN); M.refresh_all() end)
        else
          live.set_logger_level(r, name, choice, function(ok, err) utils.notify(ok and ("Set " .. name .. " = " .. choice) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.WARN); M.refresh_all() end)
        end
      end)
  elseif item.type == "cache" then
    live.clear_cache(r, item.cache.name, function(ok, err)
      utils.notify(ok and ("Cleared cache " .. item.cache.name) or (err or "failed"), ok and vim.log.levels.INFO or vim.log.levels.WARN)
      M.refresh_all()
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
      M.refresh_all()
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

-- The sidebar's global R refresh only re-renders; refetch live data too.
local orig_load = M.load_items
function M:load_items()
  if not M._fetched then
    M._fetched = true
    vim.schedule(function() M.refresh_all() end)
  end
  return orig_load(self)
end

function M:fold_all(open)
  if open then sections._expand_all = true; sidebar.refresh(); vim.defer_fn(function() sections._expand_all = false end, 50)
  else sections:collapse_all(); sidebar.refresh() end
end

return M

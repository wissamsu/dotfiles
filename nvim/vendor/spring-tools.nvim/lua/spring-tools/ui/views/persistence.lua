local persistence = require("spring-tools.persistence")
local messaging = require("spring-tools.messaging")
local redis = require("spring-tools.redis")
local project = require("spring-tools.project")
local sidebar = require("spring-tools.ui.sidebar")
local sections = require("spring-tools.ui.sections").new("persistence")

local M = {}
M.title = "Data"
M.items = {}

local function scan_dir()
  local proj = project.get_active_project()
  return proj and proj.root or vim.fn.getcwd()
end

local function is_multi()
  return project.is_multi_project() and #project.get_workspace_projects() > 1
end

function M.header()
  -- Entities / repositories moved to the Beans tab; Data lists migrations,
  -- Kafka topics and WebSocket endpoints.
  local total = M._total
  if total == nil then
    total = #persistence.migrations
  end
  return { { "Data (" .. total .. ")", "SpringToolsHeader" } }
end

local function append(items, key, label, list, item_type, indent)
  local collapsed = sections:is_collapsed(key)
  items[#items + 1] = { type = "section_header", section_key = key, label = label .. "  (" .. #list .. ")", collapsed = collapsed, _indent = indent or 0 }
  if collapsed then return end
  for _, e in ipairs(list) do
    items[#items + 1] = { type = item_type, entry = e, section_key = key, _indent = indent or 0 }
  end
end

local function append_messaging(items, mdata, indent, suffix)
  if not mdata then return end
  if mdata.broker or #(mdata.topics or {}) > 0 then
    local key = "kafka" .. suffix
    local collapsed = sections:is_collapsed(key)
    local broker_suffix = mdata.broker and mdata.broker.bootstrap and (" @ " .. mdata.broker.bootstrap) or ""
    items[#items + 1] = { type = "section_header", section_key = key, label = "Kafka Topics" .. broker_suffix .. "  (" .. #(mdata.topics or {}) .. ")", collapsed = collapsed, _indent = indent or 0 }
    if not collapsed then
      if mdata.broker then
        items[#items + 1] = { type = "kafka_broker_item", entry = mdata.broker, section_key = key, _indent = indent or 0 }
      end
      for _, t in ipairs(mdata.topics or {}) do
        items[#items + 1] = { type = "kafka_item", entry = t, section_key = key, _indent = indent or 0 }
      end
    end
  end
  if #(mdata.websockets or {}) > 0 then
    append(items, "websockets" .. suffix, "WebSockets", mdata.websockets, "ws_item", indent)
  end
end

local function redis_count(rdata)
  if not rdata or not redis.has_redis(rdata) then return 0 end
  return (rdata.server and 1 or 0) + #rdata.hashes + #rdata.repositories
    + #rdata.templates + #rdata.caches + #rdata.listeners
end

local function append_redis(items, rdata, indent, suffix)
  if not rdata or not redis.has_redis(rdata) then return end
  local key = "redis" .. suffix
  local collapsed = sections:is_collapsed(key)
  local label = "Redis @ " .. redis.display(rdata.connection)
  items[#items + 1] = { type = "section_header", section_key = key, label = label .. "  (" .. redis_count(rdata) .. ")", collapsed = collapsed, _indent = indent or 0 }
  if collapsed then return end
  local function add(item_type, entry)
    items[#items + 1] = { type = item_type, entry = entry, section_key = key, _indent = indent or 0 }
  end
  if rdata.server then add("redis_server_item", rdata.server) end
  for _, e in ipairs(rdata.hashes) do add("redis_hash_item", e) end
  for _, e in ipairs(rdata.repositories) do add("redis_repo_item", e) end
  for _, e in ipairs(rdata.caches) do add("redis_cache_item", e) end
  for _, e in ipairs(rdata.templates) do add("redis_template_item", e) end
  for _, e in ipairs(rdata.listeners) do add("redis_listener_item", e) end
end

local function append_project_sections(items, group, indent)
  local suffix = ":" .. group.root
  if #group.migrations > 0 then append(items, "migrations" .. suffix, "Migrations", group.migrations, "migration_item", indent) end
  items[#items + 1] = { type = "drift_check_item", entry = { root = group.root }, section_key = "migrations" .. suffix, _indent = indent }
  append_messaging(items, group.messaging, indent, suffix)
  append_redis(items, group.redis, indent, suffix)
end

function M:load_items(force)
  M.items = {}
  M._total = 0
  if is_multi() then
    local groups = persistence.build_workspace_index(nil, force)
    M._project_data = groups
    -- Expand project headers by default (once) so migrations in child
    -- services are visible without drilling through the aggregator parent;
    -- Migrations sections stay collapsed as before.
    for root in pairs(groups) do
      local sk = "proj:" .. root
      if sections.collapsed[sk] == nil then sections.collapsed[sk] = false end
    end
    for root, g in pairs(groups) do
      g.messaging = messaging.scan_root(root, force)
      g.redis = redis.scan_root(root, force)
      M._total = M._total + #g.migrations + #(g.messaging.topics or {}) + #(g.messaging.websockets or {})
        + redis_count(g.redis)
    end

    local function render_proj_tree(proj_list, indent)
      for _, proj in ipairs(proj_list) do
        local data = groups[proj.root]
          or { root = proj.root, name = proj.name, entities = {}, repositories = {}, migrations = {} }
        if data then
          local sk = "proj:" .. proj.root
          local collapsed = sections:is_collapsed(sk)
          M.items[#M.items + 1] = { type = "project_header", label = data.name, project_root = proj.root, section_key = sk, collapsed = collapsed, _indent = indent }
          if not collapsed then
            append_project_sections(M.items, data, indent + 1)
            if proj.children and #proj.children > 0 then
              render_proj_tree(proj.children, indent + 1)
            end
          end
        end
      end
    end

    local top_level = {}
    for _, proj in ipairs(project.get_workspace_projects()) do
      if proj.is_virtual or proj.is_top_level == nil or proj.is_top_level then
        table.insert(top_level, proj)
      end
    end
    render_proj_tree(top_level, 0)
    return
  end

  persistence.build_index(scan_dir(), force)
  local mdata = messaging.scan_root(scan_dir(), force)
  local rdata = redis.scan_root(scan_dir(), force)
  M._total = #persistence.migrations + #mdata.topics + #mdata.websockets + redis_count(rdata)
  append(M.items, "migrations", "Migrations", persistence.migrations, "migration_item")
  M.items[#M.items + 1] = { type = "drift_check_item", entry = { root = scan_dir() }, section_key = "migrations", _indent = 0 }
  append_messaging(M.items, mdata, 0, "")
  append_redis(M.items, rdata, 0, "")
end

function M:render_item(item, selected)
  local hl = selected and "SpringToolsSelected" or nil
  local pad = string.rep("  ", item._indent or 0)
  if item.type == "project_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    return { { pad .. icon .. " " .. item.label, selected and "SpringToolsSelected" or "SpringToolsProjectHeader" } }
  end
  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    return { { pad .. "  " .. icon .. " " .. item.label, selected and "SpringToolsSelected" or "SpringToolsSectionHeader" } }
  end
  local e = item.entry
  if item.type == "drift_check_item" then
    local out = {
      { pad .. "    " },
      { "⚠ ", "SpringToolsConfigKey" },
      { "Check schema drift", "SpringToolsBeanName" },
      { "  (Enter: every entity vs its migration)", "SpringToolsDim" },
    }
    if selected then
      for i, seg in ipairs(out) do out[i] = { seg[1], "SpringToolsSelected" } end
    end
    return { { segments = out } }
  end
  local icons = require("spring-tools.ui.icons")
  local sel = selected and "SpringToolsSelected" or nil
  local function seg(text, h) return { text, sel or h or "" } end
  if item.type == "kafka_broker_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.kafka_broker .. " ", "SpringToolsConfigKey"),
      seg("Broker " .. (e.bootstrap or "?"), "SpringToolsBeanName"),
    }
    if e.service then out[#out + 1] = seg("  [" .. e.service .. "]", "SpringToolsDim") end
    out[#out + 1] = seg("  (Enter: list live topics)", "SpringToolsDim")
    return { { segments = out } }
  end
  if item.type == "kafka_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.kafka_topic .. " ", "SpringToolsAccent"),
      seg(e.name, "SpringToolsBeanName"),
    }
    if e.kinds and #e.kinds > 0 then out[#out + 1] = seg("  [" .. table.concat(e.kinds, ",") .. "]", "SpringToolsDim") end
    return { { segments = out } }
  end
  if item.type == "redis_server_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.redis_server .. " ", "SpringToolsConfigKey"),
      seg("Redis " .. (e.host or "?") .. ":" .. tostring(e.port or e.container_port or 6379), "SpringToolsBeanName"),
    }
    if e.service then out[#out + 1] = seg("  [" .. e.service .. "]", "SpringToolsDim") end
    if e.container_name then out[#out + 1] = seg("  (" .. e.container_name .. ")", "SpringToolsDim") end
    out[#out + 1] = seg("  (Enter: live INFO)", "SpringToolsDim")
    return { { segments = out } }
  end
  if item.type == "redis_hash_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.redis_hash .. " ", "SpringToolsAccent"),
      seg(e.name or "?", "SpringToolsBeanName"),
    }
    if e.value then out[#out + 1] = seg("  [@RedisHash " .. e.value .. "]", "SpringToolsDim") end
    if e.ttl then out[#out + 1] = seg("  ttl=" .. e.ttl, "SpringToolsDim") end
    return { { segments = out } }
  end
  if item.type == "redis_repo_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.redis_repo .. " ", "SpringToolsAccent"),
      seg(e.name or "?", "SpringToolsBeanName"),
    }
    if e.entity then out[#out + 1] = seg("  -> " .. e.entity, "SpringToolsDim") end
    return { { segments = out } }
  end
  if item.type == "redis_cache_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.redis_cache .. " ", "SpringToolsAccent"),
      seg(e.name or "?", "SpringToolsBeanName"),
    }
    out[#out + 1] = seg("  [" .. tostring(e.kind or "cache") .. "]", "SpringToolsDim")
    return { { segments = out } }
  end
  if item.type == "redis_template_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.redis_template .. " ", "SpringToolsAccent"),
      seg(e.name or e.type or "?", "SpringToolsBeanName"),
    }
    if e.type and e.name ~= e.type then out[#out + 1] = seg("  [" .. e.type .. "]", "SpringToolsDim") end
    return { { segments = out } }
  end
  if item.type == "redis_listener_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.redis_listener .. " ", "SpringToolsAccent"),
      seg(e.channel or "?", "SpringToolsBeanName"),
    }
    out[#out + 1] = seg("  [" .. tostring(e.kind or "listener") .. "]", "SpringToolsDim")
    return { { segments = out } }
  end
  if item.type == "ws_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.websocket .. " ", "SpringToolsAccent"),
      seg(e.path or e.name or "?", "SpringToolsBeanName"),
    }
    out[#out + 1] = seg("  [" .. tostring(e.kind) .. "]", "SpringToolsDim")
    if e.url then out[#out + 1] = seg("  " .. e.url, "SpringToolsDim") end
    return { { segments = out } }
  end
  local out = {
    seg(pad .. "    ", ""),
    seg(icons.data_kinds.migration .. " ", "SpringToolsDim"),
    seg("[" .. e.kind .. "] " .. e.name, "SpringToolsDim"),
  }
  if e.version then out[#out + 1] = seg("  v" .. e.version, "SpringToolsDim") end
  return { { segments = out } }
end

-- Streaming float for live Kafka/WebSocket tails. q/Esc stops the job.
-- stdin_data, when given, is fed to the job's stdin then closed (producers).
local function open_stream(title, cmd, intro, stdin_data)
  local ui = require("spring-tools.ui")
  local buf, win = ui.create_float_win({ width = 110, height = 34, title = " " .. title .. " " })
  local out_lines = {}
  for _, l in ipairs(intro or {}) do out_lines[#out_lines + 1] = l end
  out_lines[#out_lines + 1] = "$ " .. table.concat(cmd, " ")
  out_lines[#out_lines + 1] = "(streaming... q to stop)"
  ui.set_lines(buf, out_lines)
  local function append(lines)
    for _, l in ipairs(lines or {}) do
      if l ~= "" then out_lines[#out_lines + 1] = l end
    end
    while #out_lines > 500 do table.remove(out_lines, 1) end
    if vim.api.nvim_buf_is_valid(buf) then
      ui.set_lines(buf, out_lines)
      if vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_set_cursor, win, { #out_lines, 0 })
      end
    end
  end
  local job_id = nil
  local function close_stream()
    if job_id and job_id > 0 then pcall(vim.fn.jobstop, job_id) end
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
  end
  job_id = ui.start_background_job(cmd, nil, {
    on_stdout = function(lines) vim.schedule(function() append(lines) end) end,
    on_stderr = function(lines) vim.schedule(function() append(lines) end) end,
    on_exit = function(code) vim.schedule(function() append({ "[exit " .. tostring(code) .. "]" }) end) end,
  })
  if stdin_data and job_id and job_id > 0 then
    pcall(vim.fn.chansend, job_id, stdin_data)
    pcall(vim.fn.chanclose, job_id, "stdin")
  end
  vim.keymap.set("n", "q", close_stream, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "<Esc>", close_stream, { buffer = buf, silent = true, nowait = true })
  return buf, win, job_id
end
M._open_stream = open_stream

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "section_header" or item.type == "project_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  local e = item.entry
  if item.type == "drift_check_item" then
    require("spring-tools.schema_drift").pick(e and e.root or nil)
    return
  end
  if item.type == "migration_item" then
    sidebar.open_in_main(e.file, e.line)
    return
  end
  if item.type == "kafka_broker_item" then
    local plan, err = messaging.kafka_list_plan(e)
    if not plan then
      require("spring-tools.utils").notify(err, vim.log.levels.ERROR)
      return
    end
    open_stream("Kafka topics @ " .. (e.bootstrap or "?"), plan.cmd, { "Live topics from " .. (plan.container or plan.cmd[1]) .. ":" })
    return
  end
  if item.type == "kafka_item" then
    local sidebar_win = sidebar.win
    vim.ui.select({
      "Tail new messages (live)",
      "Read from beginning (max 100)",
      "Send a test message",
      "Jump to source",
    }, { prompt = "Kafka topic " .. e.name .. ": " }, function(choice)
      if not choice then return end
      if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
        pcall(vim.api.nvim_set_current_win, sidebar_win)
      end
      if choice == "Jump to source" then
        sidebar.open_in_main(e.file, e.line)
        return
      end
      if choice == "Send a test message" then
        vim.ui.input({ prompt = "Key (empty = no key): " }, function(key)
          if key == nil then return end
          vim.ui.input({ prompt = "Message to send to " .. e.name .. ": " }, function(value)
            if value == nil or value == "" then
              if value ~= nil then require("spring-tools.utils").notify("Empty message not sent", vim.log.levels.WARN) end
              return
            end
            local plan, err = messaging.kafka_produce_plan(e, e.broker, { key = key, value = value })
            if not plan then
              require("spring-tools.utils").notify(err, vim.log.levels.ERROR)
              return
            end
            open_stream("Produce -> " .. e.name, plan.cmd, {
              "Sending to " .. e.name .. " @ " .. (plan.bootstrap or "?"),
              "key: " .. (key ~= "" and key or "<none>"),
              "value: " .. value,
            }, plan.stdin)
          end)
        end)
        return
      end
      local opts = choice == "Tail new messages (live)"
        and { max_messages = 0 }
        or { from_beginning = true, max_messages = 100 }
      local plan, err = messaging.kafka_tail_plan(e, e.broker, opts)
      if not plan then
        require("spring-tools.utils").notify(err, vim.log.levels.ERROR)
        return
      end
      open_stream("Kafka " .. e.name .. (plan.container and (" via " .. plan.container) or ""), plan.cmd, {
        "Topic " .. e.name .. " @ " .. (plan.bootstrap or "?"),
      })
    end)
    return
  end
  if item.type == "redis_server_item" then
    redis.show_info(e.root)
    return
  end
  if item.type == "redis_cache_item" then
    local sidebar_win = sidebar.win
    vim.ui.select({
      "Browse live keys (" .. e.name .. "*)",
      "Jump to source",
    }, { prompt = "Redis cache " .. e.name .. ": " }, function(choice)
      if not choice then return end
      if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
        pcall(vim.api.nvim_set_current_win, sidebar_win)
      end
      if choice == "Jump to source" then
        sidebar.open_in_main(e.file, e.line)
      else
        redis.show_keys(e.root, e.name .. "*")
      end
    end)
    return
  end
  if item.type == "redis_hash_item" and e.value then
    local sidebar_win = sidebar.win
    vim.ui.select({
      "Browse live keys (" .. e.value .. ":*)",
      "Jump to source",
    }, { prompt = "Redis hash " .. (e.name or "?") .. ": " }, function(choice)
      if not choice then return end
      if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
        pcall(vim.api.nvim_set_current_win, sidebar_win)
      end
      if choice == "Jump to source" then
        sidebar.open_in_main(e.file, e.line)
      else
        redis.show_keys(e.root, e.value .. ":*")
      end
    end)
    return
  end
  if item.type == "ws_item" then
    if not e.url then
      sidebar.open_in_main(e.file, e.line)
      return
    end
    local sidebar_win = sidebar.win
    vim.ui.input({ prompt = "Message to send (empty = listen only): " }, function(text)
      if text == nil then return end
      if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
        pcall(vim.api.nvim_set_current_win, sidebar_win)
      end
      local plan, err = messaging.websocket_plan(e, { send = text })
      if not plan then
        require("spring-tools.utils").notify(err, vim.log.levels.ERROR)
        return
      end
      local intro = { "Connecting to " .. plan.url }
      if e.stomp then intro[#intro + 1] = "STOMP subscribe " .. tostring(e.destination or e.path) end
      open_stream("WebSocket " .. (e.path or e.name), plan.cmd, intro)
    end)
    return
  end
  if e then sidebar.open_in_main(e.file, e.line) end
end

M._redis_count = redis_count
M._append_redis = append_redis
M._sections = sections

function M:fold_all(open)
  if open then sections._expand_all = true; sidebar.refresh(); vim.defer_fn(function() sections._expand_all = false end, 50)
  else sections:collapse_all(); sidebar.refresh() end
end

return M

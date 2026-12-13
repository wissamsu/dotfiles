local events_mod = require("spring-tools.events")
local project = require("spring-tools.project")
local sidebar = require("spring-tools.ui.sidebar")
local utils = require("spring-tools.utils")
local sections = require("spring-tools.ui.sections").new("events")

local M = {}

M.title = "Events"
M.items = {}
M._project_data = nil

local function scan_dir()
  local proj = project.get_active_project()
  return proj and proj.root or vim.fn.getcwd()
end

function M.header()
  local total = 0
  if project.is_multi_project() then
    for _, data in pairs(M._project_data or {}) do
      total = total + data.count
    end
  else
    total = #events_mod.scheduled + #events_mod.messaging + #events_mod.listeners
  end
  return { { "Events (" .. total .. ")", "SpringToolsHeader" } }
end

local function append_section(items, section_key, label, list, render_entry, collapsed_prefix)
  local collapsed = sections:is_collapsed((collapsed_prefix or "") .. section_key)
  items[#items + 1] = {
    type = "section_header",
    section_key = (collapsed_prefix or "") .. section_key,
    label = label .. "  (" .. #list .. ")",
    collapsed = collapsed,
  }
  if collapsed then return end
  for _, entry in ipairs(list) do
    items[#items + 1] = {
      type = "event_item",
      entry = entry,
      section_key = (collapsed_prefix or "") .. section_key,
    }
  end
end

local function build_project_items(data, prefix)
  local items = {}
  append_section(items, "scheduled", "Scheduled Tasks", data.scheduled, nil, prefix)
  append_section(items, "messaging", "Messaging Listeners", data.messaging, nil, prefix)
  append_section(items, "listeners", "Event Listeners", data.listeners, nil, prefix)
  return items
end

function M:load_items()
  M.items = {}
  local projs = project.get_workspace_projects()
  local multi = project.is_multi_project()

  if not multi then
    local root = scan_dir()
    events_mod.build_index(root)
    local items = {
      scheduled = events_mod.scheduled,
      messaging = events_mod.messaging,
      listeners = events_mod.listeners,
    }
    append_section(M.items, "scheduled", "Scheduled Tasks", items.scheduled)
    append_section(M.items, "messaging", "Messaging Listeners", items.messaging)
    append_section(M.items, "listeners", "Event Listeners", items.listeners)
    local ok_asp, aspects_mod = pcall(require, "spring-tools.aspects")
    if ok_asp then
      local asp_items = aspects_mod.build_index(root)
      if asp_items and #asp_items > 0 then
        append_section(M.items, "aspects", "Hidden Behavior", asp_items)
      end
    end
    return
  end

  M._project_data = {}
  for _, proj in ipairs(projs) do
    if proj.is_virtual then
      M._project_data[proj.root] = {
        name = proj.name,
        scheduled = {}, messaging = {}, listeners = {}, count = 0,
      }
    else
      events_mod.build_index(proj.root)
      local data = {
        name = proj.name,
        scheduled = vim.deepcopy(events_mod.scheduled),
        messaging = vim.deepcopy(events_mod.messaging),
        listeners = vim.deepcopy(events_mod.listeners),
      }
      data.count = #data.scheduled + #data.messaging + #data.listeners
      M._project_data[proj.root] = data
    end
  end

  local function render_proj_tree(proj_list, indent)
    indent = indent or 0
    for _, proj in ipairs(proj_list) do
      local data = M._project_data[proj.root]
      if data then
        local psk = "proj:" .. proj.root
        if sections.collapsed[psk] == nil then sections.collapsed[psk] = false end
        local collapsed = sections:is_collapsed(psk)
        M.items[#M.items + 1] = {
          type = "project_header",
          label = data.name,
          project_root = proj.root,
          section_key = psk,
          collapsed = collapsed,
          _indent = indent,
        }
        if not collapsed then
          for _, item in ipairs(build_project_items(data, proj.root .. ":")) do
            if item.type == "event_item" then item.project_root = proj.root end
            M.items[#M.items + 1] = item
          end
          if proj.children and #proj.children > 0 then
            render_proj_tree(proj.children, indent + 1)
          end
        end
      end
    end
  end

  for _, proj in ipairs(projs) do
    proj.children = {}
  end
  local is_child = {}
  for _, proj in ipairs(projs) do
    for _, parent in ipairs(projs) do
      if proj.root ~= parent.root
        and proj.root:sub(1, #parent.root) == parent.root
        and proj.root:sub(#parent.root + 1, #parent.root + 1) == "/" then
        parent.children[#parent.children + 1] = proj
        is_child[proj.root] = true
        break
      end
    end
  end
  local top_level = {}
  for _, proj in ipairs(projs) do
    if not is_child[proj.root] then table.insert(top_level, proj) end
    if #proj.children == 0 then proj.children = nil end
  end
  render_proj_tree(top_level)
end

function M:render_item(item, selected)
  local multi = project.is_multi_project()
  if item.type == "project_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pad = item._indent and string.rep("  ", item._indent) or ""
    local hl = selected and "SpringToolsSelected" or "SpringToolsSectionHeader"
    return { { pad .. icon .. " " .. item.label, hl } }
  end
  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pfx = multi and "    " or "  "
    local hl = selected and "SpringToolsSelected" or "SpringToolsSectionHeader"
    return { { pfx .. icon .. " " .. item.label, hl } }
  end
  local entry = item.entry
  local pfx = multi and "      " or "    "
  local label, hl
  local icons = require("spring-tools.ui.icons")
  local icon_key = entry.kind == "scheduled" and "scheduled"
    or entry.kind == "messaging" and "messaging" or "listener"
  local icon = icons.event_kinds[icon_key]
  if entry.kind == "scheduled" then
    label = entry.name .. "  " .. entry.schedule
    hl = "SpringToolsScheduled"
  elseif entry.kind == "messaging" then
    label = entry.broker .. "  " .. entry.target .. "  -> " .. entry.name
    hl = "SpringToolsMessaging"
  else
    label = entry.name .. "  (@" .. entry.annotation .. ")"
    hl = "SpringToolsBeanMethod"
  end
  if selected then hl = "SpringToolsSelected" end
  return { { segments = {
    { pfx, hl },
    { (icon and (icon .. " ") or ""), hl },
    { label, hl },
  } } }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "project_header" or item.type == "section_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  local entry = item.entry
  if not entry then return end
  local actions = {
    { label = "Jump to definition", fn = function()
      sidebar.open_in_main(entry.file, entry.line)
    end },
  }
  if entry.kind == "scheduled" then
    actions[#actions + 1] = { label = "Copy schedule", fn = function()
      vim.fn.setreg("+", entry.schedule)
      utils.notify("Schedule copied")
    end }
  elseif entry.kind == "messaging" then
    actions[#actions + 1] = { label = "Copy target", fn = function()
      vim.fn.setreg("+", entry.target)
      utils.notify("Target copied")
    end }
  end
  local sidebar_win = sidebar.win
  if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
    pcall(vim.api.nvim_set_current_win, sidebar_win)
  end
  local labels = vim.tbl_map(function(a) return a.label end, actions)
  local map = {}
  for _, a in ipairs(actions) do map[a.label] = a.fn end
  vim.ui.select(labels, { prompt = entry.name .. ":" }, function(choice)
    if choice and map[choice] then map[choice]() end
  end)
end

function M:fold_all(open)
  if open then
    sections._expand_all = true
    sidebar.refresh()
    vim.defer_fn(function() sections._expand_all = false end, 50)
  else
    sections:collapse_all()
    sidebar.refresh()
  end
end

return M

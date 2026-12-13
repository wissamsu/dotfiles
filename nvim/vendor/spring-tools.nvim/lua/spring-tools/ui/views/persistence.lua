local persistence = require("spring-tools.persistence")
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
  local total = M._total
  if total == nil then
    total = #persistence.entities + #persistence.repositories + #persistence.migrations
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

local function append_project_sections(items, group, indent)
  local suffix = ":" .. group.root
  if #group.entities > 0 then append(items, "entities" .. suffix, "Entities", group.entities, "entity_item", indent) end
  if #group.repositories > 0 then append(items, "repositories" .. suffix, "Repositories", group.repositories, "repo_item", indent) end
  if #group.migrations > 0 then append(items, "migrations" .. suffix, "Migrations", group.migrations, "migration_item", indent) end
end

function M:load_items()
  M.items = {}
  M._total = 0
  if is_multi() then
    local groups = persistence.build_workspace_index()
    M._project_data = groups
    -- Expand project headers by default (once) so entities in child
    -- services are visible without drilling through the aggregator parent;
    -- Entities/Repositories/Migrations sections stay collapsed as before.
    for root in pairs(groups) do
      local sk = "proj:" .. root
      if sections.collapsed[sk] == nil then sections.collapsed[sk] = false end
    end
    for _, g in pairs(groups) do
      M._total = M._total + #g.entities + #g.repositories + #g.migrations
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

  persistence.build_index(scan_dir())
  M._total = #persistence.entities + #persistence.repositories + #persistence.migrations
  append(M.items, "entities", "Entities", persistence.entities, "entity_item")
  append(M.items, "repositories", "Repositories", persistence.repositories, "repo_item")
  append(M.items, "migrations", "Migrations", persistence.migrations, "migration_item")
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
  local icons = require("spring-tools.ui.icons")
  local sel = selected and "SpringToolsSelected" or nil
  local function seg(text, h) return { text, sel or h or "" } end
  if item.type == "entity_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.entity .. " ", "SpringToolsAccent"),
      seg(e.name, "SpringToolsBeanName"),
    }
    if e.table then out[#out + 1] = seg("  [" .. e.table .. "]", "SpringToolsDim") end
    if e.id_field then out[#out + 1] = seg("  id=" .. e.id_field, "SpringToolsDim") end
    return { { segments = out } }
  elseif item.type == "repo_item" then
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.repo .. " ", "SpringToolsDim"),
      seg(e.name, "SpringToolsBeanName"),
    }
    if e.entity then out[#out + 1] = seg("  -> " .. e.entity, "SpringToolsDim") end
    return { { segments = out } }
  else
    local out = {
      seg(pad .. "    ", ""),
      seg(icons.data_kinds.migration .. " ", "SpringToolsDim"),
      seg("[" .. e.kind .. "] " .. e.name, "SpringToolsDim"),
    }
    if e.version then out[#out + 1] = seg("  v" .. e.version, "SpringToolsDim") end
    return { { segments = out } }
  end
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "section_header" or item.type == "project_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  local e = item.entry
  if item.type == "migration_item" then
    vim.cmd("edit " .. e.file)
    return
  end
  if item.type == "entity_item" then
    local ui = require("spring-tools.ui")
    local lines = persistence.trace(e.name, { root = e.project_root })
    local buf, win = ui.create_float_win({ width = 100, height = math.min(#lines + 4, 40), title = " " .. e.name .. " " })
    ui.set_lines(buf, lines)
    persistence.apply_trace_highlights(buf, lines)
    local close_float = function()
      if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
      if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    end
    vim.keymap.set("n", "q", close_float, { buffer = buf, silent = true, nowait = true })
    vim.keymap.set("n", "<CR>", function()
      close_float()
      sidebar.open_in_main(e.file, e.line)
    end, { buffer = buf, silent = true, nowait = true })
    return
  end
  sidebar.open_in_main(e.file, e.line)
end

function M:fold_all(open)
  if open then sections._expand_all = true; sidebar.refresh(); vim.defer_fn(function() sections._expand_all = false end, 50)
  else sections:collapse_all(); sidebar.refresh() end
end

return M

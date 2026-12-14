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
  -- Entities / repositories moved to the Beans tab; Data lists migrations only.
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

local function append_project_sections(items, group, indent)
  local suffix = ":" .. group.root
  if #group.migrations > 0 then append(items, "migrations" .. suffix, "Migrations", group.migrations, "migration_item", indent) end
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
    for _, g in pairs(groups) do
      M._total = M._total + #g.migrations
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
  M._total = #persistence.migrations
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
  local out = {
    seg(pad .. "    ", ""),
    seg(icons.data_kinds.migration .. " ", "SpringToolsDim"),
    seg("[" .. e.kind .. "] " .. e.name, "SpringToolsDim"),
  }
  if e.version then out[#out + 1] = seg("  v" .. e.version, "SpringToolsDim") end
  return { { segments = out } }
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
  if e then sidebar.open_in_main(e.file, e.line) end
end

function M:fold_all(open)
  if open then sections._expand_all = true; sidebar.refresh(); vim.defer_fn(function() sections._expand_all = false end, 50)
  else sections:collapse_all(); sidebar.refresh() end
end

return M

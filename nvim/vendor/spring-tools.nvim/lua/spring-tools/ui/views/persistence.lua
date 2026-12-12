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

function M.header()
  local total = #persistence.entities + #persistence.repositories + #persistence.migrations
  return { { "Data (" .. total .. ")", "SpringToolsHeader" } }
end

local function append(items, key, label, list, item_type)
  local collapsed = sections:is_collapsed(key)
  items[#items + 1] = { type = "section_header", section_key = key, label = label .. "  (" .. #list .. ")", collapsed = collapsed }
  if collapsed then return end
  for _, e in ipairs(list) do
    items[#items + 1] = { type = item_type, entry = e, section_key = key }
  end
end

function M:load_items()
  persistence.build_index(scan_dir())
  M.items = {}
  append(M.items, "entities", "Entities", persistence.entities, "entity_item")
  append(M.items, "repositories", "Repositories", persistence.repositories, "repo_item")
  append(M.items, "migrations", "Migrations", persistence.migrations, "migration_item")
end

function M:render_item(item, selected)
  local hl = selected and "SpringToolsSelected" or nil
  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    return { { "  " .. icon .. " " .. item.label, selected and "SpringToolsSelected" or "SpringToolsSectionHeader" } }
  end
  local e = item.entry
  local label
  if item.type == "entity_item" then
    label = "    " .. e.name .. (e.table and ("  [" .. e.table .. "]") or "") .. (e.id_field and ("  id=" .. e.id_field) or "")
    hl = hl or "SpringToolsBeanName"
  elseif item.type == "repo_item" then
    label = "    " .. e.name .. (e.entity and ("  -> " .. e.entity) or "")
    hl = hl or "SpringToolsDim"
  else
    label = "    [" .. e.kind .. "] " .. e.name .. (e.version and ("  v" .. e.version) or "")
    hl = hl or "SpringToolsDim"
  end
  return { { label, hl or "" } }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "section_header" then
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
    local lines = persistence.trace(e.name)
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

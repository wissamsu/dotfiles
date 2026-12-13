local beans_mod = require("spring-tools.beans")
local project = require("spring-tools.project")
local sidebar = require("spring-tools.ui.sidebar")
local sections = require("spring-tools.ui.sections").new("beans")

local M = {}

M.title = "Beans"

M.items = {}

local function scan_dir()
  local proj = project.get_active_project()
  return proj and proj.root or vim.fn.getcwd()
end

local type_order = { "controllers", "services", "repositories", "components", "configurations", "beans" }
local type_labels = {
  controllers = "Controllers", services = "Services", repositories = "Repositories",
  components = "Components", configurations = "Configurations", beans = "Beans",
}

local function build_bean_items_from(grouped, section_prefix, base_indent)
  grouped = grouped or {}
  local items = {}
  for _, t in ipairs(type_order) do
    local sub = {}
    if t == "configurations" then
      for _, bean in ipairs(grouped[t] or {}) do
        table.insert(sub, { type = "bean", bean = bean, _indent = base_indent })
        for _, b in ipairs(grouped.beans or {}) do
          if b.parent == bean.name then
            table.insert(sub, { type = "bean_method", bean = b, _indent = base_indent })
          end
        end
      end
    else
      for _, bean in ipairs(grouped[t] or {}) do
        if t == "beans" and bean.parent then
          -- skip parented beans (shown under their @Configuration parent)
        else
          table.insert(sub, { type = "bean", bean = bean, _indent = base_indent })
        end
      end
    end
    if #sub > 0 then
      local sk = (section_prefix or "") .. t
      local is_collapsed = sections:is_collapsed(sk)
      items[#items + 1] = { type = "header", section_key = sk, label = type_labels[t], collapsed = is_collapsed, _indent = base_indent }
      if not is_collapsed then
        for _, item in ipairs(sub) do
          table.insert(items, item)
        end
      end
    end
  end
  return items
end

local function scan_project(proj, is_virtual)
  if is_virtual then return {} end
  beans_mod.build_index(proj.root)
  return beans_mod.group_by_type()
end

function M.header()
  local count = 0
  if project.is_multi_project() then
    for _, data in pairs(M._project_data or {}) do
      for _, t in ipairs(type_order) do
        count = count + #(data.grouped[t] or {})
      end
    end
  elseif not project.get_active_project() then
    beans_mod.beans = {}
    return { { "Spring Beans (0)", "SpringToolsHeader" } }
  else
    count = beans_mod.beans and #beans_mod.beans or 0
  end
  return { { "Spring Beans (" .. count .. ")", "SpringToolsHeader" } }
end

function M:load_items()
  local multi = project.is_multi_project()

  if not multi then
    if not beans_mod.index_built and #beans_mod.beans == 0 then
      if M._indexed then
        M.items = { { type = "loading", label = "No project detected" } }
        return
      end
      M._indexed = true
      M.items = { { type = "loading", label = "Indexing beans..." } }
      vim.defer_fn(function()
        beans_mod.build_index(scan_dir())
        sidebar.refresh()
      end, 1)
      return
    end
    M._indexed = nil
    local grouped = beans_mod.group_by_type()
    M.items = {}
    local items = build_bean_items_from(grouped)
    for _, item in ipairs(items) do
      table.insert(M.items, item)
    end
  else
    local projs = project.get_workspace_projects()
    M._project_data = {}
    M.items = {}

    local function render_proj_tree(proj_list, indent)
      indent = indent or 0
      for _, proj in ipairs(proj_list) do
        local data = M._project_data[proj.root]
        if not data then
          local grouped = scan_project(proj, proj.is_virtual)
          M._project_data[proj.root] = { name = proj.name, grouped = grouped, bean_count = proj.is_virtual and 0 or #beans_mod.beans }
          data = M._project_data[proj.root]
        end
        local sk = "proj:" .. proj.root
        if sections.collapsed[sk] == nil then sections.collapsed[sk] = false end
        local is_collapsed = sections:is_collapsed(sk)
        M.items[#M.items + 1] = { type = "project_header", label = data.name, project_root = proj.root, section_key = sk, collapsed = is_collapsed, _indent = indent }
        if not is_collapsed then
          local items = build_bean_items_from(data.grouped, "beans:" .. proj.root .. ":", 1)
          for _, item in ipairs(items) do
            table.insert(M.items, item)
          end
          if proj.children and #proj.children > 0 then
            render_proj_tree(proj.children, indent + 1)
          end
        end
      end
    end

    -- Pre-scan all projects
    for _, proj in ipairs(projs) do
      if not M._project_data[proj.root] then
        local grouped = scan_project(proj, proj.is_virtual)
        M._project_data[proj.root] = { name = proj.name, grouped = grouped, bean_count = proj.is_virtual and 0 or #beans_mod.beans }
      end
    end

    local top_level = {}
    for _, proj in ipairs(projs) do
      if proj.is_top_level == nil or proj.is_top_level then table.insert(top_level, proj) end
    end
    render_proj_tree(top_level)
  end
end

function M:render_item(item, selected)
  if item.type == "loading" then
    local hl = selected and "SpringToolsSelected" or "SpringToolsDim"
    return { { "  " .. item.label, hl } }
  end
  if item.type == "project_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pad = item._indent and string.rep("  ", item._indent) or ""
    local hl = selected and "SpringToolsSelected" or "SpringToolsSectionHeader"
    return { { pad .. icon .. " " .. item.label, hl } }
  end
  if item.type == "header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pad = item._indent and string.rep("  ", item._indent + 1) or "  "
    local hl = selected and "SpringToolsSelected" or "SpringToolsBeanHeader"
    return { { pad .. icon .. " " .. item.label, hl } }
  end
  if item.type == "bean_method" then
    local pad = item._indent and string.rep("  ", item._indent + 4) or "        "
    local hl = selected and "SpringToolsSelected" or "SpringToolsBeanMethod"
    return { { pad .. "@" .. item.bean.name .. "()", hl } }
  end
  local pad = item._indent and string.rep("  ", item._indent + 3) or "      "
  local icons = require("spring-tools.ui.icons")
  local icon = icons.bean_types[item.bean.type]
  local icon_hl = icons.bean_type_hl[item.bean.type] or "SpringToolsAccent"
  local sel = selected and "SpringToolsSelected" or nil
  local out = {
    { pad, sel or "" },
    { (icon and (icon .. " ") or ""), sel or icon_hl },
    { item.bean.name, sel or "SpringToolsBeanName" },
  }
  if item.bean.dependencies and #item.bean.dependencies > 0 then
    out[#out + 1] = { "  (" .. #item.bean.dependencies .. ")", sel or "SpringToolsDim" }
  end
  return { { segments = out } }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "project_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  if item.type == "header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  local bean = item.bean
  if item.type == "bean_method" or not bean or bean.type == "beans" then
    sidebar.open_in_main(bean.file, bean.line)
    return
  end
  local deps = bean.dependencies or {}
  local dependents = beans_mod.find_dependents(bean.name)
  if #deps == 0 and #dependents == 0 then
    sidebar.open_in_main(bean.file, bean.line)
    return
  end
  local actions = {
    { label = "Jump to definition", fn = function()
      sidebar.open_in_main(bean.file, bean.line)
    end },
    { label = "Dependencies (" .. #deps .. ")", fn = function()
      if #deps == 0 then
        require("spring-tools.utils").notify("No bean dependencies detected", vim.log.levels.INFO)
        return
      end
      local items = {}
      for _, name in ipairs(deps) do
        local target = nil
        for _, b in ipairs(beans_mod.beans) do
          if b.name == name and b.type ~= "beans" then target = b; break end
        end
        items[#items + 1] = { name = name, bean = target }
      end
      require("spring-tools.utils").pick(items, {
        prompt_title = " Dependencies of " .. bean.name .. " ",
        entry_maker = function(dep)
          return { value = dep, display = dep.name, ordinal = dep.name }
        end,
      }, function(dep)
        if dep.bean then
          sidebar.open_in_main(dep.bean.file, dep.bean.line)
        else
          require("spring-tools.utils").notify("Bean not found: " .. dep.name, vim.log.levels.WARN)
        end
      end)
    end },
    { label = "Dependents (" .. #dependents .. ")", fn = function()
      if #dependents == 0 then
        require("spring-tools.utils").notify("No dependent beans detected", vim.log.levels.INFO)
        return
      end
      require("spring-tools.utils").pick(dependents, {
        prompt_title = " Beans depending on " .. bean.name .. " ",
        entry_maker = function(dep)
          return { value = dep, display = dep.name, ordinal = dep.name }
        end,
      }, function(dep)
        sidebar.open_in_main(dep.file, dep.line)
      end)
    end },
  }
  local sidebar_win = sidebar.win
  if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
    pcall(vim.api.nvim_set_current_win, sidebar_win)
  end
  local labels = vim.tbl_map(function(a) return a.label end, actions)
  local map = {}
  for _, a in ipairs(actions) do map[a.label] = a.fn end
  vim.ui.select(labels, { prompt = bean.name .. ":" }, function(choice)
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

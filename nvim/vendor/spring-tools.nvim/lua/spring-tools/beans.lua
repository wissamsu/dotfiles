local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local jp = require("spring-tools.java_parser")
local indexer = require("spring-tools.indexer")

local M = {}

M.beans = {}
M.index_built = false

local function cache_lookup(project_root, current_files)
  local cache_key = "bean_index_v2:" .. project_root
  if not (utils.cache.data and utils.cache.data[cache_key]) then return false end
  local cached = utils.cache.data[cache_key]
  local valid = true
  for _, entry in ipairs(cached) do
    if utils.file_modified_since(entry.file, entry.mtime) then
      valid = false
      break
    end
  end
  -- notice new/deleted files too: stored signature is file->mtime for
  -- every scanned file (separate key keeps the array cache JSON-safe)
  if valid then
    local sig = utils.cache.data[cache_key .. ":files"]
    if not sig then
      valid = false
    else
      local current = current_files or utils.find_java_files(project_root)
      local n = 0
      for _ in pairs(sig) do n = n + 1 end
      if n ~= #current then valid = false end
      if valid then
        for _, f in ipairs(current) do
          if sig[f] == nil or utils.file_modified_since(f, sig[f]) then valid = false; break end
        end
      end
    end
  end
  if valid then
    M.beans = cached
    M.index_built = true
    return true
  end
  return false
end

local function new_state()
  return { deps_by_class = {}, annotations_by_class = {}, filesig = {} }
end

local function process_file(state, file)
  local mtime = vim.fn.getftime(file)
  state.filesig[file] = mtime
  local parsed = jp.parse_file_cached(file)
  if not parsed then return end

  for _, t in ipairs(jp.collect_types(parsed)) do
    if t.name then
      local raw_deps = jp.collect_dependencies(parsed, t)
      if raw_deps and #raw_deps > 0 then state.deps_by_class[t.name] = raw_deps end
      local names = {}
      for _, ann in ipairs(t.annotations or {}) do names[#names + 1] = ann.name end
      state.annotations_by_class[t.name] = names
    end
  end

  for _, bean in ipairs(jp.find_beans(parsed, file)) do
    table.insert(M.beans, {
      name = bean.name,
      type = bean.type,
      file = file,
      line = bean.line,
      mtime = mtime,
      annotation_names = state.annotations_by_class[bean.name],
    })
  end

  for _, bm in ipairs(jp.find_bean_methods(parsed, file)) do
    table.insert(M.beans, {
      name = bm.name,
      type = "beans",
      parent = bm.parent,
      file = file,
      line = bm.line,
      mtime = mtime,
    })
  end
  -- shared parse: cache owns cleanup (indexer)
end

local function finish(state, project_root)
  local deps_by_class = state.deps_by_class
  local bean_names = {}
  for _, bean in ipairs(M.beans) do
    if bean.type ~= "beans" then bean_names[bean.name] = true end
  end
  for _, bean in ipairs(M.beans) do
    if bean.type ~= "beans" then
      local deps = {}
      local seen_deps = {}
      for _, raw in ipairs(deps_by_class[bean.name] or {}) do
        for token in tostring(raw):gmatch("[%a_][%w_]*") do
          if bean_names[token] and token ~= bean.name and not seen_deps[token] then
            seen_deps[token] = true
            deps[#deps + 1] = token
          end
        end
      end
      table.sort(deps)
      bean.dependencies = deps
    end
  end

  local cache_key = "bean_index_v2:" .. project_root
  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data[cache_key] = M.beans
  utils.cache.data[cache_key .. ":files"] = state.filesig
  utils.mark_dirty()
  utils.save_cache()

  M.index_built = true
  return M.beans
end

function M.build_index(dir)
  dir = dir or vim.fn.getcwd()
  local project_root = utils.find_project_root(dir)
  if not project_root then
    return {}
  end
  M.beans = {}
  if cache_lookup(project_root) then return M.beans end
  local state = new_state()
  for _, file in ipairs(utils.find_java_files(project_root)) do
    process_file(state, file)
  end
  return finish(state, project_root)
end

-- Non-blocking variant: file discovery in a background job, then files
-- processed in small time-sliced chunks (indexer.each_chunked) so the UI
-- stays responsive. cb(beans) fires on the main loop when done.
-- Concurrent calls for the same root share one run.
M._async_pending = nil
function M.build_index_async(dir, cb)
  cb = cb or function() end
  local project_root = utils.find_project_root(dir or vim.fn.getcwd())
  if not project_root then cb({}); return end
  local pending = M._async_pending
  if pending and pending.root == project_root then
    pending.cbs[#pending.cbs + 1] = cb
    return
  end
  pending = { root = project_root, cbs = { cb } }
  M._async_pending = pending
  local function drain(result)
    M._async_pending = nil
    for _, fn in ipairs(pending.cbs) do fn(result) end
  end
  utils.find_files_async(project_root, { "*.java", "*.kt" }, function(files)
    M.beans = {}
    if cache_lookup(project_root, files) then drain(M.beans); return end
    local state = new_state()
    indexer.each_chunked(files, function(f) process_file(state, f) end,
      { label = "Indexing beans" },
      function() drain(finish(state, project_root)) end)
  end)
end

function M.group_by_type()
  local grouped = {
    controllers = {},
    services = {},
    repositories = {},
    components = {},
    configurations = {},
    beans = {},
  }

  for _, bean in ipairs(M.beans) do
    local t = bean.type
    if grouped[t] then
      table.insert(grouped[t], bean)
    else
      table.insert(grouped.components, bean)
    end
  end

  return grouped
end

function M.explore()
  if not M.index_built then
    M.build_index()
  end

  local grouped = M.group_by_type()
  local total = #M.beans

  local type_labels = {
    controllers = "Controllers",
    services = "Services",
    repositories = "Repositories",
    components = "Components",
    configurations = "Configurations",
    beans = "Beans",
  }

  local type_order = { "controllers", "services", "repositories", "components", "configurations", "beans" }

  local items = {}
  for _, t in ipairs(type_order) do
    if #grouped[t] > 0 then
      table.insert(items, { label = type_labels[t], type = "header" })
      for _, bean in ipairs(grouped[t]) do
        table.insert(items, { label = "  " .. bean.name, type = "bean", bean = bean })
      end
    end
  end

  if #items == 0 then
    utils.notify("No Spring beans detected", vim.log.levels.INFO)
    return
  end

  local buf, win
  local function refresh_view()
    M.build_index()
    M.explore()
  end

  local function navigate(item)
    if item.type == "bean" then
      local bean = item.bean
      vim.cmd("edit " .. bean.file)
      vim.api.nvim_win_set_cursor(0, { bean.line, 0 })
      vim.cmd("normal! zz")
    end
  end

  utils.pick(items, {
    prompt_title = " Spring Beans (" .. total .. ") ",
    entry_maker = function(item)
      if item.type == "header" then
        return { value = item, display = item.label, ordinal = item.label }
      else
        return { value = item, display = item.label, ordinal = item.bean.name }
      end
    end,
  }, navigate)
end

function M.find_dependents(name)
  local result = {}
  for _, bean in ipairs(M.beans) do
    for _, dep in ipairs(bean.dependencies or {}) do
      if dep == name then
        result[#result + 1] = bean
        break
      end
    end
  end
  return result
end

function M.find_cycles()
  local by_name = {}
  for _, bean in ipairs(M.beans) do
    if bean.type ~= "beans" then by_name[bean.name] = bean end
  end
  local state = {}
  local cycles = {}
  local seen_cycle = {}

  local function visit(name, path)
    if state[name] == 1 then
      local start = 1
      for i, n in ipairs(path) do
        if n == name then start = i; break end
      end
      local cycle = {}
      for i = start, #path do cycle[#cycle + 1] = path[i] end
      cycle[#cycle + 1] = name
      local key = table.concat(cycle, "->")
      if not seen_cycle[key] then
        seen_cycle[key] = true
        cycles[#cycles + 1] = cycle
      end
      return
    end
    if state[name] == 2 or not by_name[name] then return end
    state[name] = 1
    path[#path + 1] = name
    for _, dep in ipairs(by_name[name].dependencies or {}) do
      visit(dep, path)
    end
    table.remove(path)
    state[name] = 2
  end

  for name in pairs(by_name) do visit(name, {}) end
  return cycles
end

function M.find_unused()
  local referenced = {}
  for _, bean in ipairs(M.beans) do
    for _, dep in ipairs(bean.dependencies or {}) do
      referenced[dep] = true
    end
  end
  local entry_annotations = {
    RestController = true, Controller = true, SpringBootApplication = true,
    Configuration = true, Scheduled = true, KafkaListener = true,
    RabbitListener = true, JmsListener = true, EventListener = true,
  }
  local unused = {}
  for _, bean in ipairs(M.beans) do
    if bean.type ~= "beans" and not referenced[bean.name] then
      local entry = bean.type == "controllers" or bean.type == "configurations"
      for _, ann in ipairs(bean.annotation_names or {}) do
        if entry_annotations[ann] then entry = true end
      end
      local name = bean.name or ""
      if not entry and not name:match("Application$") and not name:match("Runner$")
        and not name:match("Config$") and not name:match("Configuration$") then
        unused[#unused + 1] = bean
      end
    end
  end
  return unused
end

-- ---------------------------------------------------------------------------
-- Dependency graph export (mermaid / plantuml / dot). Pure builders operate
-- on the current index (M.beans) so they are unit-testable headlessly.
-- ---------------------------------------------------------------------------

local function escape_id(name)
  return tostring(name):gsub("[^%w_]", "_")
end

local function class_beans()
  local out, by_name = {}, {}
  for _, b in ipairs(M.beans) do
    if b.type ~= "beans" then out[#out + 1] = b; by_name[b.name] = b end
  end
  return out, by_name
end

--- Annotations that affect how a bean is wired; shown in graph labels.
local function wiring_attrs(bean)
  local attrs = {}
  for _, a in ipairs(bean.annotation_names or {}) do
    if a == "Primary" or a == "Lazy" or a == "Scope" or a == "Conditional"
      or a == "Profile" or a == "Qualifier" then
      attrs[#attrs + 1] = "@" .. a
    end
  end
  return attrs
end
M._wiring_attrs = wiring_attrs

function M.graph_mermaid()
  local beans = class_beans()
  local lines = { "graph TD" }
  for _, b in ipairs(beans) do
    local label = b.name
    local attrs = wiring_attrs(b)
    if #attrs > 0 then label = label .. "\\n" .. table.concat(attrs, " ") end
    lines[#lines + 1] = ("    %s[%s]"):format(escape_id(b.name), label:gsub("%[", "("):gsub("%]", ")"))
  end
  for _, b in ipairs(beans) do
    for _, dep in ipairs(b.dependencies or {}) do
      lines[#lines + 1] = ("    %s --> %s"):format(escape_id(b.name), escape_id(dep))
    end
  end
  return table.concat(lines, "\n") .. "\n"
end

function M.graph_plantuml()
  local beans = class_beans()
  local lines = { "@startuml", "skinparam componentStyle rectangle" }
  for _, b in ipairs(beans) do
    lines[#lines + 1] = ('component "%s" as %s'):format(b.name, escape_id(b.name))
  end
  for _, b in ipairs(beans) do
    for _, dep in ipairs(b.dependencies or {}) do
      lines[#lines + 1] = ("    %s --> %s"):format(escape_id(b.name), escape_id(dep))
    end
  end
  lines[#lines + 1] = "@enduml"
  return table.concat(lines, "\n") .. "\n"
end

function M.graph_dot()
  local beans = class_beans()
  local lines = { "digraph spring_beans {", '  rankdir=LR;', '  node [shape=box];' }
  for _, b in ipairs(beans) do
    lines[#lines + 1] = ('  %s [label="%s"];'):format(escape_id(b.name), b.name)
  end
  for _, b in ipairs(beans) do
    for _, dep in ipairs(b.dependencies or {}) do
      lines[#lines + 1] = ("  %s -> %s;"):format(escape_id(b.name), escape_id(dep))
    end
  end
  lines[#lines + 1] = "}"
  return table.concat(lines, "\n") .. "\n"
end

M._graph_mermaid = M.graph_mermaid
M._graph_plantuml = M.graph_plantuml
M._graph_dot = M.graph_dot

function M.export_graph(format, dest)
  M.build_index()
  format = format or "mermaid"
  local content
  if format == "plantuml" then content = M.graph_plantuml()
  elseif format == "dot" then content = M.graph_dot()
  else content = M.graph_mermaid(); format = "mermaid" end
  dest = dest or (vim.fn.getcwd() .. "/spring-beans-graph." .. ({ mermaid = "mmd", plantuml = "puml", dot = "dot" })[format])
  local f = io.open(dest, "w")
  if not f then utils.notify("Could not write " .. dest, vim.log.levels.ERROR); return nil end
  f:write(content); f:close()
  vim.fn.setreg("+", content)
  utils.notify(("Bean graph (%s) written to %s and copied to clipboard"):format(format, dest))
  return dest
end

function M.jump_to_bean(name)
  for _, bean in ipairs(M.beans) do
    if bean.name == name then
      vim.cmd("edit " .. bean.file)
      vim.api.nvim_win_set_cursor(0, { bean.line, 0 })
      vim.cmd("normal! zz")
      return
    end
  end
  utils.notify("Bean not found: " .. name, vim.log.levels.WARN)
end

return M

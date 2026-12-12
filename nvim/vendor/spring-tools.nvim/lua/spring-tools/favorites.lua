local utils = require("spring-tools.utils")

local M = {}

local function store()
  if not utils.cache.data then utils.cache.data = {} end
  if not utils.cache.data.favorites_v1 then utils.cache.data.favorites_v1 = {} end
  if not utils.cache.data.recents_v1 then utils.cache.data.recents_v1 = {} end
  return utils.cache.data.favorites_v1, utils.cache.data.recents_v1
end

local function entry_from_item(item)
  if not item then return nil end
  local entry
  if item.type == "endpoint" and item.endpoint then
    local ep = item.endpoint
    entry = {
      kind = "endpoint", protocol = "rest",
      label = ep.method .. " " .. ep.path,
      method = ep.method, path = ep.path,
      file = ep.file, line = ep.line,
      project_root = item.project_root,
    }
  elseif item.type == "grpc_endpoint" and item.endpoint then
    local ep = item.endpoint
    entry = {
      kind = "grpc_endpoint", protocol = "grpc",
      label = "gRPC " .. (ep.path or ""),
      path = ep.path, service = ep.service, rpc = ep.rpc,
      file = ep.file, line = ep.line,
      project_root = item.project_root,
    }
  elseif item.type == "graphql_endpoint" and item.endpoint then
    local ep = item.endpoint
    entry = {
      kind = "graphql_endpoint", protocol = "graphql",
      label = "GraphQL " .. (ep.operation or "QUERY") .. " " .. (ep.name or ""),
      path = ep.path, operation = ep.operation, name = ep.name,
      file = ep.file, line = ep.line,
      project_root = item.project_root,
    }
  elseif item.type == "bean" and item.bean then
    entry = {
      kind = "bean", label = item.bean.name,
      file = item.bean.file, line = item.bean.line,
    }
  elseif (item.type == "prop" or item.type == "meta_prop") then
    local prop = item.prop or item.entry
    if not prop then return nil end
    entry = {
      kind = "config",
      label = prop.key or prop.name,
      file = prop.file, line = prop.line,
    }
  elseif item.type == "class" and item.test then
    entry = {
      kind = "test_class", label = item.test.class,
      file = item.test.file, line = item.test.methods and item.test.methods[1] and item.test.methods[1].line or 1,
      data = { full_class = item.test.full_class },
    }
  elseif item.type == "method" and item.test and item.method then
    entry = {
      kind = "test_method", label = item.test.class .. "#" .. item.method.name,
      file = item.test.file, line = item.method.line,
      data = { full_class = item.test.full_class, method = item.method.name },
    }
  elseif item.type == "event_item" and item.entry then
    local ev = item.entry
    entry = {
      kind = "event", label = ev.kind .. ": " .. (ev.name or ""),
      file = ev.file, line = ev.line,
    }
  end
  if not entry then return nil end
  entry.key = entry.kind .. ":" .. (entry.label or "") .. ":" .. tostring(entry.file or "") .. ":" .. tostring(entry.line or "")
  return entry
end

function M.is_favorite(item)
  local entry = entry_from_item(item)
  if not entry then return false end
  local favorites = store()
  for _, fav in ipairs(favorites) do
    if fav.key == entry.key then return true end
  end
  return false
end

function M.toggle_selected()
  local sidebar = require("spring-tools.ui.sidebar")
  local item = sidebar.get_selected()
  local entry = entry_from_item(item)
  if not entry then
    utils.notify("Nothing to favorite here", vim.log.levels.INFO)
    return
  end
  local favorites = store()
  for i, fav in ipairs(favorites) do
    if fav.key == entry.key then
      table.remove(favorites, i)
      utils.mark_dirty()
      utils.save_cache()
      utils.notify("Removed favorite: " .. entry.label)
      return
    end
  end
  favorites[#favorites + 1] = entry
  utils.mark_dirty()
  utils.save_cache()
  utils.notify("Favorited: " .. entry.label)
end

local function record(entry)
  if not entry then return end
  local _, recents = store()
  for i = #recents, 1, -1 do
    if recents[i].key == entry.key then table.remove(recents, i) end
  end
  recents[#recents + 1] = entry
  while #recents > 50 do table.remove(recents, 1) end
  utils.mark_dirty()
  utils.save_cache()
end

function M.record_selected()
  local sidebar = require("spring-tools.ui.sidebar")
  record(entry_from_item(sidebar.get_selected()))
end

function M.record_entry(entry)
  record(entry)
end

local function open_entry(entry)
  if entry.file and vim.fn.filereadable(entry.file) == 1 then
    require("spring-tools.ui.sidebar").open_in_main(entry.file, entry.line)
  else
    utils.notify("No source location for: " .. (entry.label or ""), vim.log.levels.WARN)
  end
end

local function pick_entries(entries, title, list_kind)
  if #entries == 0 then
    utils.notify("No entries in " .. title, vim.log.levels.INFO)
    return
  end
  utils.pick(entries, {
    prompt_title = " " .. title .. " (" .. #entries .. ") ",
    entry_maker = function(entry)
      return {
        value = entry,
        display = entry.label .. (entry.kind and ("  [" .. entry.kind .. "]") or ""),
        ordinal = entry.label .. " " .. (entry.kind or ""),
      }
    end,
  }, function(entry)
    local actions = {
      { label = "Jump", fn = function() open_entry(entry) end },
      { label = "Copy label", fn = function()
        vim.fn.setreg("+", entry.label)
        utils.notify("Copied")
      end },
    }
    actions[#actions + 1] = { label = "Remove from list", fn = function()
      local favorites, recents = store()
      local list = list_kind == "recents" and recents or favorites
      for i, fav in ipairs(list) do
        if fav.key == entry.key then table.remove(list, i); break end
      end
      utils.mark_dirty()
      utils.save_cache()
      utils.notify("Removed")
    end }
    utils.pick(actions, { prompt_title = entry.label }, function(action)
      if action then action.fn() end
    end)
  end)
end

function M.pick()
  local favorites = store()
  pick_entries(favorites, "Favorites", "favorites")
end

function M.pick_recents()
  local _, recents = store()
  pick_entries(vim.deepcopy(recents), "Recent", "recents")
end

return M

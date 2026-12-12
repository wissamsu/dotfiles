local utils = require("spring-tools.utils")

local M = {}

local function storage()
  if not utils.cache.data then utils.cache.data = {} end
  if not utils.cache.data.saved_requests_v1 then utils.cache.data.saved_requests_v1 = {} end
  return utils.cache.data.saved_requests_v1
end

local function save_cache()
  utils.mark_dirty()
  utils.save_cache()
end

local function key_for(endpoint)
  return tostring(endpoint.method or "GET") .. " " .. tostring(endpoint.path or "")
end

local function last_args(endpoint)
  local data = utils.cache.data or {}
  return data["last_curl_args:" .. key_for(endpoint)] or ""
end

function M.save(endpoint, extra_args, name, project_root)
  local list = storage()
  list[#list + 1] = {
    id = tostring(os.time()) .. "-" .. tostring(math.random(100000)),
    name = name,
    method = endpoint.method or "GET",
    path = endpoint.path or "/",
    extra_args = extra_args or "",
    project_root = project_root or endpoint.project_root,
    created = os.time(),
  }
  save_cache()
  utils.notify("Saved request: " .. name)
end

function M.save_from_endpoint(endpoint, project_root)
  local http = require("spring-tools.http_client")
  local default = last_args(endpoint)
  http._show_curl_input(endpoint, default, function(args)
    vim.ui.input({
      prompt = "Request name: ",
      default = endpoint.method .. " " .. endpoint.path,
    }, function(name)
      if not name or name == "" then return end
      M.save(endpoint, args, name, project_root)
    end)
  end)
end

function M.list(project_root)
  local result = {}
  for _, entry in ipairs(storage()) do
    if not project_root or not entry.project_root or entry.project_root == project_root then
      result[#result + 1] = entry
    end
  end
  return result
end

local function shell_split(text)
  local tokens = {}
  local current = {}
  local in_str = nil
  local i = 1
  while i <= #text do
    local ch = text:sub(i, i)
    if in_str then
      if ch == "\\" and i < #text then
        current[#current + 1] = text:sub(i + 1, i + 1)
        i = i + 2
      elseif ch == in_str then
        in_str = nil
        i = i + 1
      else
        current[#current + 1] = ch
        i = i + 1
      end
    elseif ch == '"' or ch == "'" then
      in_str = ch
      i = i + 1
    elseif ch:match("%s") then
      if #current > 0 then
        tokens[#tokens + 1] = table.concat(current)
        current = {}
      end
      i = i + 1
    else
      current[#current + 1] = ch
      i = i + 1
    end
  end
  if #current > 0 then tokens[#tokens + 1] = table.concat(current) end
  return tokens
end

local function decode_args(extra_args)
  local headers = {}
  local body = nil
  local tokens = shell_split(extra_args or "")
  local i = 1
  while i <= #tokens do
    local token = tokens[i]
    if token == "-H" or token == "--header" then
      if tokens[i + 1] then headers[#headers + 1] = tokens[i + 1] end
      i = i + 2
    elseif token == "-d" or token == "--data" or token == "--data-raw" or token == "--data-binary" then
      if tokens[i + 1] then body = tokens[i + 1] end
      i = i + 2
    elseif token:sub(1, 2) == "-H" and #token > 2 then
      headers[#headers + 1] = token:sub(3)
      i = i + 1
    elseif token:sub(1, 2) == "-d" and #token > 2 then
      body = token:sub(3)
      i = i + 1
    else
      i = i + 1
    end
  end
  return headers, body
end

function M.export_http(entry, root)
  local port = "8080"
  if entry.project_root then
    port = require("spring-tools.ports").get_http_port(entry.project_root) or port
  end
  local headers, body = decode_args(entry.extra_args)
  local lines = {
    "### " .. entry.name,
  }
  if entry.extra_args and entry.extra_args ~= "" then
    lines[#lines + 1] = "# curl args: " .. entry.extra_args
  end
  lines[#lines + 1] = entry.method .. " http://localhost:" .. port .. entry.path
  for _, header in ipairs(headers) do lines[#lines + 1] = header end
  if body then
    lines[#lines + 1] = ""
    lines[#lines + 1] = body
  end
  lines[#lines + 1] = ""

  root = root or entry.project_root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local path = root .. "/requests.http"
  local file = io.open(path, "a+")
  if not file then
    utils.notify("Could not write " .. path, vim.log.levels.ERROR)
    return
  end
  file:write(table.concat(lines, "\n"))
  file:close()
  utils.notify("Exported to " .. path)
end

function M.send(entry)
  local http = require("spring-tools.http_client")
  http.send({
    method = entry.method,
    path = entry.path,
    project_root = entry.project_root,
  }, entry.extra_args or "", entry.path)
end

function M.remove(entry)
  local list = storage()
  for i, item in ipairs(list) do
    if item.id == entry.id then
      table.remove(list, i)
      save_cache()
      utils.notify("Deleted request: " .. entry.name)
      return
    end
  end
end

function M.pick(root)
  local list = M.list(root)
  if #list == 0 then
    utils.notify("No saved requests yet. Use an endpoint's 'Save request' action.", vim.log.levels.INFO)
    return
  end
  utils.pick(list, {
    prompt_title = " Saved Requests (" .. #list .. ") ",
    entry_maker = function(entry)
      return {
        value = entry,
        display = entry.name .. "  (" .. entry.method .. " " .. entry.path .. ")",
        ordinal = entry.name .. " " .. entry.method .. " " .. entry.path,
      }
    end,
  }, function(entry)
    local actions = {
      { label = "Send request", fn = function() M.send(entry) end },
      { label = "Copy curl args", fn = function()
        vim.fn.setreg("+", entry.extra_args or "")
        utils.notify("Curl args copied")
      end },
      { label = "Export to requests.http", fn = function() M.export_http(entry, root) end },
      { label = "Delete", fn = function() M.remove(entry) end },
    }
    utils.pick(actions, { prompt_title = entry.name }, function(action)
      if action then action.fn() end
    end)
  end)
end

-- ---------------------------------------------------------------------------
-- Response history (status/time/size per send, newest first, capped)
-- ---------------------------------------------------------------------------

local HISTORY_CAP = 200

local function history_store()
  if not utils.cache.data then utils.cache.data = {} end
  if not utils.cache.data.response_history_v1 then utils.cache.data.response_history_v1 = {} end
  return utils.cache.data.response_history_v1
end

function M.record_history(entry)
  local hist = history_store()
  table.insert(hist, 1, {
    method = entry.method, path = entry.path, project_root = entry.project_root,
    args = entry.args, status = entry.status, time = entry.time, size = entry.size,
    at = entry.at or os.time(),
  })
  while #hist > HISTORY_CAP do table.remove(hist) end
  save_cache()
end

function M.history(project_root)
  local out = {}
  for _, e in ipairs(history_store()) do
    if not project_root or not e.project_root or e.project_root == project_root then
      out[#out + 1] = e
    end
  end
  return out
end

function M.pick_history(root)
  local hist = M.history(root)
  if #hist == 0 then utils.notify("No request history yet", vim.log.levels.INFO); return end
  utils.pick(hist, {
    prompt_title = " Request History (" .. #hist .. ") ",
    entry_maker = function(e)
      return {
        value = e,
        display = ("%-8s %-40s %s  %s  %s"):format(
          tostring(e.method), tostring(e.path),
          e.status and ("→ " .. e.status) or "→ ?", e.time or "", e.size or ""),
        ordinal = tostring(e.method) .. " " .. tostring(e.path),
      }
    end,
  }, function(e)
    vim.ui.select({ "Re-send", "Copy curl args", "Show detail" }, { prompt = tostring(e.method) .. " " .. tostring(e.path) .. ": " },
      function(choice)
        if not choice then return end
        if choice == "Re-send" then
          M.send({ method = e.method, path = e.path, project_root = e.project_root }, e.args or "", e.path)
        elseif choice:find("Copy") then
          vim.fn.setreg("+", e.args or "")
          utils.notify("Curl args copied")
        else
          utils.notify(vim.inspect(e))
        end
      end)
  end)
end

return M

local utils = require("spring-tools.utils")
local jp = require("spring-tools.java_parser")

local M = {}

M.scheduled = {}
M.messaging = {}
M.listeners = {}

local messaging_annotations = {
  KafkaListener = { broker = "Kafka", arg = "topics", fallback = "topicPattern" },
  RabbitListener = { broker = "RabbitMQ", arg = "queues" },
  JmsListener = { broker = "JMS", arg = "destination" },
  SqsListener = { broker = "SQS", arg = nil },
  StreamListener = { broker = "Spring Cloud Stream", arg = nil },
  CloudStream = { broker = "Spring Cloud Stream", arg = nil },
}

local event_annotations = {
  EventListener = true,
  TransactionalEventListener = true,
  EventHandler = true,
}

local function annotation_inner(text)
  if not text then return "" end
  return text:match("%((.*)%)") or ""
end

local function annotation_arg(text, name)
  local inner = annotation_inner(text)
  if name then
    local value = inner:match(name .. '%s*=%s*%[?%s*"([^"]*)"')
      or inner:match(name .. "%s*=%s*%[?%s*'([^']*)'")
    if value then return value end
  end
  return nil
end

local function annotation_strings(text)
  local values = {}
  for value in annotation_inner(text):gmatch('"([^"]*)"') do
    values[#values + 1] = value
  end
  for value in annotation_inner(text):gmatch("'([^']*)'") do
    values[#values + 1] = value
  end
  return values
end

local function schedule_description(text)
  local cron = annotation_arg(text, "cron")
  if cron then return "cron: " .. cron end
  local fixed_rate = annotation_arg(text, "fixedRate")
  if fixed_rate then return "fixedRate: " .. fixed_rate .. "ms" end
  local fixed_delay = annotation_arg(text, "fixedDelay")
  if fixed_delay then return "fixedDelay: " .. fixed_delay .. "ms" end
  local initial_delay = annotation_arg(text, "initialDelay")
  if initial_delay then return "initialDelay: " .. initial_delay .. "ms" end
  return "scheduled"
end

local function target_description(spec, text)
  if spec.arg then
    local value = annotation_arg(text, spec.arg)
    if value then return value end
  end
  local values = annotation_strings(text)
  if #values > 0 then return table.concat(values, ", ") end
  return "listener"
end

local function cache_valid(cached)
  if not cached or not cached.mtimes then return false end
  for file, mtime in pairs(cached.mtimes) do
    if utils.file_modified_since(file, mtime) then return false end
  end
  return true
end

function M.build_index(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then return M end
  local cache_key = "events_index_v1:" .. root
  local cached = utils.cache.data and utils.cache.data[cache_key]
  if cached and cache_valid(cached) then
    M.scheduled = cached.scheduled or {}
    M.messaging = cached.messaging or {}
    M.listeners = cached.listeners or {}
    return M
  end

  M.scheduled = {}
  M.messaging = {}
  M.listeners = {}
  local mtimes = {}

  for _, file in ipairs(utils.find_java_files(root)) do
    mtimes[file] = vim.fn.getftime(file)
    local parsed = jp.parse_file_cached(file)
    if parsed then
      for _, method in ipairs(jp.collect_methods(parsed)) do
        for _, ann in ipairs(method.annotations or {}) do
          if ann.name == "Scheduled" or ann.name == "Schedules" then
            M.scheduled[#M.scheduled + 1] = {
              kind = "scheduled",
              annotation = ann.name,
              name = method.name,
              type_name = method.parent_name,
              schedule = schedule_description(ann.text),
              annotation_text = ann.text,
              file = file,
              line = method.line,
            }
          elseif messaging_annotations[ann.name] then
            local spec = messaging_annotations[ann.name]
            M.messaging[#M.messaging + 1] = {
              kind = "messaging",
              annotation = ann.name,
              broker = spec.broker,
              target = target_description(spec, ann.text),
              name = method.name,
              type_name = method.parent_name,
              file = file,
              line = method.line,
            }
          elseif event_annotations[ann.name] then
            M.listeners[#M.listeners + 1] = {
              kind = "event",
              annotation = ann.name,
              name = method.name,
              type_name = method.parent_name,
              file = file,
              line = method.line,
            }
          end
        end
      end
      -- shared parse: cache owns cleanup (indexer)
    end
  end

  table.sort(M.scheduled, function(a, b)
    if a.type_name ~= b.type_name then return (a.type_name or "") < (b.type_name or "") end
    return (a.name or "") < (b.name or "")
  end)
  table.sort(M.messaging, function(a, b)
    if a.broker ~= b.broker then return (a.broker or "") < (b.broker or "") end
    return (a.target or "") < (b.target or "")
  end)
  table.sort(M.listeners, function(a, b)
    return (a.type_name or "") < (b.type_name or "")
  end)

  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data[cache_key] = {
    scheduled = M.scheduled,
    messaging = M.messaging,
    listeners = M.listeners,
    mtimes = mtimes,
  }
  utils.mark_dirty()
  utils.save_cache()
  return M
end

function M.all(root)
  M.build_index(root)
  local result = {}
  for _, item in ipairs(M.scheduled) do result[#result + 1] = item end
  for _, item in ipairs(M.messaging) do result[#result + 1] = item end
  for _, item in ipairs(M.listeners) do result[#result + 1] = item end
  return result
end

return M

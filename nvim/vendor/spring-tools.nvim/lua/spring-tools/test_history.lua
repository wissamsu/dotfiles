local utils = require("spring-tools.utils")
local config = require("spring-tools.config")

local M = {}

local function path()
  return (config.options.cache_dir or (vim.fn.stdpath("cache") .. "/spring-tools")) .. "/test-history.json"
end

local function load()
  local ok, data = pcall(function()
    local f = io.open(path(), "r")
    if not f then return {} end
    local c = f:read("*a"); f:close()
    return vim.json.decode(c)
  end)
  if ok and type(data) == "table" then return data end
  return {}
end

local function save(data)
  local ok, err = pcall(function()
    local f = io.open(path(), "w")
    if not f then error("cannot write " .. path()) end
    f:write(vim.json.encode(data)); f:close()
  end)
  if not ok then utils.notify("test-history save failed: " .. tostring(err), vim.log.levels.WARN) end
end

--- Record one run. results_by_class: { [Class] = { [method] = "passed|failed|skipped" } }
--- durations: optional { ["Class#method"] = seconds }
function M.record(results_by_class, durations, proj_root)
  local data = load()
  data[proj_root or ""] = data[proj_root or ""] or {}
  local store = data[proj_root or ""]
  local now = os.time()
  for cls, methods in pairs(results_by_class or {}) do
    for method, status in pairs(methods) do
      local key = cls .. "#" .. method
      local e = store[key] or { runs = 0, passed = 0, failed = 0, skipped = 0, durations = {} }
      e.runs = e.runs + 1
      if status == "passed" then e.passed = e.passed + 1
      elseif status == "failed" then e.failed = e.failed + 1
      else e.skipped = e.skipped + 1 end
      e.last_status = status
      e.last_run = now
      local d = durations and durations[key]
      if d then
        e.durations[#e.durations + 1] = d
        if #e.durations > 20 then table.remove(e.durations, 1) end
      end
      store[key] = e
    end
  end
  save(data)
  return store
end

--- Parse per-testcase durations (seconds) from Surefire/Gradle JUnit XML dirs.
function M.durations_from_xml(proj_root)
  local out = {}
  if not proj_root then return out end
  for _, dir in ipairs({ proj_root .. "/target/surefire-reports", proj_root .. "/build/test-results/test", proj_root .. "/build/test-results" }) do
    if vim.fn.isdirectory(dir) == 1 then
      for _, file in ipairs(vim.fn.readdir(dir)) do
        if file:match("%.xml$") then
          local ok, lines = pcall(vim.fn.readfile, dir .. "/" .. file)
          if ok and lines then
            local content = table.concat(lines, "\n")
            local suite = content:match('<testsuite[^>]*name="([^"]+)"')
            for tc in content:gmatch("<testcase(.-)/?>") do
              local method = tc:match('name="([^"]+)"')
              local classname = tc:match('classname="([^"]+)"') or suite
              local time = tc:match('time="([%d%.]+)"')
              if method and classname and time then
                local simple = classname:match("([%w_]+)$") or classname
                out[simple .. "#" .. method] = tonumber(time)
              elseif method and suite and time then
                local simple = suite:match("([%w_]+)$") or suite
                out[simple .. "#" .. method] = tonumber(time)
              end
            end
          end
        end
      end
    end
  end
  return out
end
M._durations_from_xml = M.durations_from_xml

function M.stats(proj_root)
  local data = load()
  return data[proj_root or ""] or {}
end

--- Flaky = has both passed and failed outcomes recorded.
function M.flaky_list(proj_root)
  local store = M.stats(proj_root)
  local out = {}
  for key, e in pairs(store) do
    if type(e) == "table" and (e.passed or 0) > 0 and (e.failed or 0) > 0 then
      out[#out + 1] = { key = key, passed = e.passed, failed = e.failed, runs = e.runs,
        avg_duration = avg(e.durations), last_status = e.last_status }
    end
  end
  table.sort(out, function(a, b) return a.key < b.key end)
  return out
end

function avg(list)
  if not list or #list == 0 then return nil end
  local s = 0
  for _, v in ipairs(list) do s = s + v end
  return s / #list
end
M._avg = avg

--- Slowest tests by average duration.
function M.slowest(proj_root, limit)
  local store = M.stats(proj_root)
  local out = {}
  for key, e in pairs(store) do
    local a = avg(e.durations)
    if a then out[#out + 1] = { key = key, avg = a, runs = e.runs, last_status = e.last_status } end
  end
  table.sort(out, function(x, y) return x.avg > y.avg end)
  if limit then
    local trimmed = {}
    for i = 1, math.min(limit, #out) do trimmed[i] = out[i] end
    return trimmed
  end
  return out
end

function M.pick(kind)
  local proj = require("spring-tools.project").get_active_project()
  local root = proj and proj.root or utils.find_project_root(vim.fn.getcwd()) or ""
  local list
  if kind == "slow" then list = M.slowest(root, 50)
  else list = M.flaky_list(root) end
  local title = kind == "slow" and " Slowest Tests " or " Flaky Tests "
  if #list == 0 then utils.notify("No " .. (kind == "slow" and "duration" or "flaky") .. " data yet — run tests first", vim.log.levels.INFO); return end
  utils.pick(list, {
    prompt_title = title .. "(" .. #list .. ") ",
    entry_maker = function(e)
      local disp
      if kind == "slow" then
        disp = ("%-55s avg %.2fs  runs=%d  last=%s"):format(e.key, e.avg, e.runs or 0, e.last_status or "?")
      else
        disp = ("%-55s passed=%d failed=%d runs=%d"):format(e.key, e.passed, e.failed, e.runs or 0)
      end
      return { value = e, display = disp, ordinal = e.key }
    end,
  }, function(e)
    local cls, method = e.key:match("^(.+)#(.+)$")
    if cls and method then
      require("spring-tools.tests").run_test_method(cls, method)
    end
  end)
end

return M

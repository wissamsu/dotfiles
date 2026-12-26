local config = require("spring-tools.config")

local M = {}

M.cache = {
  data = nil,
  dirty = false,
}

function M.get_cache_path()
  return config.options.cache_dir .. "/spring-tools.json"
end

function M.load_cache()
  local path = M.get_cache_path()
  local ok, result = pcall(function()
    local f = io.open(path, "r")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return vim.json.decode(content)
  end)
  if ok and result then
    M.cache.data = result
  else
    M.cache.data = {}
  end
  return M.cache.data
end

local function write_cache_now()
  if not M.cache.dirty then return end
  local path = M.get_cache_path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = io.open(path, "w")
  if not f then return end
  local ok, err = pcall(function()
    f:write(vim.json.encode(M.cache.data))
    f:close()
  end)
  if ok then
    M.cache.dirty = false
  else
    f:close()
  end
end

local save_timer = nil

--- Write the cache to disk immediately (cancels any pending debounce).
function M.flush_cache()
  if save_timer then
    pcall(function() save_timer:stop(); save_timer:close() end)
    save_timer = nil
  end
  write_cache_now()
end

--- Save the cache, debounced (#3): repeated calls within
--- indexer.cache_write_debounce_ms (default 1200) coalesce into one
--- write. Pass { immediate = true } to write now.
function M.save_cache(opts)
  if not M.cache.dirty then return end
  local ms = 1200
  local idx = config.options and config.options.indexer
  if idx and idx.cache_write_debounce_ms ~= nil then ms = idx.cache_write_debounce_ms end
  if (opts and opts.immediate) or not ms or ms <= 0 then
    M.flush_cache()
    return
  end
  if save_timer then
    pcall(function() save_timer:stop(); save_timer:close() end)
    save_timer = nil
  end
  local timer = vim.uv.new_timer()
  if not timer then
    M.flush_cache()
    return
  end
  save_timer = timer
  timer:start(ms, 0, function()
    vim.schedule(function()
      save_timer = nil
      pcall(function() timer:close() end)
      M.flush_cache()
    end)
  end)
end

function M.invalidate_cache()
  M.cache.data = {}
  M.cache.dirty = true
  M.flush_cache()
end

-- Always persist pending (debounced) cache writes on exit.
pcall(function()
  local grp = vim.api.nvim_create_augroup("SpringToolsCacheFlush", { clear = true })
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = grp,
    callback = function() M.flush_cache() end,
  })
end)

function M.mark_dirty()
  M.cache.dirty = true
end

function M.notify(msg, level)
  level = level or vim.log.levels.INFO
  vim.schedule(function()
    vim.notify("[spring-tools] " .. msg, level)
  end)
end

function M.is_maven_project(dir)
  local pom = dir .. "/pom.xml"
  return vim.fn.filereadable(pom) == 1
end

function M.is_gradle_project(dir)
  local gradle = dir .. "/build.gradle"
  local gradle_kts = dir .. "/build.gradle.kts"
  return vim.fn.filereadable(gradle) == 1 or vim.fn.filereadable(gradle_kts) == 1
end

function M.find_project_root(start_path)
  start_path = start_path or vim.fn.getcwd()
  local dir = vim.fn.resolve(start_path)
  local max_depth = 20
  local depth = 0
  while dir ~= "/" and depth < max_depth do
    if M.is_maven_project(dir) or M.is_gradle_project(dir) then
      return dir
    end
    dir = vim.fn.fnamemodify(dir, ":h")
    depth = depth + 1
  end
  return nil
end

function M.find_all_project_roots(start_path)
  start_path = start_path or vim.fn.getcwd()
  start_path = vim.fn.resolve(start_path)
  local roots = {}
  local seen = {}

  local function scan_children(parent_dir)
    if vim.fn.isdirectory(parent_dir) ~= 1 then return end
    local ok, entries = pcall(vim.fn.readdir, parent_dir)
    if not ok then return end
    for _, entry in ipairs(entries) do
      if entry ~= "." and entry ~= ".." and entry ~= ".git" and entry ~= "node_modules" and entry ~= "target" and entry ~= "build" then
        local full = parent_dir .. "/" .. entry
        if vim.fn.isdirectory(full) == 1 and not seen[full] then
          seen[full] = true
          if M.is_maven_project(full) or M.is_gradle_project(full) then
            roots[#roots + 1] = full
          end
        end
      end
    end
  end

  local function scan(dir, depth)
    if seen[dir] then return end
    seen[dir] = true
    if M.is_maven_project(dir) or M.is_gradle_project(dir) then
      roots[#roots + 1] = dir
      if depth == 0 then
        scan_children(dir)
      end
      return
    end
    if depth >= 1 then
      local name = vim.fn.fnamemodify(dir, ":t")
      if depth == 1 and (name == "services" or name == "apps" or name == "modules" or name == "packages" or name == "tests") then
        -- common microservice container dir — scan one more level
      else
        return
      end
    end
    if vim.fn.isdirectory(dir) ~= 1 then return end
    local ok, entries = pcall(vim.fn.readdir, dir)
    if not ok then return end
    for _, entry in ipairs(entries) do
      if entry ~= "." and entry ~= ".." and entry ~= ".git" and entry ~= "node_modules" and entry ~= "target" and entry ~= "build" then
        local full = dir .. "/" .. entry
        if vim.fn.isdirectory(full) == 1 then
          scan(full, depth + 1)
        end
      end
    end
  end

  scan(start_path, 0)
  return roots
end

function M.get_maven_child_modules(project_root)
  local pom = project_root .. "/pom.xml"
  local f = io.open(pom, "r")
  if not f then return nil end
  local content = f:read("*a")
  f:close()
  local modules = {}
  for match in content:gmatch("<module>([^<]+)</module>") do
    local name = match:match("([^/]+)$") or match
    modules[name] = true
  end
  return next(modules) ~= nil and modules or nil
end

function M.get_gradle_child_modules(project_root)
  for _, sf in ipairs({ "settings.gradle", "settings.gradle.kts" }) do
    local f = io.open(project_root .. "/" .. sf, "r")
    if f then
      local content = f:read("*a")
      f:close()
      local modules = {}
      for match in content:gmatch("include%s+'([^']+)'") do
        local name = match:match(":([^:]+)$") or match:match("([^/]+)$") or match
        modules[name] = true
      end
      for match in content:gmatch('include%s+"([^"]+)"') do
        local name = match:match(":([^:]+)$") or match:match("([^/]+)$") or match
        modules[name] = true
      end
      return next(modules) ~= nil and modules or nil
    end
  end
  return nil
end

function M.get_child_modules(project_root)
  local mvn = M.get_maven_child_modules(project_root)
  if mvn then return mvn end
  return M.get_gradle_child_modules(project_root)
end

function M.find_build_files(project_root)
  local files = {}
  for _, f in ipairs({ "pom.xml", "build.gradle", "build.gradle.kts" }) do
    local path = project_root .. "/" .. f
    if vim.fn.filereadable(path) == 1 then
      table.insert(files, path)
    end
  end
  return files
end

function M.build_type(project_root)
  if M.is_maven_project(project_root) then return "maven" end
  if M.is_gradle_project(project_root) then return "gradle" end
  return nil
end

local excluded_dirs = {
  "/.git/", "/target/", "/build/", "/out/", "/node_modules/", "/.gradle/",
  "/.idea/", "/.settings/", "/bin/", "/dist/", "/.venv/",
}

local function is_excluded_path(path)
  local normalized = "/" .. path:gsub("\\", "/") .. "/"
  for _, dir in ipairs(excluded_dirs) do
    if normalized:find(dir, 1, true) then return true end
  end
  return false
end

function M.find_files(dir, patterns)
  local files = {}
  local seen = {}
  local function collect(base)
    for _, pat in ipairs(patterns) do
      local matches = vim.fn.globpath(base, "**/" .. pat, false, true)
      for _, f in ipairs(matches) do
        if not seen[f] and vim.fn.isdirectory(f) == 0 and not is_excluded_path(f) then
          seen[f] = true
          files[#files + 1] = f
        end
      end
    end
  end
  -- Fast path: globbing the whole project tree walks target/, .git/,
  -- node_modules/ etc. (thousands of files) even though exclusions are
  -- applied afterwards -- ~700ms for a typical Maven tree, paid once per
  -- scan_root caller. Standard Maven/Gradle layouts keep sources under
  -- src/, so scope the glob there and only fall back to the full walk
  -- when src/ yields nothing (non-standard layouts).
  local src_dir = dir .. "/src"
  if vim.fn.isdirectory(src_dir) == 1 then
    collect(src_dir)
  end
  if #files == 0 then
    collect(dir)
  end
  table.sort(files)
  return files
end

function M.find_java_files(dir)
  return M.find_files(dir, { "*.java", "*.kt" })
end

--- Async file discovery (#8): runs `find` in a background job so a large
--- repo never freezes the UI. cb(files) is always called via vim.schedule
--- with a sorted list and the same exclusions as find_files(). Falls back
--- to the synchronous scan if `find` is unavailable.
function M.find_files_async(dir, patterns, cb)
  dir = dir or vim.fn.getcwd()
  if vim.fn.executable("find") ~= 1 or not patterns or #patterns == 0 then
    vim.schedule(function() cb(M.find_files(dir, patterns or {})) end)
    return -1
  end
  local cmd = { "find", dir, "-type", "f", "(" }
  for i, pat in ipairs(patterns) do
    if i > 1 then cmd[#cmd + 1] = "-o" end
    cmd[#cmd + 1] = "-name"; cmd[#cmd + 1] = pat
  end
  cmd[#cmd + 1] = ")"
  local out = {}
  return M.job_start(cmd, {
    on_stdout = function(_, data)
      if data then
        for _, l in ipairs(data) do if l ~= "" then out[#out + 1] = l end end
      end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        if code ~= 0 and #out == 0 then
          cb(M.find_files(dir, patterns))
          return
        end
        local files, seen = {}, {}
        for _, f in ipairs(out) do
          if not seen[f] and vim.fn.isdirectory(f) == 0 and not is_excluded_path(f) then
            seen[f] = true
            files[#files + 1] = f
          end
        end
        table.sort(files)
        cb(files)
      end)
    end,
  })
end

function M.find_source_files(dir)
  return M.find_java_files(dir)
end

function M.file_modified_since(path, timestamp)
  local mtime = vim.fn.getftime(path)
  return mtime < 0 or mtime > timestamp
end

function M.hex_encode(s)
  return s:gsub(".", function(c)
    return string.format("%%%02X", string.byte(c))
  end)
end

function M.escape_shell_arg(arg)
  return "'" .. arg:gsub("'", "'\\''") .. "'"
end

function M.job_start(cmd, opts)
  opts = opts or {}
  local ok, job_id = pcall(vim.fn.jobstart, cmd, {
    cwd = opts.cwd,
    on_stdout = opts.on_stdout,
    on_stderr = opts.on_stderr,
    on_exit = opts.on_exit,
    stdout_buffered = opts.stdout_buffered ~= false,
    stderr_buffered = opts.stderr_buffered ~= false,
  })
  if not ok then
    M.notify("Failed to start job " .. tostring(cmd and cmd[1]) .. ": " .. tostring(job_id), vim.log.levels.ERROR)
    if opts.on_exit then vim.schedule(function() opts.on_exit(-1, 127) end) end
    return -1
  end
  return job_id
end

function M.has_telescope()
  local ok, _ = pcall(require, "telescope")
  return ok
end

function M.pick(items, opts, callback)
  opts = opts or {}
  if M.has_telescope() and config.options.telescope.enable then
    local actions = require("telescope.actions")
    local action_state = require("telescope.actions.state")
    local pickers = require("telescope.pickers")
    local finders = require("telescope.finders")
    local conf = require("telescope.config").values

    pickers.new(opts, {
      prompt_title = opts.prompt_title or "Select",
      finder = finders.new_table({
        results = items,
        entry_maker = opts.entry_maker or function(item)
          return { value = item, display = tostring(item), ordinal = tostring(item) }
        end,
      }),
      sorter = conf.generic_sorter(opts),
      attach_mappings = function(prompt_bufnr, map)
        actions.select_default:replace(function()
          local selection = action_state.get_selected_entry()
          actions.close(prompt_bufnr)
          if selection and callback then
            callback(selection.value)
          end
        end)
        return true
      end,
    }):find()
  else
    local choices = vim.tbl_map(function(item)
      return tostring(item)
    end, items)
    vim.ui.select(choices, opts, function(choice)
      if choice then
        local idx = nil
        for i, c in ipairs(choices) do
          if c == choice then
            idx = i
            break
          end
        end
        if idx and items[idx] then
          callback(items[idx])
        end
      end
    end)
  end
end

return M

local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local jp = require("spring-tools.java_parser")

local M = {}

M.entries = {}
M.by_key = {}
M.prefixes = {}
M.files = {}

local function to_kebab(name)
  local kebab = name:gsub("(%u)", "-%1"):lower()
  return kebab:gsub("^%-+", ""):gsub("_", "-")
end

local function metadata_files(root)
  local files = {}
  local seen = {}
  local function add(path)
    if not seen[path] and vim.fn.filereadable(path) == 1 then
      seen[path] = true
      files[#files + 1] = path
    end
  end
  local resources = root .. "/src/main/resources/META-INF"
  add(resources .. "/spring-configuration-metadata.json")
  add(resources .. "/additional-spring-configuration-metadata.json")
  for _, dir in ipairs({
    root .. "/target/classes/META-INF",
    root .. "/build/resources/main/META-INF",
    root .. "/build/classes/java/main/META-INF",
    root .. "/build/classes/kotlin/main/META-INF",
    root .. "/out/production/resources/META-INF",
  }) do
    add(dir .. "/spring-configuration-metadata.json")
    add(dir .. "/additional-spring-configuration-metadata.json")
  end
  for _, base in ipairs({ root .. "/src/main/resources", root .. "/build" }) do
    if vim.fn.isdirectory(base) == 1 then
      for _, f in ipairs(vim.fn.globpath(base, "**/spring-configuration-metadata.json", false, true)) do
        add(f)
      end
      for _, f in ipairs(vim.fn.globpath(base, "**/additional-spring-configuration-metadata.json", false, true)) do
        add(f)
      end
    end
  end
  return files
end

local function decode_json(path)
  local ok, lines = pcall(vim.fn.readfile, path)
  if not ok or not lines then return nil end
  local ok2, data = pcall(vim.json.decode, table.concat(lines, "\n"))
  if not ok2 or type(data) ~= "table" then return nil end
  return data
end

local function add_prefix(key)
  local parts = vim.split(key, ".", { plain = true })
  local current = {}
  for i = 1, #parts - 1 do
    current[#current + 1] = parts[i]
    M.prefixes[table.concat(current, ".")] = true
  end
end

local function add_entry(entry)
  if not entry or not entry.name or entry.name == "" then return end
  local existing = M.by_key[entry.name]
  if existing then
    if existing.description == nil and entry.description then existing.description = entry.description end
    if existing.default == nil and entry.default ~= nil then existing.default = entry.default end
    if existing.type == nil and entry.type then existing.type = entry.type end
    if existing.source_type == nil and entry.source_type then existing.source_type = entry.source_type end
    if existing.file == nil and entry.file then existing.file = entry.file end
    if existing.line == nil and entry.line then existing.line = entry.line end
    return
  end
  entry.key = entry.name
  M.entries[#M.entries + 1] = entry
  M.by_key[entry.name] = entry
  add_prefix(entry.name)
end

local function scan_json(root, classes_by_name)
  for _, path in ipairs(metadata_files(root)) do
    M.files[#M.files + 1] = path
    local data = decode_json(path)
    if data then
      local groups = {}
      for _, g in ipairs(data.groups or {}) do
        if g.name and g.sourceType then groups[g.name] = g.sourceType end
      end
      for _, p in ipairs(data.properties or {}) do
        local source_type = p.sourceType or groups[p.name]
        if not source_type and p.group then source_type = groups[p.group] end
        local cls = source_type and classes_by_name[source_type]
        add_entry({
          name = p.name,
          type = p.type,
          default = p.defaultValue,
          description = p.description,
          source = "metadata",
          source_type = source_type,
          file = cls and cls.file or path,
          line = cls and cls.line or nil,
          metadata_file = path,
        })
      end
    end
  end
end

local function field_type_simple(type_text)
  if not type_text then return nil end
  local t = type_text:match("([%w_%.]+)%s*$") or type_text
  return t
end

local function field_doc(lines, line)
  if not lines or not line then return nil end
  local text = {}
  local i = line - 1
  while i >= 1 and #text < 3 do
    local l = lines[i]
    if not l then break end
    local stripped = l:gsub("^%s+", ""):gsub("%s+$", "")
    if stripped == "" then break end
    if stripped:match("^//") then
      -- Parenthesize: gsub returns (string, count); unparenthesized as the
      -- last argument it expands, giving table.insert 4 args (E5108).
      table.insert(text, 1, (stripped:gsub("^//+%s*", "")))
    elseif stripped:match("^%*") or stripped:match("^/%*") then
      -- Strip /*, */, and leading * markers ("*/" alone -> "", not "/").
      local clean = stripped:gsub("^/%*+", ""):gsub("%s*%*/$",
        ""):gsub("^%*+%s*", ""):gsub("^%s+", ""):gsub("%s+$", "")
      if clean ~= "" then table.insert(text, 1, clean) end
    else
      break
    end
    i = i - 1
  end
  if #text == 0 then return nil end
  return table.concat(text, " ")
end

local function scan_classes(root)
  local classes_by_name = {}
  local mtimes = {}
  local files = utils.find_java_files(root)
  for _, file in ipairs(files) do
    mtimes[file] = vim.fn.getftime(file)
    local parsed = jp.parse_file(file)
    if parsed then
      local lines = parsed.lines
      for _, t in ipairs(jp.collect_types(parsed)) do
        if t.name then
          classes_by_name[t.name] = { file = file, line = t.line }
        end
        for _, ann in ipairs(t.annotations or {}) do
          if ann.name == "ConfigurationProperties" then
            local prefix = jp.extract_annotation_argument(ann, "prefix", parsed.bufnr)
              or jp.extract_annotation_argument(ann, "value", parsed.bufnr)
              or jp.extract_annotation_argument(ann, nil, parsed.bufnr)
            if prefix and prefix ~= "" then
              for _, field in ipairs(jp.collect_fields(parsed, t)) do
                if field.name then
                  local key = prefix .. "." .. to_kebab(field.name)
                  local type_text = field_type_simple(field.type)
                  add_entry({
                    name = key,
                    type = type_text,
                    default = field.default,
                    description = field_doc(lines, field.line),
                    source = "class",
                    source_type = t.name,
                    file = file,
                    line = field.line or t.line,
                    field = field.name,
                  })
                end
              end
            end
          end
        end
      end
      parsed:cleanup()
    end
  end
  return classes_by_name, mtimes
end

function M.cache_valid(cached)
  if not cached or not cached.mtimes then return false end
  for file, mtime in pairs(cached.mtimes) do
    if utils.file_modified_since(file, mtime) then return false end
  end
  return true
end

function M.build_index(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then return {} end
  local cache_key = "config_metadata_v1:" .. root
  local cached = utils.cache.data and utils.cache.data[cache_key]
  if cached and M.cache_valid(cached) then
    M.entries = cached.entries or {}
    M.files = cached.files or {}
    M.by_key = {}
    M.prefixes = {}
    for _, entry in ipairs(M.entries) do
      entry.key = entry.name
      M.by_key[entry.name] = entry
      add_prefix(entry.name)
    end
    return M.entries
  end

  M.entries = {}
  M.by_key = {}
  M.prefixes = {}
  M.files = {}

  local classes_by_name, mtimes = scan_classes(root)
  scan_json(root, classes_by_name)

  table.sort(M.entries, function(a, b) return a.name < b.name end)

  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data[cache_key] = {
    entries = M.entries,
    files = M.files,
    mtimes = mtimes,
  }
  utils.mark_dirty()
  utils.save_cache()
  return M.entries
end

function M.is_known(key)
  if M.by_key[key] then return true end
  local parent = key:match("^(.*)%.[^%.]+$")
  if parent and M.prefixes[parent] then return true end
  return false
end

function M.search(query)
  M.build_index()
  local q = (query or ""):lower()
  local results = {}
  for _, entry in ipairs(M.entries) do
    if q == ""
      or entry.name:lower():find(q, 1, true)
      or (entry.description and entry.description:lower():find(q, 1, true))
      or (entry.source_type and entry.source_type:lower():find(q, 1, true)) then
      results[#results + 1] = entry
    end
  end
  return results
end

local function insert_key(entry)
  local buf = vim.api.nvim_get_current_buf()
  local ft = vim.bo[buf].filetype
  local name = vim.api.nvim_buf_get_name(buf)
  if ft == "yaml" or ft == "properties" or name:match("application.*%.ya?ml$") or name:match("application.*%.properties$") then
    local row = vim.api.nvim_win_get_cursor(0)[1]
    local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1] or ""
    local indent = line:match("^(%s*)") or ""
    local insert
    if ft == "properties" then
      insert = entry.name .. "="
    else
      insert = indent .. entry.name:match("[^%.]+$") .. ": "
    end
    vim.api.nvim_buf_set_lines(buf, row, row, false, { insert })
    vim.api.nvim_win_set_cursor(0, { row + 1, #insert })
    vim.cmd("startinsert!")
  else
    vim.fn.setreg("+", entry.name)
    utils.notify("Config key copied: " .. entry.name)
  end
end

function M.pick()
  M.build_index()
  if #M.entries == 0 then
    utils.notify("No configuration metadata found (run a build to generate it)", vim.log.levels.INFO)
    return
  end
  utils.pick(M.entries, {
    prompt_title = " Spring Config Metadata (" .. #M.entries .. ") ",
    entry_maker = function(entry)
      local extra = entry.default ~= nil and (" [" .. tostring(entry.default) .. "]") or ""
      return {
        value = entry,
        display = entry.name .. extra
          .. (entry.description and ("  " .. entry.description:sub(1, 60)) or ""),
        ordinal = entry.name .. " " .. (entry.description or ""),
      }
    end,
  }, function(entry)
    local actions = {
      { label = "Insert property key", fn = function() insert_key(entry) end },
      { label = "Copy key", fn = function()
        vim.fn.setreg("+", entry.name)
        utils.notify("Copied: " .. entry.name)
      end },
      { label = "Jump to source", fn = function()
        if entry.file and vim.fn.filereadable(entry.file) == 1 then
          vim.cmd("edit " .. vim.fn.fnameescape(entry.file))
          if entry.line then vim.api.nvim_win_set_cursor(0, { entry.line, 0 }) end
        else
          utils.notify("No source location for " .. entry.name, vim.log.levels.WARN)
        end
      end },
    }
    utils.pick(actions, { prompt_title = entry.name }, function(action)
      if action then action.fn() end
    end)
  end)
end

function M.lint_buffer(buf)
  if not config.options.config_metadata or not config.options.config_metadata.diagnostics then return end
  buf = buf or vim.api.nvim_get_current_buf()
  local file = vim.api.nvim_buf_get_name(buf)
  if not (file:match("application.*%.properties$") or file:match("application.*%.ya?ml$")) then return end
  local root = utils.find_project_root(vim.fn.fnamemodify(file, ":h"))
  if not root then return end
  M.build_index(root)
  if #M.entries == 0 then return end
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local diags = {}
  local stack = {}
  for i, raw in ipairs(lines) do
    local stripped = raw:gsub("^%s+", "")
    local key
    if file:match("%.properties$") then
      key = stripped:match("^([%w%.%-_]+)%s*[=:]")
    else
      local indent = #(raw:match("^(%s*)"))
      local k, v = stripped:match("^([%w%.%-_]+):%s*(.*)$")
      if k then
        while #stack > 0 and stack[#stack].indent >= indent do table.remove(stack) end
        table.insert(stack, { key = k, indent = indent, value = v })
        local parts = {}
        for _, s in ipairs(stack) do parts[#parts + 1] = s.key end
        key = table.concat(parts, ".")
        if v == "" then key = nil end
      end
    end
    if key and key:match("^spring%.") and not M.is_known(key) then
      diags[#diags + 1] = {
        lnum = i - 1,
        col = #raw - #stripped,
        end_col = #raw,
        severity = vim.diagnostic.severity.WARN,
        source = "spring-tools",
        message = "Unknown Spring configuration property: " .. key,
      }
    end
  end
  local ns = vim.api.nvim_create_namespace("spring_tools_config_lint")
  vim.diagnostic.set(ns, buf, diags)
end

function M.setup_autocommands()
  local group = vim.api.nvim_create_augroup("SpringToolsConfigMetadata", { clear = true })
  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWritePost" }, {
    group = group,
    pattern = { "application*.properties", "application*.yml", "application*.yaml" },
    callback = function(args)
      vim.schedule(function() pcall(M.lint_buffer, args.buf) end)
    end,
  })
end

return M

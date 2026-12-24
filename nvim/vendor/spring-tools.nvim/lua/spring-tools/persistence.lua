local utils = require("spring-tools.utils")
local project_mod = require("spring-tools.project")
local indexer = require("spring-tools.indexer")

local M = {}

M.entities = {}
M.repositories = {}
M.migrations = {}

local REPO_TYPES = {
  JpaRepository = true, CrudRepository = true, PagingAndSortingRepository = true,
  ListCrudRepository = true, ListPagingAndSortingRepository = true,
  ReactiveJpaRepository = true, ReactiveCrudRepository = true, MongoRepository = true,
  CassandraRepository = true, ElasticsearchRepository = true, Neo4jRepository = true,
  R2dbcRepository = true,
}

local RELATION_ANNOS = {
  OneToMany = true, ManyToOne = true, OneToOne = true, ManyToMany = true,
  ElementCollection = true, Embedded = true,
}

local MODIFIERS = { "public ", "private ", "protected ", "final ", "abstract ",
  "open ", "static ", "transient ", "volatile ", "sealed " }

local function strip_modifiers(s)
  local changed = true
  while changed do
    changed = false
    for _, m in ipairs(MODIFIERS) do
      if s:sub(1, #m) == m then s = s:sub(#m + 1); changed = true end
    end
    if s:sub(1, 5) == "data " then s = s:sub(6); changed = true end
  end
  return s
end

local function type_name_of(line)
  if line:match("^%s*//") or line:match("^%s*import ") or line:match("^%s*package ") then return nil end
  local s = strip_modifiers(line:gsub("^%s+", ""))
  return s:match("^class%s+([%a_][%w_]*)")
    or s:match("^interface%s+([%a_][%w_]*)")
    or s:match("^object%s+([%a_][%w_]*)")
end

local SKIP_FIELD_TYPES = {
  return_ = true, ["return"] = true, ["new"] = true, ["if"] = true,
  ["for"] = true, ["while"] = true, ["switch"] = true, ["catch"] = true,
  ["throw"] = true, ["throws"] = true, ["void"] = true,
}

local function field_of(line)
  local trimmed = line:gsub("^%s+", "")
  if trimmed:sub(1, 2) == "//" or trimmed:sub(1, 1) == "*" or trimmed:sub(1, 2) == "/*"
    or trimmed:sub(1, 7) == "import " or trimmed:sub(1, 8) == "package " then
    return nil
  end
  local s = strip_modifiers(trimmed)
  local ftype, fname = s:match("^([%a_][%w_<>%[%],%.]*)%s+([%a_][%w_]*)%s*[=;]")
  if not ftype then
    -- kotlin ctor/val/var fields: "val name: Type" / "var name: Type = ..."
    fname, ftype = s:match("^var%s+([%a_][%w_]*)%s*:%s*([%a_][%w_<>%[%],%.]*)")
      or s:match("^val%s+([%a_][%w_]*)%s*:%s*([%a_][%w_<>%[%],%.]*)")
    if not ftype then return nil end
  end
  if SKIP_FIELD_TYPES[ftype] then return nil end
  return ftype, fname
end

-- Line-scan based (works for Java + Kotlin without treesitter).
local function scan_file(file, lines)
  local entities, repos = {}, {}
  local pending_anns = {}
  local pending_line = 1
  local current = nil
  local pkg = nil
  for i, line in ipairs(lines) do
    local p = line:match("^%s*package%s+([%w%.]+)")
    if p then pkg = p end
    for ann in line:gmatch("@([%a_][%w_]*)") do
      if #pending_anns == 0 then pending_line = i end
      pending_anns[#pending_anns + 1] = { name = ann, line = i }
    end
    local tname = type_name_of(line)
    if tname then
      local is_entity = false
      for _, a in ipairs(pending_anns) do
        if a.name == "Entity" or a.name == "Document" then is_entity = true end
      end
      local table_name = nil
      for _, a in ipairs(pending_anns) do
        if a.name == "Table" then
          local block = table.concat(lines, "\n", math.max(1, pending_line), i)
          -- Anchor to just after "@Table(": a loose match would land on a
          -- nested @Index(name=...) inside indexes={...} instead.
          table_name = block:match("@Table%(%s*name%s*=%s*\"([^\"]+)\"")
            or block:match("@Table%(%s*\"([^\"]+)\"")
        end
      end
      local header = table.concat(lines, "\n", i, math.min(i + 3, #lines))
      local generic = header:match("extends%s+[%w_%.<>]+%s*<([^,>]+),%s*([^>]+)>")
        or header:match(":%s*[%w_%.]+%s*<([^,>]+),%s*([^>]+)>")
      local entity_type = generic and generic:match("([%a_][%w_]*)")
      local is_repo = false
      for base in pairs(REPO_TYPES) do
        if header:find(base, 1, true) then is_repo = true; break end
      end
      if is_entity then
        current = { name = tname, table = table_name, package = pkg, file = file, line = i,
          fields = {}, id_field = nil }
        entities[#entities + 1] = current
      elseif is_repo then
        repos[#repos + 1] = { name = tname, entity = entity_type, file = file, line = i, package = pkg }
        current = nil
      else
        current = nil
      end
      pending_anns = {}
      pending_line = i + 1
    else
      if current then
        local handled = false
        for _, a in ipairs(pending_anns) do
          if a.name == "Id" or a.name == "EmbeddedId" then
            local ftype, fname = field_of(line)
            if fname then
              current.id_field = fname
              current.fields[#current.fields + 1] = { name = fname, type = ftype, relation = "id", line = i }
              handled = true
            end
          elseif RELATION_ANNOS[a.name] then
            local ftype, fname = field_of(line)
            if fname then
              current.fields[#current.fields + 1] = {
                name = fname, type = ftype, relation = a.name, line = i,
                target = ftype and ftype:match("([%a_][%w_]*)[%s%[%]<>]*$") or nil,
              }
              handled = true
            end
          end
        end
        if handled then
          pending_anns = {}
          pending_line = i + 1
        end
        if not handled then
          local ftype, fname = field_of(line)
          if ftype and fname then
            local dup = false
            for _, f in ipairs(current.fields) do if f.name == fname then dup = true end end
            if not dup then
              current.fields[#current.fields + 1] = { name = fname, type = ftype, line = i }
            end
            pending_anns = {}
            pending_line = i + 1
          end
        end
      end
      if line:find("@", 1, true) == nil and line:find("%S") then
        if i - pending_line > 4 then pending_anns = {}; pending_line = i + 1 end
      end
    end
  end
  return entities, repos
end

local function find_migrations(root)
  local out = {}
  local patterns = {
    root .. "/src/main/resources/db/migration/*.sql",
    root .. "/src/main/resources/db/changelog/*.xml",
    root .. "/src/main/resources/db/changelog/*.yaml",
    root .. "/src/main/resources/db/changelog/*.yml",
    root .. "/src/main/resources/db/changelog/**/*.xml",
    root .. "/src/main/resources/db/changelog/**/*.yaml",
  }
  local seen = {}
  for _, pat in ipairs(patterns) do
    for _, f in ipairs(vim.fn.glob(pat, false, true)) do
      if not seen[f] then
        seen[f] = true
        local kind = "flyway"
        if f:find("changelog", 1, true) then kind = "liquibase" end
        out[#out + 1] = { file = f, name = vim.fn.fnamemodify(f, ":t"), kind = kind,
          version = f:match("/V([%d_]+)__") }
      end
    end
  end
  table.sort(out, function(a, b)
    if a.version and b.version then return a.version < b.version end
    return a.name < b.name
  end)
  return out
end

-- Per-root scan cache. Rescanning every file on each sidebar refresh made
-- expanding a fold in the Beans tab take ~seconds on large trees (the
-- glob + readfile walk dominates). Cache hits are validated by mtime over
-- the previously scanned files only (no glob), like the bean/endpoint
-- indexes; BufWritePost below drops entries for the written file's root.
-- Tradeoff (same as those indexes): a brand-new file created outside
-- Neovim is picked up on the next write/restart, not by mtime alone.
local root_cache = {}

local function sig_of(files)
  local sig = {}
  for _, f in ipairs(files) do sig[#sig + 1] = { file = f, mtime = vim.fn.getftime(f) } end
  return sig
end

local function sig_valid(sig)
  for _, e in ipairs(sig or {}) do
    if utils.file_modified_since(e.file, e.mtime) then return false end
  end
  return true
end

function M.invalidate_cache(root)
  if root then root_cache[root] = nil else root_cache = {} end
end

local function scan_root(root, force)
  local cached = not force and root_cache[root] or nil
  if cached and sig_valid(cached.files) and sig_valid(cached.migration_files) then
    return cached.result
  end
  local entities, repositories = {}, {}
  local files = utils.find_java_files(root)
  for _, file in ipairs(files) do
    local ok, lines = pcall(vim.fn.readfile, file)
    if ok and lines then
      local ents, repos = scan_file(file, lines)
      for _, e in ipairs(ents) do entities[#entities + 1] = e end
      for _, r in ipairs(repos) do repositories[#repositories + 1] = r end
    end
  end
  table.sort(entities, function(a, b) return a.name < b.name end)
  table.sort(repositories, function(a, b) return a.name < b.name end)
  local migrations = find_migrations(root)
  local result = { entities = entities, repositories = repositories, migrations = migrations }
  local migration_files = {}
  for _, m in ipairs(migrations) do migration_files[#migration_files + 1] = m.file end
  root_cache[root] = { files = sig_of(files), migration_files = sig_of(migration_files), result = result }
  return result
end

function M.build_index(root, force)
  root = root or utils.find_project_root(vim.fn.getcwd())
  M.entities, M.repositories, M.migrations = {}, {}, {}
  if not root then return M end
  local scanned = scan_root(root, force)
  M.entities, M.repositories, M.migrations = scanned.entities, scanned.repositories, scanned.migrations
  return M
end

-- Non-blocking variant of build_index: background file discovery +
-- time-sliced chunked reading (see indexer.each_chunked). Cache hits
-- (mtime-validated, no glob) still resolve immediately. cb(M) fires on
-- the main loop when done.
-- True when a cached scan for root exists and is still mtime-valid
-- (cheap: getftime over previously scanned files only, no glob).
function M.cache_valid(root)
  local cached = root and root_cache[root] or nil
  return cached ~= nil and sig_valid(cached.files) and sig_valid(cached.migration_files)
end

function M.build_index_async(root, force, cb)
  if type(force) == "function" and cb == nil then cb = force; force = nil end
  cb = cb or function() end
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then cb(M); return end
  local cached = not force and root_cache[root] or nil
  if cached and sig_valid(cached.files) and sig_valid(cached.migration_files) then
    M.entities, M.repositories, M.migrations = cached.result.entities, cached.result.repositories, cached.result.migrations
    cb(M)
    return
  end
  utils.find_files_async(root, { "*.java", "*.kt" }, function(files)
    local entities, repositories = {}, {}
    indexer.each_chunked(files, function(file)
      local ok, lines = pcall(vim.fn.readfile, file)
      if ok and lines then
        local ents, repos = scan_file(file, lines)
        for _, e in ipairs(ents) do entities[#entities + 1] = e end
        for _, r in ipairs(repos) do repositories[#repositories + 1] = r end
      end
    end, { label = "Indexing entities" }, function()
      table.sort(entities, function(a, b) return a.name < b.name end)
      table.sort(repositories, function(a, b) return a.name < b.name end)
      local migrations = find_migrations(root)
      local migration_files = {}
      for _, m in ipairs(migrations) do migration_files[#migration_files + 1] = m.file end
      local result = { entities = entities, repositories = repositories, migrations = migrations }
      root_cache[root] = { files = sig_of(files), migration_files = sig_of(migration_files), result = result }
      M.entities, M.repositories, M.migrations = result.entities, result.repositories, result.migrations
      cb(M)
    end)
  end)
end

-- Invalidate on write so the auto-refresh after a save rescans (once),
-- while pure UI operations (fold toggles, tab switches) hit the cache.
pcall(function()
  local grp = vim.api.nvim_create_augroup("SpringToolsPersistenceCache", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = grp,
    pattern = { "*.java", "*.kt", "*.kts", "*.sql", "*.xml", "*.yaml", "*.yml" },
    callback = function(args)
      local file = args and args.file or vim.fn.expand("<afile>:p")
      for cached_root in pairs(root_cache) do
        if file:sub(1, #cached_root) == cached_root then root_cache[cached_root] = nil end
      end
    end,
  })
end)

local function owner_for(file, roots)
  local best = nil
  for _, info in ipairs(roots) do
    local r = info.root
    if file == r or file:sub(1, #r + 1) == r .. "/" then
      if not best or #r > #best.root then best = info end
    end
  end
  return best
end

--- Project roots to scan for workspace-wide views: every non-virtual
--- workspace project in multi-project mode (opened from an aggregator /
--- microservices root), otherwise just the active project.
function M.workspace_roots()
  if project_mod.is_multi_project() then
    local roots = {}
    for _, proj in ipairs(project_mod.get_workspace_projects()) do
      if not proj.is_virtual then roots[#roots + 1] = { root = proj.root, name = proj.name } end
    end
    if #roots > 0 then return roots end
  end
  local proj = project_mod.get_active_project()
  local root = (proj and proj.root) or vim.fn.getcwd()
  return { { root = root, name = vim.fn.fnamemodify(root, ":t") } }
end

--- Scan all workspace roots into M.entities/repositories/migrations,
--- deduped (an aggregator parent root recursively sees child files, so
--- each entry is attributed to its longest matching project root) and
--- annotated with project_root/project_name. Returns per-project groups:
--- { [root] = { root=, name=, entities=, repositories=, migrations= } }.
function M.build_workspace_index(roots, force)
  roots = roots or M.workspace_roots()
  M.entities, M.repositories, M.migrations = {}, {}, {}
  local groups, seen = {}, {}
  for _, info in ipairs(roots) do
    groups[info.root] = { root = info.root, name = info.name, entities = {}, repositories = {}, migrations = {} }
  end
  local lists = { entities = M.entities, repositories = M.repositories, migrations = M.migrations }
  for _, info in ipairs(roots) do
    local scanned = scan_root(info.root, force)
    for kind, list in pairs(lists) do
      for _, e in ipairs(scanned[kind]) do
        local key = kind .. "|" .. e.file .. "|" .. tostring(e.line) .. "|" .. tostring(e.name)
        if not seen[key] then
          seen[key] = true
          local owner = owner_for(e.file, roots) or info
          e.project_root, e.project_name = owner.root, owner.name
          list[#list + 1] = e
          local g = groups[owner.root]
          g[kind][#g[kind] + 1] = e
        end
      end
    end
  end
  local by_name = function(a, b) return a.name < b.name end
  table.sort(M.entities, by_name)
  table.sort(M.repositories, by_name)
  for _, g in pairs(groups) do
    table.sort(g.entities, by_name)
    table.sort(g.repositories, by_name)
  end
  return groups
end

local function root()
  local proj = project_mod.get_active_project()
  return proj and proj.root or vim.fn.getcwd()
end

--- Entity -> repository -> beans that use either (dependency trace).
--- opts.root: project root (defaults to active project / cwd search).
function M.trace(entity_name, opts)
  opts = opts or {}
  M.build_index(opts.root)
  local lines = {}
  local ent = nil
  for _, e in ipairs(M.entities) do if e.name == entity_name then ent = e end end
  if not ent then return { "Entity not found: " .. tostring(entity_name) } end
  lines[#lines + 1] = ("Entity %s  table=%s  id=%s"):format(ent.name, ent.table or "?", ent.id_field or "?")
  for _, f in ipairs(ent.fields) do
    lines[#lines + 1] = ("  field %-20s %-25s %s"):format(f.name, f.type or "", f.relation or "")
  end
  local repos = {}
  for _, r in ipairs(M.repositories) do
    if r.entity == ent.name then repos[#repos + 1] = r end
  end
  if #repos > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Repositories:"
    for _, r in ipairs(repos) do lines[#lines + 1] = "  " .. r.name .. "  (" .. r.file .. ":" .. r.line .. ")" end
  end
  local ok, beans_mod = pcall(require, "spring-tools.beans")
  if ok then
    pcall(beans_mod.build_index, opts.root or root())
    local ref_names = { [ent.name] = true }
    for _, r in ipairs(repos) do ref_names[r.name] = true end
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Referenced by:"
    local any = false
    for _, b in ipairs(beans_mod.beans or {}) do
      for _, dep in ipairs(b.dependencies or {}) do
        if ref_names[dep] then lines[#lines + 1] = "  " .. b.name .. " -> " .. dep; any = true end
      end
    end
    if not any then lines[#lines + 1] = "  (none found)" end
  end
  return lines
end

local trace_ns = nil
local function trace_hl(buf, row, start_col, end_col, group)
  if not trace_ns then trace_ns = vim.api.nvim_create_namespace("SpringToolsEntityTrace") end
  vim.api.nvim_buf_set_extmark(buf, trace_ns, row, start_col, {
    end_col = end_col, hl_group = group, priority = 100,
  })
end

local function hl_token(buf, row, line, needle, group, start_at)
  local s, e = line:find(needle, start_at or 1, true)
  if s then trace_hl(buf, row, s - 1, e, group) end
  return e
end

--- Colorize the plain-text lines produced by M.trace() in a float buffer.
--- Must be called after the lines are set (ui.set_lines clears namespaces).
function M.apply_trace_highlights(buf, lines)
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then return end
  lines = lines or vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  for i, line in ipairs(lines) do
    local row = i - 1
    if line:match("^Entity not found:") then
      hl_token(buf, row, line, "Entity not found:", "ErrorMsg")
      local name = line:match("^Entity not found:%s*(%S+)")
      if name then hl_token(buf, row, line, name, "Constant") end
    elseif line:match("^Entity ") then
      hl_token(buf, row, line, "Entity", "Title")
      local name = line:match("^Entity (%S+)")
      if name then hl_token(buf, row, line, name, "Type", 8) end
      local tidx = line:find("table=", 1, true)
      if tidx then
        trace_hl(buf, row, tidx - 1, tidx + 5, "Comment")
        local vs = tidx + 6
        local ve = line:find("%s", vs) or (#line + 1)
        local val = line:sub(vs, ve - 1)
        trace_hl(buf, row, vs - 1, ve - 1, val == "?" and "Comment" or "String")
      end
      local iidx = line:find("id=", tidx or 1, true)
      if iidx then
        trace_hl(buf, row, iidx - 1, iidx + 2, "Comment")
        local val = line:sub(iidx + 3)
        trace_hl(buf, row, iidx + 2, #line, val == "?" and "Comment" or "Constant")
      end
    elseif line:match("^  field ") then
      hl_token(buf, row, line, "field", "Comment")
      local pos = (line:find("field", 1, true) or 5) + 5
      local tokens = {}
      while pos <= #line do
        local s, e = line:find("%S+", pos)
        if not s then break end
        tokens[#tokens + 1] = { s = s, e = e, text = line:sub(s, e) }
        pos = e + 1
      end
      if tokens[1] then trace_hl(buf, row, tokens[1].s - 1, tokens[1].e, "Identifier") end
      if tokens[2] then
        local rel = tokens[2].text == "id" or RELATION_ANNOS[tokens[2].text]
        if #tokens >= 3 then
          trace_hl(buf, row, tokens[2].s - 1, tokens[2].e, "Type")
          trace_hl(buf, row, tokens[3].s - 1, tokens[3].e,
            tokens[3].text == "id" and "Constant" or "Keyword")
        elseif rel then
          trace_hl(buf, row, tokens[2].s - 1, tokens[2].e,
            tokens[2].text == "id" and "Constant" or "Keyword")
        else
          trace_hl(buf, row, tokens[2].s - 1, tokens[2].e, "Type")
        end
      end
    elseif line == "Repositories:" or line == "Referenced by:" then
      trace_hl(buf, row, 0, #line, "Title")
    elseif line:match("^  %S+%s+%(") then
      local s, e = line:find("%S+", 1)
      if s then trace_hl(buf, row, s - 1, e, "Type") end
      local ps = line:find("(", e or 1, true)
      if ps then trace_hl(buf, row, ps - 1, #line, "Comment") end
      local ls, le, num = line:find(":(%d+)%)")
      if ls then trace_hl(buf, row, ls, le - 1, "Constant") end
    elseif line:find(" -> ", 1, true) then
      local s, e = line:find("%S+", 1)
      if s then trace_hl(buf, row, s - 1, e, "Identifier") end
      hl_token(buf, row, line, "->", "Operator")
      local ds, de = line:find("%S+", (line:find("->", 1, true) or 1) + 2)
      if ds then trace_hl(buf, row, ds - 1, de, "Type") end
    elseif line:match("^%s*%(none found%)") then
      trace_hl(buf, row, 0, #line, "Comment")
    end
  end
end

function M.pick()
  local roots = M.workspace_roots()
  local multi = #roots > 1
  if multi then M.build_workspace_index(roots) else M.build_index(root()) end
  local items = {}
  local function prefix(e) return (multi and e.project_name) and ("[" .. e.project_name .. "] ") or "" end
  for _, e in ipairs(M.entities) do
    items[#items + 1] = { kind = "entity", value = e, display = prefix(e) .. "Entity  " .. e.name .. (e.table and ("  [" .. e.table .. "]") or ""), ordinal = e.name }
  end
  for _, r in ipairs(M.repositories) do
    items[#items + 1] = { kind = "repo", value = r, display = prefix(r) .. "Repo    " .. r.name .. (r.entity and ("  -> " .. r.entity) or ""), ordinal = r.name }
  end
  for _, m in ipairs(M.migrations) do
    items[#items + 1] = { kind = "migration", value = m, display = prefix(m) .. "Migration (" .. m.kind .. ") " .. m.name, ordinal = m.name }
  end
  if #items == 0 then utils.notify("No entities, repositories or migrations found", vim.log.levels.INFO); return end
  utils.pick(items, {
    prompt_title = " Persistence (" .. #items .. ") ",
    entry_maker = function(it) return { value = it, display = it.display, ordinal = it.ordinal } end,
  }, function(it)
    if it.kind == "entity" then
      local lines = M.trace(it.value.name, { root = it.value.project_root })
      local ui = require("spring-tools.ui")
      local buf, win = ui.create_float_win({ width = 100, height = math.min(#lines + 4, 40), title = " " .. it.value.name .. " " })
      ui.set_lines(buf, lines)
      M.apply_trace_highlights(buf, lines)
      local close_float = function()
        if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
        if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
      end
      vim.keymap.set("n", "q", close_float, { buffer = buf, silent = true, nowait = true })
      vim.keymap.set("n", "<CR>", function()
        close_float()
        vim.cmd("edit " .. it.value.file)
        if it.value.line then vim.api.nvim_win_set_cursor(0, { it.value.line, 0 }) end
      end, { buffer = buf, silent = true, nowait = true })
    else
      vim.cmd("edit " .. it.value.file)
      if it.value.line then vim.api.nvim_win_set_cursor(0, { it.value.line, 0 }) end
    end
  end)
end

M._scan_file = scan_file
M._find_migrations = find_migrations
M._type_name_of = type_name_of
M._field_of = field_of

return M

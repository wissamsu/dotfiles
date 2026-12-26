-- Schema drift (#15): entity fields vs migration SQL.
-- Compares JPA entity fields (from the persistence index) against columns
-- created by Flyway/Liquibase SQL migrations, and reports missing
-- tables/columns before the app fails at runtime.
local utils = require("spring-tools.utils")

local M = {}

--- camelCase / PascalCase -> snake_case column name (Hibernate default).
function M.snake(name)
  if not name then return nil end
  local s = name:gsub("(%l)(%u)", "%1_%2"):gsub("(%u)(%u%l)", "%1_%2"):lower()
  return s
end

local SQL_SKIP = {
  primary = true, foreign = true, key = true, constraint = true,
  unique = true, check = true, index = true, ["exclude"] = true,
}

--- Pure: parse CREATE TABLE / ALTER TABLE ... ADD [COLUMN] from SQL text.
--- Returns { [table_lower] = { [column_lower] = true } }.
function M.parse_sql_columns(sql)
  local schema = {}
  if not sql then return schema end
  local function add_table(t)
    t = t:lower():gsub('^"', ""):gsub('"$', ""):gsub("^`", ""):gsub("`$", "")
    schema[t] = schema[t] or {}
    return t
  end
  -- Line scan tracking parenthesis depth inside CREATE TABLE bodies.
  local current = nil
  local depth = 0
  for raw in (sql .. "\n"):gmatch("(.-)\n") do
    local line = raw:gsub("%-%-.*$", "")
    if not current then
      local t = line:match("[Cc][Rr][Ee][Aa][Tt][Ee]%s+[Tt][Aa][Bb][Ll][Ee]%s+[Ii][Ff]%s+[Nn][Oo][Tt]%s+[Ee][Xx][Ii][Ss][Tt][Ss]%s+([%w_\"`%.]+)")
        or line:match("[Cc][Rr][Ee][Aa][Tt][Ee]%s+[Tt][Aa][Bb][Ll][Ee]%s+([%w_\"`%.]+)")
      if t then
        local name = t:match("([%w_]+)%s*$"):lower():gsub('^"', ""):gsub('"$', ""):gsub("^`", ""):gsub("`$", "")
        current = add_table(name)
        depth = 0
        for c in line:gmatch(".") do if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1 end end
        if depth <= 0 then current = nil end
      else
        -- NOTE: cannot use `match(p1) or match(p2)` here — `or` truncates
        -- multi-return captures to the first value.
        local at, col = line:match("[Aa][Ll][Tt][Ee][Rr]%s+[Tt][Aa][Bb][Ll][Ee]%s+([%w_\"`%.]+)%s+[Aa][Dd][Dd]%s+[Cc][Oo][Ll][Uu][Mm][Nn]%s+([%w_\"`]+)")
        if not at then
          at, col = line:match("[Aa][Ll][Tt][Ee][Rr]%s+[Tt][Aa][Bb][Ll][Ee]%s+([%w_\"`%.]+)%s+[Aa][Dd][Dd]%s+([%w_\"`]+)")
        end
        if at then at = at:match("([%w_]+)%s*$") end
        if at and col then
          local tn = add_table(at)
          schema[tn][col:lower():gsub('^"', ""):gsub('"$', ""):gsub("^`", ""):gsub("`$", "")] = true
        end
      end
    else
      for c in line:gmatch(".") do if c == "(" then depth = depth + 1 elseif c == ")" then depth = depth - 1 end end
      if depth > 0 then
        local col = line:match("^%s*([%w_\"`]+)%s+")
        if col then
          local low = col:lower()
          if not SQL_SKIP[low] then
            schema[current][low:gsub('^"', ""):gsub('"$', ""):gsub("^`", ""):gsub("`$", "")] = true
          end
        end
      end
      if depth <= 0 then current = nil end
    end
  end
  return schema
end

--- Pure: entities ({name, table|nil, fields={{name,relation|nil}}}) vs
--- schema {table={col=true}} -> issues { {kind, entity, table, column, field_name} }
function M.compare(entities, schema)
  local issues = {}
  local has_schema = next(schema or {}) ~= nil
  if not has_schema then return issues, false end
  for _, e in ipairs(entities or {}) do
    local table = (e.table and e.table:lower()) or M.snake(e.name)
    local cols = schema[table]
    if not cols then
      issues[#issues + 1] = { kind = "missing_table", entity = e.name, table = table, file = e.file, line = e.line }
    else
      for _, f in ipairs(e.fields or {}) do
        if not f.relation or f.relation == "id" then
          local col = M.snake(f.name)
          if col and not cols[col] then
            issues[#issues + 1] = {
              kind = "missing_column", entity = e.name, table = table,
              column = col, field_name = f.name, file = e.file, line = f.line or e.line,
            }
          end
        end
      end
    end
  end
  table.sort(issues, function(a, b)
    if a.table ~= b.table then return a.table < b.table end
    return (a.column or "") < (b.column or "")
  end)
  return issues, true
end

local function migration_sql(root)
  local files = {}
  for _, pat in ipairs({
    root .. "/src/main/resources/db/migration/*.sql",
    root .. "/src/main/resources/db/changelog/**/*.sql",
  }) do
    for _, f in ipairs(vim.fn.glob(pat, false, true)) do files[#files + 1] = f end
  end
  table.sort(files)
  return files
end

--- Build issues for a root (entities from persistence index, SQL from migrations).
function M.build(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then return {}, false, {} end
  local persistence = require("spring-tools.persistence")
  persistence.build_index(root)
  local files = migration_sql(root)
  local schema = {}
  for _, f in ipairs(files) do
    local ok, lines = pcall(vim.fn.readfile, f)
    if ok and lines then
      local parsed = M.parse_sql_columns(table.concat(lines, "\n"))
      for t, cols in pairs(parsed) do
        schema[t] = schema[t] or {}
        for c in pairs(cols) do schema[t][c] = true end
      end
    end
  end
  if #files == 0 then return {}, false, files end
  local issues = M.compare(persistence.entities, schema)
  return issues, true, files
end

-- Migration generation -------------------------------------------------------
-- Turns drift issues back into SQL. Deliberately conservative: plain fields
-- with a known type mapping are generated; anything advanced (associations,
-- unknown/custom types, missing @Id) is reported as manual work instead of
-- guessing wrong SQL. Dialect-neutral types (no SERIAL/AUTO_INCREMENT).

local TYPE_MAP = {
  String = "VARCHAR(255)",
  Long = "BIGINT", long = "BIGINT",
  Integer = "INTEGER", int = "INTEGER",
  Short = "SMALLINT", short = "SMALLINT",
  Byte = "SMALLINT", byte = "SMALLINT",
  Boolean = "BOOLEAN", boolean = "BOOLEAN",
  Double = "DOUBLE", double = "DOUBLE",
  Float = "REAL", float = "REAL",
  BigDecimal = "NUMERIC(19,2)",
  BigInteger = "NUMERIC(38,0)",
  LocalDate = "DATE",
  LocalDateTime = "TIMESTAMP", Instant = "TIMESTAMP",
  OffsetDateTime = "TIMESTAMP", ZonedDateTime = "TIMESTAMP",
  ["java.sql.Timestamp"] = "TIMESTAMP", Timestamp = "TIMESTAMP",
  ["java.sql.Date"] = "DATE", ["java.util.Date"] = "TIMESTAMP",
  UUID = "VARCHAR(36)",
  ["byte[]"] = "BLOB", ["Byte[]"] = "BLOB", ["char[]"] = "VARCHAR(255)",
  Character = "CHAR(1)", char = "CHAR(1)",
}

function M.sql_type(java_type)
  if not java_type then return nil end
  local simple = java_type:match("([%w_]+)%s*$") or java_type
  return TYPE_MAP[java_type] or TYPE_MAP[simple]
end

--- Pure: SQL lines for one entity's issues + manual-work notes.
--- entities come from persistence.build_index (fields carry name/type/relation).
function M.generate_sql(entity, issues)
  local lines, manual = {}, {}
  local table_name = (entity.table and entity.table:lower()) or M.snake(entity.name)
  local by_name = {}
  for _, f in ipairs(entity.fields or {}) do by_name[f.name] = f end

  for _, it in ipairs(issues or {}) do
    if it.kind == "missing_table" then
      local cols = {}
      for _, f in ipairs(entity.fields or {}) do
        if not f.relation or f.relation == "id" then
          local col = f.relation == "id" and M.snake(f.name) or M.snake(f.name)
          local sql_type = M.sql_type(f.type)
          if col and sql_type then
            local def = col .. " " .. sql_type
            if f.relation == "id" then def = def .. " PRIMARY KEY" end
            cols[#cols + 1] = "    " .. def
          elseif col then
            manual[#manual + 1] = ("%s: field '%s' has unknown type '%s' - add its column manually"):format(entity.name, f.name, tostring(f.type))
          end
        end
      end
      local rels = {}
      for _, f in ipairs(entity.fields or {}) do
        if f.relation and f.relation ~= "id" then rels[#rels + 1] = f.name end
      end
      if #rels > 0 then
        manual[#manual + 1] = ("%s: association field(s) %s skipped (FK columns/indexes) - add manually"):format(entity.name, table.concat(rels, ", "))
      end
      if not entity.id_field and not by_name.id then
        manual[#manual + 1] = entity.name .. ": no @Id field found - add PRIMARY KEY manually"
      end
      if #cols > 0 then
        lines[#lines + 1] = "CREATE TABLE " .. table_name .. " ("
        for i, def in ipairs(cols) do
          lines[#lines + 1] = def .. (i < #cols and "," or "")
        end
        lines[#lines + 1] = ");"
      else
        manual[#manual + 1] = entity.name .. ": no generatable columns (all field types unknown) - write CREATE TABLE manually"
      end
    elseif it.kind == "missing_column" then
      local f = by_name[it.field_name]
      local sql_type = f and M.sql_type(f.type) or nil
      if sql_type then
        lines[#lines + 1] = ("ALTER TABLE %s ADD COLUMN %s %s;"):format(table_name, it.column, sql_type)
      else
        manual[#manual + 1] = ("%s: field '%s' has unknown type '%s' - add column '%s' manually"):format(entity.name, tostring(it.field_name), tostring(f and f.type), it.column)
      end
    end
  end
  return lines, manual
end

local function migration_dir(root)
  local mig = root .. "/src/main/resources/db/migration"
  if vim.fn.isdirectory(mig) ~= 0 then return mig end
  local changelog = root .. "/src/main/resources/db/changelog"
  if vim.fn.isdirectory(changelog) ~= 0 then return changelog end
  return mig
end

--- Next Flyway file path for the given description. Uses max existing
--- V<n>__ + 1, or a timestamp version when existing versions look timestamped.
function M.next_migration_path(root, description)
  local files = migration_sql(root)
  local maxver, timestamped = 0, false
  for _, f in ipairs(files) do
    local v = vim.fn.fnamemodify(f, ":t"):match("^V(%d+)__")
    if v then
      if #v >= 8 then timestamped = true end
      local n = tonumber(v)
      if n and n > maxver then maxver = n end
    end
  end
  local version
  if timestamped then
    version = os.date("%Y%m%d%H%M%S")
  else
    version = tostring(maxver + 1)
  end
  local desc = (description or "migration"):gsub("[^%w]+", "_"):gsub("^_+", ""):gsub("_+$", ""):lower()
  if desc == "" then desc = "migration" end
  return migration_dir(root) .. "/V" .. version .. "__" .. desc .. ".sql"
end

local function describe_issues(issues, table_name)
  local cols = {}
  for _, it in ipairs(issues) do
    if it.kind == "missing_table" then return "create_" .. table_name end
    if it.column then cols[#cols + 1] = it.column end
  end
  if #cols > 0 then return "add_" .. table.concat(cols, "_to_") .. "_to_" .. table_name end
  return "migration_" .. table_name
end

local function preview_and_write(sql_lines, path, manual_notes, on_done)
  local ui = require("spring-tools.ui")
  local height = math.min(#sql_lines + 4, 24)
  local buf, win = ui.create_float_win({
    width = 100,
    height = height,
    title = " Generated migration: " .. vim.fn.fnamemodify(path, ":t") .. " (y = write, q = cancel) ",
  })
  local header = {
    "-- Generated from entity drift. Review before applying.",
    "-- y/Enter: write file   q/Esc: skip (counts as manual work)",
    "",
  }
  local all = {}
  for _, l in ipairs(header) do all[#all + 1] = l end
  for _, l in ipairs(sql_lines) do all[#all + 1] = l end
  ui.set_lines(buf, all)
  local function finish(written)
    if vim.api.nvim_win_is_valid(win) then pcall(vim.api.nvim_win_close, win, true) end
    if vim.api.nvim_buf_is_valid(buf) then pcall(vim.api.nvim_buf_delete, buf, { force = true }) end
    on_done(written)
  end
  local function write_file()
    local dir = vim.fn.fnamemodify(path, ":h")
    vim.fn.mkdir(dir, "p")
    local f = io.open(path, "w")
    if not f then
      utils.notify("Could not write " .. path, vim.log.levels.ERROR)
      finish(false)
      return
    end
    f:write(table.concat(sql_lines, "\n") .. "\n")
    f:close()
    utils.notify("Migration written: " .. path, vim.log.levels.INFO)
    finish(true)
  end
  vim.keymap.set("n", "y", write_file, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "<CR>", write_file, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "q", function() finish(false) end, { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "<Esc>", function() finish(false) end, { buffer = buf, silent = true, nowait = true })
end

local function report_generation(generated, manual)
  if #generated > 0 then
    utils.notify("Schema generation done. Written:\n- " .. table.concat(generated, "\n- "), vim.log.levels.INFO)
  end
  if #manual > 0 then
    utils.notify("Manual work needed:\n- " .. table.concat(manual, "\n- "), vim.log.levels.WARN)
  end
  if #generated == 0 and #manual == 0 then
    utils.notify("Schema generation done: nothing to do", vim.log.levels.INFO)
  end
end

--- No migrations yet: offer to create db/migration, then to generate an
--- initial migration for a user-selected subset of entities (yes/no each).
function M.pick_initial(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then
    utils.notify("No Spring project root found", vim.log.levels.WARN)
    return
  end
  local persistence = require("spring-tools.persistence")
  persistence.build_index(root)
  local entities = persistence.entities or {}
  if #entities == 0 then
    utils.notify("No JPA entities found under " .. root .. " - nothing to generate", vim.log.levels.WARN)
    return
  end

  local manual, generated = {}, {}

  local function ask_generate_initial()
    vim.ui.select({ "Yes, generate initial migration", "No, skip" }, {
      prompt = ("No migrations yet (%d entities found) — generate an initial migration?"):format(#entities),
    }, function(choice)
      if choice ~= "Yes, generate initial migration" then
        for _, e in ipairs(entities) do
          manual[#manual + 1] = ("%s: initial migration skipped by user - create manually"):format(e.name)
        end
        report_generation(generated, manual)
        return
      end
      local selected = {}
      local function process(i)
        if i > #entities then
          if #selected == 0 then
            for _, e in ipairs(entities) do
              manual[#manual + 1] = ("%s: not selected for initial migration - create manually"):format(e.name)
            end
            report_generation(generated, manual)
            return
          end
          local sql, notes = {}, {}
          for si, e in ipairs(selected) do
            local table_name = (e.table and e.table:lower()) or M.snake(e.name)
            local lines, m = M.generate_sql(e, { { kind = "missing_table", entity = e.name, table = table_name } })
            for _, n in ipairs(m) do notes[#notes + 1] = n end
            if #lines == 0 then
              notes[#notes + 1] = e.name .. ": nothing could be generated - write its CREATE TABLE manually"
            else
              if si > 1 then sql[#sql + 1] = "" end
              for _, l in ipairs(lines) do sql[#sql + 1] = l end
            end
          end
          for _, n in ipairs(notes) do manual[#manual + 1] = n end
          if #sql == 0 then
            report_generation(generated, manual)
            return
          end
          local path = M.next_migration_path(root, "init")
          preview_and_write(sql, path, notes, function(written)
            if written then
              generated[#generated + 1] = path
            else
              manual[#manual + 1] = "initial migration not written (cancelled) - apply manually:\n    " .. table.concat(sql, "\n    ")
            end
            report_generation(generated, manual)
          end)
          return
        end
        local e = entities[i]
        local table_name = (e.table and e.table:lower()) or M.snake(e.name)
        vim.ui.select({ "Yes, include", "No, skip" }, {
          prompt = ("Include entity %s (table '%s') in initial migration?"):format(e.name, table_name),
        }, function(choice)
          if choice == "Yes, include" then
            selected[#selected + 1] = e
          else
            manual[#manual + 1] = ("%s: not selected for initial migration - create manually"):format(e.name)
          end
          process(i + 1)
        end)
      end
      process(1)
    end)
  end

  local mig_dir = root .. "/src/main/resources/db/migration"
  local changelog_dir = root .. "/src/main/resources/db/changelog"
  if vim.fn.isdirectory(mig_dir) == 0 and vim.fn.isdirectory(changelog_dir) == 0 then
    vim.ui.select({ "Yes, create folder", "No, don't create" }, {
      prompt = "No migration folder found — create src/main/resources/db/migration?",
    }, function(choice)
      if choice ~= "Yes, create folder" then
        for _, e in ipairs(entities) do
          manual[#manual + 1] = ("%s: no migration folder exists - create src/main/resources/db/migration and write its migration manually"):format(e.name)
        end
        report_generation(generated, manual)
        return
      end
      vim.fn.mkdir(mig_dir, "p")
      utils.notify("Created " .. mig_dir, vim.log.levels.INFO)
      ask_generate_initial()
    end)
  else
    ask_generate_initial()
  end
end

function M.pick(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if root and #migration_sql(root) == 0 then
    return M.pick_initial(root)
  end
  local issues, ok, files = M.build(root)
  if not ok then
    utils.notify("No SQL migrations found under src/main/resources/db (nothing to compare)", vim.log.levels.WARN)
    return
  end
  if #issues == 0 then
    utils.notify("No schema drift: every entity field has a matching migration column", vim.log.levels.INFO)
    return
  end

  local persistence = require("spring-tools.persistence")
  local entities = {}
  for _, e in ipairs(persistence.entities or {}) do entities[e.name] = e end

  -- Group issues by entity, preserving compare() order.
  local groups, order = {}, {}
  for _, it in ipairs(issues) do
    local key = it.entity or "?"
    if not groups[key] then groups[key] = {}; order[#order + 1] = key end
    groups[key][#groups[key] + 1] = it
  end

  local generated, manual = {}, {}

  local function report()
    if #generated > 0 then
      utils.notify("Schema generation done. Written:\n- " .. table.concat(generated, "\n- "), vim.log.levels.INFO)
    end
    if #manual > 0 then
      utils.notify("Manual work needed:\n- " .. table.concat(manual, "\n- "), vim.log.levels.WARN)
    end
    if #generated == 0 and #manual == 0 then
      utils.notify("Schema drift check done: no migration generated, nothing pending", vim.log.levels.INFO)
    end
  end

  local function process(i)
    if i > #order then report(); return end
    local name = order[i]
    local group = groups[name]
    local entity = entities[name]
    local table_name = group[1].table or (entity and (entity.table or M.snake(entity.name))) or "?"
    if not entity then
      for _, it in ipairs(group) do
        manual[#manual + 1] = ("%s: no entity metadata found - handle manually"):format(name)
      end
      process(i + 1)
      return
    end
    vim.ui.select({ "Yes, generate migration", "No, skip" }, {
      prompt = ("Schema drift: %s on table '%s' (%d issue(s)) — generate migration fix?"):format(name, table_name, #group),
    }, function(choice)
      if choice ~= "Yes, generate migration" then
        for _, it in ipairs(group) do
          manual[#manual + 1] = ("%s: %s '%s' skipped by user - do manually"):format(
            name, it.kind == "missing_table" and "table" or "column", it.column or it.table or "?")
        end
        process(i + 1)
        return
      end
      local sql, notes = M.generate_sql(entity, group)
      for _, n in ipairs(notes) do manual[#manual + 1] = n end
      if #sql == 0 then
        manual[#manual + 1] = name .. ": nothing could be generated - write the migration manually"
        process(i + 1)
        return
      end
      local path = M.next_migration_path(root, describe_issues(group, table_name))
      preview_and_write(sql, path, notes, function(written)
        if written then
          generated[#generated + 1] = path
        else
          manual[#manual + 1] = name .. ": generated SQL not written (cancelled) - apply manually:\n    " .. table.concat(sql, "\n    ")
        end
        process(i + 1)
      end)
    end)
  end

  process(1)
end

return M

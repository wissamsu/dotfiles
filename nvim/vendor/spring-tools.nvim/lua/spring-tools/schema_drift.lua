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

function M.pick(root)
  local issues, ok, files = M.build(root)
  if not ok then
    utils.notify("No SQL migrations found under src/main/resources/db (nothing to compare)", vim.log.levels.WARN)
    return
  end
  if #issues == 0 then
    utils.notify("No schema drift: every entity field has a matching migration column", vim.log.levels.INFO)
    return
  end
  utils.pick(issues, {
    prompt_title = (" Schema drift (%d issues, %d migration files) "):format(#issues, #files),
    entry_maker = function(it)
      local what = it.kind == "missing_table"
        and ("table '" .. it.table .. "' has no migration")
        or ("column '" .. it.column .. "' (field " .. tostring(it.field_name) .. ") missing in " .. it.table)
      return {
        value = it,
        display = ("%-16s %-24s %s"):format(it.entity or "?", it.table or "?", what),
        ordinal = (it.entity or "") .. " " .. (it.column or it.table or ""),
      }
    end,
  }, function(it)
    if it.file then require("spring-tools.ui.sidebar").open_in_main(it.file, it.line) end
  end)
end

return M

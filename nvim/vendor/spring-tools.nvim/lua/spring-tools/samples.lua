local utils = require("spring-tools.utils")
local jp = require("spring-tools.java_parser")

local M = {}

M.types = {}
M.mtimes = {}

local primitive_samples = {
  String = "string",
  CharSequence = "string",
  char = "a",
  Character = "a",
  Int = 0,
  Integer = 0,
  int = 0,
  Long = 0,
  long = 0,
  Short = 0,
  short = 0,
  Byte = 0,
  byte = 0,
  Double = 0.0,
  double = 0.0,
  Float = 0.0,
  float = 0.0,
  BigDecimal = 0.0,
  BigInteger = 0,
  Boolean = false,
  boolean = false,
  LocalDate = "2024-01-01",
  LocalDateTime = "2024-01-01T00:00:00",
  Instant = "2024-01-01T00:00:00Z",
  Date = "2024-01-01",
  UUID = "00000000-0000-0000-0000-000000000000",
  Duration = "PT1H",
}

local function simple_type(type_text)
  if not type_text then return nil end
  local t = type_text:gsub("%s+", "")
  t = t:match("([%w_%.]+)$") or t
  return (t:match("([%w_]+)$"))
end

function M.build_index(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then return {} end
  local cache_key = "sample_index_v1:" .. root
  local cached = utils.cache.data and utils.cache.data[cache_key]
  if cached and cached.mtimes then
    local valid = true
    for file, mtime in pairs(cached.mtimes) do
      if utils.file_modified_since(file, mtime) then valid = false; break end
    end
    if valid then
      M.types = cached.types or {}
      M.mtimes = cached.mtimes
      return M.types
    end
  end

  M.types = {}
  M.mtimes = {}
  for _, file in ipairs(utils.find_java_files(root)) do
    M.mtimes[file] = vim.fn.getftime(file)
    local parsed = jp.parse_file(file)
    if parsed then
      for _, t in ipairs(jp.collect_types(parsed)) do
        if t.name then
          M.types[t.name] = {
            fields = jp.collect_fields(parsed, t),
            file = file,
          }
        end
      end
      parsed:cleanup()
    end
  end

  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data[cache_key] = { types = M.types, mtimes = M.mtimes }
  utils.mark_dirty()
  utils.save_cache()
  return M.types
end

local function sample_value(type_text, depth, seen)
  if not type_text or depth > 3 then return nil end
  local text = type_text:gsub("%s+", "")
  if text == "" then return nil end

  local list_inner = text:match("^[%w_%.]*[Ll]ist<(.+)>$")
    or text:match("^[%w_%.]*[Ss]et<(.+)>$")
    or text:match("^[%w_%.]*[Cc]ollection<(.+)>$")
    or text:match("^[%w_%.]*[Aa]rray<(.+)>$")
  if list_inner then return { sample_value(list_inner, depth + 1, seen) } end

  local array_inner = text:match("^(.+)%[%]$")
  if array_inner then return { sample_value(array_inner, depth + 1, seen) } end

  local optional_inner = text:match("^[%w_%.]*[Oo]ptional<(.+)>$")
  if optional_inner then return sample_value(optional_inner, depth + 1, seen) end

  if text:match("^[%w_%.]*[Mm]ap<") or text:match("^[%w_%.]*[Jj]sonNode$") then return {} end

  local simple = simple_type(text)
  if not simple then return nil end
  if primitive_samples[simple] ~= nil then return primitive_samples[simple] end

  local entry = M.types[simple]
  if not entry or seen[simple] then return {} end
  seen[simple] = true
  local obj = {}
  for _, field in ipairs(entry.fields or {}) do
    obj[field.name] = sample_value(field.type, depth + 1, seen)
  end
  seen[simple] = nil
  return obj
end

function M.sample_for(root, type_name)
  if not type_name then return nil end
  M.build_index(root)
  local simple = simple_type(type_name)
  if not simple then return nil end
  local value = sample_value(simple, 0, {})
  return value
end

local function encode_string(s)
  return '"' .. s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n"):gsub("\t", "\\t") .. '"'
end

local function is_list(value)
  if vim.islist then return vim.islist(value) end
  local n = 0
  for k in pairs(value) do
    if type(k) ~= "number" then return false end
    n = n + 1
  end
  return n > 0 and n == #value
end

local function encode(value, indent)
  indent = indent or 0
  local pad = string.rep("  ", indent)
  local child_pad = string.rep("  ", indent + 1)
  local t = type(value)
  if t == "nil" then return "null" end
  if t == "string" then return encode_string(value) end
  if t == "number" or t == "boolean" then return tostring(value) end
  if t == "table" then
    if is_list(value) and #value > 0 then
      local parts = {}
      for _, v in ipairs(value) do
        parts[#parts + 1] = child_pad .. encode(v, indent + 1)
      end
      return "[\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "]"
    end
    local keys = {}
    for k in pairs(value) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    if #keys == 0 then return "{}" end
    local parts = {}
    for _, k in ipairs(keys) do
      parts[#parts + 1] = child_pad .. encode_string(tostring(k)) .. ": " .. encode(value[k], indent + 1)
    end
    return "{\n" .. table.concat(parts, ",\n") .. "\n" .. pad .. "}"
  end
  return "null"
end

function M.encode(value)
  return encode(value, 0)
end

function M.endpoint_body(root, ep)
  local body_type = ep and ep.details and ep.details.request_body
  if not body_type then return nil end
  local value = M.sample_for(root, body_type)
  if value == nil then return nil end
  return M.encode(value)
end

return M

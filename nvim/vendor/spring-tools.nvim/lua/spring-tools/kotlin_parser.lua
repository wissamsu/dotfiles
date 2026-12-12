local M = {}

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function sanitize(lines)
  local out = {}
  local in_block = false
  for _, line in ipairs(lines) do
    local res = {}
    local i = 1
    local in_str = nil
    local in_triple = false
    while i <= #line do
      local ch = line:sub(i, i)
      local two = line:sub(i, i + 1)
      local three = line:sub(i, i + 2)
      if in_triple then
        if three == '"""' then
          in_triple = false
          res[#res + 1] = three
          i = i + 3
        else
          res[#res + 1] = ch
          i = i + 1
        end
      elseif in_block then
        if two == "*/" then
          in_block = false
          i = i + 2
        else
          i = i + 1
        end
      elseif in_str then
        res[#res + 1] = ch
        if ch == "\\" then
          res[#res + 1] = line:sub(i + 1, i + 1)
          i = i + 2
        elseif ch == in_str then
          in_str = nil
          i = i + 1
        else
          i = i + 1
        end
      elseif three == '"""' then
        in_triple = true
        res[#res + 1] = three
        i = i + 3
      elseif two == "/*" then
        in_block = true
        i = i + 2
      elseif two == "//" then
        break
      elseif ch == '"' or ch == "'" then
        in_str = ch
        res[#res + 1] = ch
        i = i + 1
      else
        res[#res + 1] = ch
        i = i + 1
      end
    end
    out[#out + 1] = table.concat(res)
  end
  return out
end

local function count_braces(line)
  local depth = 0
  local i = 1
  local in_str = nil
  while i <= #line do
    local ch = line:sub(i, i)
    if in_str then
      if ch == "\\" then
        i = i + 2
      elseif ch == in_str then
        in_str = nil
        i = i + 1
      else
        i = i + 1
      end
    elseif ch == '"' or ch == "'" then
      in_str = ch
      i = i + 1
    elseif ch == "{" then
      depth = depth + 1
      i = i + 1
    elseif ch == "}" then
      depth = depth - 1
      i = i + 1
    else
      i = i + 1
    end
  end
  return depth
end

local function find_matching(text, open_pos, open_ch, close_ch)
  local depth = 0
  local i = open_pos
  local in_str = nil
  while i <= #text do
    local ch = text:sub(i, i)
    if in_str then
      if ch == "\\" then
        i = i + 2
      elseif ch == in_str then
        in_str = nil
        i = i + 1
      else
        i = i + 1
      end
    elseif ch == '"' or ch == "'" then
      in_str = ch
      i = i + 1
    elseif ch == open_ch then
      depth = depth + 1
      i = i + 1
    elseif ch == close_ch then
      depth = depth - 1
      if depth == 0 then return i end
      i = i + 1
    else
      i = i + 1
    end
  end
  return nil
end

local function balance(text, open_ch, close_ch)
  local depth = 0
  local i = 1
  local in_str = nil
  while i <= #text do
    local ch = text:sub(i, i)
    if in_str then
      if ch == "\\" then
        i = i + 2
      elseif ch == in_str then
        in_str = nil
        i = i + 1
      else
        i = i + 1
      end
    elseif ch == '"' or ch == "'" then
      in_str = ch
      i = i + 1
    elseif ch == open_ch then
      depth = depth + 1
      i = i + 1
    elseif ch == close_ch then
      depth = depth - 1
      i = i + 1
    else
      i = i + 1
    end
  end
  return depth
end

local function split_top_level(text, sep)
  local parts = {}
  local current = {}
  local paren, bracket, brace, angle = 0, 0, 0, 0
  local i = 1
  local in_str = nil
  while i <= #text do
    local ch = text:sub(i, i)
    if in_str then
      current[#current + 1] = ch
      if ch == "\\" then
        current[#current + 1] = text:sub(i + 1, i + 1)
        i = i + 2
      elseif ch == in_str then
        in_str = nil
        i = i + 1
      else
        i = i + 1
      end
    elseif ch == '"' or ch == "'" then
      in_str = ch
      current[#current + 1] = ch
      i = i + 1
    else
      if ch == "(" then paren = paren + 1
      elseif ch == ")" then paren = paren - 1
      elseif ch == "[" then bracket = bracket + 1
      elseif ch == "]" then bracket = bracket - 1
      elseif ch == "{" then brace = brace + 1
      elseif ch == "}" then brace = brace - 1
      elseif ch == "<" then angle = angle + 1
      elseif ch == ">" and angle > 0 then angle = angle - 1
      end
      if ch == sep and paren == 0 and bracket == 0 and brace == 0 and angle == 0 then
        parts[#parts + 1] = table.concat(current)
        current = {}
      else
        current[#current + 1] = ch
      end
      i = i + 1
    end
  end
  parts[#parts + 1] = table.concat(current)
  return parts
end

local function strip_leading_annotations(text)
  local anns = {}
  local pos = 1
  while true do
    local s, e, name = text:find("@([%a_][%w_%.]*)", pos)
    if not s then break end
    if text:sub(pos, s - 1):match("%S") then break end
    local after = e + 1
    local rest = text:sub(after)
    local ws, op = rest:match("^(%s*)(%()")
    local full_end = e
    if op then
      local open_pos = after + #ws
      local close_pos = find_matching(text, open_pos, "(", ")")
      if close_pos then full_end = close_pos end
    end
    anns[#anns + 1] = { name = name, text = text:sub(s, full_end) }
    pos = full_end + 1
    local next_rest = text:sub(pos)
    local at = next_rest:find("^%s*@")
    if not at then break end
    local offset = next_rest:find("@", 1, true)
    pos = pos + offset - 1
  end
  return anns, text:sub(pos)
end

local function parse_param_annotations(text)
  local anns, rest = strip_leading_annotations(text)
  return anns, rest
end

local function parse_param(segment, language)
  local text = trim(segment)
  if text == "" then return nil end
  local anns, rest = parse_param_annotations(text)
  rest = trim(rest)
  local function strip_default(value)
    local depth_p, depth_b, depth_c = 0, 0, 0
    local i = 1
    local in_str = nil
    while i <= #value do
      local ch = value:sub(i, i)
      if in_str then
        if ch == "\\" then i = i + 2 else
          if ch == in_str then in_str = nil end
          i = i + 1
        end
      elseif ch == '"' or ch == "'" then
        in_str = ch; i = i + 1
      elseif ch == "(" then depth_p = depth_p + 1; i = i + 1
      elseif ch == ")" then depth_p = depth_p - 1; i = i + 1
      elseif ch == "[" then depth_b = depth_b + 1; i = i + 1
      elseif ch == "]" then depth_b = depth_b - 1; i = i + 1
      elseif ch == "{" then depth_c = depth_c + 1; i = i + 1
      elseif ch == "}" then depth_c = depth_c - 1; i = i + 1
      elseif ch == "=" and depth_p == 0 and depth_b == 0 and depth_c == 0 then
        return trim(value:sub(1, i - 1))
      else
        i = i + 1
      end
    end
    return value
  end
  rest = strip_default(rest)
  local name, ptype
  if language == "kotlin" then
    local without_mods = rest
      :gsub("^%f[%w](val|var)%s+", "")
      :gsub("^%f[%w](private|public|protected|internal|override|final|open|lateinit|vararg|noinline|crossinline)%s+", "")
    for _ = 1, 3 do
      without_mods = without_mods:gsub("^%f[%w](val|var|private|public|protected|internal|override|final|open|lateinit|vararg|noinline|crossinline)%s+", "")
    end
    name, ptype = without_mods:match("^([%a_][%w_]*)%s*:%s*(.+)$")
    if not name then
      local n, t = rest:match("([%a_][%w_]*)%s*:%s*(.+)$")
      name, ptype = n, t
    end
  end
  if not name then
    local n, t = rest:match("^(.+)%s+([%a_][%w_]*)$")
    if n and t and not n:match("[%*&]$") then
      ptype = n
      name = t
    end
  end
  if not name then return nil end
  if ptype then
    ptype = trim(ptype:gsub("%?$", ""))
  end
  return { name = trim(name), type = ptype, annotations = anns }
end

local function parse_params(text, language, start_pos)
  local open_pos = text:find("(", start_pos or 1, true)
  if not open_pos then return {} end
  local close_pos = find_matching(text, open_pos, "(", ")")
  if not close_pos then return {} end
  local inner = text:sub(open_pos + 1, close_pos - 1)
  local params = {}
  for _, seg in ipairs(split_top_level(inner, ",")) do
    local param = parse_param(seg, language)
    if param then params[#params + 1] = param end
  end
  return params, close_pos
end

local function make_node(text, start_line, end_line)
  return {
    text = text,
    sr = (start_line or 1) - 1,
    er = (end_line or start_line or 1) - 1,
    range = function(self)
      return self.sr, 0, self.er, self.er and 0 or 0
    end,
  }
end

local function add_field(type, field)
  if not type then return end
  type.fields[#type.fields + 1] = field
end

function M.parse_lines(lines)
  local clean = sanitize(lines)
  local parsed = {
    language = "kotlin",
    lines = lines,
    clean_lines = clean,
    package_name = nil,
    types = {},
    methods = {},
    cleanup = function() end,
  }

  local depth = 0
  local pending = {}
  local pending_start = nil
  local open_types = {}
  local open_decls = {}

  local function current_type()
    return open_types[#open_types]
  end

  local function close_decls(line_idx)
    local keep = {}
    for _, d in ipairs(open_decls) do
      if depth <= d.base_depth then
        d.obj.end_line = line_idx
        d.obj.node = make_node(d.obj.text or "", d.obj.line, line_idx)
        if d.is_type then
          for idx = #open_types, 1, -1 do
            if open_types[idx] == d.obj then
              table.remove(open_types, idx)
              break
            end
          end
        end
      else
        keep[#keep + 1] = d
      end
    end
    open_decls = keep
  end

  local function process_declaration(text, anns, start_line, consumed_end)
    local type_kind, type_name
    if text:find("%f[%w]class%s+") then type_kind = "class_declaration"
    elseif text:find("%f[%w]interface%s+") then type_kind = "interface_declaration"
    elseif text:find("%f[%w]object%s+") then type_kind = "object_declaration"
    end
    if type_kind then
      local pattern = type_kind == "class_declaration" and "%f[%w]class%s+([%a_][%w_]*)"
        or type_kind == "interface_declaration" and "%f[%w]interface%s+([%a_][%w_]*)"
        or "%f[%w]object%s+([%a_][%w_]*)"
      type_name = text:match(pattern)
    end

    if type_name then
      local name_pos = text:find(type_name, 1, true) or 1
      local after_name = name_pos + #type_name
      local paren_pos = text:find("(", after_name, true)
      local after_header = after_name
      local fields = {}
      local constructor_params = {}
      if paren_pos then
        local close_pos = find_matching(text, paren_pos, "(", ")")
        if close_pos then
          after_header = close_pos
          local params_text = text:sub(paren_pos + 1, close_pos - 1)
          for _, seg in ipairs(split_top_level(params_text, ",")) do
            local param = parse_param(seg, "kotlin")
            if param then
              constructor_params[#constructor_params + 1] = param
              fields[#fields + 1] = param
            end
          end
        end
      end
      local header_rest = text:sub(after_header + 1)
      local superclass = header_rest:match(":%s*([%w_%.]+)")
      local type_obj = {
        name = type_name,
        kind = type_kind,
        line = start_line,
        start_line = start_line,
        end_line = start_line,
        annotations = anns,
        superclass = superclass,
        fields = fields,
        constructor_params = constructor_params,
        body_depth = depth + 1,
        text = text,
        node = make_node(text, start_line, start_line),
        parent = current_type(),
      }
      parsed.types[#parsed.types + 1] = type_obj
      if count_braces(text) > 0 then
        open_types[#open_types + 1] = type_obj
        open_decls[#open_decls + 1] = {
          obj = type_obj,
          base_depth = depth,
          is_type = true,
        }
      end
      return true
    end

    local fun_pos = text:find("%f[%w]fun%s+")
    if fun_pos then
      local after_fun = text:sub(fun_pos + 4)
      after_fun = after_fun:gsub("^%s*<[^>]*>%s*", "")
      local raw_name = after_fun:match("^([%a_][%w_%.]*)")
      if raw_name then
        local method_name = raw_name:match("([%w_]+)$")
        local name_pos = text:find(raw_name, fun_pos + 4, true) or fun_pos
        local params = parse_params(text, "kotlin", name_pos)
        local pre = text:sub(1, fun_pos - 1)
        local annotations = anns
        local parent = current_type()
        local method = {
          name = method_name,
          line = start_line,
          start_line = start_line,
          end_line = start_line,
          annotations = annotations,
          params = params,
          parent_name = parent and parent.name or "",
          parent = parent,
          parent_kind = parent and parent.kind or nil,
          text = text,
          node = make_node(text, start_line, start_line),
          modifiers = {
            override = pre:find("%f[%w]override%f[^%w]") ~= nil,
            private = pre:find("%f[%w]private%f[^%w]") ~= nil,
            static = pre:find("%f[%w]static%f[^%w]") ~= nil,
            suspend = pre:find("%f[%w]suspend%f[^%w]") ~= nil,
          },
        }
        parsed.methods[#parsed.methods + 1] = method
        if count_braces(text) > 0 then
          open_decls[#open_decls + 1] = {
            obj = method,
            base_depth = depth,
            is_type = false,
          }
        end
        return true
      end
    end

    local field_name = text:match("%f[%w]val%s+([%a_][%w_]*)")
      or text:match("%f[%w]var%s+([%a_][%w_]*)")
    local field_type_owner = current_type()
    if field_type_owner and depth ~= field_type_owner.body_depth then
      field_name = nil
    end
    if field_name and field_type_owner then
      local after = text:match("%f[%w]val%s+" .. field_name .. "%s*(.-)$")
        or text:match("%f[%w]var%s+" .. field_name .. "%s*(.-)$") or ""
      local field_type = after:match("^:%s*([^=]+)")
      if field_type then field_type = trim(field_type:gsub("%?$", "")) end
      add_field(field_type_owner, {
        name = field_name,
        type = field_type,
        annotations = anns,
        line = start_line,
      })
      return true
    end

    return false
  end

  local i = 1
  while i <= #clean do
    local line = clean[i]
    local stripped = trim(line)
    local consumed_end = i

    if stripped == "" then
      pending = {}
      pending_start = nil
      depth = depth + count_braces(line)
      close_decls(i)
      i = i + 1
      goto continue
    end

    if stripped:sub(1, 1) == "@" then
      local text = stripped
      local scan = i
      while (balance(text, "(", ")") > 0 or balance(text, "[", "]") > 0) and scan < #clean and scan - i < 30 do
        scan = scan + 1
        text = text .. " " .. trim(clean[scan])
      end
      local anns, remainder = strip_leading_annotations(text)
      for _, ann in ipairs(anns) do
        ann.line = i
        pending[#pending + 1] = ann
      end
      pending_start = pending_start or i
      if remainder:match("%S") then
        pending_start = pending_start or i
        process_declaration(trim(remainder), pending, pending_start, scan)
        pending = {}
        pending_start = nil
      end
      for idx = i, scan do
        depth = depth + count_braces(clean[idx])
      end
      close_decls(scan)
      i = scan + 1
      goto continue
    end

    if stripped:find("^package%s+") then
      parsed.package_name = stripped:match("^package%s+([%w_%.]+)")
      pending = {}
      pending_start = nil
      depth = depth + count_braces(line)
      close_decls(i)
      i = i + 1
      goto continue
    end

    if stripped:find("^import%s+") then
      pending = {}
      pending_start = nil
      depth = depth + count_braces(line)
      close_decls(i)
      i = i + 1
      goto continue
    end

    local text = stripped
    local scan = i
    while (balance(text, "(", ")") > 0 or balance(text, "[", "]") > 0)
      and scan < #clean and scan - i < 20 do
      scan = scan + 1
      text = text .. " " .. trim(clean[scan])
    end
    if (text:match("[:,]%s*$") or text:match("%)%s*$"))
      and scan < #clean and trim(clean[scan + 1]) == "{" then
      scan = scan + 1
      text = text .. " " .. trim(clean[scan])
    end

    process_declaration(text, pending, pending_start or i, scan)
    pending = {}
    pending_start = nil

    for idx = i, scan do
      depth = depth + count_braces(clean[idx])
    end
    close_decls(scan)
    i = scan + 1
    ::continue::
  end

  for _, d in ipairs(open_decls) do
    d.obj.end_line = #clean
    d.obj.node = make_node(d.obj.text or "", d.obj.line, #clean)
  end
  for _, t in ipairs(parsed.types) do
    if not t.node then t.node = make_node(t.text or "", t.line, t.end_line) end
  end
  for _, m in ipairs(parsed.methods) do
    if not m.node then m.node = make_node(m.text or "", m.line, m.end_line) end
  end

  return parsed
end

function M.collect_types(parsed)
  return parsed and parsed.types or {}
end

function M.collect_methods(parsed, parent_type)
  if not parsed then return {} end
  if not parent_type then return parsed.methods end
  local result = {}
  for _, m in ipairs(parsed.methods) do
    if m.parent == parent_type then result[#result + 1] = m end
  end
  return result
end

function M.collect_direct_methods(parsed, parent_type)
  return M.collect_methods(parsed, parent_type)
end

function M.find_class_name(parsed)
  if not parsed then return nil end
  local t = parsed.types[1]
  return t and t.name or nil
end

function M.find_package_name(parsed)
  return parsed and parsed.package_name or nil
end

function M.has_spring_boot_application(parsed)
  for _, t in ipairs(parsed and parsed.types or {}) do
    for _, ann in ipairs(t.annotations or {}) do
      if ann.name == "SpringBootApplication" then return true end
    end
  end
  return false
end

function M.find_beans(parsed, file_path)
  local beans = {}
  local jp = require("spring-tools.java_parser")
  for _, t in ipairs(parsed and parsed.types or {}) do
    for _, ann in ipairs(t.annotations or {}) do
      local cat = jp.bean_annotations[ann.name]
      if cat then
        beans[#beans + 1] = {
          name = t.name,
          type = cat,
          file = file_path,
          line = t.line,
          annotations = t.annotations,
        }
      end
    end
  end
  return beans
end

function M.find_bean_methods(parsed, file_path)
  local result = {}
  for _, m in ipairs(parsed and parsed.methods or {}) do
    for _, ann in ipairs(m.annotations or {}) do
      if ann.name == "Bean" then
        result[#result + 1] = {
          name = m.name,
          parent = m.parent_name,
          file = file_path,
          line = m.line,
        }
      end
    end
  end
  return result
end

function M.find_endpoints(parsed, file_path)
  local jp = require("spring-tools.java_parser")
  local endpoints = {}
  for _, t in ipairs(parsed and parsed.types or {}) do
    local is_controller = false
    local base_path = ""
    for _, ann in ipairs(t.annotations or {}) do
      if ann.name == "RestController" or ann.name == "Controller" then
        is_controller = true
      end
      if ann.name == "RequestMapping" then
        base_path = jp.extract_annotation_path(ann, nil)
      end
    end
    if is_controller then
      for _, m in ipairs(M.collect_methods(parsed, t)) do
        for _, ann in ipairs(m.annotations or {}) do
          if jp.http_methods[ann.name] or ann.name == "RequestMapping" then
            local method_path = jp.extract_annotation_path(ann, nil)
            local full_path = base_path .. method_path
            if full_path == "" then full_path = "/" end
            local details = jp.build_endpoint_details(m, "kotlin")
            endpoints[#endpoints + 1] = {
              method = jp.extract_annotation_method(ann, ann.name, nil),
              path = full_path,
              file = file_path,
              line = m.line,
              method_name = m.name,
              details = details,
            }
          end
        end
      end
    end
  end
  for _, ep in ipairs(jp.find_functional_endpoints(parsed, file_path)) do
    endpoints[#endpoints + 1] = ep
  end
  return endpoints
end

function M.find_grpc_services(parsed, file_path)
  local jp = require("spring-tools.java_parser")
  local endpoints = {}
  for _, t in ipairs(parsed and parsed.types or {}) do
    if t.kind == "class_declaration" then
      local is_grpc = false
      for _, ann in ipairs(t.annotations or {}) do
        if jp.grpc_service_annotations[ann.name] then is_grpc = true end
      end
      local service = jp.grpc_service_name_from_super(t.superclass)
      if is_grpc or service then
        if not service and t.name then
          service = t.name:gsub("GrpcService$", ""):gsub("ServiceImpl$", ""):gsub("Impl$", ""):gsub("Service$", ""):gsub("Grpc$", "")
          if service == "" then service = t.name end
        end
        if service then
          local overrides, fallbacks = {}, {}
          for _, m in ipairs(M.collect_direct_methods(parsed, t)) do
            local is_override = false
            for _, ann in ipairs(m.annotations or {}) do
              if ann.name == "Override" then is_override = true end
            end
            if m.modifiers and m.modifiers.override then is_override = true end
            if is_override then
              overrides[#overrides + 1] = m
            elseif m.name ~= "bindService" and m.name ~= "serviceName"
              and not (m.modifiers and (m.modifiers.private or m.modifiers.static)) then
              fallbacks[#fallbacks + 1] = m
            end
          end
          local chosen = #overrides > 0 and overrides or fallbacks
          for _, m in ipairs(chosen) do
            endpoints[#endpoints + 1] = {
              protocol = "grpc",
              service = service,
              full_service = service,
              rpc = m.name,
              method = "UNARY",
              path = "/" .. service .. "/" .. m.name,
              file = file_path,
              line = m.line,
              method_name = m.name,
              type_name = t.name,
            }
          end
        end
      end
    end
  end
  return endpoints
end

function M.find_graphql_operations(parsed, file_path)
  local jp = require("spring-tools.java_parser")
  local operations = {}
  for _, m in ipairs(parsed and parsed.methods or {}) do
    for _, ann in ipairs(m.annotations or {}) do
      local spec = jp.graphql_annotations[ann.name]
      if spec then
        local name = nil
        if spec.name_arg then
          name = jp.extract_annotation_argument(ann, spec.name_arg, nil)
        end
        name = name
          or jp.extract_annotation_argument(ann, "value", nil)
          or jp.extract_annotation_argument(ann, nil, nil)
          or m.name
        operations[#operations + 1] = {
          protocol = "graphql",
          operation = spec.operation,
          name = name,
          file = file_path,
          line = m.line,
          method_name = m.name,
          type_name = m.parent_name,
          annotation = ann.name,
        }
      end
    end
  end
  return operations
end

function M.find_test_methods_in_file(parsed)
  local result = {}
  for _, m in ipairs(parsed and parsed.methods or {}) do
    for _, ann in ipairs(m.annotations or {}) do
      if ann.name == "Test" then
        result[#result + 1] = { name = m.name, line = m.line }
        break
      end
    end
  end
  return result
end

function M.find_test_method_at_line(parsed, line)
  for _, m in ipairs(parsed and parsed.methods or {}) do
    if line >= m.start_line and line <= m.end_line then
      for _, ann in ipairs(m.annotations or {}) do
        if ann.name == "Test" then return m end
      end
    end
  end
  local nearest = nil
  for _, m in ipairs(parsed and parsed.methods or {}) do
    if m.line <= line then nearest = m end
  end
  return nearest
end

function M.get_test_method_at_or_after(parsed, line)
  local found = nil
  for _, m in ipairs(parsed and parsed.methods or {}) do
    if m.line >= line then
      for _, ann in ipairs(m.annotations or {}) do
        if ann.name == "Test" then found = m end
      end
      if found then break end
    end
  end
  return found
end

function M.collect_fields(parsed, type)
  if not type then return {} end
  local fields = {}
  local seen = {}
  for _, f in ipairs(type.constructor_params or {}) do
    if f.name and not seen[f.name] then
      seen[f.name] = true
      fields[#fields + 1] = f
    end
  end
  for _, f in ipairs(type.fields or {}) do
    if f.name and not seen[f.name] then
      seen[f.name] = true
      fields[#fields + 1] = f
    end
  end
  return fields
end

function M.collect_dependencies(parsed, type)
  local deps = {}
  local seen = {}
  for _, f in ipairs(M.collect_fields(parsed, type)) do
    if f.type and not seen[f.type] then
      seen[f.type] = true
      deps[#deps + 1] = f.type
    end
  end
  return deps
end

function M.find_feign_clients(parsed, file_path)
  local jp = require("spring-tools.java_parser")
  local clients = {}
  for _, t in ipairs(parsed and parsed.types or {}) do
    for _, ann in ipairs(t.annotations or {}) do
      if ann.name == "FeignClient" then
        local text = ann.text or ""
        local service = text:match('name%s*=%s*"([^"]+)"') or text:match('value%s*=%s*"([^"]+)"')
          or text:match('^@FeignClient%(%s*"([^"]+)"')
        local base = text:match('path%s*=%s*"([^"]+)"') or ""
        local methods = {}
        for _, m in ipairs(M.collect_methods(parsed, t)) do
          for _, mann in ipairs(m.annotations or {}) do
            if jp.http_methods[mann.name] or mann.name == "RequestMapping" then
              methods[#methods + 1] = {
                method = jp.extract_annotation_method(mann, mann.name, nil),
                path = base .. jp.extract_annotation_path(mann, nil),
                name = m.name, line = m.line,
              }
            end
          end
        end
        clients[#clients + 1] = { name = t.name, service = service, base_path = base,
          file = file_path, line = t.line, methods = methods }
        break
      end
    end
  end
  return clients
end


return M

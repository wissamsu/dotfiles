local M = {}

M.bean_annotations = {
  Component = "components",
  Service = "services",
  Repository = "repositories",
  Controller = "controllers",
  RestController = "controllers",
  Configuration = "configurations",
}

M.http_methods = {
  GetMapping = "GET",
  PostMapping = "POST",
  PutMapping = "PUT",
  DeleteMapping = "DELETE",
  PatchMapping = "PATCH",
}

M.grpc_service_annotations = {
  GrpcService = true,
}

M.graphql_annotations = {
  -- Spring GraphQL
  QueryMapping = { operation = "QUERY", name_arg = "name" },
  MutationMapping = { operation = "MUTATION", name_arg = "name" },
  SubscriptionMapping = { operation = "SUBSCRIPTION", name_arg = "name" },
  SchemaMapping = { operation = "SCHEMA", name_arg = "field" },
  BatchMapping = { operation = "SCHEMA", name_arg = "field" },
  -- Netflix DGS
  DgsQuery = { operation = "QUERY" },
  DgsMutation = { operation = "MUTATION" },
  DgsSubscription = { operation = "SUBSCRIPTION" },
  DgsData = { operation = "DATA", name_arg = "field" },
  -- graphql-java-tools
  GraphQLQuery = { operation = "QUERY", name_arg = "name" },
  GraphQLMutation = { operation = "MUTATION", name_arg = "name" },
  GraphQLSubscription = { operation = "SUBSCRIPTION", name_arg = "name" },
}

-- predicate for bean-stereotype annotation names
local function is_bean_anno(name)
  return M.bean_annotations[name] ~= nil
end

local function is_mapping_anno(name)
  return M.http_methods[name] ~= nil or name == "RequestMapping"
end

local kp

local function kotlin_parser()
  kp = kp or require("spring-tools.kotlin_parser")
  return kp
end

-- Compile queries once
local function make_q(pattern)
  local ok, q = pcall(vim.treesitter.query.parse, "java", pattern)
  return ok and q or nil
end

local QUERIES = {}

-- Capture all class_declaration nodes
QUERIES.classes = make_q([[(class_declaration) @class]])

-- Capture all interface_declaration nodes
QUERIES.interfaces = make_q([[(interface_declaration) @iface]])

-- Capture all method_declaration nodes
QUERIES.methods = make_q([[(method_declaration) @method]])

-- Capture all enum_declaration nodes (can also have annotations)
QUERIES.enums = make_q([[(enum_declaration) @enum]])

-- Capture all record_declaration nodes
QUERIES.records = make_q([[(record_declaration) @record]])

-- Shared helper: create a temp buffer and parse Java with TS
function M.parse_file(file_path)
  local ok, lines = pcall(vim.fn.readfile, file_path)
  if not ok or not lines or #lines == 0 then return nil end
  if file_path:match("%.kts?$") then
    return kotlin_parser().parse_lines(lines)
  end
  return M.parse_lines(lines)
end

-- Shared parse cache (#1): beans/endpoints/aspects/security all need the
-- same treesitter parse of a file. parse_file_cached returns one shared
-- parsed object per (file, mtime, size); callers must NOT call cleanup()
-- on it — the cache owns the scratch buffer and cleans up when the file
-- changes or the entry is evicted (FIFO, capped by
-- config.options.indexer.max_cached_files, default 400).
M._parse_cache = {}
M._parse_cache_order = {}

local function cache_key(file_path)
  local stat = vim.uv.fs_stat(file_path)
  local mtime = vim.fn.getftime(file_path)
  local size = stat and stat.size or -1
  return mtime .. ":" .. size, mtime
end

function M.parse_file_cached(file_path)
  local key, mtime = cache_key(file_path)
  local entry = M._parse_cache[file_path]
  if entry and entry.key == key then
    return entry.parsed
  end
  if entry and entry.parsed then pcall(function() entry.parsed:cleanup() end) end
  local parsed = M.parse_file(file_path)
  if not parsed then
    M._parse_cache[file_path] = nil
    return nil
  end
  local cap = 400
  local ok_cfg, cfg = pcall(require, "spring-tools.config")
  if ok_cfg and cfg.options and cfg.options.indexer then
    cap = cfg.options.indexer.max_cached_files or cap
  end
  if cap and cap > 0 then
    while #M._parse_cache_order >= cap do
      local oldest = table.remove(M._parse_cache_order, 1)
      if oldest == file_path then break end
      local old = M._parse_cache[oldest]
      if old and old.parsed then pcall(function() old.parsed:cleanup() end) end
      M._parse_cache[oldest] = nil
    end
    M._parse_cache_order[#M._parse_cache_order + 1] = file_path
  end
  M._parse_cache[file_path] = { key = key, mtime = mtime, parsed = parsed }
  return parsed
end

function M.invalidate_parse_cache(file_path)
  if file_path then
    local e = M._parse_cache[file_path]
    if e and e.parsed then pcall(function() e.parsed:cleanup() end) end
    M._parse_cache[file_path] = nil
    for i, f in ipairs(M._parse_cache_order) do
      if f == file_path then table.remove(M._parse_cache_order, i); break end
    end
  else
    for _, e in pairs(M._parse_cache) do
      if e.parsed then pcall(function() e.parsed:cleanup() end) end
    end
    M._parse_cache = {}
    M._parse_cache_order = {}
  end
end

function M.parse_lines(lines, filetype)
  if filetype == "kotlin" or filetype == "kt" then
    return kotlin_parser().parse_lines(lines)
  end
  local bufnr = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
  vim.bo[bufnr].filetype = "java"
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, "java")
  if not ok or not parser then
    pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
    return nil
  end
  local tree = parser:parse()[1]
  local root = tree:root()
  return {
    bufnr = bufnr,
    root = root,
    lines = lines,
    cleanup = function()
      pcall(vim.api.nvim_buf_delete, bufnr, { force = true })
    end,
  }
end

-- Safely get node text
function M.node_text(node, bufnr)
  if not node then return "" end
  if node.text then return node.text end
  local ok, text = pcall(vim.treesitter.get_node_text, node, bufnr)
  return ok and text or ""
end

-- Get the parent class/interface declaration that contains a node
function M.get_parent_type_decl(node)
  local n = node:parent()
  while n do
    local t = n:type()
    if t == "class_declaration" or t == "interface_declaration" or t == "enum_declaration" then
      return n, t
    end
    n = n:parent()
  end
  return nil, nil
end

-- Get the name identifier from a type declaration node
function M.get_type_name(type_node, bufnr)
  if not type_node then return nil end
  for i = 0, type_node:child_count() - 1 do
    local child = type_node:child(i)
    if child and child:type() == "identifier" then
      return M.node_text(child, bufnr)
    end
  end
  return nil
end

-- Extract all annotation names from a modifiers node
function M.get_annotations(modifiers_node, bufnr)
  local annos = {}
  if not modifiers_node then return annos end
  for i = 0, modifiers_node:child_count() - 1 do
    local child = modifiers_node:child(i)
    if not child then goto continue end
    local t = child:type()
    if t == "marker_annotation" then
      for j = 0, child:child_count() - 1 do
        local gc = child:child(j)
        if gc and gc:type() == "identifier" then
          table.insert(annos, { name = M.node_text(gc, bufnr), node = child, text = M.node_text(child, bufnr) })
        end
      end
    elseif t == "annotation" then
      for j = 0, child:child_count() - 1 do
        local gc = child:child(j)
        if gc and gc:type() == "identifier" then
          table.insert(annos, { name = M.node_text(gc, bufnr), node = child, text = M.node_text(child, bufnr) })
        end
      end
    end
    ::continue::
  end
  return annos
end

-- Get the modifiers child of a type or method declaration
function M.get_modifiers(node)
  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    if child and child:type() == "modifiers" then
      return child
    end
  end
  return nil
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
      elseif ch == ">" and angle > 0 then angle = angle - 1 end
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

local function first_string(value)
  if not value then return nil end
  return value:match('"([^"]*)"') or value:match("'([^']*)'")
end

local function unwrap_string_or_array(value)
  if not value then return "" end
  value = value:gsub("^%s+", ""):gsub("%s+$", "")
  local s = first_string(value)
  if s then return s end
  value = value:gsub("^%[", ""):gsub("%]$", "")
  return (value:gsub('"', ""):gsub("'", ""))
end

-- Extract the path string from an annotation that has annotation_argument_list
-- Handles: @GetMapping("/path"), @RequestMapping(value = "/path"), etc.
function M.extract_annotation_path(anno_node, bufnr)
  if not anno_node then return "" end
  local text = M.node_text(anno_node, bufnr)
  local inner = text:match("%((.*)%)")
  if not inner then return "" end
  for _, part in ipairs(split_top_level(inner, ",")) do
    part = part:gsub("^%s+", ""):gsub("%s+$", "")
    if part ~= "" then
      if not part:match("=") then
        return unwrap_string_or_array(part)
      end
      local val = part:match("^value%s*=%s*(.*)$") or part:match("^path%s*=%s*(.*)$")
      if val then
        return unwrap_string_or_array(val)
      end
    end
  end
  return ""
end

-- Extract the HTTP method from a mapping annotation
function M.extract_annotation_method(anno_node, mapping_name, bufnr)
  if not anno_node then return "GET" end
  if mapping_name ~= "RequestMapping" then
    return M.http_methods[mapping_name] or "GET"
  end
  local text = M.node_text(anno_node, bufnr)
  local method_str = text:match("RequestMethod%.(%w+)")
  if not method_str then
    method_str = text:match("method%s*=%s*%[?%s*(%w+)")
  end
  return method_str or "GET"
end

-- Extract the named (or positional) string argument of an annotation
-- Handles: @QueryMapping(name = "book"), @GraphQLQuery("books"), etc.
function M.extract_annotation_argument(anno_node, arg_name, bufnr)
  if not anno_node then return nil end
  local text = M.node_text(anno_node, bufnr)
  local inner = text:match("%((.*)%)")
  if not inner then return nil end
  if arg_name then
    local named = inner:match(arg_name .. "%s*=%s*%[?%s*\"([^\"]*)\"")
      or inner:match(arg_name .. "%s*=%s*%[?%s*'([^']*)'")
    if named then return named end
  end
  return inner:match('^%s*"([^"]*)"') or inner:match("^%s*'([^']*)'")
end

-- Get the text of a class declaration's superclass (without the "extends" keyword)
function M.get_superclass(type_node, bufnr)
  if not type_node then return nil end
  for i = 0, type_node:child_count() - 1 do
    local child = type_node:child(i)
    if child and child:type() == "superclass" then
      local text = M.node_text(child, bufnr)
      text = text:gsub("^%s*extends%s+", "")
      return text
    end
  end
  return nil
end

-- Check whether a declaration has a given modifier keyword (private, static, ...)
function M.has_modifier(node, bufnr, name)
  local mods = M.get_modifiers(node)
  if not mods then return false end
  for i = 0, mods:child_count() - 1 do
    local child = mods:child(i)
    if child then
      local t = child:type()
      if t == name or (t == "modifier" and M.node_text(child, bufnr) == name) then
        return true
      end
    end
  end
  return false
end

-- Collect all type declarations (class, interface, enum) from a parsed file
function M.collect_types(parsed)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().collect_types(parsed) end
  local types = {}
  local bufnr = parsed.bufnr

  local function add_type(type_node)
    local mods = M.get_modifiers(type_node)
    local annos = mods and M.get_annotations(mods, bufnr) or {}
    local name = M.get_type_name(type_node, bufnr)
    local sr, sc, er, ec = type_node:range()
    table.insert(types, {
      node = type_node,
      name = name,
      line = sr + 1,
      annotations = annos,
      kind = type_node:type(),
      start_line = sr,
      end_line = er,
    })
  end

  for id, node in QUERIES.classes:iter_captures(parsed.root, bufnr, 0, -1) do
    add_type(node)
  end
  for id, node in QUERIES.interfaces:iter_captures(parsed.root, bufnr, 0, -1) do
    add_type(node)
  end
  for id, node in QUERIES.enums:iter_captures(parsed.root, bufnr, 0, -1) do
    add_type(node)
  end
  if QUERIES.records then
    for id, node in QUERIES.records:iter_captures(parsed.root, bufnr, 0, -1) do
      add_type(node)
    end
  end

  return types
end

-- Collect all method declarations from a parsed file
local function modifiers_info(node, bufnr)
  return {
    private = M.has_modifier(node, bufnr, "private"),
    static = M.has_modifier(node, bufnr, "static"),
    override = false,
  }
end

local function method_name(node, bufnr)
  for i = 0, node:child_count() - 1 do
    local child = node:child(i)
    if child and child:type() == "identifier" then
      return M.node_text(child, bufnr)
    end
  end
  return nil
end

function M.collect_methods(parsed, parent_type)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().collect_methods(parsed, parent_type) end
  local bufnr = parsed.bufnr
  local methods = {}

  if not parent_type then
    for id, node in QUERIES.methods:iter_captures(parsed.root, bufnr, 0, -1) do
      local mods = M.get_modifiers(node)
      local annos = mods and M.get_annotations(mods, bufnr) or {}
      local name = method_name(node, bufnr)
      local sr, sc, er, ec = node:range()
      local parent, parent_kind = M.get_parent_type_decl(node)
      local parent_name = parent and M.get_type_name(parent, bufnr) or ""
      local text = M.node_text(node, bufnr)
      table.insert(methods, {
        node = node,
        name = name,
        line = sr + 1,
        annotations = annos,
        parent_name = parent_name,
        parent_kind = parent_kind,
        text = text,
        params = M.parse_params_text(text, "java"),
        modifiers = modifiers_info(node, bufnr),
      })
    end
  else
    -- Only collect methods within the specified type
    local class_body = nil
    for i = 0, parent_type.node:child_count() - 1 do
      local child = parent_type.node:child(i)
      if child and child:type() == "class_body" then
        class_body = child
        break
      end
    end
    if not class_body then return {} end
    for id, node in QUERIES.methods:iter_captures(class_body, bufnr, 0, -1) do
      local mods = M.get_modifiers(node)
      local annos = mods and M.get_annotations(mods, bufnr) or {}
      local name = method_name(node, bufnr)
      local sr, sc, er, ec = node:range()
      local text = M.node_text(node, bufnr)
      table.insert(methods, {
        node = node,
        name = name,
        line = sr + 1,
        annotations = annos,
        parent_name = parent_type.name,
        parent_kind = parent_type.kind,
        text = text,
        params = M.parse_params_text(text, "java"),
        modifiers = modifiers_info(node, bufnr),
      })
    end
  end

  return methods
end

-- Collect only methods declared directly in a type's body
-- (excludes methods of nested/anonymous classes)
function M.collect_direct_methods(parsed, parent_type)
  if not parsed or not parent_type then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().collect_direct_methods(parsed, parent_type) end
  local bufnr = parsed.bufnr
  local class_body = nil
  for i = 0, parent_type.node:child_count() - 1 do
    local child = parent_type.node:child(i)
    if child and child:type() == "class_body" then
      class_body = child
      break
    end
  end
  if not class_body then return {} end

  local methods = {}
  for i = 0, class_body:child_count() - 1 do
    local child = class_body:child(i)
    if child and child:type() == "method_declaration" then
      local mods = M.get_modifiers(child)
      local annos = mods and M.get_annotations(mods, bufnr) or {}
      local name = method_name(child, bufnr)
      local sr = child:range()
      local text = M.node_text(child, bufnr)
      table.insert(methods, {
        node = child,
        name = name,
        line = sr + 1,
        annotations = annos,
        parent_name = parent_type.name,
        parent_kind = parent_type.kind,
        text = text,
        params = M.parse_params_text(text, "java"),
        modifiers = modifiers_info(child, bufnr),
      })
    end
  end
  return methods
end

-- Check if a parsed Java file contains @SpringBootApplication
function M.has_spring_boot_application(parsed)
  if not parsed then return false end
  if parsed.language == "kotlin" then return kotlin_parser().has_spring_boot_application(parsed) end
  local types = M.collect_types(parsed)
  for _, t in ipairs(types) do
    for _, ann in ipairs(t.annotations) do
      if ann.name == "SpringBootApplication" then
        return true
      end
    end
  end
  return false
end

-- Find Spring bean classes in parsed file
-- Returns: list of { name, type (category), line, file, annotations }
function M.find_beans(parsed, file_path)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_beans(parsed, file_path) end
  local beans = {}
  local types = M.collect_types(parsed)
  for _, t in ipairs(types) do
    for _, ann in ipairs(t.annotations) do
      local cat = M.bean_annotations[ann.name]
      if cat then
        table.insert(beans, {
          name = t.name,
          type = cat,
          file = file_path,
          line = t.line,
          annotations = t.annotations,
        })
      end
    end
  end
  return beans
end

-- Find @Bean methods in parsed file  
-- Returns: list of { name, parent (class name), line, file }
function M.find_bean_methods(parsed, file_path)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_bean_methods(parsed, file_path) end
  local bean_methods = {}
  local methods = M.collect_methods(parsed)
  for _, m in ipairs(methods) do
    for _, ann in ipairs(m.annotations) do
      if ann.name == "Bean" then
        table.insert(bean_methods, {
          name = m.name,
          parent = m.parent_name,
          file = file_path,
          line = m.line,
        })
      end
    end
  end
  return bean_methods
end

-- Find REST endpoints in parsed file
-- Returns: list of { method (HTTP), path, file, line, method_name }
function M.find_endpoints(parsed, file_path)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_endpoints(parsed, file_path) end
  local bufnr = parsed.bufnr
  local endpoints = {}

  -- First, collect all controller classes and their class-level @RequestMapping
  local types = M.collect_types(parsed)
  for _, t in ipairs(types) do
    local is_controller = false
    local class_base_path = ""

    for _, ann in ipairs(t.annotations) do
      if ann.name == "RestController" or ann.name == "Controller" then
        is_controller = true
      end
      if ann.name == "RequestMapping" then
        class_base_path = M.extract_annotation_path(ann.node, bufnr)
      end
    end

    if not is_controller then goto continue end

    -- Now find methods within this controller
    local methods = M.collect_methods(parsed, t)
    for _, m in ipairs(methods) do
      for _, ann in ipairs(m.annotations) do
        local http_method = M.http_methods[ann.name]
        if http_method or ann.name == "RequestMapping" then
          local method_path = M.extract_annotation_path(ann.node, bufnr)
          local full_path = class_base_path .. method_path
          if full_path == "" then full_path = "/" end
          local ep_method = M.extract_annotation_method(ann.node, ann.name, bufnr)
          table.insert(endpoints, {
            method = ep_method,
            path = full_path,
            file = file_path,
            line = m.line,
            method_name = m.name,
            details = M.build_endpoint_details(m, "java"),
          })
        end
      end
    end
    ::continue::
  end

  for _, ep in ipairs(M.find_functional_endpoints(parsed, file_path)) do
    endpoints[#endpoints + 1] = ep
  end

  return endpoints
end

-- Find WebFlux functional endpoints: RouterFunction beans built with
-- RequestPredicates.GET("/x")... and RouterFunctions.route(...).
-- Line-scan based (works for Java buffers; Kotlin delegates here via lines).
function M.find_functional_endpoints(parsed, file_path)
  if not parsed then return {} end
  local lines = parsed.lines or parsed.clean_lines or {}
  local endpoints = {}
  local prefix = ""
  local methods = { GET = "GET", POST = "POST", PUT = "PUT", DELETE = "DELETE",
    PATCH = "PATCH", HEAD = "HEAD", OPTIONS = "OPTIONS" }
  for i, line in ipairs(lines) do
    local pfx = line:match("RouterFunctions%.path%(%s*\"([^\"]+)\"") 
      or line:match("%.path%(%s*\"([^\"]+)\"")
    if pfx and line:find("RouterFunctions", 1, true) then prefix = pfx end
    if line:find("RouterFunctions%.nest", 1, true) then
      local np = line:match("nest%(%s*RequestPredicates%.path%(%s*\"([^\"]+)\"") or line:match("path%(%s*\"([^\"]+)\"")
      if np then prefix = np end
    end
    for meth, path in line:gmatch("RequestPredicates%.(%u+)%(%s*\"([^\"]+)\"") do
      if methods[meth] then
        local handler = line:match(",%s*[%w_%.]+::(%w+)") or line:match("andOther%(") 
        local full = prefix .. path
        if full:sub(1, 1) ~= "/" then full = "/" .. full end
        endpoints[#endpoints + 1] = {
          method = methods[meth], path = full, file = file_path, line = i,
          method_name = handler, protocol = "rest", source = "functional",
          details = { path_vars = {}, roles = {}, consumes = {}, produces = {} },
        }
      end
    end
    -- .route(RequestPredicates.GET("/x"), handler) already covered above;
    -- RouterFunctions.route(…) with a predicate variable is best-effort skipped.
    if line:find("RouterFunctions%.route%(", 1, true) and not line:find("RequestPredicates%.", 1, true) then
      -- predicate is on the next lines; handled when that line is scanned.
    end
  end
  return endpoints
end

-- Find @FeignClient interfaces and their methods (outbound HTTP clients).
-- Returns list of client tables: { name, service, base_path, url, file, line,
--   methods = { {method, path, name, line} } }
function M.find_feign_clients(parsed, file_path)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_feign_clients(parsed, file_path) end
  local clients = {}
  for _, t in ipairs(M.collect_types(parsed)) do
    for _, ann in ipairs(t.annotations or {}) do
      if ann.name == "FeignClient" then
        local text = ann.text or ""
        local service = text:match('name%s*=%s*"([^"]+)"') or text:match('value%s*=%s*"([^"]+)"')
          or text:match('^@FeignClient%(%s*"([^"]+)"')
        local base = text:match('path%s*=%s*"([^"]+)"') or ""
        local url = text:match('url%s*=%s*"([^"]+)"')
        local methods = {}
        local feign_methods = {}
        for _, m in ipairs(M.collect_methods(parsed)) do
          if m.parent_name == t.name then feign_methods[#feign_methods + 1] = m end
        end
        for _, m in ipairs(feign_methods) do
          for _, mann in ipairs(m.annotations or {}) do
            local hm = M.http_methods[mann.name]
            if hm or mann.name == "RequestMapping" then
              local mp = M.extract_annotation_path(mann.node, parsed.bufnr)
              methods[#methods + 1] = {
                method = M.extract_annotation_method(mann.node, mann.name, parsed.bufnr),
                path = base .. mp, name = m.name, line = m.line,
              }
            end
          end
        end
        clients[#clients + 1] = {
          name = t.name, service = service, base_path = base, url = url,
          file = file_path, line = t.line, methods = methods,
          kind = "interface_declaration",
        }
        break
      end
    end
  end
  return clients
end

-- Derive the gRPC service name from a generated base class
-- "GreeterGrpc.GreeterImplBase" -> "Greeter"
function M.grpc_service_name_from_super(super)
  if not super then return nil end
  local name = super:match("([%w_]+)ImplBase%s*$")
  if name and name ~= "" then return name end
  return nil
end

-- Find gRPC services in parsed file
-- Returns: list of { protocol, service, full_service, rpc, method, path, file, line, method_name, type_name }
function M.find_grpc_services(parsed, file_path)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_grpc_services(parsed, file_path) end
  local bufnr = parsed.bufnr
  local endpoints = {}

  for _, t in ipairs(M.collect_types(parsed)) do
    if t.kind == "class_declaration" then
      local is_grpc = false
      for _, ann in ipairs(t.annotations) do
        if M.grpc_service_annotations[ann.name] then
          is_grpc = true
        end
      end

      local super = M.get_superclass(t.node, bufnr)
      local service = M.grpc_service_name_from_super(super)

      if is_grpc or service then
        if not service and t.name then
          service = t.name:gsub("GrpcService$", ""):gsub("ServiceImpl$", ""):gsub("Impl$", ""):gsub("Service$", ""):gsub("Grpc$", "")
          if service == "" then service = t.name end
        end

        if service then
          local methods = M.collect_direct_methods(parsed, t)
          local overrides, fallbacks = {}, {}
          for _, m in ipairs(methods) do
            local is_override = false
            for _, ann in ipairs(m.annotations) do
              if ann.name == "Override" then
                is_override = true
                break
              end
            end
            if is_override then
              table.insert(overrides, m)
            elseif m.name ~= "bindService" and m.name ~= "serviceName"
              and not M.has_modifier(m.node, bufnr, "private")
              and not M.has_modifier(m.node, bufnr, "static") then
              table.insert(fallbacks, m)
            end
          end

          local chosen = #overrides > 0 and overrides or fallbacks
          for _, m in ipairs(chosen) do
            table.insert(endpoints, {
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
            })
          end
        end
      end
    end
  end

  return endpoints
end

-- Find GraphQL operations declared with annotations (Spring GraphQL, DGS, graphql-java-tools)
-- Returns: list of { protocol, operation, name, file, line, method_name, type_name, annotation }
function M.find_graphql_operations(parsed, file_path)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_graphql_operations(parsed, file_path) end
  local bufnr = parsed.bufnr
  local operations = {}

  for _, m in ipairs(M.collect_methods(parsed)) do
    for _, ann in ipairs(m.annotations) do
      local spec = M.graphql_annotations[ann.name]
      if spec then
        local name = nil
        if spec.name_arg then
          name = M.extract_annotation_argument(ann.node, spec.name_arg, bufnr)
        end
        name = name
          or M.extract_annotation_argument(ann.node, "value", bufnr)
          or M.extract_annotation_argument(ann.node, nil, bufnr)
          or m.name
        table.insert(operations, {
          protocol = "graphql",
          operation = spec.operation,
          name = name,
          file = file_path,
          line = m.line,
          method_name = m.name,
          type_name = m.parent_name,
          annotation = ann.name,
        })
      end
    end
  end

  return operations
end

-- Find test methods in parsed file
-- Returns: list of { name, line }
function M.find_test_methods_in_file(parsed)
  if not parsed then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().find_test_methods_in_file(parsed) end
  local test_methods = {}
  local methods = M.collect_methods(parsed)

  -- First check if the file has at least one @Test
  local has_test = false
  for _, m in ipairs(methods) do
    for _, ann in ipairs(m.annotations) do
      if ann.name == "Test" then
        has_test = true
        break
      end
    end
    if has_test then break end
  end
  if not has_test then return {} end

  for _, m in ipairs(methods) do
    for _, ann in ipairs(m.annotations) do
      if ann.name == "Test" then
        table.insert(test_methods, {
          name = m.name,
          line = m.line,
        })
      end
    end
  end

  return test_methods
end

-- Extract class name from parsed file
function M.find_class_name(parsed)
  if not parsed then return nil end
  if parsed.language == "kotlin" then return kotlin_parser().find_class_name(parsed) end
  local types = M.collect_types(parsed)
  if #types > 0 then return types[1].name end
  return nil
end

-- Extract package name from parsed file
function M.find_package_name(parsed)
  if not parsed then return nil end
  if parsed.language == "kotlin" then return kotlin_parser().find_package_name(parsed) end
  local bufnr = parsed.bufnr
  local q = vim.treesitter.query.parse("java", [[
  (package_declaration (scoped_identifier) @pkg)
  ]])
  for id, node in q:iter_captures(parsed.root, bufnr, 0, -1) do
    return M.node_text(node, bufnr)
  end
  return nil
end

-- Find the @Test method at a specific line (for run_current_test)
function M.find_test_method_at_line(parsed, line)
  if not parsed then return nil end
  if parsed.language == "kotlin" then return kotlin_parser().find_test_method_at_line(parsed, line) end
  local methods = M.collect_methods(parsed)
  for _, m in ipairs(methods) do
    local sr, sc, er, ec = m.node:range()
    if line >= sr + 1 and line <= er + 1 then
      for _, ann in ipairs(m.annotations) do
        if ann.name == "Test" then
          return m
        end
      end
    end
  end
  -- Fallback: return any method at or before the cursor line
  local nearest = nil
  for _, m in ipairs(methods) do
    if m.line <= line then
      nearest = m
    end
  end
  return nearest
end

-- Get the method name that's at or immediately following a @Test annotation at a given line
function M.get_test_method_at_or_after(parsed, line)
  if not parsed then return nil end
  if parsed.language == "kotlin" then return kotlin_parser().get_test_method_at_or_after(parsed, line) end
  local methods = M.collect_methods(parsed)
  local found = nil
  for _, m in ipairs(methods) do
    if m.line >= line then
      for _, ann in ipairs(m.annotations) do
        if ann.name == "Test" then
          found = m
        end
      end
    end
    if m.line >= line and found then break end
  end
  return found
end

local function strip_param_annotations(segment)
  local annos = {}
  local rest = segment
  while true do
    local stripped = rest:gsub("^%s+", "")
    local name, after = stripped:match("^@([%a_][%w_%.]*)()")
    if not name then break end
    local args, next_pos = nil, after
    local args_rest = stripped:sub(after)
    local ws = args_rest:match("^(%s*)")
    local open_ch = args_rest:sub(#ws + 1, #ws + 1)
    if open_ch == "(" then
      local open_pos = #ws + 1
      local depth = 0
      local i = open_pos
      local in_str = nil
      local close_pos = nil
      while i <= #stripped do
        local ch = stripped:sub(i, i)
        if in_str then
          if ch == "\\" then i = i + 2 else
            if ch == in_str then in_str = nil end
            i = i + 1
          end
        elseif ch == '"' or ch == "'" then
          in_str = ch; i = i + 1
        elseif ch == "(" then depth = depth + 1; i = i + 1
        elseif ch == ")" then
          depth = depth - 1
          if depth == 0 then close_pos = i; break end
          i = i + 1
        else
          i = i + 1
        end
      end
      if close_pos then
        args = stripped:sub(open_pos, close_pos)
        next_pos = close_pos + 1
      end
    end
    annos[#annos + 1] = { name = name, text = "@" .. name .. (args or "") }
    rest = stripped:sub(next_pos)
  end
  return annos, rest
end

function M.parse_params_text(text, language)
  if not text then return {} end
  -- Candidate '(' positions: the method's parameter list is the first paren
  -- group whose contents parse as parameters (annotation args come first).
  local pos = 1
  while true do
    local open_pos = text:find("(", pos, true)
    if not open_pos then return {} end
    local depth = 0
    local in_str = nil
    local close_pos = nil
    local i = open_pos
    while i <= #text do
      local ch = text:sub(i, i)
      if in_str then
        if ch == "\\" then i = i + 2 else
          if ch == in_str then in_str = nil end
          i = i + 1
        end
      elseif ch == '"' or ch == "'" then
        in_str = ch; i = i + 1
      elseif ch == "(" then depth = depth + 1; i = i + 1
      elseif ch == ")" then
        depth = depth - 1
        if depth == 0 then close_pos = i; break end
        i = i + 1
      else
        i = i + 1
      end
    end
    if not close_pos then return {} end
    local inner = text:sub(open_pos + 1, close_pos - 1)
    local params = {}
    for _, segment in ipairs(split_top_level(inner, ",")) do
      local annos, rest = strip_param_annotations(segment)
      rest = rest:gsub("^%s+", ""):gsub("%s+$", "")
      if rest ~= "" then
        rest = rest:gsub("^final%s+", "")
        local pname, ptype
        if language == "kotlin" then
          rest = rest:gsub("^%f[%w](val|var)%s+", "")
          pname, ptype = rest:match("^([%a_][%w_]*)%s*:%s*(.+)$")
        end
        if not pname then
          local tt, nn = rest:match("^(.+)%s+([%a_][%w_]*)$")
          if tt and nn then
            ptype = tt
            pname = nn
          end
        end
        if pname then
          ptype = ptype and ptype:gsub("%?$", "") or nil
          params[#params + 1] = {
            name = pname,
            type = ptype,
            annotations = annos,
          }
        end
      end
    end
    if #params > 0 then return params end
    -- Empty params (e.g. `list()`) - if the token before '(' is an identifier
    -- preceded by a return type / fun, this is the real list; keep scanning
    -- only when there could be a later group with params.
    pos = close_pos + 1
    if not text:sub(pos):find("(", 1, true) then return params end
  end
end

function M.build_endpoint_details(method, language)
  local details = {
    params = {},
    consumes = {},
    produces = {},
    roles = {},
    request_body = nil,
    path_vars = {},
    request_params = {},
  }
  if not method then return details end
  for _, p in ipairs(method.params or {}) do
    local entry = {
      name = p.name,
      type = p.type,
      annotations = {},
    }
    for _, ann in ipairs(p.annotations or {}) do
      entry.annotations[#entry.annotations + 1] = ann.name
      if ann.name == "RequestBody" then
        details.request_body = p.type
      elseif ann.name == "PathVariable" then
        details.path_vars[#details.path_vars + 1] = p.name
      elseif ann.name == "RequestParam" then
        details.request_params[#details.request_params + 1] = p.name
      end
    end
    details.params[#details.params + 1] = entry
  end
  for _, ann in ipairs(method.annotations or {}) do
    local text = ann.text or M.node_text(ann.node, method.bufnr)
    if ann.name == "Consumes" or ann.name:match("Mapping") then
      for _, v in ipairs(split_top_level(text:match("%((.*)%)") or "", ",")) do
        if v:find("consumes") or ann.name == "Consumes" then
          for str in v:gmatch('"([^"]*)"') do details.consumes[#details.consumes + 1] = str end
        end
      end
    end
    if ann.name == "Produces" or ann.name:match("Mapping") then
      for _, v in ipairs(split_top_level(text:match("%((.*)%)") or "", ",")) do
        if v:find("produces") or ann.name == "Produces" then
          for str in v:gmatch('"([^"]*)"') do details.produces[#details.produces + 1] = str end
        end
      end
    end
    if ann.name == "PreAuthorize" or ann.name == "Secured"
      or ann.name == "RolesAllowed" or ann.name == "PostAuthorize" then
      for str in text:gmatch('"([^"]*)"') do
        details.roles[#details.roles + 1] = str
      end
    end
  end
  return details
end

function M.collect_fields(parsed, type)
  if not parsed or not type then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().collect_fields(parsed, type) end
  local fields = {}
  local bufnr = parsed.bufnr
  local body = nil
  if not body then
    for i = 0, type.node:child_count() - 1 do
      local child = type.node:child(i)
      if child and (child:type() == "class_body" or child:type() == "record_body"
        or child:type() == "interface_body" or child:type() == "enum_body") then
        body = child
        break
      end
    end
  end
  if not body then return fields end
  local mod_re = "^(public|private|protected|static|final|volatile|transient)%s+"
  for i = 0, body:child_count() - 1 do
    local child = body:child(i)
    if child and child:type() == "field_declaration" then
      local mods = M.get_modifiers(child)
      local annos = mods and M.get_annotations(mods, bufnr) or {}
      local text = M.node_text(child, bufnr) or ""
      local _, rest = strip_param_annotations(text)
      rest = rest:gsub("^%s+", "")
      local stripped = true
      while stripped do
        stripped = false
        local new_rest = rest:gsub(mod_re, "")
        if new_rest ~= rest then rest = new_rest; stripped = true end
      end
      rest = rest:gsub("%s*;%s*$", "")
      local base_type = nil
      for _, decl in ipairs(split_top_level(rest, ",")) do
        decl = decl:gsub("^%s+", ""):gsub("%s+$", "")
        local init_pos = decl:find("%s*=")
        local lhs = init_pos and decl:sub(1, init_pos - 1) or decl
        lhs = lhs:gsub("%s+$", "")
        local ftype, fname = lhs:match("^(.+)%s+([%a_][%w_]*)$")
        if fname then
          if not base_type then base_type = ftype end
          local sr = child:range()
          fields[#fields + 1] = {
            name = fname,
            type = base_type,
            annotations = annos,
            line = sr + 1,
          }
        end
      end
    elseif child and child:type() == "constructor_declaration" then
      local text = M.node_text(child, bufnr)
      for _, pp in ipairs(M.parse_params_text(text, "java")) do
        fields[#fields + 1] = {
          name = pp.name,
          type = pp.type,
          annotations = pp.annotations,
          constructor = true,
        }
      end
    end
  end
  -- Records: components are fields (record_declaration has no body children in some grammars)
  if #fields == 0 and type.kind == "record_declaration" then
    local text = M.node_text(type.node, bufnr) or ""
    for _, pp in ipairs(M.parse_params_text(text, "java")) do
      fields[#fields + 1] = { name = pp.name, type = pp.type, annotations = pp.annotations, line = type.line }
    end
  end
  return fields
end

function M.collect_dependencies(parsed, type)
  if not parsed or not type then return {} end
  if parsed.language == "kotlin" then return kotlin_parser().collect_dependencies(parsed, type) end
  local deps = {}
  local seen = {}
  for _, field in ipairs(M.collect_fields(parsed, type)) do
    if field.type and not seen[field.type] then
      seen[field.type] = true
      deps[#deps + 1] = field.type
    end
  end
  return deps
end

return M

local utils = require("spring-tools.utils")

local M = {}

local function lines_of(s) local out = {}; for l in tostring(s):gmatch("[^\n]+") do out[#out + 1] = l end; return out end

-- Single-class templates. `body` is Java; `kotlin_body` overrides when present.
-- `decl` = "class" (default) | "interface" | "record"
local templates = {
  controller = {
    suffix = "Controller", annotation = "@RestController",
    extra_imports = { "org.springframework.web.bind.annotation.RestController" },
    body = "    // TODO: implement endpoints\n",
  },
  service = {
    suffix = "Service", annotation = "@Service",
    extra_imports = { "org.springframework.stereotype.Service" },
    body = "    // TODO: implement service logic\n",
  },
  repository = {
    suffix = "Repository", annotation = "@Repository",
    extra_imports = { "org.springframework.stereotype.Repository" },
    body = "    // TODO: implement repository\n",
  },
  component = {
    suffix = "Component", annotation = "@Component",
    extra_imports = { "org.springframework.stereotype.Component" },
    body = "    // TODO: implement component\n",
  },
  configuration = {
    suffix = "Config", annotation = "@Configuration",
    extra_imports = { "org.springframework.context.annotation.Configuration" },
    body = "    // TODO: define beans\n",
  },
  entity = {
    suffix = "", annotation = "@Entity",
    extra_imports = {
      "jakarta.persistence.Entity", "jakarta.persistence.GeneratedValue",
      "jakarta.persistence.GenerationType", "jakarta.persistence.Id", "jakarta.persistence.Table",
    },
    annotation_lines = { "@Entity", "@Table(name = \"{table}\")" },
    body = "    @Id\n    @GeneratedValue(strategy = GenerationType.IDENTITY)\n    private Long id;\n\n    // TODO: add fields\n",
    kotlin_body = "    @Id\n    @GeneratedValue(strategy = GenerationType.IDENTITY)\n    var id: Long? = null\n\n    // TODO: add fields\n",
  },
  dto = {
    suffix = "Dto", decl = "record", annotation = "",
    extra_imports = {},
    body = " {\n    // TODO: components\n}\n", -- handled specially in render()
  },
  configprops = {
    suffix = "Properties", annotation = "@ConfigurationProperties(prefix = \"app\")",
    extra_imports = { "org.springframework.boot.context.properties.ConfigurationProperties" },
    body = "    // TODO: add properties\n",
  },
  feign = {
    suffix = "Client", decl = "interface", annotation = "@FeignClient(name = \"{name}\", path = \"/{path}\")",
    extra_imports = {
      "org.springframework.cloud.openfeign.FeignClient",
      "org.springframework.web.bind.annotation.GetMapping",
    },
    body = '    @GetMapping\n    String example();\n',
    kotlin_body = '    @GetMapping\n    fun example(): String\n',
  },
  advice = {
    suffix = "ExceptionHandler", annotation = "@RestControllerAdvice",
    extra_imports = {
      "org.springframework.http.HttpStatus", "org.springframework.http.ResponseEntity",
      "org.springframework.web.bind.annotation.ExceptionHandler",
      "org.springframework.web.bind.annotation.RestControllerAdvice",
    },
    body = "    @ExceptionHandler(Exception.class)\n    public ResponseEntity<String> handle(Exception ex) {\n        return ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR).body(ex.getMessage());\n    }\n",
    kotlin_body = "    @ExceptionHandler(Exception::class)\n    fun handle(ex: Exception): ResponseEntity<String> =\n        ResponseEntity.status(HttpStatus.INTERNAL_SERVER_ERROR).body(ex.message)\n",
  },
  kafka_producer = {
    suffix = "Producer", annotation = "@Component",
    extra_imports = { "org.springframework.kafka.core.KafkaTemplate", "org.springframework.stereotype.Component" },
    body = "    private final KafkaTemplate<String, String> kafkaTemplate;\n\n    public {Name}Producer(KafkaTemplate<String, String> kafkaTemplate) {\n        this.kafkaTemplate = kafkaTemplate;\n    }\n\n    public void send(String message) {\n        kafkaTemplate.send(\"{topic}\", message);\n    }\n",
    kotlin_body = "    // TODO: inject KafkaTemplate<String, String> via constructor\n    fun send(message: String) {\n        // TODO: kafkaTemplate.send(\"{topic}\", message)\n    }\n",
  },
  kafka_consumer = {
    suffix = "Consumer", annotation = "@Component",
    extra_imports = { "org.springframework.kafka.annotation.KafkaListener", "org.springframework.stereotype.Component" },
    body = "    @KafkaListener(topics = \"{topic}\")\n    public void onMessage(String message) {\n        // TODO: handle message\n    }\n",
    kotlin_body = "    @KafkaListener(topics = [\"{topic}\"])\n    fun onMessage(message: String) {\n        // TODO: handle message\n    }\n",
  },
  test = {
    suffix = "Test", annotation = "",
    extra_imports = { "org.junit.jupiter.api.Test" },
    body = "    @Test\n    void contextLoads() {\n        // TODO: add assertions\n    }\n",
    kotlin_body = "    @Test\n    fun contextLoads() {\n        // TODO: add assertions\n    }\n",
  },
}

local function fill(template_str, name, cls)
  local lower = name:gsub("^%u", function(c) return c:lower() end)
  return tostring(template_str)
    :gsub("{name}", function() return lower end)
    :gsub("{Name}", function() return name end)
    :gsub("{class}", function() return cls end)
    :gsub("{table}", function() return lower:gsub("(%a)(%u)", "%1_%2"):lower() .. "s" end)
    :gsub("{topic}", function() return lower .. "-topic" end)
    :gsub("{path}", function() return lower .. "s" end)
end

--- Package of the current buffer if it looks like a source file, else the
--- package of the file under src/main/{java,kotlin} matching its directory,
--- else first package found in the project.
local function find_package(root, prefer_file)
  local jp = require("spring-tools.java_parser")
  local function pkg_of(file)
    local parsed = jp.parse_file(file)
    if not parsed then return nil end
    local pkg = jp.find_package_name(parsed)
    parsed:cleanup()
    return pkg
  end
  if prefer_file and prefer_file ~= "" then
    local pkg = pkg_of(prefer_file)
    if pkg then return pkg end
  end
  local buf = vim.api.nvim_get_current_buf()
  local bufname = vim.api.nvim_buf_get_name(buf)
  if bufname ~= "" and (bufname:match("%.java$") or bufname:match("%.kts?$")) then
    local pkg = pkg_of(bufname)
    if pkg then return pkg end
  end
  for _, file in ipairs(utils.find_java_files(root)) do
    local pkg = pkg_of(file)
    if pkg then return pkg end
  end
  return nil
end
M._find_package = find_package

local function is_kotlin_buf()
  return vim.bo.filetype == "kotlin" or vim.fn.expand("%:e") == "kt" or vim.fn.expand("%:e") == "kts"
end

local function source_base(root, is_kotlin, test)
  local lang = is_kotlin and "kotlin" or "java"
  local kind = test and "test" or "main"
  local base = root .. ("/src/%s/%s/"):format(kind, lang)
  if vim.fn.isdirectory(base) ~= 1 then base = root .. ("/src/%s/java/"):format(kind) end
  return base
end

local function destination(root, kind, name, is_kotlin, pkg_override)
  local tmpl = templates[kind]
  local class = name .. (tmpl.suffix or "")
  local pkg = pkg_override or find_package(root) or "com.example"
  local base = source_base(root, is_kotlin, kind == "test")
  local path = base .. pkg:gsub("%.", "/") .. "/" .. class .. "." .. (is_kotlin and "kt" or "java")
  return path, class, pkg
end

local function render(kind, name, is_kotlin, pkg_override)
  local tmpl = templates[kind]
  local root = utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local pkg = pkg_override or find_package(root, vim.api.nvim_buf_get_name(0)) or "com.example"
  local class = name .. (tmpl.suffix or "")
  local lines = { "package " .. pkg, "" }
  for _, imp in ipairs(tmpl.extra_imports) do lines[#lines + 1] = "import " .. imp end
  if #tmpl.extra_imports > 0 then lines[#lines + 1] = "" end
  local ann_lines = tmpl.annotation_lines or (tmpl.annotation ~= "" and { tmpl.annotation } or {})
  for _, a in ipairs(ann_lines) do lines[#lines + 1] = fill(a, name, class) end

  if tmpl.decl == "record" and not is_kotlin then
    lines[#lines + 1] = "public record " .. class .. "(String name) {"
    lines[#lines + 1] = "    // TODO: add components"
    lines[#lines + 1] = "}"
    return lines, class
  end
  if tmpl.decl == "record" and is_kotlin then
    lines[#lines + 1] = "data class " .. class .. "(val name: String) {"
    lines[#lines + 1] = "    // TODO: add properties"
    lines[#lines + 1] = "}"
    return lines, class
  end
  local decl_kw = "class"
  if tmpl.decl == "interface" then decl_kw = "interface" end
  if is_kotlin then
    lines[#lines + 1] = decl_kw .. " " .. class .. " {"
    local body = tmpl.kotlin_body or tmpl.body
    for _, l in ipairs(lines_of(fill(body, name, class))) do lines[#lines + 1] = l end
  else
    if decl_kw == "interface" then
      lines[#lines + 1] = "public interface " .. class .. " {"
    else
      lines[#lines + 1] = "public class " .. class .. " {"
    end
    for _, l in ipairs(lines_of(fill(tmpl.body, name, class))) do lines[#lines + 1] = l end
  end
  lines[#lines + 1] = "}"
  return lines, class
end

local function write_file(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  local f = io.open(path, "w")
  if not f then utils.notify("Could not write " .. path, vim.log.levels.ERROR); return false end
  f:write(table.concat(lines, "\n") .. "\n")
  f:close()
  return true
end

--- Vertical slice: entity + repository + service + controller + DTO + test.
function M.scaffold_feature(name, root, is_kotlin)
  root = root or utils.find_project_root(vim.fn.getcwd())
  if not root then utils.notify("No Spring project found", vim.log.levels.WARN); return {} end
  is_kotlin = is_kotlin == nil and is_kotlin_buf() or is_kotlin
  if not name or name == "" then return {} end
  name = name:sub(1, 1):upper() .. name:sub(2)
  name = name:gsub("Entity$", ""):gsub("Service$", ""):gsub("Controller$", ""):gsub("Repository$", "")
  local pkg = find_package(root, vim.api.nvim_buf_get_name(0)) or "com.example"
  local created = {}
  local lower = name:lower()
  local function emit(kind, nm, package)
    local path, class = destination(root, kind, nm, is_kotlin, package or pkg)
    if kind == "test" then
      local _, tcls = destination(root, "service", nm, is_kotlin, package or pkg)
      local lines, _ = render("test", nm .. "Service", is_kotlin, package or pkg)
      lines = vim.tbl_map(function(l) return l:gsub("contextLoads", "shouldLoad" .. nm) end, lines)
      if write_file(path, lines) then created[#created + 1] = path end
      return
    end
    local lines, _ = render(kind, nm, is_kotlin, package or pkg)
    if kind == "entity" then
      -- give the entity a name field for a usable starting point
      table.insert(lines, #lines - 1, is_kotlin and "    var name: String = \"\"" or "    private String name;")
    end
    if write_file(path, lines) then created[#created + 1] = path end
  end
  emit("entity", name)
  emit("repository", name)
  emit("service", name)
  emit("controller", name)
  emit("dto", name)
  emit("test", name)
  utils.mark_dirty()
  if #created > 0 then
    utils.notify(("Created feature '%s' (%d files)"):format(name, #created))
    vim.cmd("edit " .. vim.fn.fnameescape(created[1]))
  end
  return created
end

--- Mirror-test for the class in the current buffer.
function M.scaffold_test_for_current()
  local file = vim.api.nvim_buf_get_name(0)
  if file == "" then utils.notify("No file in current buffer", vim.log.levels.WARN); return end
  local jp = require("spring-tools.java_parser")
  local is_kt = file:match("%.kts?$") ~= nil
  local parsed = jp.parse_file(file)
  if not parsed then utils.notify("Could not parse current file", vim.log.levels.WARN); return end
  local cls = jp.find_class_name(parsed)
  local pkg = jp.find_package_name(parsed)
  parsed:cleanup()
  if not cls then utils.notify("No class found in current file", vim.log.levels.WARN); return end
  local base_name = cls:gsub("Test$", "")
  local root = utils.find_project_root(file) or utils.find_project_root(vim.fn.getcwd())
  if not root then utils.notify("No project found", vim.log.levels.WARN); return end
  local lines, _ = render("test", base_name, is_kt, pkg)
  local path = source_base(root, is_kt, true) .. (pkg and (pkg:gsub("%.", "/") .. "/") or "") .. base_name .. "Test." .. (is_kt and "kt" or "java")
  if write_file(path, lines) then
    utils.notify("Created " .. path)
    vim.cmd("edit " .. vim.fn.fnameescape(path))
    utils.mark_dirty()
  end
  return path
end

function M.scaffold(kind_arg)
  local root = utils.find_project_root(vim.fn.getcwd())
  if not root then
    utils.notify("No Spring project found", vim.log.levels.WARN)
    return
  end
  if kind_arg == "feature" then
    vim.ui.input({ prompt = "Feature name (e.g. User): " }, function(name)
      if name and name ~= "" then M.scaffold_feature(name, root) end
    end)
    return
  end
  if kind_arg == "test-for-current" or kind_arg == "mirrortest" then
    M.scaffold_test_for_current()
    return
  end
  local kinds = vim.tbl_keys(templates)
  table.sort(kinds)
  local function ask_name(kind)
    vim.ui.input({ prompt = "Name (without suffix): " }, function(name)
      if not name or name == "" then return end
      name = name:sub(1, 1):upper() .. name:sub(2)
      local is_kotlin = is_kotlin_buf()
      local path, class = destination(root, kind, name, is_kotlin)
      if vim.fn.filereadable(path) == 1 then
        utils.notify("File already exists: " .. path, vim.log.levels.WARN)
        return
      end
      local lines, _ = render(kind, name, is_kotlin)
      if write_file(path, lines) then
        vim.cmd("edit " .. vim.fn.fnameescape(path))
        utils.notify("Created " .. class .. " at " .. path)
        utils.mark_dirty()
      end
    end)
  end
  if kind_arg and templates[kind_arg] then
    ask_name(kind_arg)
    return
  end
  utils.pick(kinds, {
    prompt_title = " Scaffold ",
    entry_maker = function(k) return { value = k, display = k, ordinal = k } end,
  }, function(kind) ask_name(kind) end)
end

M._templates = templates
M._render = render

return M

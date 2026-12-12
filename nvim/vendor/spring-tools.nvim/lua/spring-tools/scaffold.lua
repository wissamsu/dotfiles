local utils = require("spring-tools.utils")

local M = {}

local templates = {
  controller = {
    suffix = "Controller",
    annotation = "@RestController",
    extra_imports = { "org.springframework.web.bind.annotation.RestController" },
    body = "    // TODO: implement endpoints\n",
  },
  service = {
    suffix = "Service",
    annotation = "@Service",
    extra_imports = { "org.springframework.stereotype.Service" },
    body = "    // TODO: implement service logic\n",
  },
  repository = {
    suffix = "Repository",
    annotation = "@Repository",
    extra_imports = { "org.springframework.stereotype.Repository" },
    body = "    // TODO: implement repository\n",
  },
  component = {
    suffix = "Component",
    annotation = "@Component",
    extra_imports = { "org.springframework.stereotype.Component" },
    body = "    // TODO: implement component\n",
  },
  configuration = {
    suffix = "Config",
    annotation = "@Configuration",
    extra_imports = { "org.springframework.context.annotation.Configuration" },
    body = "    // TODO: define beans\n",
  },
}

local function find_package(root)
  local jp = require("spring-tools.java_parser")
  for _, file in ipairs(utils.find_java_files(root)) do
    local parsed = jp.parse_file(file)
    if parsed then
      local pkg = jp.find_package_name(parsed)
      parsed:cleanup()
      if pkg then return pkg end
    end
  end
  return nil
end

local function destination(root, kind, name, is_kotlin)
  local tmpl = templates[kind]
  local class = name .. tmpl.suffix
  local base = root .. "/src/main/java/"
  if not vim.fn.isdirectory(base) then base = root .. "/src/main/kotlin/" end
  local pkg = find_package(root) or "com.example"
  local path = base .. pkg:gsub("%.", "/")
  local ext = is_kotlin and "kt" or "java"
  return path .. "/" .. class .. "." .. ext, class, pkg
end

local function render(kind, name, is_kotlin)
  local tmpl = templates[kind]
  local pkg = find_package(utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()) or "com.example"
  local class = name .. tmpl.suffix
  local lines = { "package " .. pkg, "" }
  for _, imp in ipairs(tmpl.extra_imports) do
    lines[#lines + 1] = "import " .. imp
  end
  lines[#lines + 1] = ""
  lines[#lines + 1] = tmpl.annotation
  if is_kotlin then
    lines[#lines + 1] = "class " .. class .. " {"
    for line in tmpl.body:gmatch("[^\n]+") do lines[#lines + 1] = line end
    lines[#lines + 1] = "}"
  else
    lines[#lines + 1] = "public class " .. class .. " {"
    for line in tmpl.body:gmatch("[^\n]+") do lines[#lines + 1] = line end
    lines[#lines + 1] = "}"
  end
  return lines, class
end

function M.scaffold(kind_arg)
  local root = utils.find_project_root(vim.fn.getcwd())
  if not root then
    utils.notify("No Spring project found", vim.log.levels.WARN)
    return
  end
  local kinds = vim.tbl_keys(templates)
  table.sort(kinds)
  local function ask_name(kind)
    vim.ui.input({ prompt = "Name (without suffix): " }, function(name)
      if not name or name == "" then return end
      name = name:sub(1, 1):upper() .. name:sub(2)
      local is_kotlin = vim.bo.filetype == "kotlin" or vim.fn.expand("%:e") == "kt"
      local path, class = destination(root, kind, name, is_kotlin)
      if vim.fn.filereadable(path) == 1 then
        utils.notify("File already exists: " .. path, vim.log.levels.WARN)
        return
      end
      vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
      local lines = render(kind, name, is_kotlin)
      local f = io.open(path, "w")
      if not f then utils.notify("Could not write " .. path, vim.log.levels.ERROR); return end
      f:write(table.concat(lines, "\n") .. "\n")
      f:close()
      vim.cmd("edit " .. vim.fn.fnameescape(path))
      utils.notify("Created " .. class .. " at " .. path)
      utils.mark_dirty()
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

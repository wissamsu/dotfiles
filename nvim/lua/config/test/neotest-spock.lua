local M = {}

M.name = "neotest-spock"

local uv = vim.uv or vim.loop
local is_win = package.config:sub(1, 1) == "\\"

local query = [[
  (class_definition
    name: (identifier) @namespace.name) @namespace.definition

  (function_definition
    function: (quoted_identifier (string_content) @test.name)) @test.definition

  (function_definition
    function: (identifier) @test.name
    parameters: (parameter_list) @params
    (#eq? @params "()")
    (#not-match? @test.name "^(setup|cleanup|setupSpec|cleanupSpec)$")) @test.definition
]]

local IGNORED_DIRS = {
  target = true,
  build = true,
  out = true,
  node_modules = true,
  [".git"] = true,
  [".gradle"] = true,
  [".idea"] = true,
}

local LIFECYCLE_METHODS = {
  setup = true,
  cleanup = true,
  setupSpec = true,
  cleanupSpec = true,
}

local function exists(path)
  return uv.fs_stat(path) ~= nil
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then
    return nil
  end
  local content = f:read("*a")
  f:close()
  return content
end

local function package_name(file_path)
  local f = io.open(file_path, "r")
  if not f then
    return ""
  end
  for line in f:lines() do
    local pkg = line:match("^%s*package%s+([%w_%.]+)")
    if pkg then
      f:close()
      return pkg
    end
  end
  f:close()
  return ""
end

local function strip_ticks(name)
  return (name:gsub("`", ""))
end

local function xml_unescape(s)
  return (
    (s or "")
    :gsub("&lt;", "<")
    :gsub("&gt;", ">")
    :gsub("&quot;", '"')
    :gsub("&apos;", "'")
    :gsub("&#(%d+);", function(n)
      return vim.fn.nr2char(tonumber(n))
    end)
    :gsub("&amp;", "&")
  )
end

local function locate(path)
  local stat = uv.fs_stat(path)
  local dir = (stat and stat.type == "directory") and path or vim.fs.dirname(path)
  while dir do
    if exists(dir .. "/pom.xml") then
      return dir, "maven"
    end
    if exists(dir .. "/build.gradle.kts") or exists(dir .. "/build.gradle") then
      return dir, "gradle"
    end
    local parent = vim.fs.dirname(dir)
    if not parent or parent == dir then
      break
    end
    dir = parent
  end
  return nil, nil
end

local function find_runner(dir, tool)
  local wrapper, fallback
  if tool == "maven" then
    wrapper = is_win and "mvnw.cmd" or "mvnw"
    fallback = "mvn"
  else
    wrapper = is_win and "gradlew.bat" or "gradlew"
    fallback = "gradle"
  end

  local found = vim.fs.find(wrapper, { path = dir, upward = true, type = "file" })[1]
  if found then
    if is_win or vim.fn.executable(found) == 1 then
      return { found }
    end
    return { "sh", found }
  end

  local exe = vim.fn.exepath(fallback)
  if exe ~= "" then
    return { exe }
  end
  return nil
end

local function report_dir(module_dir, tool)
  if tool == "maven" then
    return module_dir .. "/target/surefire-reports"
  end
  return module_dir .. "/build/test-results/test"
end

local function class_chain(node)
  local names = {}
  local n = node
  while n do
    local d = n:data()
    if d.type == "namespace" then
      table.insert(names, 1, d.name)
    end
    n = n:parent()
  end
  return table.concat(names, "$")
end

local function class_name(node, pkg)
  local chain = class_chain(node)
  return (pkg ~= "" and (pkg .. ".") or "") .. chain
end

local function base_feature_name(name)
  name = name:gsub("%(%)$", "")
  name = name:gsub("%s*%[.*%]$", "")
  return vim.trim(name)
end

function M.root(dir)
  local stat = uv.fs_stat(dir)
  local start = (stat and stat.type == "directory") and dir or vim.fs.dirname(dir)
  return vim.fs.root(start, {
    "pom.xml",
    "build.gradle",
    "build.gradle.kts",
    "settings.gradle",
    "settings.gradle.kts",
  })
end

function M.filter_dir(name, _rel_path, _root)
  return not IGNORED_DIRS[name]
end

function M.is_test_file(file_path)
  return file_path:match("src/[^/]*[Tt]est[^/]*/.*%.groovy$") ~= nil
end

function M.discover_positions(file_path)
  return require("neotest.lib.treesitter").parse_positions(file_path, query, {
    require_namespaces = true,
  })
end

function M.build_spec(args)
  local tree = args.tree
  local position = tree:data()

  local module_dir, tool = locate(position.path)
  if not module_dir then
    return nil
  end
  local runner = find_runner(module_dir, tool)
  if not runner then
    return nil
  end

  local targets = {}
  if position.type == "test" or position.type == "namespace" then
    local pkg = package_name(position.path)
    local target = class_name(tree, pkg)
    if position.type == "test" then
      target = target .. "#" .. strip_ticks(position.name)
    end
    targets = { target }
  elseif position.type == "file" then
    local pkg = package_name(position.path)
    for _, child in ipairs(tree:children()) do
      if child:data().type == "namespace" then
        table.insert(targets, class_name(child, pkg))
      end
    end
    if #targets == 0 then
      return nil
    end
  end

  local command = vim.deepcopy(runner)
  if tool == "maven" then
    vim.list_extend(command, { "-B", "test" })
    if #targets > 0 then
      vim.list_extend(command, {
        "-Dtest=" .. table.concat(targets, ","),
        "-Dsurefire.failIfNoSpecifiedTests=false",
      })
    end
  else
    vim.list_extend(command, { "--console=plain", "cleanTest", "test" })
    for _, target in ipairs(targets) do
      table.insert(command, "--tests")
      table.insert(command, (target:gsub("#", ".")))
    end
  end

  return {
    command = command,
    cwd = module_dir,
    context = {
      position_id = position.id,
      position_type = position.type,
      started = os.time(),
      tool = tool,
    },
  }
end

local function parse_report(xml)
  local cases = {}
  local pos = 1
  while true do
    local s, e, attrs, selfclose = xml:find("<testcase(%s[^>]-)(/?)>", pos)
    if not s then
      break
    end
    local body = ""
    pos = e + 1
    if selfclose ~= "/" then
      local cs, ce = xml:find("</testcase>", pos, true)
      if cs then
        body = xml:sub(pos, cs - 1)
        pos = ce + 1
      end
    end

    local status = "passed"
    local message, detail
    if body:find("<skipped", 1, true) then
      status = "skipped"
    end
    if body:find("<failure", 1, true) or body:find("<error", 1, true) then
      status = "failed"
      message = body:match('<failure[^>]-message="([^"]*)"') or body:match('<error[^>]-message="([^"]*)"')
      detail = body:match("<failure[^>]*>(.-)</failure>") or body:match("<error[^>]*>(.-)</error>")
      if not message and detail then
        message = detail:match("^%s*([^\n]*)")
      end
    end

    table.insert(cases, {
      classname = xml_unescape(attrs:match('classname="([^"]*)"')),
      name = xml_unescape(attrs:match('%sname="([^"]*)"')),
      status = status,
      message = xml_unescape(message),
      detail = xml_unescape(detail),
    })
  end
  return cases
end

local function collect_cases(dirs, started)
  local cases = {}
  for dir in pairs(dirs) do
    local handle = uv.fs_scandir(dir)
    if handle then
      while true do
        local name = uv.fs_scandir_next(handle)
        if not name then
          break
        end
        if name:match("^TEST%-.*%.xml$") then
          local path = dir .. "/" .. name
          local stat = uv.fs_stat(path)
          if stat and stat.mtime.sec >= (started or 0) - 1 then
            local xml = read_file(path)
            if xml then
              vim.list_extend(cases, parse_report(xml))
            end
          end
        end
      end
    end
  end
  return cases
end

local function detail_line(detail, path)
  if not detail then
    return nil
  end
  detail = detail:gsub("<!%[CDATA%[", ""):gsub("%]%]>", "")
  local fname = vim.fs.basename(path)
  local line = detail:match(vim.pesc(fname) .. ":(%d+)")
  return line and (tonumber(line) - 1) or nil
end

function M.results(spec, result, tree)
  local ctx = spec.context or {}
  local results = {}

  local tests, report_dirs, pkgs = {}, {}, {}
  for _, node in tree:iter_nodes() do
    local pos = node:data()
    if pos.type == "test" then
      if LIFECYCLE_METHODS[pos.name] then
        goto continue
      end
      pkgs[pos.path] = pkgs[pos.path] or package_name(pos.path)
      local class = class_name(node, pkgs[pos.path])
      tests[class .. "#" .. strip_ticks(pos.name)] = pos
      local dir, tool = locate(pos.path)
      if dir then
        report_dirs[report_dir(dir, tool)] = true
      end
    end
    ::continue::
  end

  local found_any = false
  local function record(pos, case, output)
    local existing = results[pos.id]
    local function keep()
      return existing and (existing.status == "failed"
        or (existing.status == "passed" and case.status ~= "failed"))
    end

    if keep() then
      return
    end

    local entry = { status = case.status, output = output }
    if case.status == "failed" then
      local message = (case.message and case.message ~= "") and case.message or "Test failed"
      entry.short = message:match("^[^\n]*")
      entry.errors = {
        { message = message, line = detail_line(case.detail, pos.path) },
      }
    end
    results[pos.id] = entry
  end

  for _, case in ipairs(collect_cases(report_dirs, ctx.started)) do
    local method = base_feature_name(case.name)
    local pos = tests[case.classname .. "#" .. method]
    if pos then
      found_any = true
      record(pos, case, result.output)
    end
  end

  if not found_any and result.code ~= 0 then
    for _, pos in pairs(tests) do
      results[pos.id] = {
        status = "failed",
        short = "Build or test run failed (see output)",
        output = result.output,
        errors = { { message = "Build or test run failed (see output)" } },
      }
    end
  end

  if ctx.position_id and not results[ctx.position_id] and (ctx.position_type == "test" or not found_any) then
    results[ctx.position_id] = {
      status = result.code == 0 and "passed" or "failed",
      output = result.output,
      short = result.code == 0 and nil or "Build or test run failed (see output)",
    }
  end

  return results
end

return M

local M = {}

local SKIP_METHODS = { main = true, equals = true, hashCode = true, toString = true }
local KEYWORDS = {
  ["if"] = true,
  ["for"] = true,
  ["while"] = true,
  switch = true,
  catch = true,
  new = true,
  ["return"] = true,
  throw = true,
  synchronized = true,
}

local function notify(msg, level)
  vim.notify("java-test-generate: " .. msg, level or vim.log.levels.INFO)
end

local function clean_line(line, state)
  local out, i, n = {}, 1, #line
  while i <= n do
    local c, c2 = line:sub(i, i), line:sub(i + 1, i + 1)
    if state.block then
      if c == "*" and c2 == "/" then
        state.block = false; i = i + 2
      else i = i + 1 end
    elseif c == '"' and line:sub(i, i + 2) == '"""' then
      local close = line:find('"""', i + 3, true)
      if close then i = close + 3 else
        state.text = true; break
      end
    elseif state.text then
      if c == "\\" then i = i + 1 elseif c == '"' then state.text = false end
      i = i + 1
    elseif c == "'" then
      i = i + 1
      while i <= n and line:sub(i, i) ~= "'" do
        if line:sub(i, i) == "\\" then i = i + 1 end
        i = i + 1
      end
      i = i + 1
    elseif c == "/" and c2 == "/" then
      break
    elseif c == "/" and c2 == "*" then
      state.block = true; i = i + 2
    elseif c == '"' then
      state.text = true; i = i + 1
    else
      out[#out + 1] = c; i = i + 1
    end
  end
  return table.concat(out)
end

local SKIP_WORD = {}
for w in pairs(SKIP_METHODS) do SKIP_WORD[w] = true end
for w in pairs(KEYWORDS) do SKIP_WORD[w] = true end

local function method_names(lines, class_name)
  local names, seen = {}, {}
  local state, depth, decl = { text = false, block = false }, 0, nil

  local function consider(text)
    if not text or text == "" then return end
    text = text:gsub("@[%w_%.]+%b()", " "):gsub("@[%w_%.]+", " ")
    if text:match("^%s*private%s") or text:find("%sprivate%s") then return end
    if text:find("=", 1, true) and (text:find("%(", 1, true) or 0) > (text:find("=", 1, true) or math.huge) then
      return
    end
    local before_paren = text:match("^([^(]*)%(")
    if not before_paren then return end
    local name = before_paren:match("([%w_]+)%s*$")
    if not name or name == class_name or SKIP_WORD[name] then return end
    if before_paren:gsub("@[%w_%.]+%([^)]*%)", " "):gsub("@[%w_%.]+", " "):match("%S+%s+$") == nil
        and not before_paren:match("[%w_%]<>]+%s+%w[%w_]*%s*$") then
      return
    end
    if seen[name] then
      local k = 2
      while seen[name .. "_" .. k] do k = k + 1 end
      name = name .. "_" .. k
    end
    seen[name] = true
    names[#names + 1] = name
  end

  for _, raw in ipairs(lines) do
    local line = clean_line(raw, state)
    local i = 1
    while i <= #line do
      local c = line:sub(i, i)
      if c == "{" then
        if depth == 1 then consider(decl) end
        decl, depth = nil, depth + 1
      elseif c == "}" then
        depth = math.max(0, depth - 1)
        if depth == 1 then decl = nil end
      elseif depth == 1 then
        decl = (decl or "") .. c
        if c == ";" then
          consider(decl); decl = nil
        end
      end
      i = i + 1
    end
  end
  return names
end

local function detect_indent(lines)
  for _, l in ipairs(lines) do
    local indent = l:match("^(\t+)%S") or l:match("^(  +)%S")
    if indent then return indent end
  end
  return "    "
end

local function package_of(lines)
  for _, l in ipairs(lines) do
    local pkg = l:match("^%s*package%s+([%w_%.]+)%s*;")
    if pkg then return pkg end
  end
  return nil
end

local function target_path(path, pkg)
  local mirrored = path:gsub("/src/main/java/", "/src/test/java/")
  if mirrored ~= path then return mirrored end

  local kotlin = path:gsub("/src/main/kotlin/", "/src/test/java/")
  if kotlin ~= path and pkg then
    return kotlin:match("^(.*)/[^/]+$") ..
    "/" .. pkg:gsub("%.", "/") .. "/" .. vim.fn.fnamemodify(path, ":t:r") .. "Test.java"
  end

  local root = vim.fs.root(vim.fs.dirname(path), { "pom.xml", "build.gradle", "build.gradle.kts", "settings.gradle" })
  if root and pkg then
    return root .. "/src/test/java/" .. pkg:gsub("%.", "/") .. "/" .. vim.fn.fnamemodify(path, ":t:r") .. "Test.java"
  end
  return nil
end

function M.test_path_for(path, pkg)
  local class = vim.fn.fnamemodify(path, ":t:r")
  if class:sub(-5) == "Tests" then class = class:sub(1, -6) end
  if class:sub(-4) == "Test" then class = class:sub(1, -5) end
  local target = target_path(path, pkg)
  if not target then return nil end
  return target:gsub("[^/]+%.java$", class .. "Test.java")
end

function M.generate()
  local buf = vim.api.nvim_get_current_buf()
  local path = vim.api.nvim_buf_get_name(buf)
  if path == "" or not path:match("%.java$") then
    return notify("current buffer is not a .java file", vim.log.levels.WARN)
  end

  local class = vim.fn.fnamemodify(path, ":t:r")
  if class:sub(-4) == "Test" or class:sub(-5) == "Tests" then
    return notify(path:match("([^/]+)$") .. " already looks like a test file", vim.log.levels.WARN)
  end

  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  local pkg = package_of(lines)
  if not pkg then
    local rel = path:match("/src/[lm][ai][in]/java/(.+)$") or path:match("/src/test/java/(.+)$")
    if rel then pkg = rel:match("^(.+)/[^/]+$") and rel:match("^(.+)/[^/]+$"):gsub("/", ".") or nil end
  end

  local target = M.test_path_for(path, pkg)
  if not target then
    return notify("could not resolve a src/test/java location for " .. class .. ".java", vim.log.levels.ERROR)
  end

  if vim.fn.filereadable(target) == 1 then
    vim.cmd.edit(vim.fn.fnameescape(target))
    return notify("already exists, opened " .. vim.fn.fnamemodify(target, ":~"), vim.log.levels.WARN)
  end

  local indent = detect_indent(lines)
  local test_class = class .. "Test"
  local out = {}
  if pkg then
    out[#out + 1] = "package " .. pkg .. ";"
    out[#out + 1] = ""
  end
  out[#out + 1] = "import org.junit.jupiter.api.Test;"
  out[#out + 1] = ""
  out[#out + 1] = "class " .. test_class .. " {"

  local names = method_names(lines, class)
  if #names == 0 then names = { "todo" } end
  local first_stub = #out + 2
  for _, name in ipairs(names) do
    out[#out + 1] = ""
    out[#out + 1] = indent .. "@Test"
    out[#out + 1] = indent .. "void " .. name .. "() {"
    out[#out + 1] = indent .. indent .. "// TODO: implement"
    out[#out + 1] = indent .. "}"
  end
  out[#out + 1] = ""
  out[#out + 1] = "}"

  vim.fn.mkdir(vim.fn.fnamemodify(target, ":h"), "p")
  if vim.fn.writefile(out, target) ~= 0 then
    return notify("failed to write " .. target, vim.log.levels.ERROR)
  end

  vim.cmd.edit(vim.fn.fnameescape(target))
  local row = vim.fn.search("TODO: implement", "nw")
  if row > 0 then
    vim.api.nvim_win_set_cursor(0, { row, 0 })
  else
    vim.api.nvim_win_set_cursor(0, { math.min(first_stub, #out), 0 })
  end
  notify("created " .. vim.fn.fnamemodify(target, ":~"))
end

M._method_names = method_names
M._package_of = package_of

if not M._registered then
  M._registered = true
  vim.api.nvim_create_user_command("JavaTestGenerate", function() M.generate() end,
    { desc = "Generate a JUnit 5 test file for the current Java class" })
end

return M

local api = vim.api

local source = {}

function source.new(_)
  return setmetatable({}, { __index = source })
end

local function is_gradle_kts(bufnr)
  local name = api.nvim_buf_get_name(bufnr or api.nvim_get_current_buf())
  return vim.fn.fnamemodify(name, ':t'):match('%.gradle%.kts$') ~= nil
end

function source:enabled()
  return is_gradle_kts(api.nvim_get_current_buf())
end

function source:get_trigger_characters()
  return {}
end

local entries = {
  { label = 'plugins', text = 'plugins {\n\t$0\n}', kind = 'Keyword' },
  { label = 'dependencies', text = 'dependencies {\n\t$0\n}', kind = 'Keyword' },
  { label = 'repositories', text = 'repositories {\n\tmavenCentral()\n}', kind = 'Keyword' },
  { label = 'mavenCentral', text = 'mavenCentral()', kind = 'Function' },
  { label = 'google', text = 'google()', kind = 'Function' },
  { label = 'gradlePluginPortal', text = 'gradlePluginPortal()', kind = 'Function' },

  { label = 'implementation', text = 'implementation("$1")\n$0', kind = 'Method' },
  { label = 'testImplementation', text = 'testImplementation("$1")\n$0', kind = 'Method' },
  { label = 'runtimeOnly', text = 'runtimeOnly("$1")\n$0', kind = 'Method' },
  { label = 'testRuntimeOnly', text = 'testRuntimeOnly("$1")\n$0', kind = 'Method' },
  { label = 'compileOnly', text = 'compileOnly("$1")\n$0', kind = 'Method' },
  { label = 'annotationProcessor', text = 'annotationProcessor("$1")\n$0', kind = 'Method' },
  { label = 'kapt', text = 'kapt("$1")\n$0', kind = 'Method' },
  { label = 'ksp', text = 'ksp("$1")\n$0', kind = 'Method' },

  { label = 'id', text = 'id("$1")', kind = 'Function' },
  { label = 'version', text = 'version = "$1"', kind = 'Property' },
  { label = 'group', text = 'group = "$1"', kind = 'Property' },
  { label = 'description', text = 'description = "$1"', kind = 'Property' },

  { label = 'java', text = 'java {\n\t$0\n}', kind = 'Function' },
  { label = 'toolchain', text = 'toolchain {\n\tlanguageVersion = JavaLanguageVersion.of(21)\n}', kind = 'Function' },
  { label = 'kotlin', text = 'kotlin {\n\t$0\n}', kind = 'Function' },
  { label = 'application', text = 'application {\n\t$0\n}', kind = 'Function' },

  { label = 'tasks', text = 'tasks {\n\t$0\n}', kind = 'Keyword' },
  { label = 'tasks.withType', text = 'tasks.withType<Test> {\n\tuseJUnitPlatform()\n}', kind = 'Function' },
  { label = 'useJUnitPlatform', text = 'useJUnitPlatform()', kind = 'Function' },
  { label = 'test', text = 'test {\n\t$0\n}', kind = 'Function' },
}

local kind_map = {
  Keyword = 'Keyword',
  Function = 'Function',
  Method = 'Method',
  Property = 'Property',
}

function source:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or api.nvim_get_current_buf()
  if not is_gradle_kts(bufnr) then
    callback({ items = {}, is_incomplete_forward = false, is_incomplete_backward = false })
    return
  end

  local kinds = require('blink.cmp.types').CompletionItemKind
  local row = ctx.cursor[1] - 1
  local col = ctx.cursor[2]
  local bounds = ctx.bounds or {}
  local start_col = math.max(0, (bounds.start_col or (col + 1)) - 1)
  local end_col = math.max(start_col, start_col + (bounds.length or 0))
  local range = {
    start = { line = row, character = start_col },
    ['end'] = { line = row, character = end_col },
  }

  local items = {}
  for _, entry in ipairs(entries) do
    items[#items + 1] = {
      label = entry.label,
      kind = kinds[kind_map[entry.kind] or 'Text'],
      detail = 'Gradle Kotlin DSL',
      textEdit = { range = range, newText = entry.text },
      insertTextFormat = 2,
      data = { gradle_kts = true },
    }
  end

  callback({ items = items, is_incomplete_forward = false, is_incomplete_backward = false })
end

return source

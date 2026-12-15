local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
local groovyls_cache_dir = vim.fs.joinpath(vim.fn.stdpath('cache'), 'groovyls')

local groovy_build_markers = {
  'pom.xml',
  'build.gradle',
  'build.gradle.kts',
  'settings.gradle',
  'settings.gradle.kts',
  'mvnw',
  'gradlew',
}

local groovy_build_files = {
  'pom.xml',
  'build.gradle',
  'build.gradle.kts',
  'settings.gradle',
  'settings.gradle.kts',
  'gradle.properties',
  'gradle/libs.versions.toml',
  'mvnw',
  'gradlew',
}

local groovy_output_dirs = {
  'target/classes',
  'target/test-classes',
  'build/classes/java/main',
  'build/classes/java/test',
  'build/classes/groovy/main',
  'build/classes/groovy/test',
  'build/classes/kotlin/main',
  'build/classes/kotlin/test',
  'build/resources/main',
  'build/resources/test',
}

local groovyls_pending = {}
local groovyls_applied = {}

local function groovyls_cache_path(root)
  vim.fn.mkdir(groovyls_cache_dir, 'p')
  return vim.fs.joinpath(groovyls_cache_dir, vim.fn.sha256(root):sub(1, 16) .. '.classpath')
end

local function groovyls_signature(root)
  local parts = {}
  for _, name in ipairs(groovy_build_files) do
    local stat = vim.uv.fs_stat(vim.fs.joinpath(root, name))
    if stat then
      parts[#parts + 1] = name .. '=' .. tostring(stat.mtime.sec)
    end
  end
  return table.concat(parts, ';')
end

local function groovyls_read_cache(root)
  local ok, lines = pcall(vim.fn.readfile, groovyls_cache_path(root))
  if not ok or type(lines) ~= 'table' or not lines[1] then
    return nil
  end
  local classpath = {}
  if lines[2] and lines[2] ~= '' then
    classpath = vim.split(lines[2], ':', { trimempty = true })
  end
  return { signature = lines[1], classpath = classpath }
end

local function groovyls_write_cache(root, signature, classpath)
  pcall(vim.fn.writefile, { signature, table.concat(classpath, ':') }, groovyls_cache_path(root))
end

local function groovyls_project_dirs(root)
  local dirs = {}
  for _, rel in ipairs(groovy_output_dirs) do
    local path = vim.fs.joinpath(root, rel)
    if vim.uv.fs_stat(path) then
      dirs[#dirs + 1] = path
    end
  end
  return dirs
end

local function groovyls_classpath(root, deps)
  local result, seen = {}, {}
  local function add(entry)
    if entry and entry ~= '' and not seen[entry] then
      seen[entry] = true
      result[#result + 1] = entry
    end
  end
  for _, dir in ipairs(groovyls_project_dirs(root)) do
    add(dir)
  end
  for _, entry in ipairs(deps or {}) do
    add(entry)
  end
  return result
end

local function groovyls_apply_classpath(client, root, deps)
  if client:is_stopped() then
    return
  end

  local classpath = groovyls_classpath(root, deps)
  local key = table.concat(classpath, ':')
  if groovyls_applied[client.id] == key then
    return
  end
  groovyls_applied[client.id] = key

  client.settings = client.settings or {}
  client.settings.groovy = vim.tbl_extend('force', client.settings.groovy or {}, {
    classpath = classpath,
  })

  local function send(attempt)
    if client:is_stopped() then
      return
    end
    if client.initialized then
      pcall(function()
        client:notify('workspace/didChangeConfiguration', { settings = client.settings })
      end)
    elseif attempt < 50 then
      vim.defer_fn(function() send(attempt + 1) end, 200)
    end
  end
  send(0)
end

local function groovyls_apply_to_root(root, deps)
  root = vim.fs.normalize(root)
  for _, client in ipairs(vim.lsp.get_clients({ name = 'groovyls' })) do
    local client_root = client.root_dir and vim.fs.normalize(client.root_dir)
    if client_root == root then
      groovyls_apply_classpath(client, root, deps)
    end
  end
end

local function groovyls_executable(root, wrapper, fallback)
  local found = vim.fs.find(wrapper, { path = root, upward = true, type = 'file' })[1]
  if found then
    if vim.fn.executable(found) == 1 then
      return { found }
    end
    return { 'sh', found }
  end

  local exe = vim.fn.exepath(fallback)
  if exe ~= '' then
    return { exe }
  end
  return nil
end

local function groovyls_gradle_init()
  local path = vim.fs.joinpath(groovyls_cache_dir, 'groovyls-classpath.gradle')
  local script = table.concat({
    'allprojects { p ->',
    '  tasks.register("groovyLsClasspath") {',
    '    doLast {',
    '      def target = System.getenv("GROOVYLS_MODULE_DIR")',
    '      if (target != null && new File(target).absolutePath != p.projectDir.absolutePath) {',
    '        return',
    '      }',
    '      def sourceSets = p.extensions.findByName("sourceSets")',
    '      if (sourceSets == null) {',
    '        return',
    '      }',
    '      def test = sourceSets.findByName("test")',
    '      if (test != null) {',
    '        println test.runtimeClasspath.asPath',
    '      }',
    '    }',
    '  }',
    '}',
    '',
  }, '\n')

  local current
  local f = io.open(path, 'r')
  if f then
    current = f:read('*a')
    f:close()
  end
  if current ~= script then
    vim.fn.mkdir(groovyls_cache_dir, 'p')
    local w = assert(io.open(path, 'w'))
    w:write(script)
    w:close()
  end
  return path
end

local function groovyls_classpath_command(root, out)
  local has_maven = vim.fn.filereadable(vim.fs.joinpath(root, 'pom.xml')) == 1
  local has_gradle = vim.fn.filereadable(vim.fs.joinpath(root, 'build.gradle')) == 1
      or vim.fn.filereadable(vim.fs.joinpath(root, 'build.gradle.kts')) == 1

  if has_maven then
    local runner = groovyls_executable(root, 'mvnw', 'mvn')
    if not runner then
      return nil
    end
    return {
      cmd = vim.list_extend(runner, {
        '-q',
        '-B',
        '-Dmdep.outputFile=' .. out,
        '-Dmdep.includeScope=test',
        'dependency:build-classpath',
      }),
      env = nil,
    }
  end

  if has_gradle then
    local runner = groovyls_executable(root, 'gradlew', 'gradle')
    if not runner then
      return nil
    end
    local init = groovyls_gradle_init()
    return {
      cmd = vim.list_extend(runner, {
        '-q',
        '--console=plain',
        '-I',
        init,
        'groovyLsClasspath',
      }),
      env = { GROOVYLS_MODULE_DIR = root },
    }
  end

  return nil
end

local function groovyls_parse_classpath(text)
  local result, seen = {}, {}
  for line in (text or ''):gmatch('[^\r\n]+') do
    for entry in line:gmatch('[^:]+') do
      entry = vim.trim(entry)
      if entry ~= '' and not seen[entry] then
        seen[entry] = true
        result[#result + 1] = entry
      end
    end
  end
  return result
end

local function groovyls_refresh_classpath(root, signature)
  if groovyls_pending[root] then
    return
  end

  local out = groovyls_cache_path(root) .. '.tmp'
  local command = groovyls_classpath_command(root, out)
  if not command then
    return
  end
  groovyls_pending[root] = true

  vim.system(command.cmd, {
    cwd = root,
    env = command.env,
    text = true,
    timeout = 180000,
  }, function(result)
    vim.schedule(function()
      groovyls_pending[root] = nil

      local classpath = {}
      if result.code == 0 then
        local ok, lines = pcall(vim.fn.readfile, out)
        if ok and lines[1] and lines[1] ~= '' then
          classpath = groovyls_parse_classpath(table.concat(lines, '\n'))
        elseif result.stdout and result.stdout ~= '' then
          classpath = groovyls_parse_classpath(result.stdout)
        end
      end
      vim.fn.delete(out)

      if #classpath == 0 then
        local cached = groovyls_read_cache(root)
        if not cached or #cached.classpath == 0 then
          vim.notify(
            'groovyls: could not compute classpath for ' .. root,
            vim.log.levels.WARN
          )
        end
        return
      end

      groovyls_write_cache(root, signature, classpath)
      groovyls_apply_to_root(root, classpath)
    end)
  end)
end

local function groovyls_setup_classpath(client)
  local root = client.root_dir or (client.config and client.config.root_dir)
  if not root or root == '' then
    return
  end

  root = vim.fs.normalize(root)
  local signature = groovyls_signature(root)
  local cached = groovyls_read_cache(root)
  if cached and #cached.classpath > 0 then
    groovyls_apply_classpath(client, root, cached.classpath)
  end
  if not cached or cached.signature ~= signature then
    groovyls_refresh_classpath(root, signature)
  end
end

local function groovyls_root_dir(bufnr, on_dir)
  local root = vim.fs.root(bufnr, groovy_build_markers)
  if not root then
    local name = vim.api.nvim_buf_get_name(bufnr)
    root = name ~= '' and vim.fs.dirname(name) or vim.fn.getcwd()
  end
  on_dir(root)
end

vim.lsp.config('groovyls', {
  cmd = { resolve_command('groovy-language-server') },
  filetypes = { 'groovy', 'Jenkinsfile' },
  root_dir = groovyls_root_dir,
  settings = { groovy = { classpath = {} } },
  on_init = function(client)
    groovyls_setup_classpath(client)
  end,
})

vim.api.nvim_create_autocmd('BufWritePost', {
  group = vim.api.nvim_create_augroup('GroovylsClasspathRefresh', { clear = true }),
  pattern = {
    'pom.xml',
    'build.gradle',
    'build.gradle.kts',
    'settings.gradle',
    'settings.gradle.kts',
    'gradle.properties',
    'libs.versions.toml',
  },
  callback = function(args)
    local root = vim.fs.root(args.buf, groovy_build_markers)
    if not root then
      return
    end
    root = vim.fs.normalize(root)
    local attached = false
    for _, client in ipairs(vim.lsp.get_clients({ name = 'groovyls' })) do
      if client.root_dir and vim.fs.normalize(client.root_dir) == root then
        attached = true
        break
      end
    end
    if attached then
      groovyls_refresh_classpath(root, groovyls_signature(root))
    end
  end,
})

vim.api.nvim_create_autocmd('BufWritePost', {
  group = vim.api.nvim_create_augroup('GroovylsClasspathDirs', { clear = true }),
  pattern = { '*.java', '*.groovy' },
  callback = function(args)
    local root = vim.fs.root(args.buf, groovy_build_markers)
    if not root then
      return
    end
    root = vim.fs.normalize(root)
    local cached = groovyls_read_cache(root)
    if cached and #cached.classpath > 0 then
      groovyls_apply_to_root(root, cached.classpath)
    end
  end,
})

vim.api.nvim_create_user_command('GroovyLspRefresh', function()
  local root = vim.fs.root(0, groovy_build_markers)
  if not root then
    local name = vim.api.nvim_buf_get_name(0)
    root = name ~= '' and vim.fs.dirname(name) or vim.fn.getcwd()
  end
  root = vim.fs.normalize(root)
  vim.fn.delete(groovyls_cache_path(root))
  groovyls_refresh_classpath(root, groovyls_signature(root))
end, { desc = 'Recompute the Groovy language server classpath' })

local M = {}

local uv = vim.uv or vim.loop

local JACOCO_VERSION = "0.8.16"
local JACOCO_BASE = "https://repo1.maven.org/maven2/org/jacoco"
local AGENT_URL = JACOCO_BASE
  .. "/org.jacoco.agent/"
  .. JACOCO_VERSION
  .. "/org.jacoco.agent-"
  .. JACOCO_VERSION
  .. "-runtime.jar"
local CLI_URL = JACOCO_BASE
  .. "/org.jacoco.cli/"
  .. JACOCO_VERSION
  .. "/org.jacoco.cli-"
  .. JACOCO_VERSION
  .. "-nodeps.jar"

local notified = {}

local function notify_once(key, msg, level)
  if notified[key] then
    return
  end
  notified[key] = true
  vim.notify("Java coverage: " .. msg, level or vim.log.levels.WARN)
end

local function exists(path)
  return path ~= nil and uv.fs_stat(path) ~= nil
end

local function is_dir(path)
  local stat = uv.fs_stat(path)
  return stat ~= nil and stat.type == "directory"
end

local function data_dir()
  return vim.fn.stdpath("data") .. "/neotest-java/jacoco"
end

local jars = {}

local function jar_paths()
  local dir = data_dir()
  return dir .. "/org.jacoco.agent-" .. JACOCO_VERSION .. "-runtime.jar",
    dir .. "/org.jacoco.cli-" .. JACOCO_VERSION .. "-nodeps.jar"
end

local function download(url, path)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local tmp = path .. ".part"
  local res = vim.system({ "curl", "-fsSL", "--retry", "2", "-o", tmp, url }, { text = true }):wait(120000)
  if res.code ~= 0 or not exists(tmp) then
    pcall(os.remove, tmp)
    return nil, vim.trim(res.stderr or ("curl exited with " .. res.code))
  end
  local ok, err = os.rename(tmp, path)
  if not ok then
    pcall(os.remove, tmp)
    return nil, tostring(err)
  end
  return path
end

local function ensure_jars()
  if jars.agent and jars.cli then
    return jars.agent, jars.cli
  end

  local agent, cli = jar_paths()

  if not exists(agent) then
    notify_once("agent-download", "downloading JaCoCo agent...", vim.log.levels.INFO)
    local ok, err = download(AGENT_URL, agent)
    if not ok then
      notify_once("agent-failed", "failed to download JaCoCo agent: " .. tostring(err))
      return nil
    end
  end

  if not exists(cli) then
    notify_once("cli-download", "downloading JaCoCo CLI...", vim.log.levels.INFO)
    local ok, err = download(CLI_URL, cli)
    if not ok then
      notify_once("cli-failed", "failed to download JaCoCo CLI: " .. tostring(err))
      return nil
    end
  end

  jars.agent, jars.cli = agent, cli
  return agent, cli
end

local function prefetch_jars()
  local agent, cli = jar_paths()
  vim.fn.mkdir(data_dir(), "p")
  if not exists(agent) then
    vim.system({ "curl", "-fsSL", "--retry", "2", "-o", agent .. ".part", AGENT_URL }, { text = true }, function(res)
      if res.code == 0 then
        os.rename(agent .. ".part", agent)
      end
    end)
  end
  if not exists(cli) then
    vim.system({ "curl", "-fsSL", "--retry", "2", "-o", cli .. ".part", CLI_URL }, { text = true }, function(res)
      if res.code == 0 then
        os.rename(cli .. ".part", cli)
      end
    end)
  end
end

local counter = 0
local function unique_path(module_dir, ext)
  counter = counter + 1
  local base = vim.fs.basename(module_dir):gsub("[^%w%-_%.]", "_")
  return data_dir() .. "/" .. base .. "-" .. os.time() .. "-" .. vim.fn.getpid() .. "-" .. counter .. ext
end

local function xml_path(module_dir)
  local hash = vim.fn.sha256(module_dir):sub(1, 12)
  return data_dir() .. "/xml/" .. hash .. ".xml"
end

local function java_bin()
  local exe = vim.fn.exepath("java")
  return exe ~= "" and exe or "java"
end

local function classpath_entries(cp)
  local entries = {}
  if cp:sub(1, 1) == "@" then
    local f = io.open(cp:sub(2), "r")
    if not f then
      return entries
    end
    for line in f:lines() do
      line = vim.trim(line:gsub('^"(.*)"$', "%1"))
      if line ~= "" then
        table.insert(entries, line)
      end
    end
    f:close()
    return entries
  end

  local sep = package.config:sub(1, 1) == "\\" and ";" or ":"
  for entry in vim.gsplit(cp, sep, { plain = true }) do
    table.insert(entries, entry)
  end
  return entries
end

local function class_dirs_from_command(command)
  for _, arg in ipairs(command) do
    local cp = arg:match("^%-%-classpath=(.+)$")
    if cp then
      local dirs, seen = {}, {}
      for _, entry in ipairs(classpath_entries(cp)) do
        if is_dir(entry) and not seen[entry] then
          seen[entry] = true
          table.insert(dirs, entry)
        end
      end
      return dirs
    end
  end
  return {}
end

local function fallback_class_dirs(module_dir)
  local candidates = {
    module_dir .. "/target/classes",
    module_dir .. "/target/test-classes",
    module_dir .. "/build/classes/java/main",
    module_dir .. "/build/classes/java/test",
    module_dir .. "/build/classes/kotlin/main",
    module_dir .. "/build/classes/kotlin/test",
    module_dir .. "/bin/main",
    module_dir .. "/bin/test",
    module_dir .. "/out/production/classes",
    module_dir .. "/out/test/classes",
  }
  local dirs = {}
  for _, dir in ipairs(candidates) do
    if is_dir(dir) then
      table.insert(dirs, dir)
    end
  end
  return dirs
end

local function source_dirs(module_dir)
  local dirs = {}
  for _, sub in ipairs({ "/src/main/java", "/src/main/kotlin", "/src/test/java", "/src/test/kotlin" }) do
    if is_dir(module_dir .. sub) then
      table.insert(dirs, module_dir .. sub)
    end
  end
  return dirs
end

local function instrument(spec)
  if type(spec) ~= "table" or type(spec.command) ~= "table" or type(spec.command[1]) ~= "string" then
    return spec
  end

  local jar_index
  for i, arg in ipairs(spec.command) do
    if arg == "-jar" then
      jar_index = i
      break
    end
  end
  if not jar_index then
    return spec
  end

  local module_dir = spec.cwd or vim.fn.getcwd()
  local class_dirs = class_dirs_from_command(spec.command)
  if #class_dirs == 0 then
    class_dirs = fallback_class_dirs(module_dir)
  end
  if #class_dirs == 0 then
    notify_once("no-classes", "could not find compiled classes for " .. module_dir)
    return spec
  end

  local agent = ensure_jars()
  if not agent then
    return spec
  end

  local exec = unique_path(module_dir, ".exec")
  table.insert(spec.command, jar_index, ("-javaagent:%s=destfile=%s,append=false"):format(agent, exec))

  spec.context = spec.context or {}
  spec.context.jacoco = {
    exec = exec,
    module_dir = module_dir,
    class_dirs = class_dirs,
    source_dirs = source_dirs(module_dir),
  }
  return spec
end

local function as_array(node)
  if type(node) ~= "table" then
    return {}
  end
  if node._attr ~= nil then
    return { node }
  end
  return node
end

local function counters(tag)
  local line = { covered = 0, missed = 0 }
  local branch = { covered = 0, missed = 0 }
  for _, counter in ipairs(as_array(tag.counter)) do
    local attr = counter._attr or {}
    if attr.type == "LINE" then
      line.covered = tonumber(attr.covered) or 0
      line.missed = tonumber(attr.missed) or 0
    elseif attr.type == "BRANCH" then
      branch.covered = tonumber(attr.covered) or 0
      branch.missed = tonumber(attr.missed) or 0
    end
  end
  return line, branch
end

local function resolve_source_file(sources, pkg, name)
  for _, dir in ipairs(sources or {}) do
    local path = dir .. "/" .. pkg .. "/" .. name
    if exists(path) then
      return path
    end
  end
  return ((sources and sources[1]) or "") .. "/" .. pkg .. "/" .. name
end

local function parse_jacoco(xml, sources)
  local ok, data = pcall(function()
    local content = table.concat(vim.fn.readfile(xml), "\n")
    local jacoco = require("neotest.lib.xml").parse(content)
    local report = assert(jacoco.report, "missing jacoco report")

    local result = { files = {}, totals = {} }
    result.totals.line, result.totals.branch = counters(report)

    for _, pack in ipairs(as_array(report.package)) do
      local pkg = pack._attr and pack._attr.name or ""
      for _, class in ipairs(as_array(pack.class)) do
        local name = class._attr and class._attr.sourcefilename
        if name then
          local line, branch = counters(class)
          local path = resolve_source_file(sources, pkg, name)
          local file = result.files[path]
          if not file then
            file = {
              lines = {},
              methods = {},
              totals = {
                line = { covered = 0, missed = 0 },
                branch = { covered = 0, missed = 0 },
              },
            }
            result.files[path] = file
          end
          file.totals.line.covered = file.totals.line.covered + line.covered
          file.totals.line.missed = file.totals.line.missed + line.missed
          file.totals.branch.covered = file.totals.branch.covered + branch.covered
          file.totals.branch.missed = file.totals.branch.missed + branch.missed
          for _, method in ipairs(as_array(class.method)) do
            local attr = method._attr or {}
            local mline, mbranch = counters(method)
            table.insert(file.methods, {
              name = attr.name or "?",
              line = tonumber(attr.line) or 0,
              covered = mline.covered,
              missed = mline.missed,
              branch_covered = mbranch.covered,
              branch_missed = mbranch.missed,
            })
          end
        end
      end
      for _, src in ipairs(as_array(pack.sourcefile)) do
        local name = src._attr and src._attr.name
        local file = name and result.files[resolve_source_file(sources, pkg, name)]
        if file then
          for _, line in ipairs(as_array(src.line)) do
            local attr = line._attr or {}
            local nr = tonumber(attr.nr)
            if nr then
              local mb = tonumber(attr.mb) or 0
              local mi = tonumber(attr.mi) or 0
              local cb = tonumber(attr.cb) or 0
              local ci = tonumber(attr.ci) or 0
              local state
              if (mb > 0 and cb > 0) or (mi > 0 and ci > 0) then
                state = "partial"
              elseif mb > 0 or mi > 0 then
                state = "missed"
              else
                state = "covered"
              end
              file.lines[nr] = state
            end
          end
        end
      end
    end
    return result
  end)
  if not ok then
    notify_once("parse-failed", "failed to parse report: " .. tostring(data))
    return nil
  end
  return data
end

local plugin_setup = false

local plugin_opts = {
  auto_reload = false,
  summary = {
    window = {
      winblend = 0,
    },
  },
  highlights = {
    summary_normal = { link = "Normal" },
  },
}

function M.setup_plugin()
  local config = require("coverage.config")
  if config.opts.sign_group == nil then
    require("coverage").setup(plugin_opts)
  end
  vim.cmd([[command! Coverage lua require("config.test.java-coverage").command()]])
  vim.cmd([[command! JavaCoverageStatus lua require("config.test.java-coverage").status()]])
  vim.cmd([[command! JavaCoverageMethods lua require("config.test.java-coverage").methods()]])
  vim.cmd([[command! CoverageSummary lua require("config.test.java-coverage").command()]])
end

local function ensure_plugin()
  if not plugin_setup then
    plugin_setup = true
    local ok, lazy = pcall(require, "lazy")
    if ok then
      pcall(lazy.load, { plugins = { "nvim-coverage" } })
    end
    local ok_cfg, config = pcall(require, "coverage.config")
    if ok_cfg and config.opts.sign_group == nil then
      require("coverage").setup(plugin_opts)
    end
  end
  pcall(M.setup_plugin)
end

local function load_report(xml, sources)
  local ok, err = pcall(function()
    ensure_plugin()

    local config = require("coverage.config")
    config.opts.lang = config.opts.lang or {}
    config.opts.lang.java = config.opts.lang.java or {}
    config.opts.lang.java.coverage_file = function()
      return xml
    end
    if sources and sources[1] then
      config.opts.lang.java.dir_prefix = sources[1]
    end

    local data = parse_jacoco(xml, sources)
    if not data then
      return
    end

    local signs = require("coverage.signs")
    local lang = require("coverage.languages.java")
    signs.clear()
    require("coverage.report").cache(data, "java")
    M.last_result = data
    M.last_xml = xml
    M.last_sources = sources or {}
    local sign_list = lang.sign_list(data)
    signs.place(sign_list)

    local line = data.totals and data.totals.line or {}
    local total = (line.covered or 0) + (line.missed or 0)
    local pct = total > 0 and math.floor((line.covered / total) * 100 + 0.5) or 100
    local msg = ("%d%% lines covered (%d/%d)"):format(pct, line.covered or 0, total)
    local current = vim.api.nvim_buf_get_name(0)
    if not data.files[current] then
      msg = msg .. " - open a source file to see the signs"
    end
    vim.notify("Java coverage: " .. msg, vim.log.levels.INFO)
  end)
  if not ok then
    notify_once("load-failed", "failed to load report: " .. tostring(err))
  end
end

local pending = {}

local function generate(module_dir, covs)
  local execs, class_dirs, sources = {}, {}, {}
  local seen = {}
  for exec, cov in pairs(covs) do
    if exists(exec) then
      table.insert(execs, exec)
    end
    for _, dir in ipairs(cov.class_dirs or {}) do
      if not seen[dir] then
        seen[dir] = true
        table.insert(class_dirs, dir)
      end
    end
    for _, dir in ipairs(cov.source_dirs or {}) do
      if not seen[dir] then
        seen[dir] = true
        table.insert(sources, dir)
      end
    end
  end

  if #execs == 0 then
    return
  end

  local _, cli = ensure_jars()
  if not cli then
    return
  end

  local xml = xml_path(module_dir)
  vim.fn.mkdir(vim.fs.dirname(xml), "p")

  local function cleanup(extra)
    for _, exec in ipairs(execs) do
      pcall(os.remove, exec)
    end
    if extra then
      pcall(os.remove, extra)
    end
  end

  local function report(exec_file, extra)
    local cmd = { java_bin(), "-jar", cli, "report", exec_file }
    for _, dir in ipairs(class_dirs) do
      vim.list_extend(cmd, { "--classfiles", dir })
    end
    for _, dir in ipairs(sources) do
      vim.list_extend(cmd, { "--sourcefiles", dir })
    end
    vim.list_extend(cmd, { "--xml", xml })

    vim.system(cmd, { text = true }, function(res)
      cleanup(extra)
      if res.code ~= 0 then
        local msg = vim.trim(res.stderr or "")
        vim.schedule(function()
          notify_once("report-failed", "jacoco report failed: " .. msg)
        end)
        return
      end
      vim.schedule(function()
        load_report(xml, sources)
      end)
    end)
  end

  if #execs == 1 then
    report(execs[1])
    return
  end

  local merged = unique_path(module_dir, ".exec")
  local merge_cmd = { java_bin(), "-jar", cli, "merge" }
  vim.list_extend(merge_cmd, execs)
  vim.list_extend(merge_cmd, { "--destfile", merged })
  vim.system(merge_cmd, { text = true }, function(res)
    if res.code ~= 0 then
      cleanup()
      local msg = vim.trim(res.stderr or "")
      vim.schedule(function()
        notify_once("merge-failed", "jacoco merge failed: " .. msg)
      end)
      return
    end
    report(merged, merged)
  end)
end

local function schedule_report(cov)
  if not cov or not exists(cov.exec) then
    return
  end

  local module_dir = cov.module_dir
  local entry = pending[module_dir]
  if not entry then
    entry = { execs = {}, gen = 0 }
    pending[module_dir] = entry
  end
  entry.execs[cov.exec] = cov
  entry.gen = entry.gen + 1
  local gen = entry.gen

  vim.defer_fn(function()
    if pending[module_dir] ~= entry or entry.gen ~= gen then
      return
    end
    pending[module_dir] = nil
    generate(module_dir, entry.execs)
  end, 1000)
end

function M.load(xml, sources)
  return load_report(xml, sources)
end

function M.load_last()
  if M.last_xml and exists(M.last_xml) then
    load_report(M.last_xml, M.last_sources or {})
    return true
  end
  return false
end

local function project_root(path)
  local dir = vim.fs.dirname(path)
  local markers = {
    "pom.xml",
    "build.gradle",
    "build.gradle.kts",
    "settings.gradle",
    "settings.gradle.kts",
  }
  while dir and dir ~= "" and dir ~= "/" do
    for _, marker in ipairs(markers) do
      if exists(dir .. "/" .. marker) then
        return dir
      end
    end
    local parent = vim.fs.dirname(dir)
    if parent == dir then
      break
    end
    dir = parent
  end
  return nil
end

function M.load_project()
  local name = vim.api.nvim_buf_get_name(0)
  if name == "" then
    return false
  end
  local root = project_root(name)
  if not root then
    return false
  end
  local xml = xml_path(root)
  if not exists(xml) then
    return false
  end
  local sources = source_dirs(root)
  load_report(xml, sources)
  return true
end

function M.command()
  if M.load_project() or M.load_last() then
    pcall(require("coverage").summary)
    return
  end
  require("coverage").load(true)
end

function M.toggle()
  if not M.last_result and (M.load_project() or M.load_last()) then
    return
  end
  require("coverage").toggle()
end

function M.status()
  local buf = vim.api.nvim_get_current_buf()
  local name = vim.api.nvim_buf_get_name(buf)
  local signs_ok, signs = pcall(require, "coverage.signs")
  local lines = {
    "xml: " .. tostring(M.last_xml),
    "report files: " .. (M.last_result and vim.tbl_count(M.last_result.files) or 0),
    "buffer: " .. name,
    "filetype: " .. vim.bo[buf].filetype,
    "in report: " .. tostring(M.last_result ~= nil and M.last_result.files[name] ~= nil),
    "signs enabled: " .. tostring(signs_ok and signs.is_enabled()),
    "signs in buffer: " .. #vim.fn.sign_getplaced(buf, { group = "coverage" })[1].signs,
  }
  vim.notify(table.concat(lines, "\n"), vim.log.levels.INFO)
end

function M.methods()
  if not M.last_result and not (M.load_project() or M.load_last()) then
    vim.notify("Java coverage: no coverage data loaded", vim.log.levels.INFO)
    return
  end
  local name = vim.api.nvim_buf_get_name(0)
  local file = M.last_result.files[name]
  if not file then
    vim.notify("Java coverage: no coverage data for this file", vim.log.levels.INFO)
    return
  end

  local methods = vim.deepcopy(file.methods or {})
  table.sort(methods, function(a, b)
    if a.line == b.line then
      return a.name < b.name
    end
    return a.line < b.line
  end)

  local total = file.totals.line.covered + file.totals.line.missed
  local pct = total > 0 and math.floor((file.totals.line.covered / total) * 100 + 0.5) or 100
  local rows = {
    ("%s  %d%% lines (%d/%d)"):format(vim.fs.basename(name), pct, file.totals.line.covered, total),
    ("%-32s %8s %10s"):format("method", "lines", "branches"),
    string.rep("-", 52),
  }
  for _, method in ipairs(methods) do
    local mtotal = method.covered + method.missed
    local mpct = mtotal > 0 and math.floor((method.covered / mtotal) * 100 + 0.5) or 100
    local btotal = method.branch_covered + method.branch_missed
    local bpct = btotal > 0 and math.floor((method.branch_covered / btotal) * 100 + 0.5) or nil
    table.insert(rows, ("%-32s %7d%% %10s"):format(
      method.name,
      mpct,
      bpct and (bpct .. "%") or "-"
    ))
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, rows)
  vim.bo[buf].modifiable = false
  vim.bo[buf].bufhidden = "wipe"

  local width = 54
  for _, row in ipairs(rows) do
    width = math.max(width, vim.fn.strdisplaywidth(row) + 2)
  end
  width = math.min(width, vim.o.columns - 4)
  local height = math.min(#rows, vim.o.lines - 4)
  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = math.max(1, math.floor((vim.o.lines - height) / 2)),
    col = math.max(1, math.floor((vim.o.columns - width) / 2)),
    style = "minimal",
    border = "rounded",
    title = " Coverage methods ",
  })
  vim.keymap.set("n", "q", function()
    vim.api.nvim_win_close(win, true)
  end, { buffer = buf })
  vim.keymap.set("n", "<Esc>", function()
    vim.api.nvim_win_close(win, true)
  end, { buffer = buf })
end

M.ensure_plugin = ensure_plugin

function M.setup(adapter)
  if adapter._coverage_wrapped then
    return adapter
  end
  adapter._coverage_wrapped = true

  local original_build_spec = adapter.build_spec
  adapter.build_spec = function(args)
    local spec = original_build_spec(args)
    if not spec then
      return spec
    end
    if type(spec[1]) == "table" then
      for _, s in ipairs(spec) do
        instrument(s)
      end
    else
      instrument(spec)
    end
    return spec
  end

  local original_results = adapter.results
  adapter.results = function(spec, result, tree)
    local results = original_results(spec, result, tree)
    local cov = spec and spec.context and spec.context.jacoco
    if cov then
      schedule_report(cov)
    end
    return results
  end

  vim.api.nvim_create_autocmd({ "BufReadPost", "BufWinEnter", "FileType" }, {
    group = vim.api.nvim_create_augroup("JavaCoverageSigns", { clear = true }),
    callback = function(args)
      if not M.last_result then
        return
      end
      local ft = vim.bo[args.buf].filetype
      if ft ~= "java" and not vim.api.nvim_buf_get_name(args.buf):match("%.java$") then
        return
      end
      local ok, signs = pcall(require, "coverage.signs")
      if not ok or not signs.is_enabled() then
        return
      end
      local lang = require("coverage.languages.java")
      signs.place(lang.sign_list(M.last_result))
    end,
  })

  vim.schedule(prefetch_jars)

  return adapter
end

return M

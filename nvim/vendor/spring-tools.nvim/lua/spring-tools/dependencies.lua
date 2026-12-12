local utils = require("spring-tools.utils")
local project_mod = require("spring-tools.project")
local ui = require("spring-tools.ui")

local M = {}

local function root_of()
  local proj = project_mod.get_active_project()
  return proj and proj.root or utils.find_project_root(vim.fn.getcwd())
end

local function build_cmd(proj)
  if not proj then return nil end
  local be = project_mod.get_backend_for_project(proj)
  return be and be:get_build_command(proj)
end

-- ---------------------------------------------------------------------------
-- Static parsing of declared dependencies (no build needed)
-- ---------------------------------------------------------------------------

--- Parse pom.xml dependencies: { {group, artifact, version, scope, optional} }
function M.parse_pom(root)
  local path = root .. "/pom.xml"
  if vim.fn.filereadable(path) ~= 1 then return {} end
  local content = table.concat(vim.fn.readfile(path), "\n")
  -- properties for ${...} version resolution
  local props = {}
  for k, v in content:gmatch("<([%w_%.%-]+)>([^<]+)</%1>") do props[k] = v end
  local out = {}
  -- strip dependencyManagement section is complex; include all <dependency> blocks, mark managed ones best-effort
  for block in content:gmatch("<dependency>(.-)</dependency>") do
    local g = block:match("<groupId>([^<]+)</groupId>")
    local a = block:match("<artifactId>([^<]+)</artifactId>")
    if g and a then
      local ver = block:match("<version>([^<]+)</version>")
      if ver then
        local pname = ver:match("^%${(.+)}$")
        if pname and props[pname] then ver = props[pname] end
      end
      out[#out + 1] = {
        group = g, artifact = a, version = ver,
        scope = block:match("<scope>([^<]+)</scope>") or "compile",
        optional = block:find("<optional>true</optional>") ~= nil or nil,
      }
    end
  end
  table.sort(out, function(x, y)
    if x.group ~= y.group then return x.group < y.group end
    return x.artifact < y.artifact
  end)
  return out
end

--- Parse Gradle dependencies from build.gradle(.kts): "implementation 'g:a:v'"
function M.parse_gradle(root)
  local out, seen = {}, {}
  for _, name in ipairs({ "build.gradle", "build.gradle.kts" }) do
    local path = root .. "/" .. name
    if vim.fn.filereadable(path) == 1 then
      for _, line in ipairs(vim.fn.readfile(path)) do
        local conf, ga = line:match("(%w+)%s*%(?%s*[\"']([^\"']+)[\"']")
        if conf and ga and ga:find(":") then
          local g, a, v = ga:match("^([^:]+):([^:]+):(.+)$")
          if not a then g, a = ga:match("^([^:]+):([^:]+)$") end
          local key = (g or "") .. ":" .. (a or "")
          if g and a and not seen[key] then
            seen[key] = true
            out[#out + 1] = { group = g, artifact = a, version = v, scope = conf }
          end
        end
      end
    end
  end
  table.sort(out, function(x, y)
    if x.group ~= y.group then return x.group < y.group end
    return x.artifact < y.artifact
  end)
  return out
end

function M.declared(root)
  root = root or root_of()
  if not root then return {} end
  if utils.is_maven_project(root) then return M.parse_pom(root) end
  return M.parse_gradle(root)
end
M._declared = M.declared

--- Duplicate group:artifact coords in the declared set.
function M.duplicates(list)
  list = list or M.declared()
  local seen, dups = {}, {}
  for _, d in ipairs(list) do
    local k = d.group .. ":" .. d.artifact
    if seen[k] and not dups[k] then dups[k] = { group = d.group, artifact = d.artifact, versions = { seen[k].version } } end
    if dups[k] then table.insert(dups[k].versions, d.version) end
    seen[k] = d
  end
  local out = {}
  for _, v in pairs(dups) do out[#out + 1] = v end
  table.sort(out, function(a, b) return a.artifact < b.artifact end)
  return out
end

-- ---------------------------------------------------------------------------
-- Build-backed analysis (async; results shown in a float)
-- ---------------------------------------------------------------------------

local KIND_CMDS = {
  tree = {
    maven = function(cmd) return vim.list_extend(vim.deepcopy(cmd), { "dependency:tree" }) end,
    gradle = function(cmd) return vim.list_extend(vim.deepcopy(cmd), { "dependencies" }) end,
  },
  outdated = {
    maven = function(cmd) return vim.list_extend(vim.deepcopy(cmd), { "versions:display-dependency-updates" }) end,
    gradle = function(cmd) return vim.list_extend(vim.deepcopy(cmd), { "dependencyUpdates" }) end,
  },
  unused = {
    maven = function(cmd) return vim.list_extend(vim.deepcopy(cmd), { "dependency:analyze" }) end,
    gradle = function(cmd) return vim.list_extend(vim.deepcopy(cmd), { "dependencies", "--configuration", "runtimeClasspath" }) end,
  },
}

local function show_output(title, lines)
  local buf, win = ui.create_float_win({
    width = math.min(120, vim.o.columns - 4), height = math.min(#lines + 4, 45),
    title = " " .. title .. " ", fullscreen = true,
  })
  if #lines == 0 then lines = { "(no output)" } end
  ui.set_lines(buf, lines)
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
  pcall(vim.api.nvim_win_set_cursor, win, { #lines, 0 })
end

function M.run_kind(kind)
  local proj = project_mod.get_active_project()
  if not proj then utils.notify("No project found", vim.log.levels.WARN); return end
  local base = build_cmd(proj)
  if not base then utils.notify("No build command", vim.log.levels.WARN); return end
  local spec = KIND_CMDS[kind]
  if not spec then utils.notify("Unknown dependency analysis: " .. tostring(kind), vim.log.levels.WARN); return end
  local bt = proj.build_type or (utils.is_maven_project(proj.root) and "maven" or "gradle")
  local cmd = spec[bt] and spec[bt](base) or nil
  if not cmd then utils.notify("Unsupported build type: " .. tostring(bt), vim.log.levels.WARN); return end
  utils.notify("Analyzing dependencies (" .. kind .. ")…")
  local lines = {}
  utils.job_start(cmd, {
    cwd = proj.root,
    stdout_buffered = true,
    on_stdout = function(_, data) for _, l in ipairs(data or {}) do if l ~= "" then lines[#lines + 1] = l end end end,
    on_stderr = function(_, data) for _, l in ipairs(data or {}) do if l ~= "" then lines[#lines + 1] = l end end end,
    on_exit = function(_, code)
      vim.schedule(function()
        if code ~= 0 then
          utils.notify((kind .. " failed (exit " .. code .. ") — showing partial output"), vim.log.levels.WARN)
        end
        show_output("Dependencies: " .. kind, lines)
      end)
    end,
  })
end

function M.pick_declared()
  local root = root_of()
  if not root then utils.notify("No Spring project found", vim.log.levels.WARN); return end
  local list = M.declared(root)
  if #list == 0 then utils.notify("No declared dependencies found", vim.log.levels.INFO); return end
  utils.pick(list, {
    prompt_title = " Declared Dependencies (" .. #list .. ") ",
    entry_maker = function(d)
      return {
        value = d,
        display = ("%s:%s%s  [%s]"):format(d.group, d.artifact, d.version and (":" .. d.version) or " (managed)", d.scope or "?"),
        ordinal = d.group .. " " .. d.artifact,
      }
    end,
  }, function(d)
    vim.ui.select({
      "Search Maven Central for " .. d.artifact,
      "Copy 'group:artifact:version'",
      "Find usages in project",
    }, { prompt = d.artifact .. ": " }, function(choice)
      if not choice then return end
      if choice:find("Maven Central") then
        -- open Maven Central search in the browser
        local url = "https://central.sonatype.com/search?q=" .. d.artifact
        vim.fn.system({ vim.fn.has("mac") == 1 and "open" or "xdg-open", url })
      elseif choice:find("Copy") then
        vim.fn.setreg("+", ("%s:%s%s"):format(d.group, d.artifact, d.version and (":" .. d.version) or ""))
        utils.notify("Copied coordinates")
      else
        vim.cmd("edit " .. (utils.is_maven_project(root) and (root .. "/pom.xml") or (root .. "/build.gradle")))
      end
    end)
  end)
end

function M.open()
  local root = root_of()
  if not root then utils.notify("No Spring project found", vim.log.levels.WARN); return end
  local list = M.declared(root)
  local dups = M.duplicates(list)
  local lines = {
    ("Dependencies — %s"):format(root),
    ("Declared: %d   Duplicate coords: %d"):format(#list, #dups),
    "",
  }
  if #dups > 0 then
    lines[#lines + 1] = "Duplicates:"
    for _, d in ipairs(dups) do
      lines[#lines + 1] = ("  %s:%s  versions: %s"):format(d.group, d.artifact, table.concat(vim.tbl_map(tostring, d.versions), ", "))
    end
    lines[#lines + 1] = ""
  end
  for _, d in ipairs(list) do
    lines[#lines + 1] = ("  %-40s %-40s %s"):format(d.group .. "", d.artifact, (d.version or "(managed)") .. " [" .. (d.scope or "") .. "]")
  end
  local buf, _ = ui.create_float_win({ width = 110, height = math.min(#lines + 4, 45), title = " Dependencies ", fullscreen = true })
  ui.set_lines(buf, lines)
  vim.keymap.set("n", "q", "<cmd>close<CR>", { buffer = buf, silent = true, nowait = true })
  vim.keymap.set("n", "o", function()
    vim.ui.select({ "Dependency tree", "Outdated dependencies", "Unused dependencies", "Declared dependencies" },
      { prompt = "Analyze: " }, function(c)
        if not c then return end
        if c:find("tree") then M.run_kind("tree")
        elseif c:find("Outdated") then M.run_kind("outdated")
        elseif c:find("Unused") then M.run_kind("unused")
        else M.pick_declared() end
      end)
  end, { buffer = buf, silent = true, nowait = true, desc = "Analyze dependencies" })
end

M._parse_pom = M.parse_pom
M._parse_gradle = M.parse_gradle

return M

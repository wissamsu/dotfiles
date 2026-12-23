-- Drools compile-on-save (USER CONFIG feature, not spring-tools.nvim).
--
-- On saving a *.drl file, find the project root (pom.xml / build.gradle*),
-- check the build file actually uses Drools/KIE, then compile the project
-- in the background with a loading notification. Errors are shown as a
-- notification + added to the quickfix list. Debounced per root so rapid
-- saves don't stack builds. Disable with: vim.g.drools_on_save = false
-- Override the command with: vim.g.drools_compile_cmd = { "mvn", "-q", "compile" }
local M = {}

local timers = {}
local running = {}

local function find_root(file)
  local dir = vim.fn.fnamemodify(file, ":h")
  for _ = 1, 25 do
    if vim.fn.filereadable(dir .. "/pom.xml") == 1
      or vim.fn.filereadable(dir .. "/build.gradle") == 1
      or vim.fn.filereadable(dir .. "/build.gradle.kts") == 1 then
      return dir
    end
    local parent = vim.fn.fnamemodify(dir, ":h")
    if parent == dir then return nil end
    dir = parent
  end
  return nil
end

local function build_file_uses_drools(root)
  for _, name in ipairs({ "pom.xml", "build.gradle", "build.gradle.kts" }) do
    local f = root .. "/" .. name
    if vim.fn.filereadable(f) == 1 then
      local ok, lines = pcall(vim.fn.readfile, f)
      if ok and lines then
        local text = table.concat(lines, "\n"):lower()
        if text:find("drools", 1, true) or text:find("kie", 1, true) then
          return true
        end
      end
    end
  end
  return false
end

local function compile_cmd(root)
  if vim.g.drools_compile_cmd and type(vim.g.drools_compile_cmd) == "table" then
    return vim.g.drools_compile_cmd
  end
  if vim.fn.filereadable(root .. "/pom.xml") == 1 then
    if vim.fn.executable("mvn") == 1 then return { "mvn", "-q", "-o", "compile" } end
    return nil
  end
  if vim.fn.executable("gradle") == 1 then return { "gradle", "-q", "compileJava" } end
  if vim.fn.executable("./gradlew") == 1 then return { "./gradlew", "-q", "compileJava" } end
  return nil
end

local function run_compile(root, file)
  if running[root] then return end
  local cmd = compile_cmd(root)
  if not cmd then
    vim.notify("[drools] no Maven/Gradle found to compile-check " .. vim.fn.fnamemodify(file, ":t"), vim.log.levels.WARN)
    return
  end
  running[root] = true
  vim.notify("[drools] compiling… (on save)", vim.log.levels.INFO)
  local out = {}
  local job = vim.fn.jobstart(cmd, {
    cwd = root,
    stdout_buffered = true,
    stderr_buffered = true,
    on_stdout = function(_, data) if data then for _, l in ipairs(data) do out[#out + 1] = l end end end,
    on_stderr = function(_, data) if data then for _, l in ipairs(data) do out[#out + 1] = l end end end,
    on_exit = function(_, code)
      vim.schedule(function()
        running[root] = nil
        if code == 0 then
          vim.notify("[drools] ✓ compiles", vim.log.levels.INFO)
        else
          local items = {}
          for _, l in ipairs(out) do
            -- Maven/Gradle drools errors usually contain file:line
            local f, ln, msg = l:match("^%s*(.-%.drl):(%d+):%s*(.*)$")
            if f and ln then
              items[#items + 1] = { filename = f, lnum = tonumber(ln), text = msg ~= "" and msg or l }
            else
              items[#items + 1] = { text = l }
            end
          end
          if #items > 0 then vim.fn.setqflist(items, "r") end
          vim.notify("[drools] ✗ compile failed (see quickfix :copen)", vim.log.levels.ERROR)
        end
      end)
    end,
  })
  if job <= 0 then running[root] = nil end
end

function M.check_file(file)
  local root = find_root(file)
  if not root then return end
  if not build_file_uses_drools(root) then return end
  if timers[root] then pcall(vim.fn.timer_stop, timers[root]) end
  timers[root] = vim.fn.timer_start(600, function()
    timers[root] = nil
    vim.schedule(function() run_compile(root, file) end)
  end)
end

function M.setup()
  if vim.g.drools_on_save == false then return end
  local grp = vim.api.nvim_create_augroup("DroolsOnSaveCompile", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = grp,
    pattern = { "*.drl" },
    desc = "Compile-check Drools rules on save (user config, not spring-tools)",
    callback = function(args)
      M.check_file(args and args.file or vim.fn.expand("<afile>:p"))
    end,
  })
end

return M

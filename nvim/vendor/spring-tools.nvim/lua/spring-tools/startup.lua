local utils = require("spring-tools.utils")
local config = require("spring-tools.config")
local project_mod = require("spring-tools.project")
local backend_mod = require("spring-tools.core.backend")
local live = require("spring-tools.actuator_live")

local M = {}

local function leaf_projects()
  local projs = {}
  local list = project_mod.is_multi_project()
    and project_mod.get_workspace_projects()
    or { project_mod.get_active_project() }
  for _, p in ipairs(list or {}) do
    if p and not p.is_virtual then projs[#projs + 1] = p end
  end
  -- Never start services from other workspaces (project cache is global):
  -- restrict to projects at/under the detected workspace root (= cwd).
  local ws = project_mod.workspace_root
  if ws and #projs > 1 then
    local inside = {}
    for _, p in ipairs(projs) do
      if p.root == ws or p.root:sub(1, #ws + 1) == ws .. "/" then inside[#inside + 1] = p end
    end
    if #inside > 0 then projs = inside end
  end
  local leaves = {}
  for _, a in ipairs(projs) do
    local ancestor = false
    for _, b in ipairs(projs) do
      if a.root ~= b.root and b.root:sub(1, #a.root + 1) == a.root .. "/" then ancestor = true end
    end
    if not ancestor then leaves[#leaves + 1] = a end
  end
  return leaves
end
M._leaf_projects = leaf_projects

local function rank(name)
  local n = tostring(name or ""):lower()
  if n:find("eureka", 1, true) then return 0 end
  if n:find("gateway", 1, true) then return 3 end
  return 1
end

--- Dependency-friendly order: discovery (eureka) first, gateway last,
--- everything else alphabetical in between. Pure.
function M.ordered(projects)
  local out = vim.deepcopy(projects or {})
  table.sort(out, function(a, b)
    local ra, rb = rank(a.name), rank(b.name)
    if ra ~= rb then return ra < rb end
    return tostring(a.name):lower() < tostring(b.name):lower()
  end)
  return out
end

--- Classify one health probe: "ready" = service is responding (actuator
--- answered, even DOWN/401/404 — the process is up), "wait" = not yet.
function M.classify(status, err)
  if status ~= nil then return "ready" end
  if tostring(err or ""):match("^HTTP %d+") then return "ready" end
  return "wait"
end

local function config_opts()
  local s = config.options.startup or {}
  return {
    timeout = tonumber(s.timeout_seconds) or 120,
    poll_ms = math.floor((tonumber(s.poll_seconds) or 2) * 1000),
  }
end

local function notify(msg, level)
  utils.notify("[start-all] " .. msg, level or vim.log.levels.INFO)
end

local function backend_for(proj)
  local ok, be = pcall(function()
    return project_mod.get_backend_for_project(proj, "spring_boot")
  end)
  if ok and be and be.can_run and be:can_run(proj) then return be end
  return nil
end

--- Probe once: cb(classify_result) where result is "ready"|"wait"
local function probe(root, cb)
  live.health(root, nil, function(status, details)
    -- live.health failure: cb(nil, err) lands in `details`.
    local err = status == nil and details or nil
    cb(M.classify(status, err))
  end)
end

--- Run `steps` (array) sequentially through a leaf workspace.
--- Each step: fn(next_step) where next_step(ok, err) continues or aborts.
local function run_chain(steps, idx, done)
  if idx > #steps then return done(true) end
  steps[idx](function(ok, err)
    if not ok then return done(false, err) end
    run_chain(steps, idx + 1, done)
  end)
end

--- Start every leaf service in dependency order, waiting until each one
--- responds before starting the next. Already-responding services are
--- skipped. Aborts the chain (already-started services keep running) if a
--- service exits during startup or exceeds the per-service timeout.
--- opts: { timeout=seconds, poll_ms=ms, roots=override list (tests) }
function M.start_all(opts)
  opts = opts or {}
  local o = config_opts()
  local timeout_s = opts.timeout or o.timeout
  local poll_ms = opts.poll_ms or o.poll_ms

  local projects = M.ordered(leaf_projects())
  local runnable = {}
  for _, p in ipairs(projects) do
    if opts.roots or backend_for(p) then runnable[#runnable + 1] = p end
  end
  if #runnable == 0 then
    notify("no runnable Spring Boot services found (open nvim at the workspace root)", vim.log.levels.WARN)
    return
  end

  local steps = {}
  for _, proj in ipairs(runnable) do
    steps[#steps + 1] = function(next_step)
      local name = proj.name
      local check = function(cb) probe(proj.root, cb) end

      local function wait_until_ready(started_at, exited_flag)
        local function attempt()
          if exited_flag and exited_flag.code ~= nil then
            return next_step(false, name .. " exited with code " .. tostring(exited_flag.code) .. " during startup")
          end
          check(function(result)
            if result == "ready" then
              local secs = math.floor((vim.uv.now() - started_at) / 1000)
              notify(name .. " responding (" .. secs .. "s)")
              return next_step(true)
            end
            if vim.uv.now() - started_at > timeout_s * 1000 then
              return next_step(false, name .. " did not respond within " .. timeout_s .. "s")
            end
            vim.defer_fn(attempt, poll_ms)
          end)
        end
        attempt()
      end

      -- Already responding (e.g. started by hand / Docker)? Skip starting.
      check(function(result)
        if result == "ready" then
          notify(name .. " already responding — skipping start")
          return next_step(true)
        end
        local be = backend_for(proj)
        local cmd = be and be:get_run_command(proj)
        if not cmd then
          return next_step(false, name .. ": no run command (not a Spring Boot project?)")
        end
        notify("starting " .. name .. " …")
        local exited = {}
        local job = backend_mod.ProcessManager:start(proj, cmd, proj.root, {
          on_stdout = function(line)
            pcall(function() backend_mod.ProcessManager:extract_port(proj, line) end)
          end,
          on_exit = function(code) exited.code = code end,
        }, true)
        if not job or job <= 0 then
          return next_step(false, name .. ": failed to launch " .. table.concat(cmd, " "))
        end
        wait_until_ready(vim.uv.now(), exited)
      end)
    end
  end

  notify("starting " .. #steps .. " service(s): " .. table.concat(vim.tbl_map(function(p) return p.name end, runnable), " → "))
  run_chain(steps, 1, function(ok, err)
    if ok then
      notify("all services responding ✔")
    else
      notify("aborted — " .. tostring(err) .. ". Already-started services keep running; fix and re-run :SpringStartAll", vim.log.levels.ERROR)
    end
    pcall(function() require("spring-tools.ui.sidebar").refresh() end)
  end)
end

return M

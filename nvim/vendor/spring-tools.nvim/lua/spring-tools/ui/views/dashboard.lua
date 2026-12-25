local config = require("spring-tools.config")
local project = require("spring-tools.project")
local backend = require("spring-tools.backends")
local state = require("spring-tools.core.state")
local sidebar = require("spring-tools.ui.sidebar")
local output = require("spring-tools.ui.output")
local utils = require("spring-tools.utils")
local build = require("spring-tools.build_completion")
local docker_files = require("spring-tools.docker_files")
local icons = require("spring-tools.ui.icons")
local sections = require("spring-tools.ui.sections").new("dashboard")

local M = {}

M.title = "Dashboard"

local poll_seconds -- assigned below; used by M.header

function M.header()
  local count = #state.get_projects()
  local ws = state.get_workspace_root()
  local title
  if ws and count > 1 then
    title = "Spring Tools \u{b7} " .. vim.fn.fnamemodify(ws, ":t") .. " \u{b7} " .. count .. " project" .. (count ~= 1 and "s" or "")
  else
    title = "Spring Tools \u{b7} " .. count .. " project" .. (count ~= 1 and "s" or "")
  end
  local lines = { { title, "SpringToolsHeader" } }
  -- Summary line from loaded project items (running/failed/stopped).
  local running, failed, stopped, seen = 0, 0, 0, 0
  for _, it in ipairs(M.items or {}) do
    if it.type == "project" then
      seen = seen + 1
      if it.status == "running" then running = running + 1
      elseif it.status == "failed" then failed = failed + 1
      else stopped = stopped + 1 end
    end
  end
  if seen > 0 then
    local segs = { { "  ", "SpringToolsDim" } }
    if running > 0 then segs[#segs + 1] = { "\u{25cf} " .. running .. " running   ", "SpringToolsRunning" } end
    if failed > 0 then segs[#segs + 1] = { "\u{25cf} " .. failed .. " failed   ", "SpringToolsError" } end
    segs[#segs + 1] = { stopped .. " stopped", "SpringToolsDim" }
    local secs = poll_seconds()
    if secs > 0 then segs[#segs + 1] = { "   \u{21bb} " .. tostring(secs) .. "s", "SpringToolsDim" } end
    lines[#lines + 1] = { segments = segs }
  end
  return lines
end

M.items = {}
M._auto_restart = {}
M._restart_timers = {}
M._last_restart = {}
M._auto_clean = {}

poll_seconds = function()
  local p = config.options.dashboard and config.options.dashboard.poll_seconds
  if type(p) == "number" then return p end
  return 1
end

local refresh_light, identity_pred -- assigned below (after reselect_where)

--- Auto-refresh while visible: dashboard.poll_seconds (default 1, 0 = off).
--- Lightweight: rebuilds items from already-detected projects (no
--- re-detect) and re-renders, preserving the cursor row. Stopped via
--- on_hide (sidebar switch/close), like Actuator/Eureka polling.
function M._stop_poll()
  if M._poll_timer then
    pcall(function() M._poll_timer:stop(); M._poll_timer:close() end)
    M._poll_timer = nil
  end
end

function M._start_poll()
  M._stop_poll()
  local secs = poll_seconds()
  if secs <= 0 then return end
  local timer = vim.uv.new_timer()
  if not timer then return end
  M._poll_timer = timer
  timer:start(math.floor(secs * 1000), math.floor(secs * 1000), function()
    vim.schedule(function()
      if sidebar.win and vim.api.nvim_win_is_valid(sidebar.win) and sidebar.view == "dashboard" then
        local cur = sidebar.items and sidebar.items[sidebar.selected]
        refresh_light(identity_pred(cur))
      end
    end)
  end)
end
M._poll_seconds = poll_seconds

function M:on_hide()
  M._stop_poll()
end

--- After a toggle+refresh, put the cursor back on the same row (refresh
--- otherwise re-selects the active project / first item).
local function reselect_where(pred)
  for i, it in ipairs(M.items) do
    if pred(it) then
      sidebar.selected = i
      break
    end
  end
  if sidebar.render then pcall(sidebar.render) end
end

local function item_root(it)
  return it and (it.project_root or (it.project and it.project.root))
end

identity_pred = function(it)
  if not it then return function() return false end end
  local t, root, file, key, label = it.type, item_root(it), it.compose_file, it.section_key, it.label
  return function(x)
    return x.type == t and item_root(x) == root and x.compose_file == file
      and x.section_key == key and (root ~= nil or file ~= nil or key ~= nil or x.label == label)
  end
end

--- Lightweight reload for toggles/poll: rebuild items from already-
--- detected projects (skip_detect avoids re-scanning every Java file),
--- sync sidebar.items, restore cursor by identity, render. This is the
--- fast path for Enter-expand; full detect runs on manual refresh/open.
refresh_light = function(pred)
  M:load_items({ skip_detect = true })
  sidebar.items = M.items
  sidebar.selected = math.max(1, math.min(sidebar.selected or 1, #M.items))
  if pred then
    reselect_where(pred)
  elseif sidebar.render then
    sidebar.render()
  end
end

--- Run a docker compose command for a file, streaming to the output panel.
local function run_compose_file(compose_file, cmd_str)
  local compose_root = vim.fn.fnamemodify(compose_file, ":h")
  if cmd_str:find("^up") then
    for _, p in ipairs(state.get_projects()) do
      if p.root == compose_root then
        project.set_active_project(p)
        break
      end
    end
  end
  local cmd = { "docker", "compose", "-f", compose_file }
  for _, part in ipairs(vim.split(cmd_str, "%s+")) do cmd[#cmd + 1] = part end
  output.show({ "Running: " .. table.concat(cmd, " ") }, "docker-compose")
  vim.fn.jobstart(cmd, {
    cwd = compose_root,
    on_stdout = function(_, data)
      if data then vim.schedule(function()
        for _, l in ipairs(data) do
          if l ~= "" then
            table.insert(output._stored_logs, l)
            if l:find("Started .+ in %d+") or l:find("Successfully built") then
              sidebar.refresh()
              vim.defer_fn(function() sidebar.refresh() end, 3000)
            end
          end
        end
        output.update_from_logs(output._stored_logs, "docker-compose")
      end) end
    end,
    on_stderr = function(_, data)
      if data then vim.schedule(function()
        for _, l in ipairs(data) do
          if l ~= "" then table.insert(output._stored_logs, l) end
        end
        output.update_from_logs(output._stored_logs, "docker-compose")
      end) end
    end,
    on_exit = function()
      vim.schedule(function()
        docker_files.invalidate()
        sidebar.refresh()
      end)
    end,
  })
end

function M:load_items(opts)
  -- sidebar.refresh(force) passes a boolean (R key); other views take
  -- load_items(force). Normalize: non-table opts means a full reload.
  if type(opts) ~= "table" then opts = {} end
  if not opts.skip_detect then
    state.set_projects(project.detect_projects(), project.workspace_root)
    docker_files.invalidate()
  end
  local projs = state.get_projects()
  local active = project.get_active_project()
  local ws = state.get_workspace_root()
  M.items = {}
  -- Column widths for aligned status text (project names / docker labels).
  M._name_pad, M._docker_label_pad = 0, 10
  for _, proj in ipairs(projs) do
    M._name_pad = math.max(M._name_pad, #tostring(proj.name))
    for _, cf in ipairs(docker_files.compose_files(proj.root)) do
      M._docker_label_pad = math.max(M._docker_label_pad, #vim.fn.fnamemodify(cf, ":t"))
    end
  end

  -- Restore persisted auto-restart toggles
  if utils.cache.data then
    for _, proj in ipairs(projs) do
      local ar_key = "auto_restart:" .. proj.root
      if utils.cache.data[ar_key] ~= nil then
        M._auto_restart[proj.root] = utils.cache.data[ar_key]
      end
      local cl_key = "auto_clean:" .. proj.root
      if utils.cache.data[cl_key] ~= nil then
        M._auto_clean[proj.root] = utils.cache.data[cl_key]
      end
    end
  end

  local function build_project_item(proj)
    local be = project.get_backend_for_project(proj)
    local status = be and be:get_status(proj) or "stopped"
    return {
      type = "project",
      project = proj,
      backend = be,
      status = status,
      is_active = active and proj.root == active.root,
    }
  end

  local first_leaf = true
  local function add_project_items(proj_list, indent)
    indent = indent or 0
    for _, proj in ipairs(proj_list) do
      local has_children = proj.children and #proj.children > 0
      if has_children then
        local sk = "parent:" .. proj.root
        -- Auto-expand workspace parents on first sight (once; user can
        -- still collapse with Enter and it stays collapsed afterwards).
        if sections.collapsed[sk] == nil then sections.collapsed[sk] = false end
        local is_collapsed = sections:is_collapsed(sk)
        local child_running = 0
        for _, child in ipairs(proj.children or {}) do
          local cbe = project.get_backend_for_project(child)
          if cbe and cbe:get_status(child) == "running" then child_running = child_running + 1 end
        end
        M.items[#M.items + 1] = { type = "parent_header", project = proj, label = proj.name, section_key = sk, collapsed = is_collapsed, indent = indent,
          svc_count = #(proj.children or {}), running_count = child_running }
        if not is_collapsed then
          add_project_items(proj.children, indent + 1)
          -- Parent/workspace compose files (any naming: docker-compose.*,
          -- compose.yaml, compose2.yaml, …), shown for virtual and real
          -- aggregator parents alike.
          for idx, p in ipairs(docker_files.compose_files(proj.root)) do
            local csk = "compose:" .. p
            local c_collapsed = sections:is_collapsed(csk)
            M.items[#M.items + 1] = {
              type = "docker", label = vim.fn.fnamemodify(p, ":t"),
              compose_file = p, project_root = proj.root,
              -- One separator for the whole root compose group, not per file.
              _blank_before = idx == 1 or nil,
              section_key = csk, collapsed = c_collapsed, indent = indent + 1,
              is_running = docker_files.running(p),
            }
            if not c_collapsed then
              M.items[#M.items + 1] = { type = "docker_cmd", label = "docker compose up -d",
                compose_file = p, project_root = proj.root, cmd_args = "up -d", indent = indent + 2 }
              M.items[#M.items + 1] = { type = "docker_cmd", label = "docker compose up -d --build",
                compose_file = p, project_root = proj.root, cmd_args = "up -d --build", indent = indent + 2 }
              M.items[#M.items + 1] = { type = "docker_cmd", label = "docker compose down",
                compose_file = p, project_root = proj.root, cmd_args = "down", indent = indent + 2 }
            end
          end
        end
      else
        local item = build_project_item(proj)
        item.indent = indent
        if not first_leaf then item._blank_before = true end
        first_leaf = false
        -- Docker rows for this service (every compose file + Dockerfile)
        -- are shown only when the service row is expanded (Enter / O).
        -- Services without Docker files keep the plain row (Enter = menu).
        local compose_list = docker_files.compose_files(proj.root)
        local df = docker_files.dockerfile(proj.root)
        local has_docker_rows = #compose_list > 0 or df ~= nil
        local sk = has_docker_rows and ("svc:" .. proj.root) or nil
        local collapsed = sk and sections:is_collapsed(sk) or false
        if sk then
          item.section_key = sk
          item.collapsed = collapsed
        end
        table.insert(M.items, item)
        if sk and not collapsed then
          M.items[#M.items + 1] = {
            type = "project_actions", label = "run / stop / logs…",
            project = proj, backend = item.backend, status = item.status,
            project_root = proj.root, indent = indent + 1,
          }
          for _, cf in ipairs(compose_list) do
            local csk = "compose:" .. cf
            local c_collapsed = sections:is_collapsed(csk)
            M.items[#M.items + 1] = {
              type = "docker", label = vim.fn.fnamemodify(cf, ":t"),
              compose_file = cf, project_root = proj.root,
              section_key = csk, collapsed = c_collapsed,
              indent = indent + 1, is_running = docker_files.running(cf),
            }
            if not c_collapsed then
              M.items[#M.items + 1] = { type = "docker_cmd", label = "docker compose up -d",
                compose_file = cf, project_root = proj.root, cmd_args = "up -d", indent = indent + 2 }
              M.items[#M.items + 1] = { type = "docker_cmd", label = "docker compose up -d --build",
                compose_file = cf, project_root = proj.root, cmd_args = "up -d --build", indent = indent + 2 }
              M.items[#M.items + 1] = { type = "docker_cmd", label = "docker compose down",
                compose_file = cf, project_root = proj.root, cmd_args = "down", indent = indent + 2 }
            end
          end
          if df then
            -- No image_built check here: `docker images` costs ~300ms cold
            -- and made expanding a service feel laggy.
            M.items[#M.items + 1] = {
              type = "dockerfile", label = "Dockerfile", dockerfile = df,
              project_root = proj.root, indent = indent + 1,
            }
          end
        end
      end
    end
  end

  if ws and #projs > 1 then
    local top_level = {}
    for _, proj in ipairs(projs) do
      if proj.is_top_level == nil or proj.is_top_level then table.insert(top_level, proj) end
    end
    add_project_items(top_level)
  else
    add_project_items(projs)
  end

  -- Run-all at the bottom: starts every leaf service in dependency
  -- order, waiting for each to respond (see :SpringStartAll).
  M.items[#M.items + 1] = { type = "start_all", label = "Run all microservices", _blank_before = true }
  -- Stop-all at the bottom: stops every leaf service and docker compose
  M.items[#M.items + 1] = { type = "stop_all", label = "Stop all microservices", _blank_before = true }

  if not M._poll_timer then M._start_poll() end
end

function M:render_item(item, selected)
  if item.type == "workspace" then
    local hl = selected and "SpringToolsSelected" or "SpringToolsSectionHeader"
    return { { "  \u{25be} " .. item.label, hl } }
  end
  if item.type == "parent_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local indent = string.rep("  ", item.indent or 0)
    local hl = selected and "SpringToolsSelected" or "SpringToolsParentHeader"
    local counts = item.svc_count
      and ("  (" .. tostring(item.svc_count) .. " services · " .. tostring(item.running_count or 0) .. " running)") or ""
    if selected then
      return { { indent .. icon .. "  " .. item.label .. counts, hl } }
    end
    return { { segments = {
      { indent .. icon .. "  " .. item.label, hl },
      { counts, "SpringToolsDim" },
    } } }
  end
  if item.type == "project_actions" then
    local indent = string.rep("  ", item.indent or 1)
    local hl = selected and "SpringToolsSelected" or "SpringToolsAccent"
    return { { indent .. "  \u{25b6} " .. (item.label or "run / stop / logs…"), hl } }
  end
  if item.type == "docker_cmd" then
    local indent = string.rep("  ", item.indent or 2)
    local hl = selected and "SpringToolsSelected" or "SpringToolsAccent"
    return { { indent .. "  \u{25b6} " .. (item.label or ""), hl } }
  end
  if item.type == "start_all" then
    local sel = selected and "SpringToolsSelected" or nil
    return { { segments = {
      { "  \u{25b6} ", sel or "SpringToolsAccent" },
      { item.label or "Run all microservices", sel or "SpringToolsAccent" },
      { "  (eureka \u{2192} services \u{2192} gateway)", sel or "SpringToolsDim" },
    } } }
  end
  if item.type == "stop_all" then
    local sel = selected and "SpringToolsSelected" or nil
    return { { segments = {
      { "  \u{25b6} ", sel or "SpringToolsAccent" },
      { item.label or "Stop all microservices", sel or "SpringToolsAccent" },
      { "  (stops docker compose + Spring Boot)", sel or "SpringToolsDim" },
    } } }
  end
  if item.type == "docker" or item.type == "dockerfile" then
    local indent = string.rep("  ", item.indent or 1)
    local is_dockerfile = item.type == "dockerfile"
    local is_running = is_dockerfile and item.is_built or item.is_running or false
    local dot = is_running and "\u{25cf}" or " "
    local dot_hl = is_running and "SpringToolsRunning" or "SpringToolsDashboardStatus"
    local fold_icon = item.section_key and (item.collapsed and "\u{25b8} " or "\u{25be} ") or "  "
    local label = item.label or "docker-compose"
    local label_padded = string.format("%-" .. tostring(M._docker_label_pad or #label) .. "s", label)
    local status_tag = is_dockerfile and (item.is_built == nil and "dockerfile" or (is_running and "built" or "no image"))
      or (is_running and "running" or "stopped")
    local status_hl = is_running and "SpringToolsRunning" or "SpringToolsDashboardStatus"
    if selected then
      return { { indent .. "  " .. fold_icon .. dot .. " " .. icons.misc.docker .. " " .. label_padded .. " " .. status_tag, "SpringToolsSelected" } }
    end
    return { {
      segments = {
        { indent .. "  " .. fold_icon .. dot .. " ", dot_hl },
        { icons.misc.docker .. " ", "SpringToolsAccent" },
        { label_padded .. " ", "SpringToolsDim" },
        { status_tag, status_hl },
      },
    } }
  end
  local proj = item.project
  local be = item.backend
  local status = item.status
  local proc = be and require("spring-tools.core.backend").ProcessManager.get(nil, proj)
  local is_running = status == "running"
  local is_failed = status == "failed"

  local dot, dot_hl
  if is_running then
    dot = "\u{25cf}"
    dot_hl = "SpringToolsRunning"
  elseif is_failed then
    dot = "\u{25cf}"
    dot_hl = "SpringToolsError"
  else
    dot = " "
    dot_hl = "SpringToolsDim"
  end

  local status_tag, status_hl
  if is_running then
    local parts = {}
    local port = (be and be.get_port and be:get_port(proj)) or ""
    local profile = (be and be.get_profile and be:get_profile(proj)) or ""
    local uptime = (be and be.get_uptime and be:get_uptime(proj)) or ""
    if port ~= "" then table.insert(parts, ":" .. port) end
    if profile ~= "" and profile ~= "default" then table.insert(parts, profile) end
    if uptime ~= "" then table.insert(parts, uptime) end
    table.insert(parts, "running")
    status_tag = table.concat(parts, " ")
    status_hl = "SpringToolsRunning"
  elseif is_failed then
    local code = proc and proc.exit_code or "?"
    status_tag = "failed" .. (code ~= "" and " exit " .. code or "")
    status_hl = "SpringToolsError"
  else
    status_tag = "stopped"
    status_hl = "SpringToolsDim"
  end

  local build_type = (proj.build_type or ""):len() > 0 and proj.build_type or nil
  local auto_restart = M._auto_restart[proj.root] and "\u{21bb} " or ""

  local indent = string.rep("  ", item.indent or 0)
  local active_mark = item.is_active and "\u{2605} " or "  "
  local fold_icon = item.section_key and (item.collapsed and "\u{25b8} " or "\u{25be} ") or "  "
  local name_padded = string.format("%-" .. tostring(M._name_pad or #proj.name) .. "s", proj.name)
  local proj_icon = proj.build_type == "docker" and icons.misc.docker or icons.misc.java
  -- Expanded service stands out from its child rows (project_actions /
  -- docker_cmd use SpringToolsAccent, docker rows are dim) so they are
  -- easy to attribute to it.
  local name_hl = (item.section_key and not item.collapsed) and "SpringToolsProjectHeader" or "SpringToolsDashboardProject"

  if selected then
    local line = indent .. fold_icon .. active_mark .. dot .. " " .. proj_icon .. " " .. name_padded .. " " .. auto_restart .. status_tag .. (build_type and " " .. build_type or "")
    return { { line, "SpringToolsSelected" } }
  end

  return { {
    segments = {
      { indent .. fold_icon .. active_mark .. dot .. " ", dot_hl },
      { proj_icon .. " ", "SpringToolsAccent" },
      { name_padded .. " ", name_hl },
      { " " .. auto_restart .. status_tag, status_hl },
      { build_type and " " .. build_type or "", build_type and "SpringToolsDashboardBuildType" or nil },
    },
  } }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item or item.type == "workspace" then return end
  if item.type == "start_all" then
    require("spring-tools.startup").start_all()
    return
  end
  if item.type == "stop_all" then
    require("spring-tools.startup").stop_all()
    return
  end
  if item.type == "parent_header" then
    local proot = item.project and item.project.root
    sections:toggle(item.section_key)
    refresh_light(function(it) return it.type == "parent_header" and it.project and it.project.root == proot end)
    return
  end
  -- Expandable service row (has Docker files): Enter toggles its
  -- compose/Dockerfile rows; the run menu lives on the first child row.
  if item.type == "project" and item.section_key then
    local proot = item.project and item.project.root
    sections:toggle(item.section_key)
    refresh_light(function(it) return it.type == "project" and it.project and it.project.root == proot end)
    return
  end
  if item.type == "dockerfile" then
    local df = item.dockerfile
    local proj_root = item.project_root
    local tag = docker_files.tag(proj_root)
    local spec = docker_files.build_command(proj_root, state.get_workspace_root())
    if not spec then
      utils.notify("No Dockerfile found for " .. tostring(proj_root), vim.log.levels.WARN)
      return
    end
    local function run_job(cmd_list, cwd, title, on_done)
      output.show({ "Running: " .. table.concat(cmd_list, " ") }, title)
      vim.fn.jobstart(cmd_list, {
        cwd = cwd,
        on_stdout = function(_, data)
          if data then vim.schedule(function()
            for _, l in ipairs(data) do if l ~= "" then table.insert(output._stored_logs, l) end end
            output.update_from_logs(output._stored_logs, title)
          end) end
        end,
        on_stderr = function(_, data)
          if data then vim.schedule(function()
            for _, l in ipairs(data) do if l ~= "" then table.insert(output._stored_logs, l) end end
            output.update_from_logs(output._stored_logs, title)
          end) end
        end,
        on_exit = function(_, code)
          vim.schedule(function()
            docker_files.invalidate()
            sidebar.refresh()
            if on_done then on_done(code) end
          end)
        end,
      })
    end
    local function run_image()
      local port
      pcall(function() port = require("spring-tools.ports").get_http_port(proj_root) end)
      local cmd = { "docker", "run", "--rm", "--name", tag }
      if port then cmd[#cmd + 1] = "-p"; cmd[#cmd + 1] = tostring(port) .. ":" .. tostring(port) end
      cmd[#cmd + 1] = tag
      run_job(cmd, proj_root, tag)
    end
    local menu = {
      { label = "  Build image (" .. table.concat(spec.cmd, " ") .. ")", action = function() run_job(spec.cmd, spec.cwd, tag) end },
      { label = "  Build & run", action = function()
        run_job(spec.cmd, spec.cwd, tag, function(code)
          if code == 0 then run_image()
          else utils.notify("Docker build failed (exit " .. tostring(code) .. ")", vim.log.levels.ERROR) end
        end)
      end },
      { label = "  Open Dockerfile", action = function() sidebar.open_in_main(df, 1) end },
    }
    M.show_actions(menu)
    return
  end
  if item.type == "docker_cmd" then
    run_compose_file(item.compose_file, item.cmd_args or "up -d")
    return
  end
  -- Compose row: Enter always toggles expand/collapse (to the `up` /
  -- `down` commands). Stopping is the explicit `docker compose down`
  -- row under them, never a side effect of Enter while running.
  if item.type == "docker" and item.section_key then
    local cf = item.compose_file
    sections:toggle(item.section_key)
    refresh_light(function(it) return it.type == "docker" and it.compose_file == cf end)
    return
  end
  if item.type == "docker" then
    local docker_menu = {}
    local st = require("spring-tools.core.state")
    local is_running = item.is_running or false

    local function run_compose(cmd)
      local full_cmd = "docker-compose -f " .. item.compose_file .. " " .. cmd
      local compose_root = vim.fn.fnamemodify(item.compose_file, ":h")
      if cmd:find("^up") then
        for _, p in ipairs(st.get_projects()) do
          if p.root == compose_root then
            project.set_active_project(p)
            break
          end
        end
      end
      output.show({ "Running: " .. full_cmd }, "docker-compose")
      local job_cmd
      if cmd:find("&&") or cmd:find("||") or cmd:find(";") then
        job_cmd = "sh"
      end
      local job_opts = {
        stdout_buffered = false,
        stderr_buffered = false,
        cwd = compose_root,
        on_stdout = function(_, data)
          if data then vim.schedule(function()
            for _, l in ipairs(data) do
              if #l > 0 then
                table.insert(output._stored_logs, l)
                if l:find("Started .+ in %d+") or l:find("Successfully built") then
                  sidebar.refresh()
                  -- Docker containers need time to start after build — check again
                  vim.defer_fn(function() sidebar.refresh() end, 3000)
                end
              end
            end
            output.update_from_logs(output._stored_logs, "docker-compose")
          end) end
        end,
        on_stderr = function(_, data)
          if data then vim.schedule(function()
            for _, l in ipairs(data) do
              if #l > 0 then
                table.insert(output._stored_logs, l)
              end
            end
            output.update_from_logs(output._stored_logs, "docker-compose")
          end) end
        end,
        on_exit = function()
          vim.schedule(function() sidebar.refresh() end)
        end,
      }
      if job_cmd then
        vim.fn.jobstart({ job_cmd, "-c", full_cmd }, job_opts)
      else
        vim.fn.jobstart(vim.split(full_cmd, " "), job_opts)
      end
    end

    if is_running then
      docker_menu[#docker_menu + 1] = { label = "  Stop (docker compose down)", action = function() run_compose("down"); sidebar.refresh() end }
      docker_menu[#docker_menu + 1] = { label = "  View logs", action = function() run_compose("logs --tail 100"); end }
      docker_menu[#docker_menu + 1] = { label = "  Restart", action = function() run_compose("down && docker-compose -f " .. item.compose_file .. " up --build --force-recreate") end }
    else
      for _, cmd in ipairs({ "up --build --force-recreate", "up -d --force-recreate", "down", "build", "logs -f", "ps", "restart", "pull" }) do
        docker_menu[#docker_menu + 1] = {
          label = "  docker-compose " .. cmd,
          action = function() run_compose(cmd) end,
        }
      end
    end
    docker_menu[#docker_menu + 1] = { label = "  Custom command...", action = function()
      M._show_command_input(st.get_projects()[1] or {}, "docker-compose ", function(input)
        if input == "" then return end
        output.show({ "Running: " .. input }, "docker-compose")
        vim.fn.jobstart(vim.split(input, " "), {
          cwd = compose_root,
          on_stdout = function(_, data)
            if data then vim.schedule(function()
              for _, l in ipairs(data) do if #l > 0 then output.append(l) end end
            end) end
          end,
          on_stderr = function(_, data)
            if data then vim.schedule(function()
              for _, l in ipairs(data) do if #l > 0 then output.append(l) end end
            end) end
          end,
        })
      end)
    end }
    M.show_actions(docker_menu)
    return
  end
  local proj = item.project
  local be = item.backend

  project.set_active_project(proj)

  local default_cmd = be and be:get_run_command(proj)
  local default_str = default_cmd and table.concat(default_cmd, " ") or nil
  local build_type = proj.build_type or "maven"
  if build_type == "maven" then
    build.fetch_dynamic_goals(proj.root)
  elseif build_type == "gradle" then
    build.fetch_gradle_tasks(proj.root)
  end
  local cache_key = "recent_cmds:" .. proj.root
  local recent = (utils.cache.data and utils.cache.data[cache_key]) or {}

  local function log_stdout(line)
    require("spring-tools.core.backend").ProcessManager:extract_port(proj, line)
    local logs = be:get_logs(proj)
    if #logs > 0 then
      vim.schedule(function() output.update_from_logs(logs, proj.name) end)
    end
  end

  local function log_exit(exit_code, ok_msg)
    vim.schedule(function()
      local log_lines = be:get_logs(proj)
      if #log_lines == 0 then log_lines = { "(no output captured)" } end
      local start = math.max(1, #log_lines - 100)
      local out = {}
      for i = start, #log_lines do table.insert(out, log_lines[i]) end
      local cause = M.extract_cause(out)
      table.insert(out, "")
      table.insert(out, exit_code == 0 and ok_msg or ok_msg .. " failed with code " .. exit_code)
      local final = {}
      for _, l in ipairs(cause) do table.insert(final, l) end
      if #cause > 0 then table.insert(final, '═' .. '═' .. '═' .. " Full output " .. '═' .. '═' .. '═') end
      for _, l in ipairs(out) do table.insert(final, l) end
      if output.win and vim.api.nvim_win_is_valid(output.win) then
        output.show(final, proj.name, { footer = true })
      end
      if exit_code ~= 0 and exit_code ~= 143 then
        utils.notify(proj.name .. " " .. ok_msg:lower() .. " (exit " .. exit_code .. ")", vim.log.levels.ERROR)
      end
      sidebar.refresh()
    end)
  end

  local function run_cmd(cmd, track)
    output.show({ "Starting " .. proj.name .. " with: " .. table.concat(cmd, " ") }, proj.name)
    local ok = require("spring-tools.core.backend").ProcessManager:start(proj, cmd, proj.root, {
      on_stdout = function(line) log_stdout(line) end,
      on_exit = function(exit_code) log_exit(exit_code, "Process exited cleanly") end,
    }, track)
    if not ok then
      utils.notify("Failed to start " .. proj.name, vim.log.levels.ERROR)
    else
      sidebar.refresh()
    end
  end

  local function save_and_run(input)
    if input == "" then return end
    if not default_str or input ~= default_str then
      recent[#recent + 1] = input
      if #recent > 10 then table.remove(recent, 1) end
      if not utils.cache.data then utils.cache.data = {} end
      utils.cache.data[cache_key] = recent
      utils.mark_dirty()
      utils.save_cache()
    end
    local cmd = vim.split(input, "%s+")
    -- Only track the default run command (spring-boot:run / bootRun) as a service.
    -- One-off commands like "mvn clean compile" should not mark the project as running.
    local track = (input == default_str)
    run_cmd(cmd, track)
  end

  local function do_restart()
    output.show({ "Restarting " .. proj.name .. "..." }, proj.name)
    require("spring-tools.core.backend").ProcessManager:restart(proj, {
      on_stdout = function(line) log_stdout(line) end,
      on_exit = function(exit_code) log_exit(exit_code, "Restarted successfully") end,
    })
  end

  local menu = {}

  local proj_compose = docker_files.first_compose(proj.root)
  local docker_compose = proj_compose or docker_files.first_compose(state.get_workspace_root())
  local has_dockerfile = docker_files.dockerfile(proj.root) ~= nil
  local has_docker = proj.build_type == "docker" or proj_compose ~= nil or has_dockerfile
  local docker_spec = has_dockerfile
    and docker_files.build_command(proj.root, state.get_workspace_root()) or nil

  if item.status ~= "running" then
    local run_items = {}
    if default_str then
      run_items[#run_items + 1] = { label = "  " .. default_str, action = function() save_and_run(default_str) end }
    end
    if #recent > 0 then
      local seen = {}
      for i = #recent, 1, -1 do
        local cmd = recent[i]
        if not seen[cmd] then
          seen[cmd] = true
          run_items[#run_items + 1] = { label = "  " .. cmd, action = function() M._run_or_delete(proj, cmd, save_and_run) end }
        end
      end
    end
    menu[#menu + 1] = { label = " Recent & default (" .. #run_items .. ")", submenu = run_items }

    local common_items = {}
    if build_type == "maven" then
      for _, cmd in ipairs({
        "mvn clean compile", "mvn test", "mvn package -DskipTests", "mvn clean install", "mvn verify", "mvn clean",
      }) do
        common_items[#common_items + 1] = { label = "  " .. cmd, action = function() save_and_run(cmd) end }
      end
      local plugin_goals = build.get_plugin_goals(proj.root)
      for _, goal in ipairs(plugin_goals) do
        if not goal:match(":$") then
          common_items[#common_items + 1] = { label = "  mvn " .. goal, action = function() save_and_run("mvn " .. goal) end }
        end
      end
    else
      for _, cmd in ipairs({
        "gradle build", "gradle test", "gradle clean build", "gradle bootRun", "gradle dependencies",
        "gradle clean", "gradle compileJava", "gradle check", "gradle assemble", "gradle bootJar",
        "gradle bootRun --debug", "gradle bootRun --args='--server.port=9090'",
      }) do
        common_items[#common_items + 1] = { label = "  " .. cmd, action = function() save_and_run(cmd) end }
      end
      local gradle_tasks = build.get_gradle_tasks(proj.root)
      for _, task in ipairs(gradle_tasks) do
        common_items[#common_items + 1] = { label = "  gradle " .. task, action = function() save_and_run("gradle " .. task) end }
      end
    end
    if has_docker then
      local docker_items = {}
      if has_dockerfile and docker_spec then
        local bcmd = docker_spec.cmd
        if docker_spec.cwd ~= proj.root then
          bcmd = { "docker", "build", "-f", docker_files.dockerfile(proj.root), "-t", docker_files.tag(proj.root), docker_spec.cwd }
        end
        local bstr = table.concat(bcmd, " ")
        docker_items[#docker_items + 1] = { label = "  " .. bstr, action = function() save_and_run(bstr) end }
      end
      if docker_compose then
        docker_items[#docker_items + 1] = { label = "  docker-compose up", action = function() save_and_run("docker-compose -f " .. docker_compose .. " up") end }
        docker_items[#docker_items + 1] = { label = "  docker-compose down", action = function() save_and_run("docker-compose -f " .. docker_compose .. " down") end }
      end
      docker_items[#docker_items + 1] = { label = "  docker ps", action = function() save_and_run("docker ps") end }
      docker_items[#docker_items + 1] = { label = "  docker logs " .. proj.name, action = function() save_and_run("docker logs -f " .. proj.name) end }
      menu[#menu + 1] = { label = " Docker (" .. #docker_items .. ")", submenu = docker_items }
    end
    menu[#menu + 1] = { label = " Common commands (" .. #common_items .. ")", submenu = common_items }
    menu[#menu + 1] = { label = "  Custom run...", action = function()
      M._show_command_input(proj, "", function(input)
        save_and_run(input)
      end)
    end }
  end

  if item.status == "failed" then
    menu[#menu + 1] = { label = "  View logs", action = function() M.show_logs(proj) end }
  end
  if item.status == "running" then
    if docker_compose then
      menu[#menu + 1] = { label = "  Stop (docker compose down)", action = function() save_and_run("docker-compose -f " .. docker_compose .. " down"); sidebar.refresh() end }
      menu[#menu + 1] = { label = "  View logs", action = function() save_and_run("docker-compose -f " .. docker_compose .. " logs --tail 50"); end }
      menu[#menu + 1] = { label = "  Restart", action = function() save_and_run("docker-compose -f " .. docker_compose .. " up --build"); end }
    else
      menu[#menu + 1] = { label = "  Stop", action = function() require("spring-tools.core.backend").ProcessManager:stop(proj); sidebar.refresh() end }
      menu[#menu + 1] = { label = "  View logs", action = function() M.show_logs(proj) end }
      menu[#menu + 1] = { label = "  Restart", action = do_restart }
    end
    if has_docker then
      local docker_items = {}
      docker_items[#docker_items + 1] = { label = "  docker ps", action = function() save_and_run("docker ps") end }
      docker_items[#docker_items + 1] = { label = "  docker logs " .. proj.name, action = function() save_and_run("docker logs -f " .. proj.name) end }
      if docker_compose then
        docker_items[#docker_items + 1] = { label = "  docker-compose logs", action = function() save_and_run("docker-compose -f " .. docker_compose .. " logs -f") end }
      end
      menu[#menu + 1] = { label = " Docker (" .. #docker_items .. ")", submenu = docker_items }
    end
    local ar_on = M._auto_restart[proj.root]
    menu[#menu + 1] = { label = (ar_on and "↻  Auto-restart: on" or "↻  Auto-restart: off"), action = function()
      M._auto_restart[proj.root] = not ar_on
      if not utils.cache.data then utils.cache.data = {} end
      utils.cache.data["auto_restart:" .. proj.root] = not ar_on
      utils.mark_dirty()
      sidebar.refresh()
    end }
    if ar_on then
      local cl_on = M._auto_clean[proj.root]
      menu[#menu + 1] = { label = (cl_on and "  Clean rebuild: on" or "  Clean rebuild: off"), action = function()
        M._auto_clean[proj.root] = not cl_on
        if not utils.cache.data then utils.cache.data = {} end
        utils.cache.data["auto_clean:" .. proj.root] = not cl_on
        utils.mark_dirty()
        sidebar.refresh()
      end }
    end
  end
  if item.status == "failed" then
    menu[#menu + 1] = { label = "  Restart", action = do_restart }
  end
  menu[#menu + 1] = { label = "  Open config", action = function() M._open_config_wrapped(proj, menu) end }

  M.show_actions(menu)
end

function M._open_config_wrapped(proj, back_menu)
  local files = {
    proj.root .. "/src/main/resources/application.properties",
    proj.root .. "/src/main/resources/application.yml",
    proj.root .. "/src/main/resources/application.yaml",
  }
  local found = {}
  for _, f in ipairs(files) do
    if vim.fn.filereadable(f) == 1 then table.insert(found, f) end
  end
  if #found == 0 then
    output.show({ "(no config files found)" }, "Config")
    M.show_actions(back_menu)
    return
  end
  vim.ui.select(found, { prompt = "Open config:" }, function(path)
    if not path then
      M.show_actions(back_menu)
      return
    end
    sidebar.open_in_main(path, 1)
  end)
end

function M._run_or_delete(proj, cmd, run_fn)
  local actions = {
    { label = "  Run", action = function() run_fn(cmd) end },
    { label = "  Delete from history", action = function()
      local cache_key = "recent_cmds:" .. proj.root
      local recent = utils.cache.data[cache_key]
      if recent then
        for i = #recent, 1, -1 do
          if recent[i] == cmd then table.remove(recent, i) end
        end
        utils.cache.data[cache_key] = recent
        utils.mark_dirty()
        utils.save_cache()
      end
      utils.notify("Deleted: " .. cmd)
    end },
  }
  vim.ui.select(actions, {
    prompt = cmd,
    format_item = function(a) return a.label end,
  }, function(choice)
    if choice and choice.action then choice.action() end
  end)
end

function M.show_actions(actions)
  local parent = nil
  local function show(items, on_back)
    vim.ui.select(items, {
      prompt = "Select action:",
      format_item = function(item) return item.label end,
    }, function(choice)
      if not choice then
        if on_back then show(on_back[1], on_back[2]) end
        return
      end
      if choice.submenu then
        show(choice.submenu, { items, on_back })
      elseif choice.action then
        choice.action()
      end
    end)
  end
  show(actions)
end

function M.auto_restart(file_path)
  if not config.options.auto_restart.enable then return end

  -- Skip test files
  if config.options.auto_restart.skip_tests ~= false then
    if file_path:find("/src/test/") or file_path:find("\\src\\test\\") then return end
  end

  local delay = config.options.auto_restart.delay or 500
  local cooldown = config.options.auto_restart.cooldown or 3000
  local proj = project.find_project_for_file(file_path)
  if not proj then return end
  if not M._auto_restart[proj.root] then return end

  -- Cooldown check
  if M._last_restart[proj.root] then
    if os.time() * 1000 - M._last_restart[proj.root] < cooldown then return end
  end

  local be = project.get_backend_for_project(proj)
  if not be then return end
  local proc = require("spring-tools.core.backend").ProcessManager.get(nil, proj)
  if not proc or proc.status ~= "running" then return end

  -- Cancel previous timer for this project
  if M._restart_timers[proj.root] then
    vim.fn.timer_stop(M._restart_timers[proj.root])
  end

  local changed_file = vim.fn.fnamemodify(file_path, ":t")

  M._restart_timers[proj.root] = vim.fn.timer_start(delay, function()
    M._restart_timers[proj.root] = nil
    vim.schedule(function()
      local output_was_open = output.win and vim.api.nvim_win_is_valid(output.win)
      if not output_was_open then output._suppress_open = true end
      utils.notify("Auto-restarting " .. proj.name .. "...", vim.log.levels.INFO)
      local restart_done = false
      local per_clean = M._auto_clean[proj.root]
      local do_clean = (per_clean ~= nil) and per_clean or config.options.auto_restart.clean

      local function do_restart()
        require("spring-tools.core.backend").ProcessManager:restart(proj, {
        on_stdout = function(line)
          require("spring-tools.core.backend").ProcessManager:extract_port(proj, line)
          local logs = be:get_logs(proj)
          if #logs > 0 then
            output.store_logs(logs)
            if output.win and vim.api.nvim_win_is_valid(output.win) then
              vim.schedule(function()
                output.update_from_logs(logs, proj.name)
              end)
            end
          end
          if not restart_done and line:find("Started .+ in %d+") then
            restart_done = true
            local started_time = line:match(" in ([%d.]+) seconds?")
            vim.schedule(function()
              local proc = require("spring-tools.core.backend").ProcessManager.get(nil, proj)
              local port_str = (proc and proc.port) and (":" .. proc.port) or ""
              M._last_restart[proj.root] = os.time() * 1000
              output._suppress_open = false
              if output.buf and vim.api.nvim_buf_is_valid(output.buf) then
                output.append("")
                output.append("✓  Auto-restarted — " .. proj.name .. " " .. port_str .. " · " .. (started_time and (started_time .. "s") or "ready") .. " · " .. changed_file)
              end
              sidebar.refresh()
            end)
          end
        end,
        on_exit = function(exit_code)
          vim.schedule(function()
            output._suppress_open = false
            if exit_code ~= 0 and exit_code ~= 143 then
              local log_lines = be:get_logs(proj)
              local start = math.max(1, #log_lines - 100)
              local out = {}
              for i = start, #log_lines do table.insert(out, log_lines[i]) end
              local cause = M.extract_cause(out)
              table.insert(out, "")
              table.insert(out, "Auto-restart failed with code " .. exit_code)
              local final = {}
              for _, l in ipairs(cause) do table.insert(final, l) end
              if #cause > 0 then table.insert(final, "═══ Full output ═══") end
              for _, l in ipairs(out) do table.insert(final, l) end
              if output.win and vim.api.nvim_win_is_valid(output.win) then
                output.show(final, proj.name .. " (exit " .. exit_code .. ")", { footer = true })
              end
              utils.notify(proj.name .. " auto-restart failed (exit " .. exit_code .. ")", vim.log.levels.ERROR)
            elseif exit_code == 0 then
              utils.notify(proj.name .. " auto-restarted successfully", vim.log.levels.INFO)
            end
            sidebar.refresh()
          end)
        end,
      })
      end

      if do_clean then
        local proc = require("spring-tools.core.backend").ProcessManager.get(nil, proj)
        if proc then require("spring-tools.core.backend").ProcessManager.stop(nil, proj) end
        local build_type = proj.build_type or "maven"
        local clean_cmd = build_type == "maven" and { "mvn", "clean" } or { "gradle", "clean" }
        vim.fn.jobstart(clean_cmd, {
          cwd = proj.root,
          on_exit = function()
            vim.schedule(function()
              do_restart()
            end)
          end,
        })
      else
        do_restart()
      end
    end)
  end)
end

function M._omni(findstart, base)
  local bufnr = vim.api.nvim_get_current_buf()
  local data = M._omni_data and M._omni_data[bufnr]
  if not data then return {} end

  if findstart == 1 then
    local line = vim.api.nvim_get_current_line()
    local col = vim.api.nvim_win_get_cursor(0)[2]
    local start = col
    while start > 0 and line:sub(start, start):match("[%w:_%-.@/]") do
      start = start - 1
    end
    if start == col then return col end
    return start
  end

  local results = {}
  local line = vim.api.nvim_get_current_line()
  local col = vim.api.nvim_win_get_cursor(0)[2]
  local before = line:sub(1, col)
  local words = vim.split(before, "%s+", { trimempty = true })
  local first = words[1] or ""

  if base:match("^-D") then
    local props = first:match("^gradle") and data.gprops or data.dprops
    for _, p in ipairs(props) do
      if p:lower():find(base:lower(), 1, true) then
        table.insert(results, p)
      end
    end
    return results
  end

  if base:find(":", 1, true) then
    for _, g in ipairs(data.goals) do
      if g:lower():find(base:lower(), 1, true) then
        table.insert(results, g)
      end
    end
    return results
  end

  if not first:match("^mv") and not first:match("^gradle") and not first:match("^docker") then
    for _, c in ipairs({ "mvn", "mvnw", "mvnDebug", "gradle", "gradlew", "docker", "docker-compose" }) do
      if c:lower():find(base:lower(), 1, true) then
        table.insert(results, c)
      end
    end
    for _, g in ipairs(data.goals) do
      if g:lower():find(base:lower(), 1, true) then
        table.insert(results, g)
      end
    end
    for _, p in ipairs(data.phases) do
      if p:lower():find(base:lower(), 1, true) then
        table.insert(results, p)
      end
    end
    return results
  end

  if first:match("^docker$") then
    for _, cmd in ipairs({ "build", "run", "ps", "logs", "exec", "stop", "start", "restart", "pull", "push", "images", "rm", "rmi", "network", "volume", "compose", "system", "inspect" }) do
      if cmd:lower():find(base:lower(), 1, true) then
        table.insert(results, cmd)
      end
    end
    return results
  end

  if first:match("^docker%-compose$") then
    for _, cmd in ipairs({ "up", "down", "build", "logs", "ps", "restart", "pull", "exec", "run", "start", "stop", "config", "top" }) do
      if cmd:lower():find(base:lower(), 1, true) then
        table.insert(results, cmd)
      end
    end
    return results
  end

  if first:match("^mv") then
    for _, p in ipairs(data.phases) do
      if p:lower():find(base:lower(), 1, true) then
        table.insert(results, p)
      end
    end
    for _, g in ipairs(data.goals) do
      if g:lower():find(base:lower(), 1, true) then
        table.insert(results, g)
      end
    end
    return results
  end

  if first:match("^gradle") then
    for _, t in ipairs(data.gtasks) do
      if t:lower():find(base:lower(), 1, true) then
        table.insert(results, t)
      end
    end
    return results
  end

  return results
end

function M._show_command_input(proj, default_text, on_submit)
  local km_input = config.options.command_input.keymaps
  local width = math.min(80, vim.o.columns - 4)
  local height = 1
  local pos = config.options.command_input and config.options.command_input.position or "center"
  local row
  if pos == "top" then
    row = 1
  elseif pos == "bottom" then
    row = vim.o.lines - 4
  else
    row = math.floor((vim.o.lines - 3) / 2)
  end
  local col = math.floor((vim.o.columns - width) / 2)

  local buf = vim.api.nvim_create_buf(false, true)
  local saved_buftype = vim.bo[buf].buftype
  local saved_complete = vim.bo[buf].complete
  local saved_omnifunc = vim.bo[buf].omnifunc
  vim.bo[buf].buftype = "prompt"
  pcall(vim.fn.prompt_setprompt, buf, "")
  vim.bo[buf].complete = ""
  vim.b[buf].cmp_enabled = false
  vim.b[buf].cmp_disable = true
  vim.b[buf].blink_cmp_disable = true

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    width = width,
    height = height,
    row = row,
    col = col,
    style = "minimal",
    border = "rounded",
    title = " Run command ",
    title_pos = "center",
  })
  vim.wo[win].winfixbuf = true

  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { default_text })

  local closing = false

  local function cleanup()
    closing = true
    pcall(vim.api.nvim_win_close, win, true)
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end

  local plugin_goals = build.get_plugin_goals(proj.root)

  M._omni_data = M._omni_data or {}
  M._omni_data[buf] = { goals = plugin_goals, phases = build.phases, dprops = build.d_properties, gprops = build.gradle_d_properties, gtasks = build.gradle_tasks,
    saved_complete = saved_complete, saved_omnifunc = saved_omnifunc, saved_buftype = saved_buftype }

  vim.bo[buf].omnifunc = "SpringToolsOmni"
  if not M._omni_reg then
    M._omni_reg = true
    pcall(vim.cmd, [[
      function! SpringToolsOmni(findstart, base)
        return luaeval("require('spring-tools.ui.views.dashboard')._omni(_A[1], _A[2])", [a:findstart, a:base])
      endfunction
    ]])
  end

  local function restore_buf()
    local d = M._omni_data[buf]
    if d then
      pcall(function() vim.bo[buf].buftype = d.saved_buftype end)
      pcall(function() vim.bo[buf].complete = d.saved_complete end)
      pcall(function() vim.bo[buf].omnifunc = d.saved_omnifunc end)
      vim.b[buf].cmp_enabled = nil
      vim.b[buf].cmp_disable = nil
      vim.b[buf].blink_cmp_disable = nil
    end
    M._omni_data[buf] = nil
  end

  vim.api.nvim_create_autocmd("BufDelete", {
    buffer = buf,
    once = true,
    callback = restore_buf,
  })

  vim.keymap.set("i", "<CR>", function()
    if vim.fn.pumvisible() == 1 then
      local info = vim.fn.complete_info()
      local items = info and info.items or {}
      local selected = info and info.selected or 0
      if selected >= 0 and selected < #items then
        local word = items[selected + 1].word
        if word then
          local line = vim.api.nvim_get_current_line()
          local col = vim.api.nvim_win_get_cursor(0)[2]
          local start = col
          while start > 0 and line:sub(start, start):match("[%w:_%-.@/]") do
            start = start - 1
          end
          local new_line = line:sub(1, start) .. word
          vim.api.nvim_buf_set_lines(buf, 0, -1, false, { new_line })
          vim.api.nvim_win_set_cursor(win, { 1, start + #word })
        end
      end
    end
    local text = vim.api.nvim_get_current_line()
    cleanup()
    on_submit(text)
  end, { buffer = buf, silent = true })

  vim.keymap.set("i", km_input.complete, function()
    if vim.fn.pumvisible() == 1 then
      vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<C-n>", true, false, true), "n")
    else
      vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<C-x><C-o>", true, false, true), "n")
    end
  end, { buffer = buf, silent = true })

  vim.keymap.set("i", km_input.trigger, function()
    vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<C-x><C-o>", true, false, true), "n")
  end, { buffer = buf, silent = true })

  vim.keymap.set("i", km_input.popup_next, function()
    if vim.fn.pumvisible() == 1 then
      vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<C-n>", true, false, true), "n")
    end
  end, { buffer = buf, silent = true })

  vim.keymap.set("i", km_input.popup_prev, function()
    if vim.fn.pumvisible() == 1 then
      vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<C-p>", true, false, true), "n")
    end
  end, { buffer = buf, silent = true })

  vim.keymap.set("n", km_input.close, cleanup, { buffer = buf, silent = true })
  vim.keymap.set("n", km_input.close_alt, cleanup, { buffer = buf, silent = true })
  vim.keymap.set("n", "<CR>", function()
    local text = vim.api.nvim_get_current_line()
    cleanup()
    on_submit(text)
  end, { buffer = buf, silent = true })
  -- <C-w> intentionally left unmapped to preserve i_<C-w> word-delete in prompt buffers
  vim.keymap.set("n", "<C-h>", "<Nop>", { buffer = buf })
  vim.keymap.set("n", "<C-j>", "<Nop>", { buffer = buf })
  vim.keymap.set("n", "<C-k>", "<Nop>", { buffer = buf })
  vim.keymap.set("n", "<C-l>", "<Nop>", { buffer = buf })

  vim.api.nvim_create_autocmd("BufLeave", {
    buffer = buf,
    callback = function()
      if closing then return end
      vim.schedule(function()
        pcall(vim.api.nvim_win_close, win, true)
        pcall(vim.api.nvim_buf_delete, buf, { force = true })
      end)
    end,
  })

  vim.api.nvim_create_autocmd("TextChangedI", {
    buffer = buf,
    callback = function()
      if vim.fn.pumvisible() == 1 then return end
      local col = vim.api.nvim_win_get_cursor(0)[2]
      if col < 1 then return end
      local line = vim.api.nvim_get_current_line()
      local char = line:sub(col, col)
      if not char:match("[%w:_%-.@/]") then return end
      vim.schedule(function()
        if vim.fn.mode() ~= "i" then return end
        vim.fn.feedkeys(vim.api.nvim_replace_termcodes("<C-x><C-o>", true, false, true), "n")
      end)
    end,
  })

  vim.bo[buf].filetype = "springtools-cmd-input"

  vim.cmd("startinsert!")
  local cursor_col = #default_text < width - 2 and #default_text or 0
  vim.api.nvim_win_set_cursor(win, { 1, cursor_col })
end

function M:on_remove(idx)
  local item = M.items[idx]
  if not item then
    utils.notify("No item selected", vim.log.levels.WARN)
    return
  end
  if item.type == "docker" then
    utils.notify("Cannot remove docker-compose entry — it belongs to the parent project", vim.log.levels.WARN)
    return
  end
  local proj = item.project
  if not proj then
    utils.notify("Cannot remove this item", vim.log.levels.WARN)
    return
  end
  local was_active = item.is_active
  -- If deleting a parent, remove children first
  local to_remove = { proj.root }
  if proj.children then
    for _, child in ipairs(proj.children) do
      to_remove[#to_remove + 1] = child.root
    end
  end
  local all_ok = true
  for _, root in ipairs(to_remove) do
    if not project.remove_project(root) then all_ok = false end
  end
  -- Prune orphaned virtual parents (empty after children were removed)
  for _, p in ipairs(state.get_projects()) do
    if p.is_virtual then
      local has_children = false
      for _, c in ipairs(state.get_projects()) do
        if c.root ~= p.root and c.root:find(p.root .. "/", 1, true) == 1 then
          has_children = true
          break
        end
      end
      if not has_children then project.remove_project(p.root) end
    end
  end
  if not all_ok then
    utils.notify("Some projects could not be removed from cache", vim.log.levels.WARN)
  end
  if was_active then
    project.set_active_project(nil)
  end
  sidebar.refresh()
end

function M.extract_cause(logs)
  local causes = {}
  for _, line in ipairs(logs) do
    local cause = line:match("Caused by: (.+)")
    if cause then
      table.insert(causes, cause)
    end
  end
  if #causes > 0 then
    local summary = { "", "═══ Root cause ═══" }
    for _, c in ipairs(causes) do
      table.insert(summary, "  " .. c)
    end
    table.insert(summary, "")
    return summary
  end
  return {}
end

function M.show_logs(proj)
  -- For docker projects, stream docker compose logs
  local proj_compose = docker_files.first_compose(proj.root)
  if proj.build_type == "docker" or proj_compose then
    output.show({ "Fetching docker compose logs..." }, proj.name)
    local compose_file = proj_compose
    local cmd = "docker-compose -f " .. vim.fn.shellescape(compose_file) .. " logs --tail 50"
    vim.fn.jobstart({ "sh", "-c", cmd }, {
      stdout_buffered = true,
      on_stdout = function(_, data)
        vim.schedule(function()
          output.show(data or { "No logs" }, proj.name, { footer = true })
        end)
      end,
    })
    return
  end
  local be = project.get_backend_for_project(proj)
  local logs = (be and be.get_logs and be:get_logs(proj)) or {}
  if #logs == 0 then
    output.show({ "(no logs captured)" }, proj.name)
    return
  end
  local start = math.max(1, #logs - 100)
  local recent = {}
  for i = start, #logs do table.insert(recent, logs[i]) end
  local cause = M.extract_cause(logs)
  local final = {}
  for _, l in ipairs(cause) do table.insert(final, l) end
  if #cause > 0 then table.insert(final, "═══ Full output ═══") end
  for _, l in ipairs(recent) do table.insert(final, l) end
  local proc = be and require("spring-tools.core.backend").ProcessManager.get(nil, proj)
  local title = proc and proc.status == "failed" and (proj.name .. " (exit " .. (proc.exit_code or "?") .. ")") or proj.name
  output.show(final, title, { footer = true })
end

function M.open_config(proj)
  local files = {
    proj.root .. "/src/main/resources/application.properties",
    proj.root .. "/src/main/resources/application.yml",
    proj.root .. "/src/main/resources/application.yaml",
  }
  local found = {}
  for _, f in ipairs(files) do
    if vim.fn.filereadable(f) == 1 then table.insert(found, f) end
  end
  if #found == 0 then
    output.show({ "(no config files found)" }, "Config")
    return
  end
  vim.ui.select(found, { prompt = "Open config:" }, function(path)
    if path then sidebar.open_in_main(path) end
  end)
end

function M:fold_all(open)
  if open then
    sections._expand_all = true
    sidebar.refresh()
    sections._expand_all = false
  else
    sections:collapse_all()
    sidebar.refresh()
  end
end

return M

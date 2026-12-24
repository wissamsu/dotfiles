local endpoints_mod = require("spring-tools.endpoints")
local actuator_mod = require("spring-tools.actuator")
local sidebar = require("spring-tools.ui.sidebar")
local utils = require("spring-tools.utils")
local project = require("spring-tools.project")
local config = require("spring-tools.config")
local sections = require("spring-tools.ui.sections").new("endpoints")
local http = require("spring-tools.http_client")

local M = {}

M.title = "Endpoints"

M.items = {}

local function scan_dir()
  local proj = project.get_active_project()
  return proj and proj.root or vim.fn.getcwd()
end

local method_colors = {
  GET = "SpringToolsGet",
  POST = "SpringToolsPost",
  PUT = "SpringToolsPut",
  PATCH = "SpringToolsPatch",
  DELETE = "SpringToolsDelete",
}

local method_order = { "GET", "POST", "PUT", "DELETE", "PATCH" }

local grpc_method_order = { UNARY = 1, SERVER_STREAM = 2, CLIENT_STREAM = 3, BIDI_STREAM = 4 }
local graphql_operation_order = { "QUERY", "MUTATION", "SUBSCRIPTION", "SCHEMA", "DATA" }

local grpc_colors = {
  UNARY = "SpringToolsGrpc",
  SERVER_STREAM = "SpringToolsGrpcStream",
  CLIENT_STREAM = "SpringToolsGrpcStream",
  BIDI_STREAM = "SpringToolsGrpcStream",
}

local graphql_colors = {
  QUERY = "SpringToolsGraphqlQuery",
  MUTATION = "SpringToolsGraphqlMutation",
  SUBSCRIPTION = "SpringToolsGraphqlSubscription",
  SCHEMA = "SpringToolsGraphqlSchema",
  DATA = "SpringToolsGraphqlSchema",
}

local function append_grpc_items(items, list, suffix)
  suffix = suffix or ""
  local section_key = "grpc" .. suffix
  local collapsed = sections:is_collapsed(section_key)
  items[#items + 1] = {
    type = "section_header",
    section_key = section_key,
    label = "gRPC Endpoints  (" .. #list .. ")",
    collapsed = collapsed,
  }
  if collapsed then return end

  local groups, order = {}, {}
  for _, ep in ipairs(list) do
    local service = ep.full_service or ep.service or "gRPC"
    if not groups[service] then
      groups[service] = {}
      order[#order + 1] = service
    end
    table.insert(groups[service], ep)
  end
  table.sort(order)

  for _, service in ipairs(order) do
    local group = groups[service]
    table.sort(group, function(a, b)
      local oa, ob = grpc_method_order[a.method] or 99, grpc_method_order[b.method] or 99
      if oa ~= ob then return oa < ob end
      return (a.rpc or "") < (b.rpc or "")
    end)
    local group_key = "grpc:" .. service .. suffix
    local group_collapsed = sections:is_collapsed(group_key)
    items[#items + 1] = {
      type = "header",
      group = service,
      section_key = group_key,
      label = service .. "  (" .. #group .. ")",
      collapsed = group_collapsed,
    }
    if not group_collapsed then
      for _, ep in ipairs(group) do
        items[#items + 1] = {
          type = "grpc_endpoint",
          endpoint = ep,
          service = service,
          method = ep.method,
          path = ep.path,
        }
      end
    end
  end
end

local function append_graphql_items(items, list, suffix)
  suffix = suffix or ""
  local section_key = "graphql" .. suffix
  local collapsed = sections:is_collapsed(section_key)
  items[#items + 1] = {
    type = "section_header",
    section_key = section_key,
    label = "GraphQL Endpoints  (" .. #list .. ")",
    collapsed = collapsed,
  }
  if collapsed then return end

  local groups, counts = {}, {}
  for _, ep in ipairs(list) do
    local operation = ep.operation or "QUERY"
    groups[operation] = groups[operation] or {}
    counts[operation] = (counts[operation] or 0) + 1
    table.insert(groups[operation], ep)
  end

  for _, operation in ipairs(graphql_operation_order) do
    if counts[operation] and counts[operation] > 0 then
      table.sort(groups[operation], function(a, b)
        return (a.name or "") < (b.name or "")
      end)
      local group_key = "graphql:" .. operation .. suffix
      local group_collapsed = sections:is_collapsed(group_key)
      items[#items + 1] = {
        type = "header",
        group = operation,
        section_key = group_key,
        label = operation .. "  (" .. counts[operation] .. ")",
        collapsed = group_collapsed,
      }
      if not group_collapsed then
        for _, ep in ipairs(groups[operation]) do
          items[#items + 1] = {
            type = "graphql_endpoint",
            endpoint = ep,
            operation = operation,
            name = ep.name,
          }
        end
      end
    end
  end
end

local function run_actions(prompt, actions)
  local labels = vim.tbl_map(function(a) return a.label end, actions)
  local map = {}
  for _, a in ipairs(actions) do map[a.label] = a.fn end
  vim.ui.select(labels, { prompt = prompt }, function(choice)
    if choice and map[choice] then map[choice]() end
  end)
end

function M.header()
  local total = 0
  if project.is_multi_project() then
    local n = 0
    for _, data in pairs(M._project_data or {}) do
      total = total + #data.rest + #(data.grpc or {}) + #(data.graphql or {})
      n = n + 1
    end
    for _, g in ipairs(actuator_mod.endpoints) do
      total = total + #g.endpoints * n
    end
  else
    if not project.get_active_project() then
      endpoints_mod.endpoints = {}
      endpoints_mod.grpc_endpoints = {}
      endpoints_mod.graphql_endpoints = {}
      return { { "Endpoints (0)", "SpringToolsHeader" } }
    end
    total = (endpoints_mod.endpoints and #endpoints_mod.endpoints or 0)
        + (endpoints_mod.grpc_endpoints and #endpoints_mod.grpc_endpoints or 0)
        + (endpoints_mod.graphql_endpoints and #endpoints_mod.graphql_endpoints or 0)
    for _, g in ipairs(actuator_mod.endpoints) do
      total = total + #g.endpoints
    end
  end
  total = total + #(endpoints_mod.runtime_endpoints or {}) + #(endpoints_mod.runtime_grpc or {}) + #(endpoints_mod.runtime_graphql or {})
  return { { "Endpoints (" .. total .. ")", "SpringToolsHeader" } }
end

local function show_details(ep, project_root)
  local d = ep.details or {}
  local lines = {
    ep.method .. " " .. ep.path,
    "",
  }
  if ep.class_name then lines[#lines + 1] = "Handler: " .. ep.class_name .. (ep.method_name and ("#" .. ep.method_name) or "") end
  if ep.handler then lines[#lines + 1] = "Handler: " .. ep.handler end
  if ep.details_text then lines[#lines + 1] = "Predicate: " .. ep.details_text end
  if ep.source then lines[#lines + 1] = "Source: " .. ep.source end
  if ep.file then lines[#lines + 1] = "File: " .. ep.file .. ":" .. (ep.line or 1) end
  if d.request_body then lines[#lines + 1] = "Request body: " .. d.request_body end
  if d.consumes and #d.consumes > 0 then lines[#lines + 1] = "Consumes: " .. table.concat(d.consumes, ", ") end
  if d.produces and #d.produces > 0 then lines[#lines + 1] = "Produces: " .. table.concat(d.produces, ", ") end
  if d.roles and #d.roles > 0 then lines[#lines + 1] = "Security: " .. table.concat(d.roles, ", ") end
  if d.params and #d.params > 0 then
    lines[#lines + 1] = ""
    lines[#lines + 1] = "Parameters:"
    for _, p in ipairs(d.params) do
      local ann = (#p.annotations > 0) and (" @" .. table.concat(p.annotations, " @")) or ""
      lines[#lines + 1] = "  " .. (p.type or "?") .. " " .. (p.name or "?") .. ann
    end
    -- sample JSON body preview
    local body = require("spring-tools.samples").endpoint_body(project_root or scan_dir(), ep)
    if body then
      lines[#lines + 1] = ""
      lines[#lines + 1] = "Sample request body:"
      for line in body:gmatch("[^\n]+") do lines[#lines + 1] = "  " .. line end
    end
  end
  local ui = require("spring-tools.ui")
  local buf, win = ui.create_float_win({ width = 80, height = math.min(#lines + 4, 40), title = " Endpoint Details " })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  vim.keymap.set("n", "q", function() pcall(vim.api.nvim_win_close, win, true) end, { buffer = buf, silent = true })
  vim.keymap.set("n", "<Esc>", function() pcall(vim.api.nvim_win_close, win, true) end, { buffer = buf, silent = true })
end

local function append_runtime_rest(items, list, suffix, project_root)
  if not list or #list == 0 then return end
  local section_key = "runtime-rest" .. (suffix or "")
  local collapsed = sections:is_collapsed(section_key)
  items[#items + 1] = { type = "section_header", section_key = section_key, label = "Live Actuator Mappings  (" .. #list .. ")", collapsed = collapsed }
  if collapsed then return end
  local groups = {}
  for _, ep in ipairs(list) do
    ep.method = ep.method or "ANY"
    groups[ep.method] = groups[ep.method] or {}
    groups[ep.method][#groups[ep.method] + 1] = ep
  end
  for _, method in ipairs(method_order) do
    if groups[method] then
      local gk = "runtime-rest:" .. method .. (suffix or "")
      local gc = sections:is_collapsed(gk)
      items[#items + 1] = { type = "header", method = method, section_key = gk, label = method .. "  (" .. #groups[method] .. ")", collapsed = gc }
      if not gc then
        for _, ep in ipairs(groups[method]) do
          items[#items + 1] = { type = "endpoint", endpoint = ep, project_root = project_root }
        end
      end
    end
  end
  -- ANY leftovers
  if groups["ANY"] then
    local gk = "runtime-rest:ANY" .. (suffix or "")
    local gc = sections:is_collapsed(gk)
    items[#items + 1] = { type = "header", method = "ANY", section_key = gk, label = "ANY  (" .. #groups["ANY"] .. ")", collapsed = gc }
    if not gc then
      for _, ep in ipairs(groups["ANY"]) do items[#items + 1] = { type = "endpoint", endpoint = ep, project_root = project_root } end
    end
  end
end

local function build_single_items()
  table.sort(endpoints_mod.endpoints, function(a, b)
    local oa, ob = method_order[a.method] or 99, method_order[b.method] or 99
    if oa ~= ob then return oa < ob end
    return a.path < b.path
  end)

  local counts = {}
  for _, ep in ipairs(endpoints_mod.endpoints) do
    counts[ep.method] = (counts[ep.method] or 0) + 1
  end

  M.items = {}
  local rest_collapsed = sections:is_collapsed("rest")
  M.items[#M.items + 1] = { type = "section_header", section_key = "rest", label = "REST Endpoints  (" .. (#endpoints_mod.endpoints) .. ")", collapsed = rest_collapsed }
  if not rest_collapsed then
    for _, method in ipairs(method_order) do
      if counts[method] and counts[method] > 0 then
        local is_collapsed = sections:is_collapsed(method)
        M.items[#M.items + 1] = { type = "header", method = method, label = method .. "  (" .. counts[method] .. ")", collapsed = is_collapsed }
        if not is_collapsed then
          for _, ep in ipairs(endpoints_mod.endpoints) do
            if ep.method == method then
              M.items[#M.items + 1] = { type = "endpoint", endpoint = ep }
            end
          end
        end
      end
    end
  end

  append_grpc_items(M.items, endpoints_mod.grpc_endpoints or {}, "")
  append_graphql_items(M.items, endpoints_mod.graphql_endpoints or {}, "")

  append_runtime_rest(M.items, endpoints_mod.runtime_endpoints, "", scan_dir())
  if #(endpoints_mod.runtime_grpc or {}) > 0 then append_grpc_items(M.items, endpoints_mod.runtime_grpc, ":runtime-grpc") end
  if #(endpoints_mod.runtime_graphql or {}) > 0 then append_graphql_items(M.items, endpoints_mod.runtime_graphql, ":runtime-graphql") end

  local act_collapsed = sections:is_collapsed("actuator")
  M.items[#M.items + 1] = { type = "section_header", section_key = "actuator", label = "Actuator Endpoints  (" .. #actuator_mod.endpoints .. ")", collapsed = act_collapsed }
  if not act_collapsed then
    for _, g in ipairs(actuator_mod.endpoints) do
      local is_collapsed = sections:is_collapsed(g.group)
      M.items[#M.items + 1] = { type = "header", group = g.group, label = g.group .. "  (" .. #g.endpoints .. ")", collapsed = is_collapsed }
      if not is_collapsed then
        for _, ep in ipairs(g.endpoints) do
          M.items[#M.items + 1] = { type = "actuator_endpoint", path = ep.path, method = ep.method, description = ep.description, group = g.group }
        end
      end
    end
  end
end

-- result is the per-root snapshot delivered by scan_endpoints_async;
-- prefer it over the module globals, which another root's scan may
-- have overwritten by the time this runs (that produced empty/wrong
-- per-project sections that flickered in as scans completed).
local function scan_project_data(proj, result)
  if proj.is_virtual then
    return { name = proj.name, rest = {}, grpc = {}, graphql = {} }
  end
  local src_rest = (result and result.rest) or endpoints_mod.endpoints
  local rest = vim.deepcopy(src_rest)
  table.sort(rest, function(a, b)
    local oa, ob = method_order[a.method] or 99, method_order[b.method] or 99
    if oa ~= ob then return oa < ob end
    return a.path < b.path
  end)
  return {
    name = proj.name,
    rest = rest,
    grpc = vim.deepcopy((result and result.grpc) or endpoints_mod.grpc_endpoints or {}),
    graphql = vim.deepcopy((result and result.graphql) or endpoints_mod.graphql_endpoints or {}),
  }
end

local function build_multi_items(projs)
  M.items = {}
  -- _project_data is prefilled asynchronously by load_items (multi).

  local function render_proj_tree(proj_list, indent)
    indent = indent or 0
    for _, proj in ipairs(proj_list) do
      local data = M._project_data[proj.root]
      if data then
      local psk = "proj:" .. proj.root
      if sections.collapsed[psk] == nil then sections.collapsed[psk] = false end
      local proj_collapsed = sections:is_collapsed(psk)
      M.items[#M.items + 1] = { type = "project_header", label = data.name, project_root = proj.root, section_key = psk, collapsed = proj_collapsed, _indent = indent }
      if not proj_collapsed then
        if #data.rest > 0 then
          local rest_collapsed = sections:is_collapsed("rest:" .. proj.root)
          M.items[#M.items + 1] = { type = "section_header", section_key = "rest:" .. proj.root, label = "REST Endpoints  (" .. #data.rest .. ")", collapsed = rest_collapsed }
          if not rest_collapsed then
            local counts = {}
            for _, ep in ipairs(data.rest) do counts[ep.method] = (counts[ep.method] or 0) + 1 end
            for _, method in ipairs(method_order) do
              if counts[method] and counts[method] > 0 then
                local is_collapsed = sections:is_collapsed(method .. ":" .. proj.root)
                M.items[#M.items + 1] = { type = "header", method = method, label = method .. "  (" .. counts[method] .. ")", collapsed = is_collapsed, section_key = method .. ":" .. proj.root }
                if not is_collapsed then
                  for _, ep in ipairs(data.rest) do
                    if ep.method == method then
                      M.items[#M.items + 1] = { type = "endpoint", endpoint = ep, method = ep.method, path = ep.path, project_root = proj.root }
                    end
                  end
                end
              end
            end
          end
        end

        if #(data.grpc or {}) > 0 then
          append_grpc_items(M.items, data.grpc, ":" .. proj.root)
        end

        if #(data.graphql or {}) > 0 then
          append_graphql_items(M.items, data.graphql, ":" .. proj.root)
        end

        -- runtime discoveries are global (single active project) - shown under the first project only
        if proj.root == (project.get_active_project() or {}).root then
          if #(endpoints_mod.runtime_endpoints or {}) > 0 then append_runtime_rest(M.items, endpoints_mod.runtime_endpoints, ":" .. proj.root, proj.root) end
          if #(endpoints_mod.runtime_grpc or {}) > 0 then append_grpc_items(M.items, endpoints_mod.runtime_grpc, ":runtime-grpc:" .. proj.root) end
          if #(endpoints_mod.runtime_graphql or {}) > 0 then append_graphql_items(M.items, endpoints_mod.runtime_graphql, ":runtime-graphql:" .. proj.root) end
        end

        if #data.rest > 0 then
          local act_collapsed = sections:is_collapsed("actuator:" .. proj.root)
          M.items[#M.items + 1] = { type = "section_header", section_key = "actuator:" .. proj.root, label = "Actuator Endpoints  (" .. #actuator_mod.endpoints .. ")", collapsed = act_collapsed }
          if not act_collapsed then
            for _, g in ipairs(actuator_mod.endpoints) do
              local is_collapsed = sections:is_collapsed(g.group .. ":" .. proj.root)
              M.items[#M.items + 1] = { type = "header", group = g.group, label = g.group .. "  (" .. #g.endpoints .. ")", collapsed = is_collapsed, section_key = g.group .. ":" .. proj.root }
              if not is_collapsed then
                for _, ep in ipairs(g.endpoints) do
                  M.items[#M.items + 1] = { type = "actuator_endpoint", path = ep.path, method = ep.method, description = ep.description, group = g.group, project_root = proj.root }
                end
              end
            end
          end
        end

        if proj.children and #proj.children > 0 then
          render_proj_tree(proj.children, indent + 1)
        end
      end
      end
    end
  end

  -- Always rebuild parent-child tree from path prefix (ignore detect_projects)
  for _, proj in ipairs(projs) do
    proj.children = {}
  end
  local is_child = {}
  for _, proj in ipairs(projs) do
    for _, parent in ipairs(projs) do
      if proj.root ~= parent.root
        and proj.root:sub(1, #parent.root) == parent.root
        and proj.root:sub(#parent.root + 1, #parent.root + 1) == "/" then
        parent.children[#parent.children + 1] = proj
        is_child[proj.root] = true
        break
      end
    end
  end
  local top_level = {}
  for _, proj in ipairs(projs) do
    if not is_child[proj.root] then table.insert(top_level, proj) end
    if #proj.children == 0 then proj.children = nil end
  end
  render_proj_tree(top_level)
end

function M:load_items()
  local projs = project.get_workspace_projects()
  local multi = project.is_multi_project()

  if not multi then
    local has_any = #endpoints_mod.endpoints > 0
      or #(endpoints_mod.grpc_endpoints or {}) > 0
      or #(endpoints_mod.graphql_endpoints or {}) > 0
    if not has_any then
      if endpoints_mod._has_pending and endpoints_mod._has_pending() then
        M.items = { { type = "loading", label = "Indexing endpoints..." } }
        return
      end
      if M._indexed then
        endpoints_mod.endpoints = {}
        M.items = { { type = "loading", label = "No project detected" } }
        return
      end
      M._indexed = true
      M.items = { { type = "loading", label = "Indexing endpoints..." } }
      endpoints_mod.scan_endpoints_async(scan_dir(), function() sidebar.refresh() end)
      return
    end
    M._indexed = nil
    build_single_items()
  else
    M._project_data = M._project_data or {}
    local missing = false
    for _, proj in ipairs(projs) do if not M._project_data[proj.root] then missing = true; break end end
    if missing then
      if not M._scanning_multi then
        M._scanning_multi = true
        local i = 1
        local function step()
          if i > #projs then
            M._scanning_multi = false
            sidebar.refresh()
            return
          end
          local proj = projs[i]; i = i + 1
          if M._project_data[proj.root] then
            step() -- keep already-scanned data; never overwrite with globals
          elseif proj.is_virtual then
            M._project_data[proj.root] = scan_project_data(proj)
            step()
          else
            endpoints_mod.scan_endpoints_async(proj.root, function(result)
              M._project_data[proj.root] = scan_project_data(proj, result)
              step()
            end)
          end
        end
        step()
      end
      M.items = { { type = "loading", label = "Indexing endpoints..." } }
      return
    end
    build_multi_items(projs)
  end
end

function M:render_item(item, selected)
  if item.type == "loading" then
    local hl = selected and "SpringToolsSelected" or "SpringToolsDim"
    return { { "  " .. item.label, hl } }
  end
  if item.type == "project_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pad = item._indent and string.rep("  ", item._indent) or ""
    local hl = selected and "SpringToolsSelected" or "SpringToolsProjectHeader"
    return { { pad .. icon .. " " .. item.label, hl } }
  end
  if item.type == "section_header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pfx = project.is_multi_project() and "    " or "  "
    local hl = selected and "SpringToolsSelected" or "SpringToolsSectionHeader"
    return { { pfx .. icon .. " " .. item.label, hl } }
  end
  if item.type == "header" then
    local icon = item.collapsed and "\u{25b8}" or "\u{25be}"
    local pfx = project.is_multi_project() and "      " or "    "
    local hl = selected and "SpringToolsSelected" or "SpringToolsMethodHeader"
    return { { pfx .. icon .. " " .. item.label, hl } }
  end
  if item.type == "grpc_endpoint" then
    local method = item.method or "UNARY"
    local pfx = project.is_multi_project() and "          " or "        "
    if selected then
      return { { pfx .. method .. "  " .. item.path, "SpringToolsSelected" } }
    end
    return { { segments = {
      { pfx .. method .. "  ", grpc_colors[method] or "SpringToolsGrpc" },
      { item.path, nil },
    } } }
  end
  if item.type == "graphql_endpoint" then
    local operation = item.operation or "QUERY"
    local pfx = project.is_multi_project() and "          " or "        "
    if selected then
      return { { pfx .. operation .. "  " .. item.name, "SpringToolsSelected" } }
    end
    return { { segments = {
      { pfx .. operation .. "  ", graphql_colors[operation] or "SpringToolsGraphqlQuery" },
      { item.name, nil },
    } } }
  end
  local method = item.method or (item.endpoint and item.endpoint.method)
  local path = item.endpoint and item.endpoint.path or item.path
  if selected then
    local pfx = project.is_multi_project() and "          " or "        "
    return { { pfx .. method .. "  " .. path, "SpringToolsSelected" } }
  end
  local pfx = project.is_multi_project() and "          " or "        "
  return { { segments = {
    { pfx .. method .. "  ", method_colors[method] or "SpringToolsDim" },
    { path, nil },
  } } }
end

function M:on_activate(idx)
  local item = M.items[idx]
  if not item then return end
  if item.type == "loading" then
    utils.notify("Indexing endpoints...", vim.log.levels.INFO)
    return
  end
  if item.type == "project_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  if item.type == "section_header" then
    sections:toggle(item.section_key)
    sidebar.refresh()
    return
  end
  if item.type == "header" then
    sections:toggle(item.section_key or item.method or item.group)
    sidebar.refresh()
    return
  end
  if item.type == "endpoint" then
    local ep = item.endpoint
    local actions = {
      { label = "Jump to definition", fn = function()
        if ep.file then sidebar.open_in_main(ep.file, ep.line)
        else utils.notify("Runtime-only endpoint (no source location)", vim.log.levels.INFO) end
      end },
      { label = "Show details", fn = function()
        show_details(ep, item.project_root)
      end },
      { label = "Copy JSON body", fn = function()
        local body = require("spring-tools.samples").endpoint_body(item.project_root or scan_dir(), ep)
        if body then vim.fn.setreg("+", body); utils.notify("JSON body copied")
        else utils.notify("No @RequestBody type for this endpoint", vim.log.levels.INFO) end
      end },
      { label = "Save request", fn = function()
        require("spring-tools.requests").save_from_endpoint(ep, item.project_root or scan_dir())
      end },
      { label = "Copy curl", fn = function()
        local port = M._get_port(item.project_root)
        local curl = "curl -X " .. ep.method .. " http://localhost:" .. port .. ep.path
        vim.fn.setreg("+", curl)
        utils.notify("Curl copied")
      end },
      { label = "Send request", fn = function()
        M._resolve_and_send(item)
      end },
      { label = "Open in browser", fn = function()
        local port = M._get_port(item.project_root)
        local url = "http://localhost:" .. port .. ep.path
        if vim.fn.has("mac") == 1 then vim.fn.system({ "open", url })
        elseif vim.fn.has("unix") == 1 then vim.fn.system({ "xdg-open", url }) end
      end },
    }
    local sidebar_win = sidebar.win
    if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
      pcall(vim.api.nvim_set_current_win, sidebar_win)
    end
    local labels = vim.tbl_map(function(a) return a.label end, actions)
    local map = {}
    for _, a in ipairs(actions) do map[a.label] = a.fn end
    vim.ui.select(labels, {
      prompt = ep.method .. " " .. ep.path .. ":",
    }, function(choice)
      if choice and map[choice] then map[choice]() end
    end)
  elseif item.type == "grpc_endpoint" then
    local ep = item.endpoint
    local function focus_sidebar()
      local sidebar_win = sidebar.win
      if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
        pcall(vim.api.nvim_set_current_win, sidebar_win)
      end
    end
    local actions = {
      { label = "Jump to definition", fn = function()
        sidebar.open_in_main(ep.file, ep.line)
      end },
      { label = "Copy grpcurl", fn = function()
        local port = (config.options.endpoints and config.options.endpoints.grpc_port) or "9090"
        local target = (ep.path or ""):gsub("^/", "")
        local cmd = "grpcurl -plaintext localhost:" .. port .. " " .. target
        vim.fn.setreg("+", cmd)
        utils.notify("grpcurl copied")
      end },
    }
    if ep.proto_file then
      table.insert(actions, 2, { label = "Jump to .proto", fn = function()
        sidebar.open_in_main(ep.proto_file, ep.proto_line)
      end })
    end
    focus_sidebar()
    run_actions((ep.method or "UNARY") .. " " .. ep.path .. ":", actions)
  elseif item.type == "graphql_endpoint" then
    local ep = item.endpoint
    local operation = item.operation or "QUERY"
    local function focus_sidebar()
      local sidebar_win = sidebar.win
      if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
        pcall(vim.api.nvim_set_current_win, sidebar_win)
      end
    end
    local actions = {
      { label = "Jump to definition", fn = function()
        sidebar.open_in_main(ep.file, ep.line)
      end },
      { label = "Copy GraphQL query", fn = function()
        local body
        if operation == "MUTATION" then
          body = "mutation { " .. ep.name .. " }"
        elseif operation == "SUBSCRIPTION" then
          body = "subscription { " .. ep.name .. " }"
        else
          body = "query { " .. ep.name .. " }"
        end
        vim.fn.setreg("+", body)
        utils.notify("GraphQL query copied")
      end },
      { label = "Copy curl", fn = function()
        local port = M._get_port(item.project_root)
        local path = ep.path or "/graphql"
        local body
        if operation == "MUTATION" then
          body = "mutation { " .. ep.name .. " }"
        elseif operation == "SUBSCRIPTION" then
          body = "subscription { " .. ep.name .. " }"
        else
          body = "{ " .. ep.name .. " }"
        end
        local curl = "curl -X POST http://localhost:" .. port .. path
          .. " -H 'Content-Type: application/json' -d '{\"query\":\"" .. body .. "\"}'"
        vim.fn.setreg("+", curl)
        utils.notify("Curl copied")
      end },
    }
    if ep.schema_file then
      table.insert(actions, 2, { label = "Jump to schema", fn = function()
        sidebar.open_in_main(ep.schema_file, ep.schema_line)
      end })
    end
    focus_sidebar()
    run_actions(operation .. " " .. ep.name .. ":", actions)
  elseif item.type == "actuator_endpoint" then
    local actions = {
      { label = "Send request", fn = function()
        M._resolve_and_send(item)
      end },
      { label = "Copy curl", fn = function()
        local port = M._get_port(item.project_root)
        local curl = "curl -X " .. item.method .. " http://localhost:" .. port .. item.path
        vim.fn.setreg("+", curl)
        utils.notify("Curl copied")
      end },
      { label = "Open in browser", fn = function()
        local port = M._get_port(item.project_root)
        local url = "http://localhost:" .. port .. item.path
        if vim.fn.has("mac") == 1 then vim.fn.system({ "open", url })
        elseif vim.fn.has("unix") == 1 then vim.fn.system({ "xdg-open", url }) end
      end },
    }
    local sidebar_win = sidebar.win
    if sidebar_win and vim.api.nvim_win_is_valid(sidebar_win) then
      pcall(vim.api.nvim_set_current_win, sidebar_win)
    end
    local labels = vim.tbl_map(function(a) return a.label end, actions)
    local map = {}
    for _, a in ipairs(actions) do map[a.label] = a.fn end
    vim.ui.select(labels, {
      prompt = item.method .. " " .. item.path .. ":",
    }, function(choice)
      if choice and map[choice] then map[choice]() end
    end)
  end
end

function M._get_port(project_root)
  local root = project_root
  if root then
    local p
    pcall(function() p = require("spring-tools.ports").get_http_port(root) end)
    if p then return p end
  end
  if project_root then
    for _, proj in ipairs(project.get_workspace_projects()) do
      if proj.root == project_root then
        local be = project.get_backend_for_project(proj)
        if be and be.get_port then
          local p = be:get_port(proj)
          if p and p ~= "" then return p end
        end
      end
    end
  else
    local proj = project.get_active_project()
    if proj then
      local be = project.get_backend_for_project(proj)
      if be and be.get_port then
        local p = be:get_port(proj)
        if p and p ~= "" then return p end
      end
    end
  end
  return "8080"
end

function M.live_sync(_idx)
  local root = scan_dir()
  local port = M._get_port(root)
  utils.notify("Syncing live Actuator mappings from port " .. port .. "...")
  require("spring-tools.actuator_live").fetch(root, port, function(list, err)
    if not list then
      utils.notify("Actuator sync failed: " .. (err or "unknown error"), vim.log.levels.WARN)
      return
    end
    endpoints_mod.runtime_endpoints = list
    utils.notify("Synced " .. #list .. " live mappings")
    sidebar.refresh()
  end)
end

function M:test_endpoint(idx)
  local item = M.items[idx]
  if not item or (item.type ~= "endpoint" and item.type ~= "actuator_endpoint") then return end
  M._resolve_and_send(item)
end

function M._resolve_and_send(ep)
  local path = ep.path
  local vars = {}
  for var in path:gmatch("{([^}]+)}") do
    vars[#vars + 1] = var
  end

  local function show_input(resolved_path)
    http._show_curl_input(ep, "", function(input)
      http.send(ep, input or "", resolved_path)
    end, resolved_path)
  end

  if #vars > 0 then
    local function ask_var(i)
      if i > #vars then
        show_input(path)
        return
      end
      local var = vars[i]
      http._show_prompt("{" .. var .. "} value", function(value)
        if not value or value == "" then return end
        path = path:gsub("{" .. var .. "}", value, 1)
        ask_var(i + 1)
      end)
    end
    ask_var(1)
  else
    show_input(path)
  end
end

function M:fold_all(open)
  if open then
    sections._expand_all = true
    sidebar.refresh()
    vim.defer_fn(function() sections._expand_all = false end, 50)
  else
    sections:collapse_all()
    sidebar.refresh()
  end
end

return M

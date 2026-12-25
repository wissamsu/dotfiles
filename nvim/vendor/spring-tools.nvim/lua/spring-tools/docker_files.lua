local M = {}

M.COMPOSE_NAMES = {
  "docker-compose.yml", "docker-compose.yaml",
  "compose.yml", "compose.yaml",
  "compose2.yml", "compose2.yaml",
}

--- All compose files present in root, in COMPOSE_NAMES order (abs paths).
function M.compose_files(root)
  local out = {}
  if not root then return out end
  for _, name in ipairs(M.COMPOSE_NAMES) do
    local p = root .. "/" .. name
    if vim.fn.filereadable(p) == 1 then out[#out + 1] = p end
  end
  return out
end

function M.first_compose(root)
  return M.compose_files(root)[1]
end

--- Dockerfile (or dockerfile) in root, or nil.
function M.dockerfile(root)
  if not root then return nil end
  for _, name in ipairs({ "Dockerfile", "dockerfile" }) do
    local p = root .. "/" .. name
    if vim.fn.filereadable(p) == 1 then return p end
  end
  return nil
end

function M.has_docker(root)
  return M.first_compose(root) ~= nil or M.dockerfile(root) ~= nil
end

local function read_file(path)
  local f = io.open(path, "r")
  if not f then return "" end
  local c = f:read("*a") or ""
  f:close()
  return c
end

local function rel_to(path, base)
  if path:sub(1, #base + 1) == base .. "/" then return path:sub(#base + 2) end
  return path
end

--- Build command for a project. Some multi-module Dockerfiles build from
--- the workspace root (`COPY . .` + `mvn -pl <module> -am package` with
--- the aggregator pom at the root); detect that and build with the
--- workspace as context instead of the service directory.
--- Returns { cmd = {...}, cwd = ... } or nil when no Dockerfile.
function M.build_command(root, workspace_root)
  local df = M.dockerfile(root)
  if not df then return nil end
  local tag = vim.fn.fnamemodify(root, ":t"):lower()
  local ws = workspace_root
  if ws and ws ~= root and root:sub(1, #ws + 1) == ws .. "/"
    and vim.fn.filereadable(ws .. "/pom.xml") == 1 then
    local text = read_file(df)
    local dirname = vim.fn.fnamemodify(root, ":t")
    if text:find("-pl " .. dirname, 1, true) or text:find("-pl" .. dirname, 1, true) then
      return {
        cmd = { "docker", "build", "-f", rel_to(df, ws), "-t", tag, "." },
        cwd = ws,
      }
    end
  end
  return { cmd = { "docker", "build", "-t", tag, "." }, cwd = root }
end

--- Image tag for a project root (lowercased dir name).
function M.tag(root)
  return vim.fn.fnamemodify(root, ":t"):lower()
end

local cache = {} -- key -> { result, time, refreshing }

-- Drop all cached running/image results (called after compose/build
-- jobs finish and on manual dashboard refresh, so statuses are fresh).
-- The next query just returns the empty/stale value and re-fetches in
-- the background; a refresh already in flight may still land afterwards
-- (its data is by definition newer than the invalidation).
function M.invalidate()
  cache = {}
end

local function split_lines(out)
  local r = {}
  for l in (out or ""):gmatch("[^\n]+") do r[#r + 1] = l end
  return r
end

-- Fire one background `cmd` per key (single-flight); its result lands in
-- the cache via vim.schedule. Never blocks the UI thread: callers get
-- the last known value immediately (stale-while-revalidate).
local function spawn_refresh(key, cmd, extract)
  local entry = cache[key]
  if entry and entry.refreshing then return end
  -- Back off after a failure (e.g. daemon down fast-fails `docker ps`):
  -- without this the 1s dashboard poll would respawn it every tick.
  -- invalidate() clears the entry, so a manual refresh retries at once.
  if entry and entry.failed_at and (os.time() - entry.failed_at) < 10 then return end
  if vim.fn.executable(cmd[1]) ~= 1 then return end
  entry = entry or {}
  entry.refreshing = true
  cache[key] = entry
  local ok = pcall(vim.system, cmd, { text = true, timeout = 10000 }, function(res)
    vim.schedule(function()
      if res.code == 0 and res.stdout then
        cache[key] = { result = extract(res.stdout), time = os.time(), refreshing = false }
      else
        local cur = cache[key]
        if cur then cur.refreshing = false; cur.failed_at = os.time() end
      end
    end)
  end)
  if not ok then entry.refreshing = false; entry.failed_at = os.time() end
end

local function stale_cached(key, ttl, cmd, extract)
  local hit = cache[key]
  if hit and hit.result ~= nil and (os.time() - hit.time) < ttl then return hit.result end
  spawn_refresh(key, cmd, extract)
  return (hit and hit.result) or {}
end

--- All running container names in ONE `docker ps` call (cached 2s,
--- refreshed in the background), instead of a subprocess per compose
--- file on every dashboard load. Returns the last known list instantly.
local function ps_names()
  return stale_cached("__ps_names", 2, { "docker", "ps", "--format", "{{.Names}}" }, split_lines)
end

M._ps_names = ps_names

--- True when any container of this compose project is running. The
--- compose project name is the compose file's directory basename;
--- containers are named `<project>-<service>-<n>`. False for missing
--- files or when Docker itself is unavailable.
---@param compose_file path to the compose file (used to determine which
--- compose project containers to check, so that multiple compose files
--- in the same project are handled correctly).
function M.running(compose_file)
  if not compose_file or vim.fn.filereadable(compose_file) ~= 1 then return false end
  local compose_basename = vim.fn.fnamemodify(compose_file, ":t")
  local proj = vim.fn.fnamemodify(vim.fn.fnamemodify(compose_file, ":h"), ":t"):lower()
  if proj == "" then return false end
  -- Try to get container names specific to this compose file ONLY.
  -- If docker-compose is unavailable or fails, return false (do NOT fall back
  -- to checking all containers by project name, as that would incorrectly
  -- flag all compose files in the same project as running).
  local ok, cmd_output = pcall(function()
    return vim.fn.systemlist({ "docker-compose", "-f", compose_file, "ps", "--format", "{{.Names}}" })
  end)
  if ok and cmd_output and #cmd_output > 0 then
    for _, name in ipairs(cmd_output) do
      if name:sub(1, #proj + 1) == proj .. "-" then return true end
    end
  end
  return false
end

--- True when an image for tag exists locally (exact or repo-suffixed
--- like `samaritan-<tag>:latest`). One cached `docker images` call,
--- refreshed in the background.
function M.image_built(tag)
  if not tag or tag == "" then return false end
  local images = stale_cached("__images", 10, { "docker", "images", "--format", "{{.Repository}}:{{.Tag}}" }, split_lines)
  local want = tag:find(":", 1, true) and tag or (tag .. ":latest")
  for _, e in ipairs(images) do
    local repo = e:match("^(.*):[^:/]+$") or e
    if e == want or repo == tag or repo:sub(-(#tag + 1)) == "/" .. tag then return true end
  end
  return false
end

M._read_file = read_file

return M

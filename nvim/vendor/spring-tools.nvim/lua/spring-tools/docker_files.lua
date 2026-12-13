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

local cache = {}

local function cached(key, ttl, fn)
  local now = os.time()
  local hit = cache[key]
  if hit and now - hit.time < ttl then return hit.result end
  local result = fn()
  cache[key] = { time = now, result = result }
  return result
end

--- Drop all cached running/image results (called after compose/build
--- jobs finish and on manual dashboard refresh, so statuses are fresh).
function M.invalidate()
  cache = {}
end

--- True when any container of this compose project is running.
--- Cached 2s (dashboard polls every 1s); callers invalidate after
--- up/down/build jobs. False for missing files or when Docker is down.
function M.running(compose_file)
  if not compose_file or vim.fn.filereadable(compose_file) ~= 1 then return false end
  return cached("run:" .. compose_file, 2, function()
    local out = vim.fn.systemlist({ "docker", "compose", "-f", compose_file, "ps", "-q" })
    if vim.v.shell_error ~= 0 then return false end
    for _, l in ipairs(out) do
      if l:gsub("%s+", "") ~= "" then return true end
    end
    return false
  end)
end

--- True when the image for tag exists locally. Cached 10s.
function M.image_built(tag)
  if not tag or tag == "" then return false end
  return cached("img:" .. tag, 10, function()
    vim.fn.system({ "docker", "image", "inspect", tag })
    return vim.v.shell_error == 0
  end)
end

M._read_file = read_file

return M

-- Shared, incremental index (#1) + background warm-up (#8).
-- beans/endpoints/aspects/tests all parse the same Java/Kotlin files;
-- they now share ONE treesitter parse per file (java_parser.parse_file_cached)
-- and only changed files are re-parsed (mtime+size keyed).
-- warm_async() discovers files in a background job and parses them in
-- small scheduled chunks behind the loading indicator, so opening the
-- sidebar on a big repo never freezes the UI.
local utils = require("spring-tools.utils")
local jp = require("spring-tools.java_parser")
local loading = require("spring-tools.ui.loading")

local M = {}

M.parsed = jp.parse_file_cached

function M.invalidate(file)
  jp.invalidate_parse_cache(file)
end

function M.invalidate_all()
  jp.invalidate_parse_cache()
end

--- Run process(item, idx) over items in small time-sliced chunks on the
--- main loop (default: at most ~12ms of work, then yield via defer_fn so
--- Neovim stays responsive), with an optional loading spinner.
--- done() fires once when all items are processed. A per-item error is
--- swallowed so one bad file cannot abort the whole index.
--- opts: { chunk = 15, budget_ms = 12, label = "Indexing beans" }
function M.each_chunked(items, process, opts, done)
  if type(opts) == "function" and done == nil then done = opts; opts = nil end
  opts = opts or {}
  items = items or {}
  local chunk = opts.chunk or 15
  local budget_ms = opts.budget_ms or 12
  local label = opts.label
  local lh = label and loading.start(label .. "… 0/" .. #items) or nil
  local i = 1
  local function step()
    local started = vim.uv.now()
    local n = 0
    while i <= #items and n < chunk do
      pcall(process, items[i], i)
      i = i + 1
      n = n + 1
      if n >= 5 and (vim.uv.now() - started) >= budget_ms then break end
    end
    if lh and label then lh.set(("%s… %d/%d"):format(label, math.min(i - 1, #items), #items)) end
    if i <= #items then
      vim.defer_fn(step, 0)
    else
      if lh then lh.stop() end
      if done then done() end
    end
  end
  step()
end

--- Async: find *.java/*.kt under root (background `find`), then parse in
--- chunks of `chunk` files per tick so Neovim stays responsive.
--- cb(files) fires on the main loop when done (or on failure, with the
--- synchronous list). opts: { chunk = 25, label = "Indexing" }
function M.warm_async(root, opts, cb)
  if type(opts) == "function" and cb == nil then cb = opts; opts = nil end
  opts = opts or {}
  root = root or utils.find_project_root(vim.fn.getcwd()) or vim.fn.getcwd()
  local label = opts.label or "Indexing"
  utils.find_files_async(root, { "*.java", "*.kt" }, function(files)
    M.each_chunked(files, function(f) jp.parse_file_cached(f) end,
      { chunk = opts.chunk or 25, label = label }, function() if cb then cb(files) end end)
  end)
end

-- Auto-invalidate the shared parse of the file just saved (mtime keys
-- also self-check on access, this just frees the stale buffer promptly).
pcall(function()
  local grp = vim.api.nvim_create_augroup("SpringToolsIndexerCache", { clear = true })
  vim.api.nvim_create_autocmd("BufWritePost", {
    group = grp,
    pattern = { "*.java", "*.kt", "*.kts" },
    callback = function(args)
      jp.invalidate_parse_cache(args and args.file or vim.fn.expand("<afile>:p"))
    end,
  })
end)

return M

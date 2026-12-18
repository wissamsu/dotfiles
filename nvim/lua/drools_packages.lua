-- Blink source: package-path completion on `package ...` lines in drools
-- buffers. drools-lsp returns no completions in package position (verified),
-- so packages are collected from the project itself: `package`/`import`
-- lines in *.java/*.drl under the project root (cached per root), plus a
-- small JDK seed list. Only active while the cursor is on a package line.
local api = vim.api
local uv = vim.uv or vim.loop

local TTL_MS = 60 * 1000
local cache = {}

local SEED = {
  "java.lang", "java.util", "java.util.concurrent", "java.util.function",
  "java.util.stream", "java.time", "java.math", "java.io", "java.nio.file",
  "java.net", "java.text", "java.sql",
}

local function project_root(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  local dir = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
  return vim.fs.root(bufnr, { "pom.xml", "kmodule.xml", ".git" }) or dir
end

local function collect(root)
  local pkgs = {}
  for _, p in ipairs(SEED) do pkgs[p] = true end
  local function scan(pattern, is_import)
    local lines
    if vim.fn.executable("rg") == 1 then
      lines = vim.fn.systemlist({ "rg", "--no-filename", "-g", "*.java", "-g", "*.drl",
        "-g", "!target/**", "-g", "!node_modules/**", pattern, root })
    else
      lines = {}
    end
    for _, line in ipairs(lines) do
      local name = line:match("^%s*package%s+([%w_%.]+)%s*;")
        or line:match("^%s*import%s+(?:static%s+)?([%w_%.%*]+)%s*;")
      if name then
        if is_import then
          if name:sub(-2) == ".*" then
            pkgs[name:sub(1, -3)] = true
          else
            local pkg = name:match("^(.+)%.[^.]+$")
            if pkg then pkgs[pkg] = true end
          end
        else
          pkgs[name] = true
        end
      end
    end
  end
  -- rg patterns use \s (the Lua-side line parsing below uses %s).
  scan("^\\s*package\\s+", false)
  scan("^\\s*import\\s+", true)
  local out = {}
  for p in pairs(pkgs) do out[#out + 1] = p end
  table.sort(out)
  return out
end

local function packages_for(bufnr)
  local root = project_root(bufnr)
  local entry = cache[root]
  if not entry or uv.now() - entry.at > TTL_MS then
    entry = { at = uv.now(), packages = collect(root) }
    cache[root] = entry
  end
  return entry.packages
end

-- If the cursor is on a `package ...` line, return the byte column where the
-- package token starts; otherwise nil.
local function package_token_start(bufnr, row, col)
  local line = api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local before = line:sub(1, col)
  if not before:match("^%s*package%s+[%w_%.]*$") then
    return nil
  end
  local start = before:find("[%w_%.]*$")
  return (start or (col + 1)) - 1 -- 0-indexed
end

local source = {}

function source.new(_)
  return setmetatable({}, { __index = source })
end

function source:enabled()
  local bufnr = api.nvim_get_current_buf()
  if vim.bo[bufnr].filetype ~= "drools" then return false end
  local row, col = unpack(api.nvim_win_get_cursor(0))
  return package_token_start(bufnr, row - 1, col) ~= nil
end

function source:get_trigger_characters()
  return { "." }
end

function source:get_completions(ctx, callback)
  local bufnr = ctx.bufnr or api.nvim_get_current_buf()
  local row = ctx.cursor[1] - 1
  local col = ctx.cursor[2]
  local start_col = package_token_start(bufnr, row, col)
  if not start_col then
    callback({ items = {}, is_incomplete_forward = false, is_incomplete_backward = false })
    return
  end
  -- Extend the replaced range to the end of the package token, not just the
  -- cursor: Blink may report the cursor mid-token, which would otherwise
  -- leave trailing characters behind after accepting.
  local line = api.nvim_buf_get_lines(bufnr, row, row + 1, false)[1] or ""
  local end_col = col
  while end_col < #line and line:sub(end_col + 1, end_col + 1):match("[%w_%.]") do
    end_col = end_col + 1
  end
  local kinds = require("blink.cmp.types").CompletionItemKind
  local items = {}
  for _, pkg in ipairs(packages_for(bufnr)) do
    items[#items + 1] = {
      label = pkg,
      kind = kinds.Module,
      textEdit = {
        newText = pkg,
        range = {
          start = { line = row, character = start_col },
          ["end"] = { line = row, character = end_col },
        },
      },
    }
  end
  callback({ items = items, is_incomplete_forward = false, is_incomplete_backward = false })
end

return source

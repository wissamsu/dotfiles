-- Blink transform for drools type completions: drools-lsp suggests classpath
-- types (kind Class, detail = FQCN) but sends no import edit, so accepting
-- "Order" inserts only the name. Inject an additionalTextEdit that adds the
-- missing `import <fqcn>;` after the package line (or at the top when there
-- is no package). Skipped when the type is already imported or covered by a
-- wildcard import.
local M = {}

local function buffer_context(bufnr)
  local ctx = { package = nil, insert_line = 0, imports = {}, wildcards = {} }
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, 200, false)
  for i, line in ipairs(lines) do
    local pkg = line:match("^%s*package%s+([%w_%.]+)%s*;")
    if pkg and not ctx.package then
      ctx.package = pkg
      ctx.insert_line = i -- 0-indexed line after `package ...;` is i
    end
    local imp = line:match("^%s*import%s+([%w_%.*]+)%s*;")
    if imp then
      if imp:sub(-2) == ".*" then
        ctx.wildcards[imp:sub(1, -3)] = true
      else
        ctx.imports[imp] = true
      end
    end
  end
  return ctx
end

--- @param ctx table blink completion context (bufnr used when present)
--- @param items table blink completion items
function M.transform(ctx, items)
  local bufnr = (ctx and ctx.bufnr) or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= "drools" then
    return items
  end
  local bctx = buffer_context(bufnr)
  for _, it in ipairs(items) do
    local is_class = it.kind == 7 or it.kind == "Class"
    local fqcn = it.detail
    local label = it.label
    -- Lua patterns have no quantified groups; validate loosely (detail comes
    -- from the server as an FQCN) and rely on the simple-name check below.
    if is_class and type(fqcn) == "string" and type(label) == "string"
      and fqcn:match("^[%w_][%w_%.]*[%w_$]$") and fqcn:find(".", 1, true)
      and not fqcn:find("..", 1, true) then
      local pkg, simple = fqcn:match("^(.+)%.([^.]+)$")
      -- Always add the import when missing, even for same-package types
      -- (explicit imports match the style of existing .drl files).
      if simple == label and not bctx.imports[fqcn] and not bctx.wildcards[pkg] then
        it.additionalTextEdits = it.additionalTextEdits or {}
        local new_text = "import " .. fqcn .. ";\n"
        -- Idempotent: Blink may run transform_items more than once on the
        -- same item tables; never append the same edit twice.
        local exists = false
        for _, e in ipairs(it.additionalTextEdits) do
          if e.newText == new_text then exists = true break end
        end
        if not exists then
          local line = bctx.insert_line
          it.additionalTextEdits[#it.additionalTextEdits + 1] = {
            range = {
              start = { line = line, character = 0 },
              ["end"] = { line = line, character = 0 },
            },
            newText = new_text,
          }
        end
      end
    end
  end
  return items
end

return M

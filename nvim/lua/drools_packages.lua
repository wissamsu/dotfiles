local api = vim.api
local uv = vim.uv or vim.loop

local TTL_MS = 60 * 1000
local cache = {}

local SEED = {
	"java.lang",
	"java.util",
	"java.util.concurrent",
	"java.util.function",
	"java.util.stream",
	"java.time",
	"java.math",
	"java.io",
	"java.nio.file",
	"java.net",
	"java.text",
	"java.sql",
}

local function project_root(bufnr)
	local name = api.nvim_buf_get_name(bufnr)
	local dir = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
	return vim.fs.root(bufnr, { "pom.xml", "kmodule.xml", ".git" }) or dir
end

local SEED_SORTED = {}
for _, p in ipairs(SEED) do
	SEED_SORTED[#SEED_SORTED + 1] = p
end
table.sort(SEED_SORTED)

local inflight = {}

-- Background refresh: single rg pass, result replaces cache[root] when done.
-- Callers never wait for this (stale-while-revalidate in packages_for).
local function refresh_async(root)
	if inflight[root] then
		return
	end
	inflight[root] = true
	if vim.fn.executable("rg") == 0 then
		inflight[root] = nil
		cache[root] = { at = uv.now(), packages = SEED_SORTED }
		return
	end
	vim.system({
		"rg",
		"--no-filename",
		"-g",
		"*.java",
		"-g",
		"*.drl",
		"-g",
		"!target/**",
		"-g",
		"!node_modules/**",
		"^\\s*(package|import)\\s+",
		root,
	}, { text = true }, vim.schedule_wrap(function(res)
		inflight[root] = nil
		local pkgs = {}
		for _, p in ipairs(SEED) do
			pkgs[p] = true
		end
		for line in (res.stdout or ""):gmatch("[^\n]+") do
			local pkg_decl = line:match("^%s*package%s+([%w_%.]+)%s*;")
			if pkg_decl then
				pkgs[pkg_decl] = true
			else
				local imp = line:match("^%s*import%s+(?:static%s+)?([%w_%.%*]+)%s*;")
				if imp then
					if imp:sub(-2) == ".*" then
						pkgs[imp:sub(1, -3)] = true
					else
						local parent = imp:match("^(.+)%.[^.]+$")
						if parent then
							pkgs[parent] = true
						end
					end
				end
			end
		end
		local out = {}
		for p in pairs(pkgs) do
			out[#out + 1] = p
		end
		table.sort(out)
		cache[root] = { at = uv.now(), packages = out }
	end))
end

local function packages_for(bufnr)
	local root = project_root(bufnr)
	local entry = cache[root]
	if not entry then
		-- No cache yet: serve seeds instantly, fill cache in background.
		cache[root] = { at = 0, packages = SEED_SORTED }
		refresh_async(root)
		return SEED_SORTED
	end
	if uv.now() - entry.at > TTL_MS then
		-- Stale: serve now, refresh in background for the next request.
		refresh_async(root)
	end
	return entry.packages
end

-- Warm the cache when a drools buffer opens, so completion usually
-- hits a fresh entry without waiting.
vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("DroolsPackagesWarm", { clear = true }),
	pattern = "drools",
	callback = function(args)
		packages_for(args.buf)
	end,
})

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
	if vim.bo[bufnr].filetype ~= "drools" then
		return false
	end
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

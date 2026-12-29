vim.cmd("colorscheme ex-modus")
vim.o.title = true
vim.o.titlestring = "%F"
vim.g.mapleader = " "
vim.o.cmdheight = 0
vim.o.number = true
vim.o.tabstop = 2
vim.o.softtabstop = 2
vim.o.shiftwidth = 2
vim.o.expandtab = true
vim.o.smartindent = true
vim.o.wrap = false
vim.o.swapfile = false
vim.o.backup = false
vim.o.writebackup = false
vim.o.scrolloff = 8
vim.o.signcolumn = "yes"
vim.o.colorcolumn = "80"
vim.o.mouse = "a"
vim.schedule(function()
	vim.o.clipboard = "unnamedplus"
end)
vim.o.termguicolors = true
vim.o.wildignorecase = true
vim.o.ignorecase = true
vim.o.cindent = true
vim.o.relativenumber = true
vim.o.autoindent = true
vim.o.shada = "!,'100,<50,s10,h"
vim.cmd("set whichwrap+=<,>,[,]")

vim.api.nvim_set_hl(0, "Whitespace", { fg = "#45475a" })
vim.api.nvim_create_autocmd("FileType", {
	pattern = { "qf" },
	callback = function()
		vim.keymap.set("n", "<CR>", "<CR>", { buffer = true, noremap = true })
	end,
})
vim.api.nvim_create_autocmd("BufWritePre", {
	group = vim.api.nvim_create_augroup("SaveGuard", { clear = true }),
	callback = function(args)
		vim.b[args.buf]._save_had_changes = vim.bo[args.buf].modified
	end,
})

local groovyfmt_cmd

local function groovyfmt_command()
	if groovyfmt_cmd == nil then
		groovyfmt_cmd = vim.fn.exepath("groovyfmt")
		if groovyfmt_cmd == "" then
			local fallback = vim.fn.expand("~/.npm-global/bin/groovyfmt")
			if vim.fn.executable(fallback) == 1 then
				groovyfmt_cmd = fallback
			end
		end
	end
	return groovyfmt_cmd ~= "" and groovyfmt_cmd or nil
end

local groovyfmt_pending = {}
local function format_groovy(bufnr)
	if vim.g.disable_autoformat or vim.b[bufnr].disable_autoformat then
		return
	end
	if groovyfmt_pending[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local command = groovyfmt_command()
	if not command then
		return
	end
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" then
		return
	end
	groovyfmt_pending[bufnr] = true
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)
	local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") .. "\n"
	local cmd = { command, "--stdin", "--stdin-filepath", vim.fs.normalize(name) }
	vim.system(
		cmd,
		{ stdin = text, text = true },
		vim.schedule_wrap(function(result)
			groovyfmt_pending[bufnr] = nil
			if result.code ~= 0 or not result.stdout or result.stdout == "" then
				return
			end
			if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
				return
			end
			if result.stdout == text then
				return
			end
			local lines = vim.split(result.stdout, "\n", { plain = true })
			if lines[#lines] == "" then
				table.remove(lines)
			end
			vim.api.nvim_buf_call(bufnr, function()
				local view = vim.fn.winsaveview()
				vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
				vim.fn.winrestview(view)
				vim.cmd("silent noautocmd write")
			end)
		end)
	)
end

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("GroovyFormatOnSave", { clear = true }),
	pattern = {
		"*.groovy",
		"*.gradle",
		"*.gvy",
		"*.gy",
		"*.gsh",
		"*.jenkinsfile",
		"*.jenkins",
		"Jenkinsfile",
		"Jenkinsfile.*",
		"*-Jenkinsfile",
		"*_Jenkinsfile",
	},
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		format_groovy(args.buf)
	end,
})
local mason_bin_dir = vim.fn.stdpath("data") .. "/mason/bin/"

local prettier_project_cache = {}

local function project_has_prettier(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" then
		return false
	end
	local dir = vim.fs.dirname(name)
	local pkg = vim.fs.find("package.json", { path = dir, upward = true })[1]
	if not pkg then
		return false
	end
	local root = vim.fs.dirname(pkg)
	local cached = prettier_project_cache[root]
	if cached ~= nil then
		return cached
	end
	local result = false
	for _, entry in ipairs(vim.fn.readdir(root)) do
		if entry:match("^%.prettierrc") or entry:match("^prettier%.config%.") then
			result = true
			break
		end
	end
	if not result then
		local f = io.open(pkg)
		if f then
			local text = f:read("*a")
			f:close()
			result = text ~= nil and text:find('"prettier"%s*:', 1) ~= nil
		end
	end
	prettier_project_cache[root] = result
	return result
end

local webfmt_pending = {}

local function format_web(bufnr)
	if vim.g.disable_autoformat or vim.b[bufnr].disable_autoformat then
		return
	end
	if webfmt_pending[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" then
		return
	end

	local cmd
	local prettierd = mason_bin_dir .. "prettierd"
	local prettier = mason_bin_dir .. "prettier"
	if vim.fn.executable(prettierd) == 1 then
		cmd = { prettierd, vim.fs.normalize(name) }
	elseif vim.fn.executable(prettier) == 1 then
		cmd = { prettier, "--stdin-filepath", vim.fs.normalize(name) }
	else
		return
	end

	webfmt_pending[bufnr] = true
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)
	local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") .. "\n"
	vim.system(
		cmd,
		{ stdin = text, text = true },
		vim.schedule_wrap(function(result)
			webfmt_pending[bufnr] = nil
			if result.code ~= 0 or not result.stdout or result.stdout == "" then
				return
			end
			if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
				return
			end
			if result.stdout == text then
				return
			end
			local lines = vim.split(result.stdout, "\n", { plain = true })
			if lines[#lines] == "" then
				table.remove(lines)
			end
			vim.api.nvim_buf_call(bufnr, function()
				local view = vim.fn.winsaveview()
				vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
				vim.fn.winrestview(view)
				vim.cmd("silent noautocmd write")
			end)
		end)
	)
end

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("WebFormatOnSave", { clear = true }),
	pattern = {
		"*.js",
		"*.mjs",
		"*.cjs",
		"*.jsx",
		"*.ts",
		"*.tsx",
		"*.mts",
		"*.cts",
		"*.html",
		"*.css",
		"*.scss",
		"*.less",
		"*.json",
		"*.jsonc",
		"*.md",
		"*.mdx",
		"*.markdown",
		"*.vue",
	},
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		format_web(args.buf)
	end,
})

local sqruff_pending = {}

local function sqruff_command()
	local exe = mason_bin_dir .. "sqruff"
	if vim.fn.executable(exe) == 1 then
		return exe
	end
	local path = vim.fn.exepath("sqruff")
	return path ~= "" and path or nil
end

local function format_sql(bufnr)
	if vim.g.disable_autoformat or vim.b[bufnr].disable_autoformat then
		return
	end
	if sqruff_pending[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" then
		return
	end
	local cmd = sqruff_command()
	if not cmd then
		return
	end

	sqruff_pending[bufnr] = true
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)
	local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") .. "\n"

	vim.system(
		{ cmd, "fix", "-f", "none", "-" },
		{ stdin = text, text = true },
		vim.schedule_wrap(function(res)
			sqruff_pending[bufnr] = nil
			if res.code ~= 0 or not res.stdout or res.stdout == "" then
				return
			end
			if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
				return
			end
			if res.stdout == text then
				return
			end
			local lines = vim.split(res.stdout, "\n", { plain = true })
			if lines[#lines] == "" then
				table.remove(lines)
			end
			vim.api.nvim_buf_call(bufnr, function()
				local view = vim.fn.winsaveview()
				vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
				vim.fn.winrestview(view)
				vim.cmd("silent noautocmd write")
			end)
		end)
	)
end

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("SqlFormatOnSave", { clear = true }),
	pattern = "*.sql",
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		format_sql(args.buf)
	end,
})

local function stylua_command()
	local exe = mason_bin_dir .. "stylua"
	if vim.fn.executable(exe) == 1 then
		return exe
	end
	local path = vim.fn.exepath("stylua")
	return path ~= "" and path or nil
end

local stylua_pending = {}

local function format_lua(bufnr)
	if vim.g.disable_autoformat or vim.b[bufnr].disable_autoformat then
		return
	end
	if stylua_pending[bufnr] then
		return
	end
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" or not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local cmd = stylua_command()
	if not cmd then
		return
	end

	stylua_pending[bufnr] = true
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)
	local input = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") .. "\n"

	vim.system(
		{ cmd, "--search-parent-directories", "--stdin-filepath", name, "-" },
		{ stdin = input, text = true },
		vim.schedule_wrap(function(res)
			stylua_pending[bufnr] = nil
			if res.code ~= 0 or not res.stdout or res.stdout == "" then
				return
			end
			if not vim.api.nvim_buf_is_valid(bufnr) then
				return
			end
			if vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
				return
			end

			local new_lines = vim.split(res.stdout:gsub("\n$", ""), "\n", { plain = true })
			if vim.deep_equal(new_lines, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) then
				return
			end

			vim.api.nvim_buf_call(bufnr, function()
				local view = vim.fn.winsaveview()
				vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
				vim.fn.winrestview(view)
				vim.cmd("silent noautocmd write")
			end)
		end)
	)
end

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("LuaFormatOnSave", { clear = true }),
	pattern = "*.lua",
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		format_lua(args.buf)
	end,
})

local function nixfmt_command()
	local exe = mason_bin_dir .. "nixfmt"
	if vim.fn.executable(exe) == 1 then
		return exe
	end
	local path = vim.fn.exepath("nixfmt")
	return path ~= "" and path or nil
end

local nixfmt_pending = {}

local function format_nix(bufnr)
	if vim.g.disable_autoformat or vim.b[bufnr].disable_autoformat then
		return
	end
	if nixfmt_pending[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local cmd = nixfmt_command()
	if not cmd then
		return
	end

	nixfmt_pending[bufnr] = true
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)
	local text = table.concat(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false), "\n") .. "\n"

	vim.system({ cmd, "-" }, { stdin = text, text = true }, vim.schedule_wrap(function(res)
		nixfmt_pending[bufnr] = nil
		if res.code ~= 0 or not res.stdout or res.stdout == "" then
			return
		end
		if not vim.api.nvim_buf_is_valid(bufnr) then
			return
		end
		if vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
			return
		end
		if res.stdout == text then
			return
		end

		local new_lines = vim.split(res.stdout:gsub("\n$", ""), "\n", { plain = true })
		if vim.deep_equal(new_lines, vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) then
			return
		end

		vim.api.nvim_buf_call(bufnr, function()
			local view = vim.fn.winsaveview()
			vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, new_lines)
			vim.fn.winrestview(view)
			vim.cmd("silent noautocmd write")
		end)
	end))
end

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("NixFormatOnSave", { clear = true }),
	pattern = "*.nix",
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		format_nix(args.buf)
	end,
})

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("HtmlAngularIndent", { clear = true }),
	pattern = "htmlangular",
	callback = function(args)
		vim.cmd("runtime! indent/html.vim")
		vim.bo[args.buf].smartindent = false
		vim.bo[args.buf].cindent = false
	end,
})
_G.pom_indent = function(lnum)
	local lines = vim.api.nvim_buf_get_lines(0, 0, lnum, false)
	local this = lines[#lines] or ""
	if this:match("%S") then
		return vim.fn.XmlIndentGet(lnum, 1)
	end
	local prev = nil
	for i = #lines - 1, 1, -1 do
		if lines[i]:match("%S") then
			prev = lines[i]
			break
		end
	end
	if not prev then
		return 0
	end
	local base = #(prev:match("^%s*") or "")
	local trimmed = prev:match("^%s*(.-)%s*$") or ""
	local open_only = trimmed:match("^<[%w:_-]+[^>]*>$") and not trimmed:match("/>$")
	return open_only and base + vim.bo.shiftwidth or base
end
local function pom_tag_indent(lines, target, sw)
	local stack = {}
	local function first_tag(line)
		local slash, tag = line:match("^%s*<(/?)([%w:_-]+)")
		return slash, tag
	end
	local function indent_for(line)
		local slash, tag = first_tag(line)
		if slash == "/" then
			for j = #stack, 1, -1 do
				if stack[j].tag == tag then
					return stack[j].indent
				end
			end
			return 0
		end
		if #stack == 0 then
			return 0
		end
		return stack[#stack].indent + sw
	end
	for i = 1, target - 1 do
		local line = lines[i] or ""
		local ind = indent_for(line)
		for slash, tag, selfclose in line:gmatch("<(/?)([%w:_-]+)%s*(/?)>") do
			if slash == "/" then
				for j = #stack, 1, -1 do
					if stack[j].tag == tag then
						table.remove(stack, j)
						break
					end
				end
			elseif selfclose ~= "/" then
				table.insert(stack, { tag = tag, indent = ind })
			end
		end
	end
	return indent_for(lines[target] or "")
end

_G.pom_reindent_range = function(buf, first, last)
	local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
	local sw = vim.bo[buf].shiftwidth
	for i = first, last do
		local trimmed = (lines[i] or ""):match("^%s*(.*)$")
		if trimmed and trimmed ~= "" then
			local new = string.rep(" ", pom_tag_indent(lines, i, sw)) .. trimmed
			if new ~= lines[i] then
				vim.api.nvim_buf_set_lines(buf, i - 1, i, false, { new })
				lines[i] = new
			end
		end
	end
end

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("PomIndent", { clear = true }),
	pattern = "xml",
	callback = function(args)
		if vim.fn.fnamemodify(vim.api.nvim_buf_get_name(args.buf), ":t") ~= "pom.xml" then
			return
		end
		for _, line in ipairs(vim.api.nvim_buf_get_lines(args.buf, 0, 50, false)) do
			local indent = line:match("^( +)%S")
			if indent then
				vim.bo[args.buf].shiftwidth = #indent
				vim.bo[args.buf].softtabstop = #indent
				break
			end
		end
		vim.bo[args.buf].indentexpr = "v:lua.pom_indent(v:lnum)"
		-- runtime indent/xml.vim may load after this callback and overwrite it
		vim.schedule(function()
			if vim.api.nvim_buf_is_valid(args.buf) then
				vim.bo[args.buf].indentexpr = "v:lua.pom_indent(v:lnum)"
			end
		end)
	end,
})

vim.api.nvim_create_autocmd("BufEnter", {
	group = vim.api.nvim_create_augroup("PomIndentExpr", { clear = true }),
	callback = function(args)
		if vim.fn.fnamemodify(vim.api.nvim_buf_get_name(args.buf), ":t") == "pom.xml" then
			vim.bo[args.buf].indentexpr = "v:lua.pom_indent(v:lnum)"
		end
	end,
})

vim.keymap.set("n", "<CR>", function()
	local function plain_enter()
		vim.api.nvim_feedkeys(vim.keycode("<CR>"), "n", false)
	end

	if vim.bo.buftype ~= "" then
		return plain_enter()
	end

	if vim.wo.foldmethod == "manual" and vim.treesitter.highlighter.active[vim.api.nvim_get_current_buf()] then
		vim.wo.foldmethod = "expr"
		if vim.bo.filetype == "java" and _G.java_import_fold then
			vim.wo.foldexpr = "v:lua.java_import_fold(v:lnum)"
		elseif vim.bo.filetype == "kotlin" and _G.kotlin_import_fold then
			vim.wo.foldexpr = "v:lua.kotlin_import_fold(v:lnum)"
		else
			vim.wo.foldexpr = "v:lua.vim.treesitter.foldexpr()"
		end
		vim.wo.foldlevel = 99
	end

	if vim.fn.foldlevel(".") > 0 then
		vim.cmd("normal! za")
	else
		plain_enter()
	end
end, { desc = "Toggle fold" })

vim.o.laststatus = 3

local mode_map = {
	["n"] = { "NORMAL", "StatusLineModeNormal" },
	["i"] = { "INSERT", "StatusLineModeInsert" },
	["v"] = { "VISUAL", "StatusLineModeVisual" },
	["V"] = { "V-LINE", "StatusLineModeVisual" },
	["\22"] = { "V-BLOCK", "StatusLineModeVisual" },
	["c"] = { "COMMAND", "StatusLineModeCommand" },
	["R"] = { "REPLACE", "StatusLineModeReplace" },
	["t"] = { "TERMINAL", "StatusLineModeInsert" },
}

local function setup_hl()
	local set_hl = vim.api.nvim_set_hl
	set_hl(0, "StatusLineModeNormal", { fg = "#1e1e2e", bg = "#89b4fa", bold = true })
	set_hl(0, "StatusLineModeInsert", { fg = "#1e1e2e", bg = "#a6e3a1", bold = true })
	set_hl(0, "StatusLineModeVisual", { fg = "#1e1e2e", bg = "#cba6f7", bold = true })
	set_hl(0, "StatusLineModeCommand", { fg = "#1e1e2e", bg = "#fab387", bold = true })
	set_hl(0, "StatusLineModeReplace", { fg = "#1e1e2e", bg = "#f38ba8", bold = true })
	set_hl(0, "StatusLineMuted", { fg = "#cdd6f4", bg = "NONE" })
	set_hl(0, "StatusLineAccent", { fg = "#89b4fa", bg = "NONE" })
	set_hl(0, "StatusLineDiagError", { fg = "#f38ba8", bg = "NONE", bold = true })
	set_hl(0, "StatusLineDiagWarn", { fg = "#fab387", bg = "NONE", bold = true })
	set_hl(0, "StatusLineDiagInfo", { fg = "#89b4fa", bg = "NONE", bold = true })
	set_hl(0, "StatusLineDiagHint", { fg = "#94e2d5", bg = "NONE", bold = true })
end

setup_hl()
vim.api.nvim_create_autocmd("ColorScheme", { callback = setup_hl })

local s = vim.diagnostic.severity
vim.diagnostic.config({
	signs = {
		text = {
			[s.ERROR] = ">>",
			[s.WARN] = ">>",
			[s.INFO] = ">>",
			[s.HINT] = ">>",
		},
		numhl = {
			[s.ERROR] = "DiagnosticSignError",
			[s.WARN] = "DiagnosticSignWarn",
			[s.INFO] = "DiagnosticSignInfo",
			[s.HINT] = "DiagnosticSignHint",
		},
	},
})

local function set_diag_hl()
	local set = vim.api.nvim_set_hl
	set(0, "DiagnosticSignError", { fg = "#ff6188", bold = true })
	set(0, "DiagnosticSignWarn", { fg = "#e6b673", bold = true })
	set(0, "DiagnosticSignInfo", { fg = "#7aa2f7", bold = true })
	set(0, "DiagnosticSignHint", { fg = "#7aa2f7", bold = true })
end

set_diag_hl()
vim.api.nvim_create_autocmd("ColorScheme", { callback = set_diag_hl })
local diagnostic_cache = {}
local lsp_cache = {}

local function refresh_diagnostic_cache(buf)
	if not package.loaded["vim.diagnostic"] then
		local changed = diagnostic_cache[buf] ~= ""
		diagnostic_cache[buf] = ""
		return changed
	end
	local counts = vim.diagnostic.count(buf)
	local parts = {}
	local entries = {
		{ vim.diagnostic.severity.ERROR, "StatusLineDiagError", "●" },
		{ vim.diagnostic.severity.WARN, "StatusLineDiagWarn", "●" },
		{ vim.diagnostic.severity.INFO, "StatusLineDiagInfo", "●" },
		{ vim.diagnostic.severity.HINT, "StatusLineDiagHint", "●" },
	}

	for _, entry in ipairs(entries) do
		local count = counts[entry[1]] or 0
		if count > 0 then
			parts[#parts + 1] = string.format("%%#%s#%s %d%%*", entry[2], entry[3], count)
		end
	end

	local cache = table.concat(parts, " ")
	local changed = diagnostic_cache[buf] ~= cache
	diagnostic_cache[buf] = cache
	return changed
end

local function refresh_lsp_cache(buf)
	if not package.loaded["vim.lsp"] then
		lsp_cache[buf] = "%#StatusLineMuted#󰅛 No LSP%*"
		return
	end

	local clients = vim.lsp.get_clients({ bufnr = buf })
	if #clients == 0 then
		lsp_cache[buf] = "%#StatusLineMuted#󰅛 No LSP%*"
		return
	end

	local names = {}
	for _, client in ipairs(clients) do
		names[#names + 1] = client.name
	end
	lsp_cache[buf] = string.format("%%#StatusLineAccent#󰒋 %s%%*", table.concat(names, ", "))
end

_G.statusline_diagnostics = function()
	local buf = vim.api.nvim_get_current_buf()
	if diagnostic_cache[buf] == nil then
		refresh_diagnostic_cache(buf)
	end
	return diagnostic_cache[buf]
end
_G.statusline_mode = function()
	local m = vim.api.nvim_get_mode().mode
	local mode_info = mode_map[m] or { m:upper(), "StatusLineModeNormal" }
	return string.format("%%#%s# %s %%*", mode_info[2], mode_info[1])
end

_G.statusline_lsp = function()
	local buf = vim.api.nvim_get_current_buf()
	if lsp_cache[buf] == nil then
		refresh_lsp_cache(buf)
	end
	return lsp_cache[buf]
end

local diagnostic_timers = {}
local statusline_diag_group = vim.api.nvim_create_augroup("StatuslineDiagnostics", { clear = true })

local function refresh_statusline_diagnostics(buf)
	if refresh_diagnostic_cache(buf) and buf == vim.api.nvim_get_current_buf() then
		vim.cmd("redrawstatus")
	end
end

local function stop_diagnostic_timer(buf)
	local timer = diagnostic_timers[buf]
	if timer then
		timer:stop()
		diagnostic_timers[buf] = nil
	end
end

local function schedule_diagnostic_refresh(buf)
	if buf ~= vim.api.nvim_get_current_buf() then
		return
	end
	stop_diagnostic_timer(buf)
	diagnostic_timers[buf] = vim.defer_fn(function()
		diagnostic_timers[buf] = nil
		if vim.api.nvim_buf_is_valid(buf) then
			refresh_statusline_diagnostics(buf)
		end
	end, 100)
end

vim.api.nvim_create_autocmd("BufEnter", {
	group = statusline_diag_group,
	callback = function(args)
		stop_diagnostic_timer(args.buf)
		refresh_statusline_diagnostics(args.buf)
	end,
})

vim.api.nvim_create_autocmd("DiagnosticChanged", {
	group = statusline_diag_group,
	callback = function(args)
		schedule_diagnostic_refresh(args.buf)
	end,
})

vim.api.nvim_create_autocmd({ "BufEnter", "LspAttach", "LspDetach" }, {
	callback = function(args)
		local buf = args.buf
		local refresh = function()
			if vim.api.nvim_buf_is_valid(buf) then
				refresh_lsp_cache(buf)
				vim.cmd("redrawstatus")
			end
		end
		if args.event == "LspDetach" then
			vim.schedule(refresh)
		else
			refresh()
		end
	end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
	callback = function(args)
		stop_diagnostic_timer(args.buf)
		diagnostic_cache[args.buf] = nil
		lsp_cache[args.buf] = nil
	end,
})

vim.o.statusline = "%{%v:lua.statusline_mode()%}"
	.. " %#StatusLineMuted#%F%* %m%r"
	.. "%="
	.. "%{%v:lua.statusline_diagnostics()%}"
	.. "   "
	.. "%{%v:lua.statusline_lsp()%}"
	.. " %#StatusLineMuted#│ %y │ %l:%c [%p%%]%*"

vim.opt.complete:remove("i")
vim.opt.nrformats:remove("octal")
vim.o.wildmenu = true

vim.opt.shortmess:append("W")
vim.o.sidescroll = 1
vim.o.sidescrolloff = 2
vim.opt.display:append("lastline")
vim.o.autoread = true
vim.o.history = 1000
vim.o.tabpagemax = 50
vim.opt.sessionoptions:remove("options")
vim.opt.viewoptions:remove("options")
vim.opt.formatoptions:append("j")

vim.keymap.set("n", "<C-L>", function()
	vim.cmd("nohlsearch")
	if vim.fn.has("diff") == 1 then
		vim.cmd("diffupdate")
	end
	return "<C-L>"
end, { expr = true, silent = true, desc = "Clear search highlights" })

vim.keymap.set("i", "<C-U>", "<C-G>u<C-U>")
vim.keymap.set("i", "<C-W>", "<C-G>u<C-W>")

vim.api.nvim_create_user_command("DiffOrig", function()
	vim.cmd("vert new | set bt=nofile | r ++edit # | 0d_ | diffthis | wincmd p | diffthis")
end, { desc = "Compare current buffer to the file on disk" })

vim.g.is_posix = 1
vim.opt.backspace = { "indent", "eol", "start" }
vim.o.smarttab = true

vim.o.incsearch = true

vim.schedule(function()
	vim.diagnostic.config({
		virtual_text = {
			spacing = 2,
			format = function(d)
				local ns = vim.diagnostic.get_namespaces()[d.namespace]
				local ns_name = (ns and ns.name or ""):lower()
				local src = (d.source or ""):lower()
				if src:find("sonar", 1, true) or ns_name:find("sonar", 1, true) then
					local rule = d.code and (" " .. tostring(d.code)) or ""
					return "[Sonar" .. rule .. "] " .. d.message
				end
				return d.message
			end,
		},
		float = { source = true, header = "" },
		update_in_insert = false,
	})
end)

vim.o.updatetime = 300
vim.schedule(function()
	local ok, ui = pcall(require, "vim._core.ui2")
	if not ok then
		ok, ui = pcall(require, "vim._extui")
	end
	if ok then
		ui.enable({
			enable = true,
			msg = {
				targets = "msg",
				timeout = 4000,
			},
		})
	end
end)
vim.o.list = true
vim.opt.listchars = {
	leadmultispace = "│ ",
	tab = "│ ",
}

local deferred_loaded = false
local function load_deferred()
	if deferred_loaded then
		return
	end
	deferred_loaded = true

	local max_treesitter_lines = 10000

	local skip_filetypes = { [""] = true, text = true, conf = true, log = true }

	local attempted = {}

	local function parser_installed(lang)
		return #vim.api.nvim_get_runtime_file("parser/" .. lang .. ".*", false) > 0
	end

	local function ensure_parser(buf, cb)
		local ft = vim.bo[buf].filetype
		local lang = vim.treesitter.language.get_lang(ft)
		if lang and parser_installed(lang) then
			return cb(true)
		end
		if attempted[ft] then
			return cb(false)
		end
		attempted[ft] = true

		local loaded, ts = pcall(function()
			require("lazy").load({ plugins = { "nvim-treesitter" } })
			return require("nvim-treesitter")
		end)
		if not loaded then
			return cb(false)
		end

		lang = vim.treesitter.language.get_lang(ft)
		if not lang then
			return cb(false)
		end
		if parser_installed(lang) then
			return cb(true)
		end

		local okc, available = pcall(ts.get_available)
		if not okc or not vim.list_contains(available, lang) then
			return cb(false)
		end

		vim.notify("Installing treesitter parser: " .. lang)
		ts.install({ lang }):await(function()
			vim.schedule(function()
				cb(parser_installed(lang))
			end)
		end)
	end

	local function fold_imports(buf)
		if not vim.api.nvim_buf_is_valid(buf) then
			return
		end
		local lines = vim.api.nvim_buf_get_lines(buf, 0, 200, false)
		local first, last
		for i, l in ipairs(lines) do
			if l:match("^import%s") then
				first = first or i
				last = i
			elseif first and l:match("%S") and not l:match("^%s*//") then
				break
			end
		end
		if not first or last == first then
			return
		end

		for _, win in ipairs(vim.fn.win_findbuf(buf)) do
			vim.api.nvim_win_call(win, function()
				if vim.wo.foldmethod == "manual" then
					vim.cmd(("%d,%dfold"):format(first, last))
				else
					pcall(vim.cmd, ("%d,%dfoldclose"):format(first, last))
				end
			end)
		end
	end
	local java_fold_cache = {}
	local function sync_java_fold_level(buf, lnum)
		local tick = vim.api.nvim_buf_get_changedtick(buf)
		local cached = java_fold_cache[buf]
		if not cached or cached.tick ~= tick then
			local levels = {}
			local ok = pcall(function()
				local parser = vim.treesitter.get_parser(buf)
				local Range = require("vim.treesitter._range")
				parser:parse()
				local enter_counts, leave_counts = {}, {}
				local line_count = vim.api.nvim_buf_line_count(buf)
				parser:for_each_tree(function(tree, ltree)
					local query = vim.treesitter.query.get(ltree:lang(), "folds")
					if query then
						for _, match, metadata in query:iter_matches(tree:root(), buf) do
							for id, nodes in pairs(match) do
								if query.captures[id] == "fold" then
									local start, _, stop, stop_col =
										Range.unpack4(vim.treesitter.get_range(nodes[1], buf, metadata[id]))
									if #nodes > 1 then
										local end_range = vim.treesitter.get_range(nodes[#nodes], buf, metadata[id])
										_, _, stop, stop_col = Range.unpack4(end_range)
									end
									if stop_col == 0 then
										stop = stop - 1
									end
									if stop - start + 1 > vim.wo.foldminlines then
										enter_counts[start + 1] = (enter_counts[start + 1] or 0) + 1
										leave_counts[stop + 1] = (leave_counts[stop + 1] or 0) + 1
									end
								end
							end
						end
					end
				end)
				local nestmax = vim.wo.foldnestmax
				local level = 0
				for i = 1, line_count do
					level = level - (leave_counts[i] or 0) + (enter_counts[i] or 0)
					levels[i] = math.min(level, nestmax)
				end
			end)
			if not ok then
				levels = {}
			end
			cached = { tick = tick, levels = levels }
			java_fold_cache[buf] = cached
		end
		return cached.levels[lnum] or 0
	end

	function _G.java_import_fold(lnum)
		local line = vim.fn.getline(lnum)
		if line:match("^import%s") then
			return 1
		end
		if lnum > 1 and vim.fn.getline(lnum - 1):match("^import%s") then
			if line:match("^%s*$") then
				for n = lnum + 1, math.min(lnum + 3, vim.api.nvim_buf_line_count(0)) do
					local nxt = vim.fn.getline(n)
					if nxt:match("^import%s") then
						return 1
					end
					if nxt:match("%S") then
						break
					end
				end
			end
			return 0
		end
		return sync_java_fold_level(vim.api.nvim_get_current_buf(), lnum)
	end

	vim.api.nvim_create_autocmd("FileType", {
		pattern = "*",
		callback = function(args)
			local buf = args.buf
			local ft = vim.bo[buf].filetype
			if skip_filetypes[ft] then
				return
			end

			local is_diffview_buf = vim.api.nvim_buf_get_name(buf):match("^diffview://") ~= nil

			if vim.bo[buf].buftype ~= "" or vim.api.nvim_buf_line_count(buf) > max_treesitter_lines then
				local lang = vim.treesitter.language.get_lang(ft)
				if not is_diffview_buf and lang and parser_installed(lang) then
					vim.opt_local.foldmethod = "manual"
				end
				return
			end

			vim.defer_fn(function()
				if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
					return
				end

				ensure_parser(buf, function(available)
					if not available then
						return
					end
					if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
						return
					end

					local ok = pcall(vim.treesitter.start, buf)

					if ft == "java" and not is_diffview_buf then
						for _, win in ipairs(vim.fn.win_findbuf(buf)) do
							local tab = vim.api.nvim_win_get_tabpage(win)
							if not vim.t[tab].diffview_view_initialized then
								if ok then
									vim.wo[win].foldmethod = "expr"
									vim.wo[win].foldexpr = "v:lua.java_import_fold(v:lnum)"
									vim.wo[win].foldenable = true
									vim.wo[win].foldlevel = 99
								else
									vim.wo[win].foldmethod = "manual"
								end
							end
						end
						fold_imports(buf)
					elseif ft ~= "kotlin" then
						for _, win in ipairs(vim.fn.win_findbuf(buf)) do
							if
								vim.wo[win].foldmethod == "expr"
								and vim.wo[win].foldexpr == "v:lua.vim.treesitter.foldexpr()"
							then
								vim.wo[win].foldmethod = "manual"
								vim.wo[win].foldexpr = "0"
							end
						end
					end
				end)
			end, 30)
		end,
	})

	function _G.kotlin_import_fold(lnum)
		return vim.fn.getline(lnum):match("^import%s") and 1 or 0
	end

	vim.api.nvim_create_autocmd("FileType", {
		pattern = "kotlin",
		callback = function(a)
			if vim.bo[a.buf].buftype ~= "" then
				return
			end
			vim.opt_local.foldmethod = "expr"
			vim.opt_local.foldexpr = "v:lua.kotlin_import_fold(v:lnum)"
			vim.opt_local.foldlevel = 0
			vim.opt_local.foldenable = true
		end,
	})

	local import_filetypes = { kotlin = true, java = true }

	local function find_import_block(buf)
		local first, last, lines
		for i, l in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 200, false)) do
			if l:match("^import%s") then
				first = first or i
				last = i
				lines = lines or {}
				lines[#lines + 1] = i
			elseif first and l:match("%S") and not l:match("^%s*//") then
				break
			end
		end
		return first, last, lines
	end

	local function close_imports(buf, force)
		if vim.api.nvim_get_current_buf() ~= buf then
			return
		end

		local first, last, lines = find_import_block(buf)
		if not first or first == last then
			return
		end

		if not force then
			local row = vim.api.nvim_win_get_cursor(0)[1]
			if row >= first and row <= last then
				return
			end
		end

		for _, win in ipairs(vim.fn.win_findbuf(buf)) do
			vim.api.nvim_win_call(win, function()
				local was_insert = vim.api.nvim_get_mode().mode:sub(1, 1) == "i"
				local saved_cursor = vim.api.nvim_win_get_cursor(win)
				if vim.wo.foldmethod == "manual" then
					if vim.fn.foldclosed(first) == -1 then
						vim.cmd(("%d,%dfold"):format(first, last))
					end
					vim.cmd(("silent! %dfoldclose"):format(first))
				else
					pcall(function()
						local parser = vim.treesitter.get_parser(buf)
						if parser then
							parser:parse()
						end
					end)
					local prev = nil
					for _, lnum in ipairs(lines) do
						if prev == nil or lnum ~= prev + 1 then
							pcall(vim.cmd, ("silent! %dfoldclose"):format(lnum))
						end
						prev = lnum
					end
				end
				if was_insert then
					local now = vim.api.nvim_win_get_cursor(win)
					if
						now[1] == saved_cursor[1]
						and now[2] ~= saved_cursor[2]
						and vim.fn.foldclosed(saved_cursor[1]) == -1
					then
						vim.api.nvim_win_set_cursor(win, saved_cursor)
					end
				end
			end)
		end
	end

	_G.close_imports_for_buf = function(buf)
		close_imports(buf, true)
	end
	local import_counts, import_pending = {}, {}

	local function ensure_imports_folded(buf)
		if not import_filetypes[vim.bo[buf].filetype] then
			return
		end
		if vim.api.nvim_get_current_buf() ~= buf then
			return
		end
		local first, last = find_import_block(buf)
		if not first or first == last then
			return
		end
		for _, win in ipairs(vim.fn.win_findbuf(buf)) do
			local open = false
			vim.api.nvim_win_call(win, function()
				for i = first, last do
					if vim.fn.foldclosed(i) == -1 then
						open = true
						break
					end
				end
			end)
			if open then
				close_imports(buf, true)
				return
			end
		end
	end

	local function refold_retries(buf)
		for _, ms in ipairs({ 50, 250, 600, 1200, 2000 }) do
			vim.defer_fn(function()
				if vim.api.nvim_buf_is_valid(buf) then
					ensure_imports_folded(buf)
				end
			end, ms)
		end
	end

	local function check_imports(buf, leaving_insert, force)
		if not import_filetypes[vim.bo[buf].filetype] then
			return
		end

		local n = 0
		for _, l in ipairs(vim.api.nvim_buf_get_lines(buf, 0, 200, false)) do
			if l:match("^import%s") then
				n = n + 1
			end
		end

		if import_counts[buf] ~= n then
			import_counts[buf] = n
			import_pending[buf] = true
			if force then
				vim.defer_fn(function()
					if vim.api.nvim_buf_is_valid(buf) then
						close_imports(buf, true)
					end
				end, 50)
				vim.defer_fn(function()
					if vim.api.nvim_buf_is_valid(buf) then
						close_imports(buf, true)
					end
				end, 250)
			else
				vim.schedule(function()
					close_imports(buf, force)
				end)
			end
		end

		if leaving_insert and import_pending[buf] then
			import_pending[buf] = nil
			vim.schedule(function()
				close_imports(buf, force)
			end)
		end

		if force then
			refold_retries(buf)
		end
	end

	vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
		callback = function(a)
			check_imports(a.buf, a.event == "InsertLeave", a.event == "TextChanged")
		end,
	})

	vim.api.nvim_create_autocmd("User", {
		pattern = "BlinkCmpMenuClose",
		callback = function()
			local buf = vim.api.nvim_get_current_buf()
			if vim.bo[buf].buftype == "" then
				check_imports(buf, false)
			end
		end,
	})

	local import_generations = {}

	vim.api.nvim_create_autocmd("User", {
		pattern = "BlinkCmpAccept",
		callback = function()
			local buf = vim.api.nvim_get_current_buf()
			if not import_filetypes[vim.bo[buf].filetype] then
				return
			end
			vim.schedule(function()
				if not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				close_imports(buf, true)
				local _, _, lines = find_import_block(buf)
				import_counts[buf] = lines and #lines or 0
				import_pending[buf] = nil
			end)
		end,
	})

	vim.api.nvim_create_autocmd("TextChangedI", {
		callback = function(a)
			if not import_filetypes[vim.bo[a.buf].filetype] then
				return
			end
			local buf = a.buf
			local generation = (import_generations[buf] or 0) + 1
			import_generations[buf] = generation
			vim.defer_fn(function()
				if import_generations[buf] ~= generation then
					return
				end
				if vim.api.nvim_buf_is_valid(buf) then
					check_imports(buf, false)
				end
			end, 150)
		end,
	})

	local import_attached = {}
	local on_import_lines = vim.schedule_wrap(function(buf)
		local generation = (import_generations[buf] or 0) + 1
		import_generations[buf] = generation
		vim.defer_fn(function()
			if import_generations[buf] ~= generation then
				return
			end
			if not vim.api.nvim_buf_is_valid(buf) then
				return
			end
			local mode = vim.api.nvim_get_mode().mode
			check_imports(buf, false, mode:sub(1, 1) ~= "i")
		end, 50)
	end)

	local function attach_import_watch(buf)
		if import_attached[buf] or not import_filetypes[vim.bo[buf].filetype] then
			return
		end
		import_attached[buf] = true
		vim.api.nvim_buf_attach(buf, false, {
			on_lines = function(_, b)
				on_import_lines(b)
			end,
			on_detach = function(_, b)
				import_attached[b] = nil
			end,
		})
		local function refold_soon()
			vim.defer_fn(function()
				if vim.api.nvim_buf_is_valid(buf) then
					close_imports(buf, true)
				end
			end, 30)
			refold_retries(buf)
		end
		vim.keymap.set({ "n", "x" }, "u", function()
			refold_soon()
			return (vim.v.count > 0 and vim.v.count or 1) .. "u"
		end, { buffer = buf, expr = true, silent = true, desc = "Undo (refold imports)" })
		vim.keymap.set({ "n", "x" }, "<C-r>", function()
			refold_soon()
			return (vim.v.count > 0 and vim.v.count or 1) .. vim.api.nvim_replace_termcodes("<C-r>", true, false, true)
		end, { buffer = buf, expr = true, silent = true, desc = "Redo (refold imports)" })
	end

	vim.api.nvim_create_autocmd({ "FileType", "BufEnter" }, {
		callback = function(a)
			attach_import_watch(a.buf)
		end,
	})

	vim.api.nvim_create_autocmd("BufWipeout", {
		callback = function(a)
			import_counts[a.buf], import_pending[a.buf] = nil, nil
			import_generations[a.buf] = nil
			import_attached[a.buf] = nil
			java_fold_cache[a.buf] = nil
		end,
	})
	--tabline
	local file_icons = {
		lua = { icon = "", color = "#51A0CF" },
		vim = { icon = "", color = "#019833" },
		py = { icon = "", color = "#FFBC03" },
		js = { icon = "", color = "#CBCB41" },
		ts = { icon = "", color = "#519ABA" },
		jsx = { icon = "", color = "#20C2E3" },
		tsx = { icon = "", color = "#1354BF" },
		html = { icon = "", color = "#E44D26" },
		css = { icon = "", color = "#663399" },
		scss = { icon = "", color = "#F55385" },
		json = { icon = "", color = "#CBCB41" },
		md = { icon = "", color = "#DDDDDD" },
		markdown = { icon = "", color = "#DDDDDD" },
		txt = { icon = "󰈙", color = "#89E051" },
		java = { icon = "", color = "#CC3E44" },
		kt = { icon = "", color = "#7F52FF" },
		go = { icon = "", color = "#00ADD8" },
		rs = { icon = "", color = "#DEA584" },
		c = { icon = "", color = "#599EFF" },
		h = { icon = "", color = "#A074C4" },
		cpp = { icon = "", color = "#519ABA" },
		sh = { icon = "", color = "#4D5A5E" },
		bash = { icon = "", color = "#89E051" },
		zsh = { icon = "", color = "#89E051" },
		yaml = { icon = "", color = "#D70000" },
		yml = { icon = "", color = "#D70000" },
		sql = { icon = "", color = "#DAD8D8" },
		dockerfile = { icon = "󰡨", color = "#458EE6" },
		makefile = { icon = "", color = "#6D8086" },
		default = { icon = "", color = "#6D8086" },
	}

	local icon_hl_cache = {}

	local function icon_hl(color, selected)
		local group = "BufTabIcon" .. (selected and "Sel" or "Norm") .. color:gsub("#", "")
		if not icon_hl_cache[group] then
			local base = vim.api.nvim_get_hl(0, {
				name = selected and "TabLineSel" or "TabLine",
				link = false,
			})
			local highlight = { fg = color }
			if base.bg then
				highlight.bg = base.bg
			end
			vim.api.nvim_set_hl(0, group, highlight)
			icon_hl_cache[group] = true
		end
		return group
	end

	vim.api.nvim_create_autocmd("ColorScheme", {
		callback = function()
			icon_hl_cache = {}
		end,
	})

	local tabline_cache = {}

	local function tabline_info(buf)
		local path = vim.api.nvim_buf_get_name(buf)
		local cached = tabline_cache[buf]
		if cached and cached.path == path then
			return cached
		end

		local name = vim.fn.fnamemodify(path, ":t")
		local info = {
			path = path,
			name = name == "" and "[No Name]" or name,
			icon = file_icons[name:lower()] or file_icons[vim.fn.fnamemodify(name, ":e"):lower()] or file_icons.default,
		}
		tabline_cache[buf] = info
		return info
	end

	vim.api.nvim_create_autocmd("BufWipeout", {
		callback = function(args)
			tabline_cache[args.buf] = nil
		end,
	})
	local tabline_rendered = nil
	local function invalidate_tabline()
		tabline_rendered = nil
	end

	vim.api.nvim_create_autocmd(
		{ "BufEnter", "BufWritePost", "BufDelete", "BufWipeout", "BufFilePost", "BufNewFile" },
		{
			callback = invalidate_tabline,
		}
	)

	vim.api.nvim_create_autocmd("OptionSet", {
		pattern = "modified",
		callback = function()
			invalidate_tabline()
			vim.cmd.redrawtabline()
		end,
	})

	function _G.buftabline()
		if tabline_rendered then
			return tabline_rendered
		end
		local s = {}
		local current = vim.api.nvim_get_current_buf()

		for _, buf in ipairs(vim.api.nvim_list_bufs()) do
			if vim.bo[buf].buflisted and vim.api.nvim_buf_get_name(buf) ~= "" then
				local info = tabline_info(buf)
				local selected = buf == current
				local hl = selected and "%#TabLineSel#" or "%#TabLine#"

				local icon_part = "%#" .. icon_hl(info.icon.color, selected) .. "#" .. info.icon.icon .. hl .. " "

				local name = info.name
				name = name:gsub("%%", "%%%%")
				if vim.bo[buf].modified then
					name = name .. " ●"
				end

				s[#s + 1] = string.format("%s%%%d@v:lua.buftab_click@ %s%s %%X", hl, buf, icon_part, name)
			end
		end

		tabline_rendered = table.concat(s) .. "%#TabLineFill#"
		return tabline_rendered
	end

	function _G.buftab_click(buf)
		vim.api.nvim_set_current_buf(buf)
	end

	vim.o.showtabline = 2
	vim.o.tabline = "%!v:lua.buftabline()"

	vim.api.nvim_create_autocmd("BufEnter", {
		callback = function()
			for _, b in ipairs(vim.api.nvim_list_bufs()) do
				if
					b ~= vim.api.nvim_get_current_buf()
					and vim.bo[b].buflisted
					and vim.api.nvim_buf_get_name(b) == ""
					and not vim.bo[b].modified
					and vim.bo[b].buftype == ""
				then
					vim.bo[b].buflisted = false
				end
			end
		end,
	})

	vim.keymap.set("n", "<Tab>", "<cmd>bnext<cr>", { desc = "Next buffer" })
	vim.keymap.set("n", "<S-Tab>", "<cmd>bprevious<cr>", { desc = "Prev buffer" })
	local function close_buffer()
		local cur = vim.api.nvim_get_current_buf()

		local bufs = vim.tbl_filter(function(b)
			return vim.bo[b].buflisted
		end, vim.api.nvim_list_bufs())

		if #bufs > 1 then
			local idx
			for i, b in ipairs(bufs) do
				if b == cur then
					idx = i
					break
				end
			end
			if idx then
				local target = bufs[idx - 1] or bufs[idx + 1]

				for _, win in ipairs(vim.fn.win_findbuf(cur)) do
					vim.api.nvim_win_set_buf(win, target)
				end
			end
		end

		if vim.api.nvim_buf_is_valid(cur) then
			local ok, err = pcall(vim.cmd.bdelete, cur)
			if not ok then
				vim.notify(err, vim.log.levels.WARN)
			end
		end
	end

	vim.keymap.set("n", "<leader>x", close_buffer, { desc = "Close buffer" })
	--codeaction
	vim.schedule(function()
		vim.ui.select = function(items, opts, on_choice)
			opts = opts or {}
			if #items == 0 then
				return
			end

			local format_item = opts.format_item or tostring
			local lines = {}
			for i, item in ipairs(items) do
				table.insert(lines, string.format(" %d. %s ", i, format_item(item)))
			end

			local max_width = 0
			for _, line in ipairs(lines) do
				if #line > max_width then
					max_width = #line
				end
			end
			-- The prompt is the window title; size for it too, otherwise long
			-- prompts (entity names etc.) get clipped at the default width 30.
			local prompt_width = vim.fn.strdisplaywidth(opts.prompt or "") + 4
			local width = math.min(math.max(max_width + 2, 30, prompt_width), math.max(vim.o.columns - 4, 10))
			local height = #lines

			local buf = vim.api.nvim_create_buf(false, true)
			vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)

			local win = vim.api.nvim_open_win(buf, true, {
				relative = "editor",
				row = math.floor((vim.o.lines - height) / 2),
				col = math.floor((vim.o.columns - width) / 2),
				width = width,
				height = height,
				style = "minimal",
				border = "rounded",
				title = opts.prompt or " Select ",
				title_pos = "center",
			})

			local close = function(choice_index)
				if vim.api.nvim_win_is_valid(win) then
					vim.api.nvim_win_close(win, true)
				end
				if choice_index then
					on_choice(items[choice_index], choice_index)
				else
					on_choice(nil, nil)
				end
			end

			vim.keymap.set("n", "<CR>", function()
				close(vim.api.nvim_win_get_cursor(win)[1])
			end, { buffer = buf, silent = true })

			vim.keymap.set("n", "q", function()
				close(nil)
			end, { buffer = buf, silent = true })
			vim.keymap.set("n", "<Esc>", function()
				close(nil)
			end, { buffer = buf, silent = true })

			for i = 1, math.min(#items, 9) do
				vim.keymap.set("n", tostring(i), function()
					close(i)
				end, { buffer = buf, silent = true })
			end
		end
	end)
	--search highlight
	local timer = vim.uv.new_timer()
	local count_ns = vim.api.nvim_create_namespace("search_count")
	vim.api.nvim_set_hl(0, "SearchCount", { fg = "#1e1e2e", bg = "#f9e2af", bold = true })

	local function clear_count()
		vim.api.nvim_buf_clear_namespace(0, count_ns, 0, -1)
	end

	local function show_count()
		clear_count()
		if vim.v.hlsearch == 0 then
			return
		end

		local ok, sc = pcall(vim.fn.searchcount, { maxcount = 0, timeout = 100, recompute = 1 })
		if not ok or not sc.total or sc.total == 0 then
			return
		end

		local pos = vim.fn.searchpos(vim.fn.getreg("/"), "cenW")
		local lnum, endcol = pos[1], pos[2]
		if lnum == 0 then
			return
		end

		local line = vim.api.nvim_buf_get_lines(0, lnum - 1, lnum, false)[1] or ""
		local col = endcol + vim.str_utf_end(line, endcol)

		vim.api.nvim_buf_set_extmark(0, count_ns, lnum - 1, math.min(col, #line), {
			virt_text = { { string.format(" %d/%d ", sc.current, sc.total), "SearchCount" } },
			virt_text_pos = "inline",
		})
	end

	local function clear_later()
		timer:stop()
		timer:start(
			2000,
			0,
			vim.schedule_wrap(function()
				vim.cmd("nohlsearch")
				clear_count()
			end)
		)
	end

	local function after_search()
		show_count()
		clear_later()
	end

	vim.api.nvim_create_autocmd("CmdlineLeave", {
		pattern = { "/", "?" },
		callback = function()
			if not vim.v.event.abort then
				vim.schedule(after_search)
			end
		end,
	})

	for _, key in ipairs({ "n", "N", "*", "#" }) do
		vim.keymap.set("n", key, function()
			vim.schedule(after_search)
			return key
		end, { expr = true })
	end
	vim.keymap.set("n", "n", function()
		if pcall(vim.cmd, "normal! " .. vim.v.count1 .. "n") then
			vim.schedule(after_search)
		else
			vim.cmd("normal %")
		end
	end)

	vim.api.nvim_create_autocmd({ "CursorMoved", "InsertEnter" }, {
		callback = clear_count,
	})
	--comment
	vim.keymap.set("n", "<leader>/", "gcc", { remap = true, desc = "Toggle comment" })
	vim.keymap.set("x", "<leader>/", "gc", { remap = true, desc = "Toggle comment" })
	--lspstuff
	vim.opt.completeopt = { "menu", "menuone", "noinsert", "fuzzy" }
	vim.filetype.add({ extension = { drl = "drools" } })
	vim.filetype.add({
		pattern = {
			[".*/%.github/workflows/.*%.ya?ml"] = "yaml.github",
			[".*/%.github/actions/.*%.ya?ml"] = "yaml.github",
		},
	})
	vim.filetype.add({
		pattern = {
			[".*/templates/.*%.tpl"] = "helm",
			[".*/templates/.*%.ya?ml"] = "helm",
			[".*/templates/.*%.txt"] = "helm",
			["helmfile.*%.ya?ml"] = "helm",
			["helmfile.*%.ya?ml.gotmpl"] = "helm",
			["values.*%.yaml"] = "yaml.helm-values",
		},
	})
	vim.filetype.add({
		filename = {
			["Jenkinsfile"] = "groovy",
		},
		pattern = {
			["Jenkinsfile.*"] = "groovy",
			[".*%.jenkinsfile"] = "groovy",
		},
	})
	vim.api.nvim_create_autocmd("LspAttach", {
		callback = function(args)
			vim.lsp.inlay_hint.enable(true, { bufnr = args.buf })
		end,
	})
	local _ = vim.lsp.inlay_hint
	local fix_ns = vim.api.nvim_create_namespace("user_inlay_hint_gravity")
	local inlay_fix_last = {}
	vim.api.nvim_set_decoration_provider(fix_ns, {
		on_win = function(_, winid, bufnr, topline, botline)
			if not vim.lsp.inlay_hint.is_enabled({ bufnr = bufnr }) then
				return
			end
			local key = bufnr .. ":" .. topline .. ":" .. botline .. ":" .. vim.api.nvim_buf_get_changedtick(bufnr)
			if inlay_fix_last[winid] == key then
				return true
			end
			inlay_fix_last[winid] = key
			for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr })) do
				local ns = vim.api.nvim_create_namespace("nvim.lsp.inlay_hint:" .. client.id)
				if ns then
					local marks = vim.api.nvim_buf_get_extmarks(
						bufnr,
						ns,
						{ topline, 0 },
						{ botline + 1, 0 },
						{ details = true }
					)
					for _, m in ipairs(marks) do
						local d = m[4]
						if d.right_gravity ~= false and d.virt_text then
							pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, m[2], m[3], {
								id = m[1],
								virt_text = d.virt_text,
								virt_text_pos = d.virt_text_pos or "inline",
								hl_group = d.hl_group,
								priority = d.priority,
								right_gravity = false,
							})
						end
					end
				end
			end
		end,
	})
end

vim.schedule(load_deferred)
return { load_deferred = load_deferred }

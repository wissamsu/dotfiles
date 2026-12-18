local drools_lsp_jar = vim.fn.stdpath("data") .. "/drools-lsp/drools-lsp-server-jar-with-dependencies.jar"
if vim.fn.filereadable(drools_lsp_jar) == 0 then
	drools_lsp_jar = vim.fn.stdpath("data") .. "/mason/packages/drools-lsp/drools-lsp-server-jar-with-dependencies.jar"
end

vim.lsp.config("drools_lsp", {
	cmd = {
		"java",
		"-Ddrools.lsp.logLevel=INFO",
		"-Ddrools.lsp.lint.missingEnd=warning",
		"-Ddrools.lsp.lint.missingSeparator=warning",
		"-Ddrools.lsp.lint.missingSemicolon=warning",
		"-Ddrools.lsp.lint.unbalancedParens=warning",
		"-Ddrools.lsp.lint.unknownTypes=warning",
		"-Ddrools.lsp.lint.unknownImports=warning",
		"-Ddrools.lsp.lint.unknownMembers=warning",
		"-Ddrools.lsp.lint.undefinedVariables=warning",
		"-Ddrools.lsp.lint.mvelPropertyAccess=off",
		"-jar",
		drools_lsp_jar,
	},
	filetypes = { "drools" },
	root_markers = { "pom.xml", "kmodule.xml", ".git" },
})
vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("DroolsTS", { clear = true }),
	pattern = "drools",
	callback = function()
		pcall(vim.treesitter.start, 0, "java")
	end,
})

local function trim_indent(line)
	return (line:gsub("^%s+", ""))
end

local function starts_keyword(line, kw)
	if line:sub(1, #kw) ~= kw then
		return false
	end
	local nextc = line:sub(#kw + 1, #kw + 1)
	return nextc == "" or not nextc:match("[%w_]")
end

local function rule_line_indent(lnum)
	for i = lnum, 1, -1 do
		local l = trim_indent(vim.fn.getline(i))
		if starts_keyword(l, "rule") or starts_keyword(l, "query") then
			return vim.fn.indent(i)
		end
	end
	return 0
end

function _G.drools_indent(lnum)
	local sw = vim.bo.shiftwidth > 0 and vim.bo.shiftwidth or vim.bo.tabstop
	local prev = vim.fn.prevnonblank(lnum - 1)
	if prev == 0 then
		return 0
	end
	local prev_line = vim.fn.getline(prev)
	local p = trim_indent(prev_line)
	local base = vim.fn.indent(prev)
	local cur = trim_indent(vim.fn.getline(lnum))

	if starts_keyword(cur, "end") then
		return rule_line_indent(prev)
	end
	if cur:match("^%)") then
		return math.max(base - sw, 0)
	end
	if starts_keyword(cur, "when") or starts_keyword(cur, "then") then
		return rule_line_indent(prev) + sw
	end

	local opens = select(2, p:gsub("%(", "")) - select(2, p:gsub("%)", ""))
	if
		starts_keyword(p, "rule")
		or starts_keyword(p, "query")
		or starts_keyword(p, "when")
		or starts_keyword(p, "then")
		or opens > 0
	then
		return base + sw
	end
	return base
end

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("DroolsIndent", { clear = true }),
	pattern = "drools",
	callback = function(args)
		local bo = vim.bo[args.buf]
		bo.indentexpr = "v:lua.drools_indent(v:lnum)"
		bo.indentkeys = "o,O,=end,=then,=when,0},0),0]"
		bo.smartindent = false
		bo.cindent = false
	end,
})

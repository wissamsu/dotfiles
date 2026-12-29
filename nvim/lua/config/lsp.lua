local by_ft = {
	sh = { "bash" },
	bash = { "bash" },
	lua = { "lua_ls" },
	nix = { "nix" },
	drools = { "drools" },
	json = { "json" },
	jsonc = { "json" },
	sql = { "sql" },
	mysql = { "sql" },
	plsql = { "sql" },
	toml = { "taplo" },
	helm = { "helm" },
	yaml = { "yaml", "java", "camel" },
	yml = { "yaml", "java", "camel" },
	xml = { "camel" },
	["yaml.docker-compose"] = { "yaml", "docker" },
	["yaml.gitlab"] = { "yaml" },
	["yaml.helm-values"] = { "yaml" },
	["yaml.github"] = { "gh_actions" },
	groovy = { "groovy" },
	Jenkinsfile = { "groovy" },
	graphql = { "graphql" },
	html = { "html", "angular", "emmet", "tailwind" },
	htmlangular = { "angular", "emmet", "tailwind" },
	css = { "css", "emmet", "tailwind" },
	scss = { "css", "emmet", "tailwind" },
	less = { "css", "emmet", "tailwind" },
	javascript = { "typescript", "eslint", "tailwind" },
	javascriptreact = { "typescript", "eslint", "emmet", "tailwind" },
	typescript = { "typescript", "angular", "eslint", "tailwind" },
	typescriptreact = { "typescript", "angular", "eslint", "emmet", "tailwind" },
	vue = { "vue", "eslint", "emmet", "tailwind" },
	proto = { "buf" },
	cmake = { "cmake" },
	dockerfile = { "docker" },
	terraform = { "terraform" },
	["terraform-vars"] = { "terraform" },
	tf = { "terraform" },
	tfvars = { "terraform" },
	make = { "autotools" },
	automake = { "autotools" },
	config = { "autotools" },
	kotlin = { "kotlin" },
	python = { "python", "ruff" },
	properties = { "java", "camel" },
	jproperties = { "java" },
	java = { "java", "camel" },
	c = { "clangd" },
	cpp = { "clangd" },
	objc = { "clangd" },
	objcpp = { "clangd" },
	cuda = { "clangd" },
}

local servers_by_module = {
	bash = { "bashls" },
	lua_ls = { "lua_ls" },
	nix = { "nil" },
	drools = { "drools_lsp" },
	json = { "jsonls" },
	sql = { "postgres_ls" },
	taplo = { "taplo" },
	helm = { "helm_ls" },
	yaml = {},
	groovy = { "groovyls" },
	gh_actions = { "gh_actions_ls" },
	graphql = { "graphql" },
	html = { "html" },
	css = { "cssls" },
	typescript = { "ts_ls" },
	angular = { "angularls" },
	eslint = { "eslint" },
	emmet = { "emmet" },
	tailwind = { "tailwind" },
	buf = { "buf_ls" },
	cmake = { "neocmakelsp" },
	docker = { "dockerls", "docker_compose_ls" },
	terraform = { "terraformls" },
	autotools = { "autotools_ls" },
	kotlin = { "kotlin_lsp" },
	python = { "basedpyright" },
	ruff = { "ruff" },
	vue = { "vue_ls" },
	camel = {}, -- self-enables from config.lsp.camel only in Camel projects
	java = { "jdtls", "springls" },
	clangd = { "clangd" },
}

local loaded_modules = {}
local marker_cache = {}
local function has_marker(dir, names)
	local key = dir .. "|" .. table.concat(names, ",")
	if marker_cache[key] == nil then
		marker_cache[key] = #vim.fs.find(names, { path = dir, upward = true }) > 0
	end
	return marker_cache[key]
end

local function in_angular_workspace(bufnr)
	local name = bufnr and vim.api.nvim_buf_get_name(bufnr) or ""
	local dir = name ~= "" and vim.fs.dirname(name) or vim.fn.getcwd()
	return has_marker(dir, { "angular.json", "nx.json" })
end

local function load_for_ft(ft, bufnr)
	local mods = ft and by_ft[ft]
	if not mods then
		return
	end
	for _, m in ipairs(mods) do
		if m == "angular" and ft ~= "htmlangular" and not in_angular_workspace(bufnr) then
		elseif not loaded_modules[m] then
			local module = "config.lsp." .. m
			local ok, err = pcall(require, module)
			if ok then
				loaded_modules[m] = true
				local servers = servers_by_module[m]
				if servers and #servers > 0 then
					vim.lsp.enable(servers)
				end
			else
				package.loaded[module] = nil
				vim.notify(module .. ": " .. err, vim.log.levels.ERROR)
			end
		end
	end
end

vim.api.nvim_create_autocmd("BufReadPre", {
	group = vim.api.nvim_create_augroup("LspLazyModulesByExt", { clear = true }),
	callback = function(args)
		local name = vim.api.nvim_buf_get_name(args.buf)
		if name == "" then
			return
		end
		local ok, ft = pcall(vim.filetype.match, { buf = args.buf, filename = name })
		if ok and ft then
			load_for_ft(type(ft) == "table" and ft[1] or ft, args.buf)
		end
	end,
})

vim.api.nvim_create_autocmd("FileType", {
	group = vim.api.nvim_create_augroup("LspLazyModulesByFt", { clear = true }),
	callback = function(args)
		load_for_ft(vim.bo[args.buf].filetype, args.buf)
	end,
})

local format_excluded_clients = {
	apache_camel = true,
	clangd = true,
	jdtls = true,
	lua_ls = true,
	["nil"] = true, -- nixfmt (options.lua) is the single formatter on save for nix
	groovyls = true,
	kotlin_lsp = true,
	postgres_ls = true,
}
local prettier_exts = {
	js = true,
	mjs = true,
	cjs = true,
	jsx = true,
	ts = true,
	tsx = true,
	mts = true,
	cts = true,
	html = true,
	css = true,
	scss = true,
	less = true,
	json = true,
	jsonc = true,
	vue = true,
}
local function format_client_priority(client, bufnr)
	local ft = vim.bo[bufnr].filetype
	if client.name == "ruff" then
		return 1
	end
	if ft == "yaml.docker-compose" and client.name == "docker_compose_ls" then
		return 1
	end
	if client.name == "yamlls" then
		return 2
	end
	return 100
end

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("GenericLspFormatOnSave", { clear = true }),
	callback = function(args)
		local bufnr = args.buf
		vim.api.nvim_create_autocmd("BufWritePost", {
			group = vim.api.nvim_create_augroup("GenericLspFormat" .. bufnr, { clear = true }),
			buffer = bufnr,
			callback = function()
				if not vim.b[bufnr]._save_had_changes then
					return
				end
				local name = vim.api.nvim_buf_get_name(bufnr)
				if name ~= "" and prettier_exts[vim.fn.fnamemodify(name, ":e")] then
					return
				end
				if vim.bo[bufnr].filetype == "groovy" then
					return
				end

				local candidates = {}
				for _, client in ipairs(vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/formatting" })) do
					if not format_excluded_clients[client.name] then
						candidates[#candidates + 1] = client
					end
				end
				if #candidates == 0 then
					return
				end
				table.sort(candidates, function(a, b)
					return format_client_priority(a, bufnr) < format_client_priority(b, bufnr)
				end)
				local client = candidates[1]
				local tick = vim.api.nvim_buf_get_changedtick(bufnr)

				local params = vim.lsp.util.make_formatting_params()
				params.textDocument = vim.lsp.util.make_text_document_params(bufnr)

				client:request("textDocument/formatting", params, function(err, edits)
					if err or not edits or #edits == 0 then
						return
					end
					if not vim.api.nvim_buf_is_valid(bufnr) then
						return
					end
					if vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
						return
					end

					vim.api.nvim_buf_call(bufnr, function()
						local view = vim.fn.winsaveview()
						vim.lsp.util.apply_text_edits(edits, bufnr, client.offset_encoding)
						vim.fn.winrestview(view)
						vim.cmd("silent noautocmd write")
					end)
				end, bufnr)
			end,
		})
	end,
})

vim.filetype.add({
	pattern = {
		[".*/nginx/.*%.conf"] = "nginx",
		[".*%.html"] = function(path)
			local dir = vim.fs.dirname(path)
			if has_marker(dir, { "angular.json" }) then
				return "htmlangular"
			end
			return "html"
		end,
	},
})

local eol_codelens = {}
local codelens_cache = {}
local codelens_generation = {}
local codelens_last_tick = {}

local function codelens_encode(value)
	local kind = type(value)
	if kind == "table" then
		local keys = {}
		for key in pairs(value) do
			keys[#keys + 1] = key
		end
		table.sort(keys, function(a, b)
			local ta, tb = type(a), type(b)
			if ta ~= tb then
				return ta < tb
			end
			if ta == "number" or ta == "string" then
				return a < b
			end
			return tostring(a) < tostring(b)
		end)
		local parts = {}
		for _, key in ipairs(keys) do
			parts[#parts + 1] = codelens_encode(key) .. "=" .. codelens_encode(value[key])
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	if kind == "string" then
		return string.format("%q", value)
	end
	return tostring(value)
end

local function codelens_key(lens)
	local range = lens.range or {}
	local start_pos = range.start or {}
	local end_pos = range["end"] or {}
	return table.concat({
		tostring(start_pos.line),
		tostring(start_pos.character),
		tostring(end_pos.line),
		tostring(end_pos.character),
		codelens_encode(lens.data),
	}, ":")
end

local function render_codelens(bufnr)
	if not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)

	local lens_clients = vim.lsp.get_clients({ bufnr = bufnr, method = "textDocument/codeLens" })
	if #lens_clients == 0 then
		return
	end

	local all_cached = codelens_last_tick[bufnr] == tick
	if all_cached then
		for _, client in ipairs(lens_clients) do
			if not (codelens_cache[bufnr] and codelens_cache[bufnr][client.id]) then
				all_cached = false
				break
			end
		end
	end
	if all_cached then
		return
	end

	local generation = (codelens_generation[bufnr] or 0) + 1
	codelens_generation[bufnr] = generation

	for _, client in ipairs(lens_clients) do
		local ns = vim.api.nvim_create_namespace("eol_codelens_" .. client.id)
		local params = { textDocument = vim.lsp.util.make_text_document_params(bufnr) }

		client:request("textDocument/codeLens", params, function(err, lenses)
			if err or type(lenses) ~= "table" or generation ~= codelens_generation[bufnr] then
				return
			end

			local cached = codelens_cache[bufnr] and codelens_cache[bufnr][client.id] or {}
			local fresh = {}
			local resolved = {}
			local pending = #lenses
			local supports_resolve = client:supports_method("codeLens/resolve")

			local function draw()
				vim.schedule(function()
					if
						generation ~= codelens_generation[bufnr]
						or not vim.api.nvim_buf_is_valid(bufnr)
						or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick
					then
						return
					end

					codelens_cache[bufnr] = codelens_cache[bufnr] or {}
					codelens_cache[bufnr][client.id] = fresh
					codelens_last_tick[bufnr] = tick

					vim.api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)

					local by_line, items = {}, {}
					for _, lens in ipairs(resolved) do
						local title = lens.command and lens.command.title
						if title and title ~= "" then
							local line = lens.range.start.line
							by_line[line] = by_line[line] or {}
							table.insert(by_line[line], title)
							items[#items + 1] = { client_id = client.id, lens = lens }
						end
					end
					eol_codelens[bufnr] = eol_codelens[bufnr] or {}
					eol_codelens[bufnr][client.id] = items

					for line, titles in pairs(by_line) do
						pcall(vim.api.nvim_buf_set_extmark, bufnr, ns, line, 0, {
							virt_text = { { "  " .. table.concat(titles, " | "), "LspCodeLens" } },
							virt_text_pos = "eol",
							hl_mode = "combine",
						})
					end
				end)
			end

			local function complete(index, lens)
				resolved[index] = lens
				pending = pending - 1
				if pending == 0 then
					draw()
				end
			end

			if pending == 0 then
				draw()
				return
			end

			for index, lens in ipairs(lenses) do
				local key = codelens_key(lens)
				if lens.command then
					fresh[key] = lens.command
					complete(index, lens)
				elseif cached[key] then
					complete(index, { range = lens.range, command = cached[key], data = lens.data })
				elseif supports_resolve then
					client:request("codeLens/resolve", lens, function(rerr, res)
						if generation ~= codelens_generation[bufnr] then
							return
						end
						local resolved_lens = (not rerr and res) or lens
						if resolved_lens.command then
							fresh[key] = resolved_lens.command
						end
						complete(index, resolved_lens)
					end, bufnr)
				else
					complete(index, lens)
				end
			end
		end, bufnr)
	end
end

local codelens_timers = {}

local function schedule_codelens(bufnr)
	local timer = codelens_timers[bufnr]
	if timer then
		timer:stop()
	end
	codelens_timers[bufnr] = vim.defer_fn(function()
		codelens_timers[bufnr] = nil
		if vim.api.nvim_buf_is_valid(bufnr) then
			render_codelens(bufnr)
		end
	end, 500)
end

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("EolCodeLens", { clear = true }),
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client and client:supports_method("textDocument/codeLens", args.buf) then
			schedule_codelens(args.buf)
		end
	end,
})

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("EolCodeLensRefresh", { clear = true }),
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		schedule_codelens(args.buf)
	end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
	group = vim.api.nvim_create_augroup("EolCodeLensCleanup", { clear = true }),
	callback = function(args)
		local timer = codelens_timers[args.buf]
		if timer then
			timer:stop()
			codelens_timers[args.buf] = nil
		end
		eol_codelens[args.buf] = nil
		codelens_cache[args.buf] = nil
		codelens_generation[args.buf] = nil
		codelens_last_tick[args.buf] = nil
	end,
})

function _G.eol_codelens_run()
	local bufnr = vim.api.nvim_get_current_buf()
	local row = vim.api.nvim_win_get_cursor(0)[1] - 1
	local found

	for _, items in pairs(eol_codelens[bufnr] or {}) do
		for _, item in ipairs(items) do
			if item.lens.range.start.line == row and item.lens.command then
				found = item
				break
			end
		end
		if found then
			break
		end
	end

	if not found then
		return
	end
	local client = vim.lsp.get_client_by_id(found.client_id)
	if client then
		client:exec_cmd(found.lens.command, { bufnr = bufnr })
	end
end

vim.api.nvim_create_user_command("JniHeader", function(opts)
	local script = vim.fn.expand("~/.local/bin/jni-gen")
	local cmd = { script, vim.fn.expand("%:p") }
	if opts.args ~= "" then
		vim.list_extend(cmd, { "--out", opts.args })
	end

	vim.system(
		cmd,
		{ text = true },
		vim.schedule_wrap(function(res)
			local msg = vim.trim((res.stdout or "") .. (res.stderr or ""))
			vim.notify(msg, res.code == 0 and vim.log.levels.INFO or vim.log.levels.ERROR)
		end)
	)
end, { nargs = "?", complete = "dir" })

local announced = {}
vim.api.nvim_create_autocmd("LspProgress", {
	pattern = "end",
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if not client or announced[client.name] then
			return
		end
		vim.defer_fn(function()
			if announced[client.name] or vim.lsp.status() ~= "" then
				return
			end
			announced[client.name] = true
			vim.notify(client.name .. " ready")
		end, 500)
	end,
})

local function install_sonar_dedupe()
	if vim.g._diag_dedupe_installed then
		return
	end
	vim.g._diag_dedupe_installed = true

	local function ns_name(id)
		local ns = vim.diagnostic.get_namespaces()[id]
		return ns and ns.name and ns.name:lower() or ""
	end

	local function is_sonar(d)
		return ns_name(d.namespace):find("sonar", 1, true) ~= nil
			or (d.source or ""):lower():find("sonar", 1, true) ~= nil
	end

	local function is_jdtls(d)
		return ns_name(d.namespace):find("jdtls", 1, true) ~= nil
	end

	local function filter(bufnr, diagnostics)
		local has_sonar = false
		for _, d in ipairs(diagnostics) do
			if is_sonar(d) then
				has_sonar = true
				break
			end
		end
		if not has_sonar then
			return diagnostics
		end

		local covered, any = {}, false
		for _, d in ipairs(vim.diagnostic.get(bufnr)) do
			if is_jdtls(d) then
				covered[d.lnum] = true
				any = true
			end
		end
		if not any then
			return diagnostics
		end

		local out = {}
		for _, d in ipairs(diagnostics) do
			if not (is_sonar(d) and covered[d.lnum]) then
				out[#out + 1] = d
			end
		end
		return out
	end

	for _, name in ipairs({ "virtual_text", "virtual_lines", "underline", "signs" }) do
		local handler = vim.diagnostic.handlers[name]
		if handler then
			local orig_show = handler.show
			vim.diagnostic.handlers[name] = {
				show = function(ns, bufnr, diagnostics, opts)
					return orig_show(ns, bufnr, filter(bufnr, diagnostics), opts)
				end,
				hide = handler.hide,
			}
		end
	end

	local dedupe_timers = {}
	local dedupe_group = vim.api.nvim_create_augroup("DiagDedupeRefresh", { clear = true })

	local function refresh_sonar(bufnr)
		if not vim.api.nvim_buf_is_valid(bufnr) then
			return
		end
		for id, ns in pairs(vim.diagnostic.get_namespaces()) do
			if (ns.name or ""):lower():find("sonar", 1, true) then
				if #vim.diagnostic.get(bufnr, { namespace = id }) > 0 then
					vim.diagnostic.show(id, bufnr)
				end
			end
		end
	end

	vim.api.nvim_create_autocmd("DiagnosticChanged", {
		group = dedupe_group,
		callback = function(args)
			local bufnr = args.buf
			local timer = dedupe_timers[bufnr]
			if timer then
				timer:stop()
			end
			dedupe_timers[bufnr] = vim.defer_fn(function()
				dedupe_timers[bufnr] = nil
				refresh_sonar(bufnr)
			end, 100)
		end,
	})

	vim.api.nvim_create_autocmd("BufWipeout", {
		group = dedupe_group,
		callback = function(args)
			local timer = dedupe_timers[args.buf]
			if timer then
				timer:stop()
				dedupe_timers[args.buf] = nil
			end
		end,
	})
end

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("SonarLintDedupeAttach", { clear = true }),
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client and client.name == "sonarlint.nvim" then
			install_sonar_dedupe()
		end
	end,
})

for _, client in ipairs(vim.lsp.get_clients({ name = "sonarlint.nvim" })) do
	if client then
		install_sonar_dedupe()
		break
	end
end

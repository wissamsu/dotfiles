local M = {}

local function adapter_path()
	local path = vim.fn.stdpath("data") .. "/mason/bin/kotlin-debug-adapter"
	if vim.fn.executable(path) == 1 then
		return path
	end
	if vim.fn.executable("kotlin-debug-adapter") == 1 then
		return "kotlin-debug-adapter"
	end
	return nil
end

function M.setup()
	local dap = require("dap")
	dap.configurations.kotlin = {}

	local adapter = adapter_path()
	if not adapter then
		return
	end

	dap.adapters.kotlin = {
		type = "executable",
		command = adapter,
		args = {},
		options = { initialize_timeout_sec = 20 },
	}
end

function M.ensure_intellij(bufnr, timeout_ms)
	local ok_plugin, uj = pcall(require, "intellij-lsp")
	if not ok_plugin or not uj.config then
		return nil
	end
	local ok_cm, client_mod = pcall(require, "intellij-lsp.client")
	if not ok_cm then
		return nil
	end

	local function wait_init(c)
		if c.initialized then
			return c
		end
		vim.wait(timeout_ms or 60000, function()
			return c.initialized or c:is_stopped()
		end, 250)
		if c.initialized and not c:is_stopped() then
			return c
		end
		return nil
	end

	local name = vim.api.nvim_buf_get_name(bufnr)
	local covering = name ~= "" and client_mod.find_ancestor_client(name) or nil
	if covering then
		return wait_init(covering)
	end

	local root = client_mod.find_root(bufnr)
	if not root then
		return nil
	end
	local ok_consent, consent = pcall(require, "intellij-lsp.consent")
	if not ok_consent then
		return nil
	end
	vim.notify("Starting IntelliJ server for this project... (first start imports the build)", vim.log.levels.INFO)
	local started_id
	consent.ensure(uj.config, function(settled)
		if settled then
			started_id = vim.lsp.start(client_mod.config(root, uj.config, settled), { attach = false })
		end
	end)
	vim.wait(10000, function()
		return started_id ~= nil
	end, 100)
	local c = started_id and vim.lsp.get_client_by_id(started_id) or nil
	if not c then
		return nil
	end
	return wait_init(c)
end

-- Whether a Java-side launch should prefer IntelliJ over jdtls: only when
-- the project actually involves Kotlin -- it has .kt sources under src/, or
-- a Kotlin breakpoint is set (in which case jdtls could not hit it reliably).
-- Pure-Java projects keep debugging through jdtls, and no IntelliJ server is
-- started for them.
function M.should_prefer_intellij(root)
	local ok_bp, dap_bp = pcall(require, "dap.breakpoints")
	if ok_bp then
		for bufnr, _ in pairs(dap_bp.get()) do
			if vim.api.nvim_buf_get_name(bufnr):match("%.kt$") then
				return true
			end
		end
	end
	if root and #vim.fn.globpath(root, "src/**/*.kt", false, true) > 0 then
		return true
	end
	return false
end

-- Resolve a main class for an IntelliJ launch without jdtls: the current
-- buffer's Debug code lens first, then a project scan (Spring Boot entry
-- point, then any Java main, then any Kotlin top-level main).
-- @return string|nil mainClass, string|nil file
function M.resolve_intellij_main(bufnr, root, client)
	if client and client.initialized then
		local res
		local ok_req = pcall(function()
			client:request(
				"textDocument/codeLens",
				{ textDocument = vim.lsp.util.make_text_document_params(bufnr) },
				function(_, r)
					res = r
				end,
				bufnr
			)
		end)
		if ok_req then
			vim.wait(15000, function()
				return res ~= nil
			end, 100)
		end
		for _, lens in ipairs(res or {}) do
			local cmd = lens.command
			local args = cmd and cmd.arguments and cmd.arguments[1]
			if
				cmd
				and cmd.command == "intellij.jvm.runMain"
				and type(args) == "table"
				and args.mainClass
				and args.noDebug == false
			then
				return args.mainClass, args.uri and vim.uri_to_fname(args.uri) or vim.api.nvim_buf_get_name(bufnr)
			end
		end
	end

	local function scan_files(pattern)
		local files = vim.fn.globpath(root, pattern, true, true)
		table.sort(files)
		return files
	end

	local function java_entry(file, spring_only)
		local ok_lines, lines = pcall(vim.fn.readfile, file)
		if not ok_lines then
			return nil
		end
		local pkg, has_spring, has_main = nil, false, false
		for _, line in ipairs(lines) do
			pkg = pkg or line:match("^%s*package%s+([%w_%.]+)%s*;")
			if line:find("@SpringBootApplication", 1, true) then
				has_spring = true
			end
			if line:match("static%s+void%s+main%s*%(") then
				has_main = true
			end
		end
		if (spring_only and has_spring) or (not spring_only and has_main) then
			local base = vim.fn.fnamemodify(file, ":t:r")
			return (pkg and (pkg .. ".") or "") .. base
		end
		return nil
	end

	local java_files = scan_files("src/main/**/*.java")
	for _, pass in ipairs({ "spring-app", "spring-any", "main-method" }) do
		for _, file in ipairs(java_files) do
			if pass ~= "spring-any" or not file:match("Application%.java$") then
				local found = pass == "main-method" and java_entry(file, false) or java_entry(file, true)
				if found then
					return found, file
				end
			end
		end
	end

	for _, file in ipairs(scan_files("src/main/**/*.kt")) do
		local ok_lines, lines = pcall(vim.fn.readfile, file)
		if ok_lines then
			local pkg = ""
			for _, line in ipairs(lines) do
				local p = line:match("^%s*package%s+([%w_%.]+)")
				if p then
					pkg = p
				end
				if line:match("^%s*fun%s+main%s*%(") or line:match("^%s*suspend%s+fun%s+main%s*%(") then
					local base = vim.fn.fnamemodify(file, ":t:r")
					local fqcn = pkg ~= "" and (pkg .. "." .. base:sub(1, 1):upper() .. base:sub(2) .. "Kt")
						or base .. "Kt"
					return fqcn, file
				end
			end
		end
	end
	return nil, nil
end

local function project_root(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr)
	local found = name ~= ""
			and vim.fs.root(vim.fs.dirname(name), {
				"pom.xml",
				"build.gradle",
				"build.gradle.kts",
				"settings.gradle",
				"settings.gradle.kts",
				".git",
			})
		or nil
	return found
		or vim.fs.root(0, {
			"pom.xml",
			"build.gradle",
			"build.gradle.kts",
			"settings.gradle",
			"settings.gradle.kts",
			".git",
		})
end

local function resolve_main_class(root)
	local files = vim.fn.globpath(root, "**/*.kt", true, true)
	local candidates = {}
	for _, file in ipairs(files) do
		if not file:match("/src/test/") and not file:match("/test/") then
			local lines = vim.fn.readfile(file)
			local package_name = ""
			for _, line in ipairs(lines) do
				local pkg = line:match("^%s*package%s+([%w_%.]+)")
				if pkg then
					package_name = pkg
				end
				if line:match("^%s*fun%s+main%s*%(") or line:match("^%s*suspend%s+fun%s+main%s*%(") then
					local base = vim.fn.fnamemodify(file, ":t:r")
					local class_name = base:sub(1, 1):upper() .. base:sub(2) .. "Kt"
					local fqcn = package_name ~= "" and (package_name .. "." .. class_name) or class_name
					table.insert(candidates, { mainClass = fqcn, file = file })
				end
			end
		end
	end
	if #candidates == 0 then
		return nil, "no Kotlin main function found"
	end
	for _, c in ipairs(candidates) do
		if c.file:match("Application%.kt$") or c.file:match("Main%.kt$") then
			return c.mainClass
		end
	end
	return candidates[1].mainClass
end

function M.launch()
	local dap = require("dap")

	if dap.session() then
		dap.continue()
		return
	end

	local bufnr = vim.api.nvim_get_current_buf()

	local ij = M.ensure_intellij(bufnr, 60000)
	if ij then
		local ok_l, lic = pcall(function()
			return require("intellij-lsp").license()
		end)
		if not (ok_l and type(lic) == "string" and lic:find("unlicensed", 1, true)) then
			local root = project_root(bufnr)
			local main_class, main_file = root and M.resolve_intellij_main(bufnr, root, ij) or nil
			if main_class then
				require("intellij-lsp.run").launch(
					main_class,
					vim.uri_from_fname(main_file or vim.api.nvim_buf_get_name(bufnr)),
					false,
					{ client = ij }
				)
				return
			end
			if vim.api.nvim_get_commands({}).IntellijLspDebug then
				vim.cmd("IntellijLspDebug")
				return
			end
		end
	end

	local root = project_root(bufnr)
	if not root then
		vim.notify("Not inside a Kotlin project", vim.log.levels.WARN)
		return
	end

	local main_class, err = resolve_main_class(root)
	if not main_class then
		vim.notify("Could not find a Kotlin main function: " .. tostring(err), vim.log.levels.ERROR)
		return
	end

	local config = {
		type = "kotlin",
		name = main_class,
		request = "launch",
		mainClass = main_class,
		projectRoot = root,
		vmArguments = "",
	}

	dap.run(config, { new = true })
end

function M.cleanup_terminal(session)
	session = session or require("dap").session()
	local buf = session and session.term_buf
	if not buf or not vim.api.nvim_buf_is_valid(buf) then
		return
	end
	local channel = vim.bo[buf].channel
	if type(channel) ~= "number" or channel <= 0 then
		channel = vim.b[buf].terminal_job_id
	end
	if type(channel) == "number" and channel > 0 and vim.fn.jobwait({ channel }, 0)[1] == -1 then
		vim.fn.jobstop(channel)
		vim.fn.jobwait({ channel }, 1000)
	end
	if vim.api.nvim_buf_is_valid(buf) then
		pcall(vim.api.nvim_buf_delete, buf, { force = true })
	end
end

return M

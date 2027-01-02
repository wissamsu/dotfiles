local M = {}

---@param c vim.lsp.Client
---@param command string
---@param arguments any[]|nil
---@return any|nil result, string|nil err
local function execute(c, command, arguments)
	local response = c:request_sync("workspace/executeCommand", {
		command = command,
		arguments = arguments or {},
	}, 180000, 0)
	if not response then
		return nil, "no response from jdtls"
	end
	if response.err then
		local msg = type(response.err) == "table" and response.err.message or tostring(response.err)
		return nil, msg
	end
	return response.result
end

local root_markers = {
	"mvnw",
	"pom.xml",
	"gradlew",
	"build.gradle",
	"build.gradle.kts",
	"settings.gradle",
	"settings.gradle.kts",
	".classpath",
	".project",
	".git",
}

-- Plain (non-Maven/Gradle) projects: infer from layout, mirrored in
-- config/lsp/java.lua (jdtls root_dir). Without this jdtls was rooted at
-- cwd and resolveMainClass/classpath returned unrelated projects.
local function plain_java_root(path)
	local root = path:match("^(.*)/src/main/java/")
	if root and root ~= "" then
		return root
	end
	root = path:match("^(.*)/src/")
	if root and root ~= "" then
		return root
	end
	return vim.fs.dirname(path)
end

---@param bufnr integer
---@return string?
local function project_root(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name ~= "" and not name:match("^%a[%w+%-%.]*://") then
		return vim.fs.root(vim.fs.dirname(name), root_markers) or plain_java_root(name)
	end
	return vim.fs.root(0, root_markers) or vim.fn.getcwd()
end

---@param bufnr integer
---@param root string
---@return vim.lsp.Client?, string?
local function ensure_jdtls(bufnr, root)
	for _, c in ipairs(vim.lsp.get_clients({ name = "jdtls" })) do
		if c.config.root_dir == root then
			return c
		end
	end

	local configured = vim.lsp.config.jdtls
	if not configured then
		return nil, "jdtls configuration is not available"
	end

	local config = vim.deepcopy(configured)
	config.name = "jdtls"
	config.root_dir = root

	local id = vim.lsp.start(config, {
		bufnr = bufnr,
		attach = false,
		silent = true,
	})
	if not id then
		return nil, "could not start jdtls for " .. root
	end

	local c = vim.lsp.get_client_by_id(id)
	if c then
		require("springls").setup(c)
	end
	return c
end

---@param c vim.lsp.Client
---@return boolean
local function wait_for_jdtls(c)
	if c.initialized then
		return true
	end

	vim.wait(180000, function()
		return c.initialized or c:is_stopped()
	end, 100)
	return c.initialized and not c:is_stopped()
end

---@param c vim.lsp.Client
---@return { mainClass: string, projectName: string, filePath: string }?
local function resolve_main_class(c)
	local proposals, err = execute(c, "vscode.java.resolveMainClass")
	if not proposals then
		return nil, err
	end
	if #proposals == 0 then
		return nil, "no main class found"
	end
	for _, p in ipairs(proposals) do
		if not p.filePath or not p.filePath:find("/src/test/") then
			return p
		end
	end
	return proposals[1]
end

function M.setup()
	local dap = require("dap")
	dap.configurations.java = {}

	dap.listeners.before["event_hotcodereplace"]["java"] = function(session, body)
		if body.changeType ~= "BUILD_COMPLETE" then
			return
		end
		session:request("redefineClasses", nil, function(err, res)
			local msg = (err and err.message) or (res and res.errorMessage)
			if msg then
				vim.notify("Hot swap failed: " .. msg, vim.log.levels.WARN)
			end
		end)
	end

	dap.adapters.java = function(callback)
		local c = vim.lsp.get_clients({ name = "jdtls" })[1]
		if not c then
			vim.notify("jdtls is not running; open a Java file first", vim.log.levels.ERROR)
			return
		end
		c:request("workspace/executeCommand", {
			command = "vscode.java.startDebugSession",
			arguments = {},
		}, function(err, port)
			if err or type(port) ~= "number" then
				vim.notify(
					"Could not start the Java debug adapter: " .. tostring(err and err.message or "no port"),
					vim.log.levels.ERROR
				)
				return
			end
			callback({ type = "server", host = "127.0.0.1", port = port })
		end)
	end
end

---@param session vim.DAP.Session?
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
	if type(channel) == "number" and channel > 0 then
		if vim.fn.jobwait({ channel }, 0)[1] == -1 then
			vim.fn.jobstop(channel)
			vim.fn.jobwait({ channel }, 1000)
		end
	end

	if vim.api.nvim_buf_is_valid(buf) then
		pcall(vim.api.nvim_buf_delete, buf, { force = true })
	end
end

local function dap_step_filters()
	return {
		["javax.servlet."] = {},
		["jakarta.servlet."] = {},
		["org.apache.catalina."] = {},
		["org.apache.coyote."] = {},
		["org.springframework.boot."] = {},
		["java.base/"] = {},
		["jdk.internal.reflect."] = {},
	}
end

---@param root string
---@return boolean
local function is_build_project(root)
	for _, name in ipairs({
		"pom.xml",
		"mvnw",
		"build.gradle",
		"build.gradle.kts",
		"settings.gradle",
		"settings.gradle.kts",
	}) do
		if vim.fn.filereadable(root .. "/" .. name) == 1 then
			return true
		end
	end
	return false
end

---@param root string
---@return string[] srcs, string[] libs, string? output
local function parse_classpath(root)
	local srcs, libs, output = {}, {}, nil
	local f = io.open(root .. "/.classpath", "r")
	if not f then
		return srcs, libs, output
	end
	local text = f:read("*a") or ""
	f:close()
	for entry in text:gmatch("<classpathentry[^>]*/?>") do
		local kind = entry:match('kind="([^"]+)"')
		local path = entry:match('path="([^"]+)"')
		if kind and path then
			if kind == "src" then
				table.insert(srcs, path)
			elseif kind == "lib" then
				table.insert(libs, path)
			elseif kind == "output" then
				output = path
			end
		end
	end
	return srcs, libs, output
end

---@param root string
---@param path string
---@return string
local function absolutize(root, path)
	if path:sub(1, 1) == "/" then
		return path
	end
	return root .. "/" .. path
end

-- Plain (non-Maven/Gradle) projects: jdtls imports them with the package
-- dir as source root, so packages mismatch and classes compile to error
-- stubs. Compile with javac instead and launch through the same adapter.
-- Returns nil, "fallback" to use the jdtls classpath path instead.
---@param c vim.lsp.Client
---@param root string
---@param main { mainClass: string, projectName: string?, filePath: string? }
---@return table? config, string? err
local function plain_launch_config(c, root, main)
	local javac = vim.fn.exepath("javac")
	if javac == "" then
		return nil, "fallback"
	end

	local cp_srcs, cp_libs, cp_output = parse_classpath(root)
	local source_roots = {}
	for _, s in ipairs(cp_srcs) do
		local abs = absolutize(root, s)
		if vim.fn.isdirectory(abs) == 1 then
			table.insert(source_roots, abs)
		end
	end
	if #source_roots == 0 then
		for _, cand in ipairs({ root .. "/src/main/java", root .. "/src", root }) do
			if vim.fn.globpath(cand, "**/*.java") ~= "" then
				source_roots = { cand }
				break
			end
		end
	end
	if #source_roots == 0 then
		return nil, "fallback"
	end

	local sources = {}
	for _, r in ipairs(source_roots) do
		vim.list_extend(sources, vim.fn.globpath(r, "**/*.java", false, true))
	end
	if #sources == 0 then
		return nil, "fallback"
	end
	for _, file in ipairs(sources) do
		if vim.fn.fnamemodify(file, ":t") == "module-info.java" then
			return nil, "fallback"
		end
	end

	local out = cp_output and absolutize(root, cp_output) or (root .. "/bin")
	vim.fn.mkdir(out, "p")

	local cp = {}
	for _, lib in ipairs(cp_libs) do
		table.insert(cp, absolutize(root, lib))
	end
	for _, pat in ipairs({ root .. "/lib/*.jar", root .. "/libs/*.jar" }) do
		vim.list_extend(cp, vim.fn.glob(pat, false, true))
	end

	-- -g: without a LocalVariableTable the adapter cannot evaluate
	-- conditions/expressions over locals (i, total, ...) at breakpoints.
	local args = { javac, "-g", "-encoding", "UTF-8", "-d", out }
	if #cp > 0 then
		table.insert(args, "-cp")
		table.insert(args, table.concat(cp, ":"))
	end
	vim.list_extend(args, sources)
	local compile_out = vim.fn.system(args)
	if vim.v.shell_error ~= 0 then
		return nil, "javac failed:\n" .. tostring(compile_out)
	end

	-- jdtls reports just "Main" for plain projects; the class compiled
	-- under our javac output is the package-qualified name.
	local main_class = main.mainClass
	local simple = main_class:match("([^.]+)$") or main_class
	if main.filePath then
		local f = io.open(main.filePath, "r")
		if f then
			local head = f:read(4096) or ""
			f:close()
			local pkg = head:match("^%s*package%s+([%w%.]+)%s*;") or head:match("\n%s*package%s+([%w%.]+)%s*;")
			if pkg and pkg ~= "" then
				main_class = pkg .. "." .. simple
			end
		end
	end

	local config = {
		type = "java",
		name = main.mainClass,
		request = "launch",
		mainClass = main_class,
		projectName = main.projectName,
		modulePaths = {},
		classPaths = vim.list_extend({ out }, cp),
		cwd = root,
		args = "",
		console = "integratedTerminal",
		encoding = "UTF-8",
		stopOnEntry = false,
		sourcePaths = source_roots,
		stepFilters = dap_step_filters(),
	}
	local java_exec = execute(c, "vscode.java.resolveJavaExecutable", {
		main.mainClass,
		main.projectName,
	})
	if type(java_exec) == "string" and java_exec ~= "" then
		config.javaExec = java_exec
	end
	return config
end

function M.launch()
	local dap = require("dap")

	if dap.session() then
		dap.continue()
		return
	end

	local bufnr = vim.api.nvim_get_current_buf()
	local root = project_root(bufnr)
	if not root then
		vim.notify("Not inside a Java project", vim.log.levels.WARN)
		return
	end

	local kd = require("config.dap.kotlin-dap")
	local ij = kd.should_prefer_intellij(root) and kd.ensure_intellij(bufnr, 60000) or nil
	if ij then
		local ok_l, lic = pcall(function()
			return require("intellij-lsp").license()
		end)
		if not (ok_l and type(lic) == "string" and lic:find("unlicensed", 1, true)) then
			local main_class, main_file = kd.resolve_intellij_main(bufnr, root, ij)
			if main_class then
				vim.notify(
					("Debugging %s via IntelliJ (Java + Kotlin breakpoints)"):format(main_class),
					vim.log.levels.INFO
				)
				require("intellij-lsp.run").launch(
					main_class,
					vim.uri_from_fname(main_file or vim.api.nvim_buf_get_name(bufnr)),
					false,
					{ client = ij }
				)
				return
			end
		end
	end

	local jdtls, start_err = ensure_jdtls(bufnr, root)
	if not jdtls then
		vim.notify(start_err or "Could not start jdtls", vim.log.levels.ERROR)
		return
	end
	if not wait_for_jdtls(jdtls) then
		vim.notify("jdtls did not finish initializing", vim.log.levels.ERROR)
		return
	end

	local main, main_err = resolve_main_class(jdtls)
	if not main then
		vim.notify("Could not find a main class: " .. tostring(main_err), vim.log.levels.ERROR)
		return
	end

	local config
	if not is_build_project(root) then
		local plain_config, plain_err = plain_launch_config(jdtls, root, main)
		if plain_config then
			config = plain_config
		elseif plain_err and plain_err ~= "fallback" then
			vim.notify(plain_err, vim.log.levels.ERROR)
			return
		end
	end

	if not config then
		-- Plain projects may not be built yet when launch is pressed: force a
		-- build and retry the classpath a few times instead of giving up.
		local function resolve_classpaths()
			return execute(jdtls, "vscode.java.resolveClasspath", {
				main.mainClass,
				main.projectName,
			})
		end
		local classpaths, cp_err = resolve_classpaths()
		if not classpaths then
			vim.notify("Could not resolve the classpath: " .. tostring(cp_err), vim.log.levels.ERROR)
			return
		end

		local module_paths = classpaths[1] or {}
		local class_paths = classpaths[2] or {}
		for _ = 1, 5 do
			if #class_paths > 0 or #module_paths > 0 then
				break
			end
			execute(jdtls, "vscode.java.buildWorkspace", { false })
			vim.wait(1000, function()
				return false
			end, 250)
			classpaths = resolve_classpaths()
			if classpaths then
				module_paths = classpaths[1] or {}
				class_paths = classpaths[2] or {}
			end
		end
		if #class_paths == 0 and #module_paths == 0 then
			vim.notify("Resolved an empty classpath -- is the project built/imported?", vim.log.levels.ERROR)
			return
		end

		-- Use mainClass exactly as jdtls reports it: for plain projects its
		-- generated .classpath can make the package dir the source root, so
		-- the compiled class really is just "Main" in bin/, not the FQN.
		local main_class = main.mainClass

		local source_paths = {}
		for _, candidate in ipairs({ root .. "/src/main/java", root .. "/src", root }) do
			if vim.fn.isdirectory(candidate) == 1 then
				table.insert(source_paths, candidate)
			end
		end
		if #source_paths == 0 then
			source_paths = { root }
		end

		local java_exec = execute(jdtls, "vscode.java.resolveJavaExecutable", {
			main.mainClass,
			main.projectName,
		})
		local port, port_err = execute(jdtls, "vscode.java.startDebugSession")
		if type(port) ~= "number" then
			vim.notify(
				"Could not start the Java debug adapter: " .. tostring(port_err or "no port"),
				vim.log.levels.ERROR
			)
			return
		end

		config = {
			type = "java",
			name = main.mainClass,
			request = "launch",
			mainClass = main_class,
			projectName = main.projectName,
			modulePaths = module_paths,
			classPaths = class_paths,
			cwd = root,
			args = "",
			console = "integratedTerminal",
			encoding = "UTF-8",
			stopOnEntry = false,
			sourcePaths = source_paths,
			stepFilters = dap_step_filters(),
		}
		if type(java_exec) == "string" and java_exec ~= "" then
			config.javaExec = java_exec
		end
	end

	vim.notify(
		("Debugging %s (%s, %d classpath entries)"):format(config.mainClass, config.projectName, #config.classPaths),
		vim.log.levels.INFO
	)

	local dapui = package.loaded["dapui"] and require("dapui") or nil
	if dapui then
		pcall(function()
			dapui.open()
		end)
	end

	dap.run(config, { new = true })
end

return M

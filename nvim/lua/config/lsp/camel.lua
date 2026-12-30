-- Apache Camel Language Server (camel-tooling/camel-language-server).
-- Lazy: this module is only required when a Java/YAML/XML/properties buffer
-- is opened (see by_ft in config/lsp.lua), and it does nothing -- no jar
-- download, no server process -- until the project is detected as a Camel
-- project (Camel dependency in the build file, or Camel imports in code).
-- The server jar is downloaded from Maven Central on first Camel use into
-- stdpath("data")/apache-camel-lsp/, so moving this config to a fresh
-- machine needs no manual installs: first Camel file triggers the download.
-- Override the jar with vim.g.camel_lsp_jar = "/path/to/camel-lsp-server.jar".

local VERSION = "1.38.0"
local JAR_NAME = "camel-lsp-server-" .. VERSION .. ".jar"
local JAR_URL = "https://repo1.maven.org/maven2/com/github/camel-tooling/camel-lsp-server/"
	.. VERSION
	.. "/"
	.. JAR_NAME
local JAR_SHA256 = "79989d708271cf9324cc04fa16c5d7bebd9a472a12af98a7a074fc08f550510a"

local data_dir = vim.fn.stdpath("data") .. "/apache-camel-lsp"
local jar_path = data_dir .. "/" .. JAR_NAME

local root_markers = {
	"mvnw",
	"pom.xml",
	"gradlew",
	"build.gradle",
	"build.gradle.kts",
	"settings.gradle",
	"settings.gradle.kts",
	".git",
}

local camel_filetypes = { java = true, yaml = true, yml = true, xml = true, properties = true }

local function jar_file()
	if vim.g.camel_lsp_jar and vim.g.camel_lsp_jar ~= "" then
		return vim.g.camel_lsp_jar
	end
	if vim.fn.filereadable(jar_path) == 1 and vim.fn.getfsize(jar_path) > 0 then
		return jar_path
	end
	local mason_jar = vim.fn.stdpath("data") .. "/mason/packages/apache-camel-language-server/" .. JAR_NAME
	if vim.fn.filereadable(mason_jar) == 1 then
		return mason_jar
	end
	return jar_path
end

-- Project detection: Camel artifact in pom/gradle (own module or a parent
-- pom declaring it in dependencyManagement), cached per root.
local project_cache = {}
local function build_declares_camel(dir)
	for _, name in ipairs({ "pom.xml", "build.gradle", "build.gradle.kts" }) do
		local path = dir .. "/" .. name
		if vim.fn.filereadable(path) == 1 then
			local ok, lines = pcall(vim.fn.readfile, path, "", 2000)
			if ok then
				for _, line in ipairs(lines) do
					if
						line:find("org%.apache%.camel", 1)
						or line:find("camel%-quarkus", 1)
						or line:find("camel%-spring%-boot", 1)
						or line:find("org%.fusesource%.camel", 1)
					then
						return true
					end
				end
			end
		end
	end
	return false
end

local function is_camel_project(root)
	if not root or root == "" then
		return false
	end
	if project_cache[root] ~= nil then
		return project_cache[root]
	end
	local found, dir = false, root
	for _ = 1, 4 do
		if build_declares_camel(dir) then
			found = true
			break
		end
		local parent = vim.fs.dirname(dir)
		if not parent or parent == dir or parent == "" then
			break
		end
		dir = parent
	end
	project_cache[root] = found
	return found
end

local function buffer_uses_camel(bufnr)
	if not vim.api.nvim_buf_is_valid(bufnr) then
		return false
	end
	local lines = vim.api.nvim_buf_get_lines(bufnr, 0, 300, false)
	for _, line in ipairs(lines) do
		if
			line:find("org%.apache%.camel", 1)
			or line:find("extends%s+RouteBuilder", 1)
			or line:find("CamelContext", 1)
			or line:find("ProducerTemplate", 1)
			or line:find("ConsumerTemplate", 1)
		then
			return true
		end
	end
	return false
end

local function is_camel_route_file(name)
	return name:match("%.camel%.ya?ml$") ~= nil
		or name:match("%.camel%.xml$") ~= nil
		or name:match("%.kamelet%.ya?ml$") ~= nil
end

local function is_camel_buffer(bufnr)
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" then
		return false
	end
	local root = vim.fs.root(bufnr, root_markers)
	return is_camel_project(root) or buffer_uses_camel(bufnr) or is_camel_route_file(name)
end

vim.lsp.config("apache_camel", {
	cmd = function(dispatchers, _)
		local jar = jar_file()
		if vim.fn.filereadable(jar) == 0 then
			error("apache_camel: " .. jar .. " missing (run :CamelLspInstall)")
		end
		local java = vim.fn.exepath("java")
		return vim.lsp.rpc.start({
			java ~= "" and java or "java",
			"-jar",
			jar,
		}, dispatchers)
	end,
	filetypes = { "java", "yaml", "yml", "xml", "properties" },
	root_dir = function(bufnr, on_dir)
		-- Authoritative gate: never attach outside a Camel project, even
		-- though this server is enabled whenever any Camel buffer exists.
		if is_camel_buffer(bufnr) then
			local root = vim.fs.root(bufnr, root_markers)
			on_dir(root or vim.fs.dirname(vim.api.nvim_buf_get_name(bufnr)))
		end
	end,
	root_markers = root_markers,
})

local downloading = false
local started = {}

local refiring = false
local function refire_filetype(bufnr)
	if refiring or not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	refiring = true
	local ok, err = pcall(vim.api.nvim_exec_autocmds, "FileType", { buffer = bufnr })
	refiring = false
	if not ok then
		vim.notify("apache_camel: " .. tostring(err), vim.log.levels.WARN)
	end
end

local function enable_server()
	vim.lsp.enable("apache_camel")
	-- Buffers opened before the jar finished downloading may not have a
	-- FileType event left to trigger the (newly enabled) server.
	for _, buf in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_is_valid(buf) and camel_filetypes[vim.bo[buf].filetype] then
			started[buf] = true
			refire_filetype(buf)
		end
	end
end

local function verify_sha256(path, cb)
	local function done(out)
		local value = (out or ""):match("^(%x+)")
		if not value then
			cb(true) -- no checksum tool/output; accept the download
		elseif value:lower() == JAR_SHA256 then
			cb(true)
		else
			cb(false, "sha256 mismatch: got " .. value)
		end
	end
	local cmd
	if vim.fn.executable("sha256sum") == 1 then
		cmd = { "sha256sum", path }
	elseif vim.fn.executable("shasum") == 1 then
		cmd = { "shasum", "-a", "256", path }
	end
	if not cmd then
		cb(true)
		return
	end
	vim.system(cmd, { text = true }, vim.schedule_wrap(function(res)
		done(res.stdout)
	end))
end

local function ensure_jar(on_ready)
	local jar = jar_file()
	if vim.fn.filereadable(jar) == 1 and vim.fn.getfsize(jar) > 0 then
		on_ready(jar)
		return
	end
	if downloading then
		return
	end
	downloading = true
	vim.fn.mkdir(data_dir, "p")
	local tmp = jar_path .. ".tmp"
	vim.notify("Apache Camel LSP " .. VERSION .. ": downloading server jar (first Camel use only)…")
	vim.system({ "curl", "-fL", "--retry", "3", "-o", tmp, JAR_URL }, { text = true }, function(res)
		vim.schedule(function()
			downloading = false
			if res.code ~= 0 then
				vim.fn.delete(tmp)
				vim.notify(
					"Apache Camel LSP: download failed ("
						.. vim.trim(res.stderr or "")
						.. ") — retry with :CamelLspInstall",
					vim.log.levels.ERROR
				)
				return
			end
			verify_sha256(tmp, function(ok, err)
				if not ok then
					vim.fn.delete(tmp)
					vim.notify("Apache Camel LSP: " .. (err or "checksum verification failed"), vim.log.levels.ERROR)
					return
				end
				if vim.fn.rename(tmp, jar_path) ~= 0 then
					vim.fn.delete(tmp)
					vim.notify("Apache Camel LSP: could not install jar to " .. jar_path, vim.log.levels.ERROR)
					return
				end
				vim.notify("Apache Camel LSP ready")
				on_ready(jar_path)
			end)
		end)
	end)
end

vim.api.nvim_create_user_command("CamelLspInstall", function()
	vim.fn.delete(jar_file())
	ensure_jar(function()
		enable_server()
	end)
end, { desc = "Download/reinstall the Apache Camel language server jar" })

-- Entry point (mirrors the LspLazyModulesByExt/ByFt autocmds in lsp.lua,
-- but per-buffer): start download+server only for Camel buffers.
local function maybe_start(bufnr)
	if refiring or started[bufnr] then
		return
	end
	if not camel_filetypes[vim.bo[bufnr].filetype] or not is_camel_buffer(bufnr) then
		return
	end
	-- Deferred: this may run while the module is still being required from
	-- a BufReadPre/FileType autocmd; enabling + refiring FileType inline
	-- would re-enter the loader ("loop or previous error loading module").
	vim.schedule(function()
		if started[bufnr] or not vim.api.nvim_buf_is_valid(bufnr) then
			return
		end
		ensure_jar(function()
			if not vim.api.nvim_buf_is_valid(bufnr) then
				return
			end
			started[bufnr] = true
			if vim.lsp.is_enabled("apache_camel") then
				-- Already enabled (e.g. second Camel buffer): re-fire
				-- FileType so this buffer attaches too.
				refire_filetype(bufnr)
			else
				enable_server()
			end
		end)
	end)
end

-- Camel LS crashes (AbstractQuickfix NPE) when a codeAction request carries
-- diagnostics from other servers (e.g. jdtls "must implement configure()"),
-- which poisons Neovim's aggregated gra/code_action result and hides jdtls
-- quickfixes like "Add unimplemented methods". Camel's own quickfixes are
-- for endpoint-name typos in routes; losing them is better than breaking
-- gra for all Java code actions, so opt Camel out of codeAction entirely.
vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("CamelLspNoCodeActions", { clear = true }),
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client and client.name == "apache_camel" then
			client.server_capabilities.codeActionProvider = nil
		end
	end,
})

vim.api.nvim_create_autocmd({ "BufReadPost", "FileType" }, {
	group = vim.api.nvim_create_augroup("CamelLspLazyStart", { clear = true }),
	callback = function(args)
		maybe_start(args.buf)
	end,
})

vim.api.nvim_create_autocmd("BufWipeout", {
	group = vim.api.nvim_create_augroup("CamelLspCleanup", { clear = true }),
	callback = function(args)
		started[args.buf] = nil
	end,
})

-- Buffers already open when this module was first required.
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
	if vim.api.nvim_buf_is_loaded(buf) then
		maybe_start(buf)
	end
end

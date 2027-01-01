local _shared = require("config.lsp.shared")
local mason_bin = _shared.mason_bin
local resolve_command = _shared.resolve_command
local function spring_boot_ls_jar()
	local jars = vim.fn.split(
		vim.fn.glob(
			vim.fn.stdpath("data") .. "/mason/packages/vscode-spring-boot-tools/extension/language-server/*-exec.jar"
		),
		"\n"
	)
	return jars[#jars]
end

local spring_capabilities = vim.lsp.protocol.make_client_capabilities()

spring_capabilities.workspace.executeCommand = spring_capabilities.workspace.executeCommand or {}
spring_capabilities.workspace.executeCommand.dynamicRegistration = true
spring_capabilities.workspace.didChangeWatchedFiles = spring_capabilities.workspace.didChangeWatchedFiles or {}
spring_capabilities.workspace.didChangeWatchedFiles.dynamicRegistration = true

local spring_root_markers = {
	"gradlew",
	"build.gradle",
	"build.gradle.kts",
	"mvnw",
	"pom.xml",
	"settings.gradle",
	"settings.gradle.kts",
}

local function is_compose_file(name)
	return name:match("^docker%-compose.*%.ya?ml$") ~= nil or name:match("^compose[%.%-].*ya?ml$") ~= nil
end

local spring_project_cache = {}
local function is_spring_project(root)
	local cached = spring_project_cache[root]
	if cached ~= nil then
		return cached
	end

	local found = false
	local dir = root
	for _ = 1, 3 do
		for _, file in ipairs({ "pom.xml", "build.gradle", "build.gradle.kts" }) do
			local path = dir .. "/" .. file
			if vim.fn.filereadable(path) == 1 then
				local ok, lines = pcall(vim.fn.readfile, path, "", 500)
				if ok then
					for _, line in ipairs(lines) do
						if line:find("spring%-boot") or line:find("org%.springframework") then
							found = true
							break
						end
					end
				end
			end
			if found then
				break
			end
		end
		if found then
			break
		end

		local parent = vim.fs.dirname(dir)
		if not parent or parent == dir or parent == "" then
			break
		end
		dir = parent
	end

	spring_project_cache[root] = found
	return found
end

--spring_lsp
local function is_spring_config_file(name)
	return name:match("^application[%w%-_]*%.ya?ml$") ~= nil
		or name:match("^application[%w%-_]*%.properties$") ~= nil
		or name:match("^bootstrap[%w%-_]*%.ya?ml$") ~= nil
		or name:match("^bootstrap[%w%-_]*%.properties$") ~= nil
end

local function jdtls_for_root(root)
	for _, c in ipairs(vim.lsp.get_clients({ name = "jdtls", _uninitialized = true })) do
		if c.config.root_dir == root then
			return c
		end
	end
end

local function ensure_jdtls(root, bufnr)
	local client = jdtls_for_root(root)
	if client then
		return client
	end

	local base = vim.lsp.config["jdtls"]
	if not base then
		return
	end

	local cfg = vim.deepcopy(base) --[[@as vim.lsp.ClientConfig]]
	cfg.name = "jdtls"
	cfg.root_dir = root
	local ok, id = pcall(vim.lsp.start, cfg, { bufnr = bufnr, attach = false, silent = true })
	if not ok or not id then
		return
	end

	client = vim.lsp.get_client_by_id(id)
	if client then
		require("springls").setup(client)
	end
	return client
end

vim.lsp.config("springls", {
	root_dir = function(bufnr, on_dir)
		local name = vim.fs.basename(vim.api.nvim_buf_get_name(bufnr))
		if is_compose_file(name) then
			return
		end
		local is_java = vim.bo[bufnr].filetype == "java"
			and not vim.api.nvim_buf_get_name(bufnr):match("^%a[%w+%-%.]*://") -- skip jdt:// buffers
		if not (is_java or is_spring_config_file(name)) then
			return
		end
		local root = vim.fs.root(bufnr, spring_root_markers)
		if not (root and is_spring_project(root)) then
			return
		end

		ensure_jdtls(root, bufnr)
		on_dir(root)
	end,
	cmd = function(dispatchers, _)
		local jar = spring_boot_ls_jar()
		if not jar then
			error("springls: vscode-spring-boot-tools not installed (run :MasonInstall vscode-spring-boot-tools)")
		end
		return vim.lsp.rpc.start({
			vim.fn.exepath("java") ~= "" and vim.fn.exepath("java") or "java",
			"-Xms256m",
			"-Xmx2G",
			"-XX:+UseParallelGC",
			"-XX:GCTimeRatio=4",
			"-XX:AdaptiveSizePolicyWeight=90",
			"-Djava.awt.headless=true",
			"-Xlog:disable",
			"-Dsts.lsp.client=vscode",
			"-jar",
			jar,
		}, dispatchers)
	end,
	filetypes = { "java", "properties", "jproperties", "yaml", "yml" },
	get_language_id = function(_, filetype)
		if filetype == "properties" or filetype == "jproperties" then
			return "spring-boot-properties"
		end
		if filetype == "yaml" or filetype == "yml" then
			return "spring-boot-properties-yaml"
		end
		return filetype
	end,
	capabilities = spring_capabilities,
	init_options = {
		settings = { bootLanguageServer = { mode = "HQL" } },
		extendedClientCapabilities = {
			progressReportProvider = true,
			classFileContentsSupport = true,
			openFileContentProvider = true,
			soundTargets = true,
			springBootLanguageServerClientCapabilities = {
				refreshDocumentLifecycleHandler = true,
			},
		},
		triggerFiles = { "**/pom.xml", "**/build.gradle", "**/build.gradle.kts" },
	},
})

local springls_bridge = require("springls")

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("SpringLsBridge", { clear = true }),
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client then
			springls_bridge.setup(client)
		end
	end,
})
--jdtls_config
local function spring_boot_bundles()
	local known = {
		"io.projectreactor.reactor-core.jar",
		"org.reactivestreams.reactive-streams.jar",
		"jdt-ls-commons.jar",
		"jdt-ls-extension.jar",
		"sts-gradle-tooling.jar",
	}
	local mason_spring = vim.fn.stdpath("data") .. "/mason/packages/vscode-spring-boot-tools/extension/jars/*.jar"
	local bundles = {}
	local globs = {
		mason_spring,
		"~/.vscode/extensions/vmware.vscode-spring-boot-*/jars/*.jar",
	}
	local jars = {}
	local seen = {}
	for _, g in ipairs(globs) do
		vim.list_extend(jars, vim.fn.split(vim.fn.expand(g), "\n"))
	end
	for _, jar in ipairs(jars) do
		local basename = vim.fn.fnamemodify(jar, ":t")
		if basename ~= "" and not seen[basename] then
			for _, name in ipairs(known) do
				if vim.endswith(jar, name) then
					bundles[#bundles + 1] = jar
					seen[basename] = true
					break
				end
			end
		end
	end
	return bundles
end

local function java_debug_plugin_jar()
	local jars = vim.fn.split(
		vim.fn.glob(
			vim.fn.stdpath("data")
				.. "/mason/packages/java-debug-adapter/extension/server/com.microsoft.java.debug.plugin-*.jar"
		),
		"\n"
	)
	return jars[#jars]
end

local root_markers = {
	"gradlew",
	"build.gradle",
	"build.gradle.kts",
	"mvnw",
	"pom.xml",
	"settings.gradle",
	"settings.gradle.kts",
	".classpath",
	".project",
	".git",
}

-- Plain (non-Maven/Gradle) Java projects have no root markers. Infer the
-- root from the layout instead of falling back to cwd (which made jdtls
-- import unrelated .java files under $HOME), mirrored in config/dap/java-dap.lua.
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

local function jdtls_root_dir(bufnr, on_dir)
	local name = vim.api.nvim_buf_get_name(bufnr)
	if name == "" or name:match("^%a[%w+%-%.]*://") then
		return
	end
	local root = vim.fs.root(vim.fs.dirname(name), root_markers)
	on_dir(root or plain_java_root(name))
end

local function jdtls_workspace(root_dir)
	local project_name = vim.fs.basename(root_dir) .. "_" .. vim.fn.sha256(root_dir):sub(1, 8)
	return vim.fn.stdpath("cache") .. "/jdtls/workspace/" .. project_name
end

local jdtls_lombok = vim.fn.stdpath("data") .. "/mason/packages/jdtls/lombok.jar"

local jdtls_jvm_args = {
	"-Xms512m",
	"-Xmx2G",
	"-XX:+UseParallelGC",
	"-XX:GCTimeRatio=4",
	"-XX:AdaptiveSizePolicyWeight=90",
	"-XX:ParallelGCThreads=2",
	"-XX:-UsePerfData",
	"-Dsun.zip.disableMemoryMapping=true",
	"-Djava.awt.headless=true",
	"-Xlog:disable",
}

local leetcode_dir = vim.fs.normalize(vim.fn.stdpath("data") .. "/leetcode")

local function is_leetcode_root(root)
	if not root or root == "" then
		return false
	end
	root = vim.fs.normalize(root)
	return root == leetcode_dir or root:sub(1, #leetcode_dir + 1) == leetcode_dir .. "/"
end

local function start_jdtls(dispatchers, config)
	local root = config.root_dir or vim.fn.getcwd()
	local workspace = jdtls_workspace(root)
	vim.fn.mkdir(workspace, "p")

	if is_leetcode_root(root) then
		config.settings = config.settings or {}
		config.settings.java = vim.tbl_deep_extend("force", config.settings.java or {}, {
			autobuild = { enabled = false },
			implementationCodeLens = "none",
			referencesCodeLens = { enabled = false },
		})
	end

	local bundles = spring_boot_bundles()
	local dbg_jar = java_debug_plugin_jar()
	if dbg_jar then
		bundles[#bundles + 1] = dbg_jar
	end
	config.init_options = config.init_options or {}
	config.init_options.bundles = bundles

	local cmd = { mason_bin .. "jdtls" }

	if vim.fn.filereadable(jdtls_lombok) == 1 then
		cmd[#cmd + 1] = "--jvm-arg=-javaagent:" .. jdtls_lombok
	end

	for _, arg in ipairs(jdtls_jvm_args) do
		cmd[#cmd + 1] = "--jvm-arg=" .. arg
	end

	cmd[#cmd + 1] = "-data"
	cmd[#cmd + 1] = workspace

	return vim.lsp.rpc.start(cmd, dispatchers, { cwd = root })
end

--jdtls_lsp
vim.lsp.config("jdtls", {
	cmd = start_jdtls,
	filetypes = { "java" },
	handlers = {
		["language/status"] = function(_, result)
			if result.type ~= "ServiceReady" or vim.fn.mode() ~= "i" or vim.bo.filetype ~= "java" then
				return
			end
			require("blink.cmp.completion.trigger").hide()
			vim.schedule(function()
				require("blink.cmp").show()
			end)
		end,
	},
	root_dir = jdtls_root_dir,
	capabilities = vim.lsp.protocol.make_client_capabilities(),
	init_options = {
		extendedClientCapabilities = {
			classFileContentsSupport = true,
		},
	},
	settings = {
		java = {
			eclipse = {
				downloadSources = false,
			},
			completion = {
				matchCase = "off",
				favoriteStaticMembers = {
					"org.junit.jupiter.api.Assertions.*",
					"org.assertj.core.api.Assertions.*",
					"org.mockito.Mockito.*",
					"org.mockito.ArgumentMatchers.*",
					"org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*",
					"org.springframework.test.web.servlet.result.MockMvcResultMatchers.*",
				},
				filteredTypes = { "java.awt.*", "com.sun.*", "jdk.*", "sun.*" },
			},
			configuration = { updateBuildConfiguration = "automatic" },
			maven = {
				downloadSources = false,
			},
			autobuild = {
				enabled = true,
			},
			maxConcurrentBuilds = 1,
			import = {
				generatesMetadataFilesAtProjectRoot = false,
			},
			implementationCodeLens = "all",
			referencesCodeLens = {
				enabled = true,
			},
			references = {
				includeDecompiledSources = true,
			},
			inlayHints = {
				parameterNames = {
					enabled = "all",
				},
				parameterTypes = { enabled = true },
			},
			signatureHelp = {
				enabled = true,
				description = {
					enabled = true,
				},
			},
		},
	},
})

local function snapshot_cursor_line(bufnr)
	if vim.api.nvim_get_current_buf() ~= bufnr then
		return nil
	end
	local row, col = unpack(vim.api.nvim_win_get_cursor(0))
	return {
		buf = bufnr,
		row = row,
		col = col,
		text = vim.api.nvim_get_current_line(),
		topline = vim.fn.line("w0"),
		count = vim.api.nvim_buf_line_count(bufnr),
	}
end

local function restore_cursor_by_content(snap)
	if not snap or vim.api.nvim_get_current_buf() ~= snap.buf then
		return
	end
	local count = vim.api.nvim_buf_line_count(snap.buf)
	if count == 0 then
		return
	end
	local expected = math.max(1, math.min(snap.row + (count - snap.count), count))
	local lo = math.max(1, math.min(expected, snap.row) - 50)
	local hi = math.min(count, math.max(expected, snap.row) + 50)
	local lines = vim.api.nvim_buf_get_lines(snap.buf, lo - 1, hi, false)
	local best, best_dist
	for i, l in ipairs(lines) do
		if l == snap.text then
			local r = lo + i - 1
			local d = math.abs(r - expected)
			if not best_dist or d < best_dist then
				best, best_dist = r, d
			end
		end
	end
	if not best then
		return
	end
	local delta = best - snap.row
	local view = vim.fn.winsaveview()
	view.lnum = best
	view.col = math.min(snap.col, #snap.text)
	view.topline = math.max(1, math.min(snap.topline + delta, count))
	vim.fn.winrestview(view)
end

local function restore_folds_after_format(bufnr)
	for _, delay in ipairs({ 50, 250, 600 }) do
		vim.defer_fn(function()
			if not vim.api.nvim_buf_is_valid(bufnr) then
				return
			end
			pcall(function()
				local parser = vim.treesitter.get_parser(bufnr)
				if parser then
					parser:parse()
				end
			end)
			for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
				vim.api.nvim_win_call(win, function()
					if vim.wo.foldlevel < 99 then
						vim.wo.foldlevel = 99
					end
					vim.cmd("silent! normal! zR")
					-- zR lowers foldlevel to the buffer's max fold level; restore 99
					-- so later fold recomputes don't start closing deeper folds.
					if vim.wo.foldlevel < 99 then
						vim.wo.foldlevel = 99
					end
				end)
			end
			local close_imports = _G.close_imports_for_buf
			if close_imports then
				-- close_imports requires bufnr to be current (same guard as the
				-- TextChanged handlers); buf_call makes it current for the call.
				pcall(vim.api.nvim_buf_call, bufnr, function()
					close_imports(bufnr)
				end)
			end
		end, delay)
	end
end

local function jdtls_format_and_write(client, bufnr)
	if not vim.api.nvim_buf_is_valid(bufnr) then
		return
	end
	local tick = vim.api.nvim_buf_get_changedtick(bufnr)

	local function write_if_needed()
		if
			not vim.api.nvim_buf_is_valid(bufnr)
			or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick
			or not vim.bo[bufnr].modified
		then
			return
		end
		vim.api.nvim_buf_call(bufnr, function()
			vim.cmd("silent noautocmd update")
		end)
	end

	local params = vim.lsp.util.make_formatting_params()
	params.textDocument = vim.lsp.util.make_text_document_params(bufnr)

	client:request("textDocument/formatting", params, function(err, edits)
		vim.schedule(function()
			if not vim.api.nvim_buf_is_valid(bufnr) or vim.api.nvim_buf_get_changedtick(bufnr) ~= tick then
				return
			end
			if not err and edits and #edits > 0 then
				vim.api.nvim_buf_call(bufnr, function()
					local snap = snapshot_cursor_line(bufnr)
					local view = vim.fn.winsaveview()
					-- Formatting edits rebuild folds re-applying 'foldlevel';
					-- raise it (never lower it).
					for _, win in ipairs(vim.fn.win_findbuf(bufnr)) do
						if vim.wo[win].foldlevel < 99 then
							vim.wo[win].foldlevel = 99
						end
					end
					vim.lsp.util.apply_text_edits(edits, bufnr, client.offset_encoding)
					vim.fn.winrestview(view)
					restore_cursor_by_content(snap)
				end)
				tick = vim.api.nvim_buf_get_changedtick(bufnr)
			end
			restore_folds_after_format(bufnr)
			write_if_needed()
		end)
	end, bufnr)
end

local function organize_jdtls_imports_async(client, bufnr)
	if not vim.api.nvim_buf_is_valid(bufnr) or vim.b[bufnr].jdtls_organize_imports_pending then
		return
	end

	vim.b[bufnr].jdtls_organize_imports_pending = true
	local saved_tick = vim.api.nvim_buf_get_changedtick(bufnr)

	local function finish()
		if vim.api.nvim_buf_is_valid(bufnr) then
			vim.b[bufnr].jdtls_organize_imports_pending = false
			vim.schedule(function()
				jdtls_format_and_write(client, bufnr)
			end)
		end
	end

	local function apply_action(action)
		if
			not vim.api.nvim_buf_is_valid(bufnr)
			or vim.api.nvim_buf_get_changedtick(bufnr) ~= saved_tick
			or action.disabled
		then
			finish()
			return
		end

		-- Organize-imports adds/removes import lines above the cursor; put the
		-- cursor back on its original line afterwards (by content).
		if action.edit then
			local snap = snapshot_cursor_line(bufnr)
			vim.lsp.util.apply_workspace_edit(action.edit, client.offset_encoding)
			restore_cursor_by_content(snap)
		end

		if action.command then
			local command = type(action.command) == "table" and action.command or action
			client:exec_cmd(command, { bufnr = bufnr }, function(err, result)
				vim.schedule(function()
					if not err and type(result) == "table" and (result.changes or result.documentChanges) then
						local snap = snapshot_cursor_line(bufnr)
						vim.lsp.util.apply_workspace_edit(result, client.offset_encoding)
						restore_cursor_by_content(snap)
					end
					finish()
				end)
			end)
		else
			finish()
		end
	end

	local params = vim.lsp.util.make_range_params(0, client.offset_encoding)
	params.context = {
		only = { "source.organizeImports" },
		diagnostics = {},
	}

	client:request("textDocument/codeAction", params, function(err, actions)
		vim.schedule(function()
			if err or not actions then
				finish()
				return
			end

			local action
			for _, candidate in ipairs(actions) do
				local kind = candidate.kind or ""
				if
					not candidate.disabled
					and (kind == "source.organizeImports" or vim.startswith(kind, "source.organizeImports."))
				then
					action = candidate
					break
				end
			end

			if not action then
				finish()
				return
			end

			if not action.edit and not action.command and client:supports_method("codeAction/resolve") then
				client:request("codeAction/resolve", action, function(resolve_err, resolved)
					vim.schedule(function()
						if resolve_err or not resolved then
							finish()
						else
							apply_action(resolved)
						end
					end)
				end, bufnr)
			else
				apply_action(action)
			end
		end)
	end, bufnr)
end

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("JdtlsOrganizeImportsOnSave", { clear = true }),
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if not client or (client.name ~= "jdtls") then
			return
		end

		local group = vim.api.nvim_create_augroup("JdtlsOrganizeImports" .. args.buf, { clear = true })
		vim.api.nvim_create_autocmd("BufWritePost", {
			group = group,
			buffer = args.buf,
			callback = function(event)
				if not vim.b[event.buf]._save_had_changes then
					return
				end
				organize_jdtls_imports_async(client, args.buf)
			end,
		})
	end,
})
local function rename_file_to_public_type(bufnr)
	if not vim.api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].buftype ~= "" then
		return
	end

	local old = vim.api.nvim_buf_get_name(bufnr)
	if old == "" then
		return
	end

	local type_name
	for _, line in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
		if line:match("^public%s") then
			for _, kw in ipairs({ "class", "interface", "enum", "record", "@interface" }) do
				type_name = line:match("^public%s+[%w%s]-" .. kw .. "%s+([%w_$]+)")
				if type_name then
					break
				end
			end
			if type_name then
				break
			end
		end
	end
	if not type_name then
		return
	end

	local new = vim.fs.dirname(old) .. "/" .. type_name .. ".java"
	if new == old then
		return
	end

	if vim.uv.fs_stat(new) then
		vim.notify(new .. " already exists, not renaming", vim.log.levels.WARN)
		return
	end

	vim.lsp.util.rename(old, new)
end

vim.api.nvim_create_autocmd("BufWritePost", {
	group = vim.api.nvim_create_augroup("JavaRenameFileToClass", { clear = true }),
	pattern = "*.java",
	callback = function(args)
		if not vim.b[args.buf]._save_had_changes then
			return
		end
		vim.schedule(function()
			rename_file_to_public_type(args.buf)
		end)
	end,
})

local function jdtls_for_buffer()
	local root = vim.fs.root(0, root_markers)
	if not root then
		local name = vim.api.nvim_buf_get_name(0)
		if name ~= "" and not name:match("^%a[%w+%-%.]*://") then
			root = plain_java_root(name)
		end
	end
	local clients = vim.lsp.get_clients({ name = "jdtls" })
	for _, client in ipairs(clients) do
		if not root or client.config.root_dir == root then
			return client
		end
	end
	return clients[1]
end
local function find_buf_by_name(name)
	for _, b in ipairs(vim.api.nvim_list_bufs()) do
		if vim.api.nvim_buf_get_name(b) == name then
			return b
		end
	end
end
local function jdt_aware_definition()
	local clients = vim.lsp.get_clients({ bufnr = 0, method = "textDocument/definition" })
	local enc = clients[1] and clients[1].offset_encoding or "utf-16"
	local params = vim.lsp.util.make_position_params(0, enc)
	vim.lsp.buf_request_all(0, "textDocument/definition", params, function(results)
		local result
		for client_id, res in pairs(results) do
			if res.result and not vim.tbl_isempty(res.result) then
				result = res.result
				enc = vim.lsp.get_client_by_id(client_id).offset_encoding
				break
			end
		end

		if not result then
			vim.notify("No definition found", vim.log.levels.INFO)
			return
		end

		local res = vim.islist(result) and result[1] or result
		local uri = res.uri or res.targetUri

		if uri and uri:sub(1, 6) == "jdt://" then
			local client = jdtls_for_buffer()
			if not client then
				vim.notify("JDTLS is not available for this project yet", vim.log.levels.WARN)
				return
			end
			if not client.initialized then
				vim.notify("JDTLS is still initializing; try gd again in a moment", vim.log.levels.INFO)
				return
			end

			client:request("java/classFileContents", { uri = uri }, function(content_err, content_result)
				if content_err then
					vim.notify("Could not load Java definition: " .. tostring(content_err), vim.log.levels.ERROR)
					return
				end
				if type(content_result) ~= "string" or content_result == "" then
					vim.notify("JDTLS returned an empty Java definition", vim.log.levels.ERROR)
					return
				end

				local buf = find_buf_by_name(uri)

				if buf and vim.api.nvim_buf_is_loaded(buf) then
					vim.api.nvim_set_current_buf(buf)
				else
					if buf then
						pcall(vim.api.nvim_buf_delete, buf, { force = true })
					end

					buf = vim.api.nvim_create_buf(true, true)
					vim.api.nvim_buf_set_name(buf, uri)
					vim.bo[buf].buftype = "nofile"
					vim.bo[buf].bufhidden = "wipe"
					vim.bo[buf].swapfile = false
					vim.bo[buf].filetype = "java"
					vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.split(content_result, "\n"))
					vim.api.nvim_set_current_buf(buf)

					if not vim.lsp.buf_attach_client(buf, client.id) then
						vim.notify("Could not attach jdtls to " .. uri, vim.log.levels.WARN)
					end

					vim.bo[buf].modifiable = false
					vim.bo[buf].readonly = true
				end

				local range = res.range or res.targetSelectionRange or res.targetRange
				if range then
					local line = math.min(range.start.line + 1, vim.api.nvim_buf_line_count(buf))
					pcall(vim.api.nvim_win_set_cursor, 0, { line, range.start.character })
				end
			end, 0)
			return
		end

		local ok, err = pcall(vim.lsp.util.show_document, res, enc)
		if not ok then
			vim.notify("Could not open definition: " .. tostring(err), vim.log.levels.ERROR)
		end
	end)
end

local function java_code_action_all_diagnostics(bufnr)
	local diagnostics = {}
	for _, d in ipairs(vim.diagnostic.get(bufnr)) do
		if d.user_data and d.user_data.lsp then
			diagnostics[#diagnostics + 1] = d.user_data.lsp
		else
			diagnostics[#diagnostics + 1] = {
				range = {
					start = { line = d.lnum, character = d.col },
					["end"] = { line = d.end_lnum or d.lnum, character = d.end_col or d.col },
				},
				severity = d.severity,
				message = d.message,
				code = d.code and tostring(d.code) or nil,
				source = d.source,
			}
		end
	end
	vim.lsp.buf.code_action({
		context = {
			diagnostics = diagnostics,
			triggerKind = vim.lsp.protocol.CodeActionTriggerKind.Invoked,
		},
	})
end

vim.api.nvim_create_autocmd("LspAttach", {
	group = vim.api.nvim_create_augroup("JdtlsKeymaps", { clear = true }),
	callback = function(args)
		local client = vim.lsp.get_client_by_id(args.data.client_id)
		if client and (client.name == "jdtls" or client.name == "springls") then
			vim.keymap.set("n", "gd", jdt_aware_definition, {
				buffer = args.buf,
				desc = "Go to definition (jdt:// aware)",
			})
			vim.keymap.set({ "n", "x" }, "gra", function()
				java_code_action_all_diagnostics(args.buf)
			end, {
				buffer = args.buf,
				desc = "Code actions (all diagnostics in buffer)",
			})
		end
	end,
})

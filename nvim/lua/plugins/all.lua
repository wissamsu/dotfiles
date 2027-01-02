local rocks = vim.uv.os_homedir() .. "/.luarocks/share/lua/5.1/"
package.path = package.path .. ";" .. rocks .. "?.lua;" .. rocks .. "?/init.lua"
_G._kotlin_prefetch_cache = _G._kotlin_prefetch_cache or {}
local kotlin_prefetch_cache = _G._kotlin_prefetch_cache
local sql_ft = { sql = true, mysql = true, plsql = true }
local sql_source_priority = { dadbod = 1, lsp = 2, path = 3, buffer = 4, snippets = 5 }
local js_ft = {
	"javascript",
	"javascriptreact",
	"typescript",
	"typescriptreact",
}
return {
	{
		"JetBrains/intellij-lsp.nvim",
		dependencies = { "mfussenegger/nvim-dap" }, -- optional: run and debug
		ft = "kotlin",
		opts = {
			filetypes = { "kotlin" },
			accept_eula = true,
			region = "americas",
			data_sharing = "none",
			default_sdk = "~/.sdkman/candidates/java/current",
			jvm_args = { "-Xms512m", "-Xmx3072m", "-XX:+UseG1GC" },
			completion = false,
			signature_help = false,
			folding = false,
			document_highlight = false,
			format_on_save = false,
			progress = true,
			keymaps = { prefix = "<localleader>" },
			run = true,
			test = true,
			debug = true,
		},
	},
	{
		"windwp/nvim-ts-autotag",
		ft = vim.list_extend(vim.deepcopy(js_ft), { "html", "htmlangular", "vue", "xml" }),
		opts = {},
	},
	{
		"Wansmer/treesj",
		keys = {
			{
				"<leader>jj",
				function()
					require("treesj").toggle()
				end,
				ft = js_ft,
				desc = "Treesj: split/join JSX or props",
			},
		},
		opts = {
			use_default_keymaps = false,
		},
	},
	{
		"luckasRanarison/tailwind-tools.nvim",
		ft = vim.list_extend(vim.deepcopy(js_ft), { "html", "htmlangular", "css", "scss", "less", "vue" }),
		dependencies = { "nvim-treesitter/nvim-treesitter" },
		opts = {
			document = {
				hover = false,
				color_preview = { enabled = true },
			},
		},
	},
	{
		-- leader ss to submit
		"wissamsu/sqlleet",
		lazy = true,
		cmd = {
			"SQLLeet",
			"SQLLeetList",
			"SQLLeetRandom",
			"SQLLeetNext",
			"SQLLeetSync",
			"SQLLeetRun",
			"SQLLeetSubmit",
		},
		keys = {
			{
				"<leader>sq",
				function()
					require("sqlleet").list()
				end,
				desc = "SQLLeet: problem list",
			},
			{
				"<leader>sQ",
				function()
					require("sqlleet").random()
				end,
				desc = "SQLLeet: random problem",
			},
		},
		config = function()
			require("sqlleet").setup()
		end,
	},
	{
		"linrongbin16/gitlinker.nvim",
		cmd = "GitLink",
		opts = {},
		keys = {
			{ "<leader>gl", "<cmd>GitLink!<cr>", mode = { "n", "v" }, desc = "Open git link in browser" },
		},
	},
	{
		"pwntester/octo.nvim",
		cmd = "Octo",
		opts = {
			picker = "telescope",
			enable_builtin = true,
		},
		keys = {
			{
				"<leader>oi",
				"<CMD>Octo issue list<CR>",
				desc = "List GitHub Issues",
			},
			{
				"<leader>op",
				"<CMD>Octo pr list<CR>",
				desc = "List GitHub PullRequests",
			},
			{
				"<leader>od",
				"<CMD>Octo discussion list<CR>",
				desc = "List GitHub Discussions",
			},
			{
				"<leader>on",
				"<CMD>Octo notification list<CR>",
				desc = "List GitHub Notifications",
			},
			{
				"<leader>os",
				function()
					require("octo.utils").create_base_search_command({ include_current_repo = true })
				end,
				desc = "Search GitHub",
			},
		},
		dependencies = {
			"nvim-lua/plenary.nvim",
			"nvim-telescope/telescope.nvim",
			"nvim-tree/nvim-web-devicons",
		},
	},
	{
		"nvim-mini/mini.nvim",
		event = "VeryLazy",
		keys = {
			{
				"<leader>fg",
				function()
					require("mini.extra").pickers.git_files({ scope = "modified" })
				end,
				desc = "Find git modified files",
			},
			{
				"<leader>ff",
				function()
					local pick = require("mini.pick")

					local match = function(stritems, inds, query)
						local matched = pick.default_match(stritems, inds, query, { sync = true })
						if not matched or #query == 0 then
							return matched
						end

						local word = table.concat(query):lower()
						local rank = {}
						for order, i in ipairs(matched) do
							local path = stritems[i]
							local name = path:match("[^/]*$")
							local in_name = name:lower():find(word, 1, true) ~= nil
							rank[i] = {
								in_name and 0 or 1,
								in_name and #name or 0,
								in_name and #path or 0,
								order,
							}
						end

						table.sort(matched, function(a, b)
							for k = 1, 4 do
								if rank[a][k] ~= rank[b][k] then
									return rank[a][k] < rank[b][k]
								end
							end
							return false
						end)
						return matched
					end

					pick.builtin.files(nil, { source = { name = "Find Files", match = match } })
				end,
				desc = "Open file picker",
			},
			{
				"<leader>fw",
				function()
					require("mini.pick").builtin.grep_live({ method = "plain" })
				end,
				desc = "Live fuzzy grep word",
			},
			{
				"<leader>fe",
				function()
					local files = vim.fn.systemlist({
						"rg",
						"--files",
						"--hidden",
						"--no-ignore",
						"-g",
						".env*",
						"-g",
						"!{.git,node_modules}",
					})
					vim.ui.select(files, { prompt = "Env files" }, function(f)
						if f then
							vim.cmd("edit " .. vim.fn.fnameescape(f))
						end
					end)
				end,
				desc = "Find .env files",
			},
		},
		config = function()
			local set_hl = function()
				vim.api.nvim_set_hl(0, "MiniIndentscopeSymbol", { fg = "#ffcc66" })
				vim.api.nvim_set_hl(0, "MiniDiffSignAdd", { fg = "#a6e3a1" })
				vim.api.nvim_set_hl(0, "MiniDiffSignChange", { fg = "#f9e2af" })
				vim.api.nvim_set_hl(0, "MiniDiffSignDelete", { fg = "#f38ba8" })

				local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
				vim.api.nvim_set_hl(0, "MiniFilesNormal", { fg = normal.fg, bg = normal.bg })
				vim.api.nvim_set_hl(0, "MiniFilesTitle", { fg = normal.fg, bg = normal.bg })
				vim.api.nvim_set_hl(0, "MiniFilesTitleFocused", { fg = normal.fg, bg = normal.bg, bold = true })

				vim.api.nvim_set_hl(0, "MiniFilesBorder", { fg = "#89b4fa", bg = normal.bg })
				vim.api.nvim_set_hl(0, "MiniFilesBorderFocused", { fg = "#ffcc66", bg = normal.bg })

				local float = vim.api.nvim_get_hl(0, { name = "NormalFloat", link = false })
				local pick_bg = normal.bg
				vim.api.nvim_set_hl(0, "MiniPickNormal", { fg = float.fg, bg = pick_bg })
				vim.api.nvim_set_hl(0, "MiniPickBorder", { fg = "#89b4fa", bg = pick_bg })
				vim.api.nvim_set_hl(0, "MiniPickBorderBusy", { fg = "#ffcc66", bg = pick_bg })
				vim.api.nvim_set_hl(0, "MiniPickBorderText", { fg = "#ffcc66", bg = pick_bg, bold = true })
				vim.api.nvim_set_hl(0, "MiniPickPrompt", { fg = "#ffffff", bg = pick_bg, bold = true })
				vim.api.nvim_set_hl(0, "MiniPickPromptPrefix", { fg = "#89b4fa", bg = pick_bg, bold = true })
				vim.api.nvim_set_hl(0, "MiniPickPromptCaret", { fg = "#ffcc66", bg = pick_bg, bold = true })
				vim.api.nvim_set_hl(0, "MiniPickMatchCurrent", { bg = "#2f4a73", bold = true })
				vim.api.nvim_set_hl(0, "MiniPickMatchMarked", { bg = "#7c5c1e", bold = true })
				vim.api.nvim_set_hl(0, "MiniPickMatchRanges", { fg = "#ffcc66", bold = true, underline = true })
				vim.api.nvim_set_hl(0, "MiniPickHeader", { fg = "#ffcc66", bg = pick_bg, bold = true })
				vim.api.nvim_set_hl(0, "MiniPickPreviewLine", { bg = "#3a3a3a" })
				vim.api.nvim_set_hl(0, "MiniPickPreviewRegion", { fg = "#ffe9a8", bg = "#7a5c00", bold = true })
				vim.api.nvim_set_hl(0, "MiniPickIconDirectory", { link = "Directory" })
				vim.api.nvim_set_hl(0, "MiniPickDir", { fg = "#989898" })
				vim.api.nvim_set_hl(0, "MiniPickPathBase", { fg = "#ffffff", bold = true })
				vim.api.nvim_set_hl(0, "MiniPickLineNr", { fg = "#d0bc00" })

				vim.api.nvim_set_hl(0, "JavaKindClass", { fg = "#4fc1e9" })
				vim.api.nvim_set_hl(0, "JavaKindInterface", { fg = "#62b543" })
				vim.api.nvim_set_hl(0, "JavaKindRecord", { fg = "#f0d63c" })
				vim.api.nvim_set_hl(0, "JavaKindEnum", { fg = "#ef6f5a" })
				vim.api.nvim_set_hl(0, "JavaKindAnnotation", { fg = "#b07ad9" })
				vim.api.nvim_set_hl(0, "JavaKindException", { fg = "#f0b429" })
			end
			set_hl()
			vim.api.nvim_create_autocmd("ColorScheme", {
				group = vim.api.nvim_create_augroup("MiniCustomHl", { clear = true }),
				callback = set_hl,
			})

			-- mini.map: deferred until first <C-w>l that would open it.
			-- setup() registers the search/diagnostic/diff integrations and
			-- creates the MiniMap global; opening draws current state, so
			-- nothing is lost by setting up on demand.
			local map_loaded = false
			local function setup_map()
				if map_loaded then
					return _G.MiniMap
				end
				map_loaded = true
				local map = require("mini.map")
				map.setup({
					integrations = {
						map.gen_integration.builtin_search(),
						map.gen_integration.diagnostic(),
						map.gen_integration.diff(),
					},
					symbols = { encode = map.gen_encode_symbols.dot("4x2") },
					window = {
						focusable = true,
						width = 25,
						show_integration_count = false,
					},
				})
				return _G.MiniMap
			end

			vim.keymap.set("n", "<C-w>l", function()
				if vim.fn.winnr("l") == vim.fn.winnr() then
					local MiniMap = setup_map()
					MiniMap.open()
					vim.schedule(MiniMap.toggle_focus)
				else
					vim.cmd("wincmd l")
				end
			end, { desc = "Window right (or open minimap)" })

			vim.api.nvim_create_autocmd("WinLeave", {
				callback = function()
					if vim.bo.filetype == "minimap" and map_loaded then
						vim.schedule(MiniMap.close)
					end
				end,
			})

			vim.api.nvim_create_autocmd("FileType", {
				pattern = "minimap",
				callback = function(args)
					vim.keymap.set("n", "<C-w>h", "<cmd>wincmd p<cr>", { buffer = args.buf, desc = "Back to code" })
				end,
			})
			require("mini.indentscope").setup({
				symbol = "│",
				draw = {
					delay = 20,
					animation = require("mini.indentscope").gen_animation.none(),
				},
			})
			local pick = require("mini.pick")
			local pick_path_ns = vim.api.nvim_create_namespace("MiniPickPathParts")
			local pick_show = function(buf_id, items, query)
				pick.default_show(buf_id, items, query, { show_icons = true })
				pcall(vim.api.nvim_buf_clear_namespace, buf_id, pick_path_ns, 0, -1)
				if type(items) ~= "table" then
					return
				end
				local lines = vim.api.nvim_buf_get_lines(buf_id, 0, -1, false)
				for i, item in ipairs(items) do
					local line = lines[i]
					if not line then
						break
					end
					local item_str = type(item) == "string" and item or (type(item) == "table" and item.path or nil)
					if item_str then
						local disp = item_str:gsub("%z", "│"):gsub("[\r\n]", " ")
						local prefix_len = #line - #disp:gsub("\t", string.rep(" ", vim.o.tabstop))
						if prefix_len >= 0 and prefix_len <= 12 then
							local parse_str = disp:gsub("│", ":")
							local path_str = parse_str:match("^([^:]+):%d+:%d+:")
								or parse_str:match("^([^:]+):%d+:")
								or parse_str
							local path_end = prefix_len + #path_str
							local last_slash = path_str:match("^.*()/")
							local base_start = prefix_len
							if last_slash then
								vim.api.nvim_buf_set_extmark(buf_id, pick_path_ns, i - 1, prefix_len, {
									end_row = i - 1,
									end_col = prefix_len + last_slash,
									hl_group = "MiniPickDir",
									priority = 100,
								})
								base_start = prefix_len + last_slash
							end
							if base_start < path_end then
								vim.api.nvim_buf_set_extmark(buf_id, pick_path_ns, i - 1, base_start, {
									end_row = i - 1,
									end_col = path_end,
									hl_group = "MiniPickPathBase",
									priority = 100,
								})
							end
							local seg = parse_str:sub(#path_str + 1):match("^:%d+:%d+:")
								or parse_str:sub(#path_str + 1):match("^:%d+:")
							if seg then
								vim.api.nvim_buf_set_extmark(buf_id, pick_path_ns, i - 1, path_end, {
									end_row = i - 1,
									end_col = path_end + #seg:gsub(":", "│"),
									hl_group = "MiniPickLineNr",
									priority = 100,
								})
							end
						end
					end
				end
			end
			pick.setup({
				source = {
					show = pick_show,
				},
				mappings = {
					scroll_up = "<C-u>",
					scroll_down = "<C-d>",
					delete_left = "",
					move_up_alt = {
						char = "<C-k>",
						func = function()
							vim.api.nvim_feedkeys(
								vim.api.nvim_replace_termcodes("<C-p>", true, false, true),
								"it",
								false
							)
						end,
					},
					move_down_alt = {
						char = "<C-j>",
						func = function()
							vim.api.nvim_feedkeys(
								vim.api.nvim_replace_termcodes("<C-n>", true, false, true),
								"it",
								false
							)
						end,
					},
				},
				window = {
					prompt_prefix = "🛸 ",
					config = function()
						local width = math.max(40, math.min(math.floor(0.6 * vim.o.columns), 110))
						local height = math.max(12, math.min(math.floor(0.5 * vim.o.lines), 30))
						return {
							border = "rounded",
							anchor = "NW",
							col = math.max(0, math.floor((vim.o.columns - width) / 2)),
							row = math.max(0, math.floor((vim.o.lines - height) / 2)),
							width = width,
							height = height,
						}
					end,
				},
			})
			local pick_paste = vim.paste
			local chunks = {}
			vim.paste = function(lines, phase)
				if phase == -1 or not pick.is_picker_active() then
					return pick_paste(lines, phase)
				end
				if phase == 1 then
					chunks = {}
				end
				table.insert(chunks, table.concat(lines, "\n"))
				if phase == 3 then
					local text = table.concat(chunks)
					chunks = {}
					pick_paste(vim.split(text, "\n"), -1)
				end
				return true
			end

			require("mini.extra").setup()
			-- mini.diff: deferred until first BufEnter after startup.
			-- CursorMoved is a fallback for the initial buffer, whose
			-- BufEnter fired before VeryLazy registered this handler;
			-- MiniDiff.setup() auto-enables all existing buffers, so the
			-- initial buffer still gets signs on first cursor movement.
			local diff_loaded = false
			local diff_load_group = vim.api.nvim_create_augroup("MiniDiffLazyLoad", { clear = true })
			local function setup_diff()
				if diff_loaded then
					return
				end
				diff_loaded = true
				vim.api.nvim_clear_autocmds({ group = diff_load_group })
				require("mini.diff").setup({
					view = {
						style = "sign",
						signs = { add = "+", change = "~", delete = "-" },
					},
				})
			end
			vim.api.nvim_create_autocmd("BufEnter", {
				group = diff_load_group,
				once = true,
				callback = setup_diff,
			})
			vim.api.nvim_create_autocmd("CursorMoved", {
				group = diff_load_group,
				once = true,
				callback = setup_diff,
			})
			local blame_ns = vim.api.nvim_create_namespace("inline_blame")
			local blame_enabled = true
			local blame_cache = {} -- bufnr -> { tick = changedtick, lines = { [lnum] = info } }
			local blame_gen = {} -- bufnr -> generation, drops stale results
			local blame_timer = nil

			local function blame_rel_time(ts)
				local diff = os.time() - ts
				if diff < 60 then
					return "just now"
				elseif diff < 3600 then
					return math.floor(diff / 60) .. "m ago"
				elseif diff < 86400 then
					return math.floor(diff / 3600) .. "h ago"
				elseif diff < 2592000 then
					return math.floor(diff / 86400) .. "d ago"
				elseif diff < 31536000 then
					return math.floor(diff / 2592000) .. "mo ago"
				end
				return math.floor(diff / 31536000) .. "y ago"
			end

			local function draw_blame(buf)
				if not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				vim.api.nvim_buf_clear_namespace(buf, blame_ns, 0, -1)
				if not blame_enabled or vim.api.nvim_get_mode().mode ~= "n" then
					return
				end
				local cached = blame_cache[buf]
				local win = vim.fn.win_findbuf(buf)[1]
				if not cached or not win then
					return
				end
				local lnum = vim.api.nvim_win_get_cursor(win)[1]
				local info = cached.lines[lnum]
				if not info or not info.author then
					return
				end
				if info.sha:match("^0000000") then
					return -- uncommitted line: show nothing
				end
				local text = string.format(
					"  %s  •  %s  •  %s  •  %s",
					info.author,
					blame_rel_time(info.time or os.time()),
					info.sha,
					info.summary or ""
				)
				vim.api.nvim_buf_set_extmark(buf, blame_ns, lnum - 1, 0, {
					virt_text = { { text, "Comment" } },
					virt_text_pos = "eol",
					priority = 100,
					hl_mode = "combine",
				})
			end

			local function fetch_blame(buf, tick)
				local name = vim.api.nvim_buf_get_name(buf)
				local dir = vim.fs.dirname(name)
				local gen = (blame_gen[buf] or 0) + 1
				blame_gen[buf] = gen
				vim.system(
					{ "git", "-C", dir, "blame", "--line-porcelain", "--contents", name, "--", name },
					{ text = true },
					function(res)
						vim.schedule(function()
							if blame_gen[buf] ~= gen or not vim.api.nvim_buf_is_valid(buf) then
								return
							end
							if res.code ~= 0 or not res.stdout then
								blame_cache[buf] = nil
								return
							end
							local lines, cur, final = {}, nil, nil
							for line in res.stdout:gmatch("[^\n]+") do
								local sha, fin = line:match("^([0-9a-f]+) %d+ (%d+)")
								if sha then
									cur, final = { sha = sha:sub(1, 7) }, tonumber(fin)
								elseif cur then
									if line:sub(1, 7) == "author " then
										cur.author = line:sub(8)
									elseif line:sub(1, 12) == "author-time " then
										cur.time = tonumber(line:sub(13))
									elseif line:sub(1, 8) == "summary " then
										cur.summary = line:sub(9)
									elseif line:sub(1, 1) == "\t" and final then
										lines[final] = vim.deepcopy(cur)
									end
								end
							end
							blame_cache[buf] = { tick = tick, lines = lines }
							draw_blame(buf)
						end)
					end
				)
			end

			local function schedule_blame(buf)
				if not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				-- Blame is Normal-mode-only: outside it, just clear and
				-- never spawn git (also stops refetching on every edit
				-- pause while typing; InsertLeave reschedules).
				if vim.api.nvim_get_mode().mode ~= "n" then
					vim.api.nvim_buf_clear_namespace(buf, blame_ns, 0, -1)
					return
				end
				if
					not blame_enabled
					or vim.bo[buf].buftype ~= ""
					or vim.api.nvim_buf_get_name(buf) == ""
					or vim.api.nvim_buf_line_count(buf) > 5000
				then
					return
				end
				local tick = vim.api.nvim_buf_get_changedtick(buf)
				local cached = blame_cache[buf]
				if cached and cached.tick == tick then
					draw_blame(buf)
					return
				end
				if blame_timer then
					blame_timer:stop()
				end
				blame_timer = vim.defer_fn(function()
					if vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_get_mode().mode == "n" then
						fetch_blame(buf, vim.api.nvim_buf_get_changedtick(buf))
					end
				end, 250)
			end

			vim.api.nvim_create_autocmd({ "BufEnter", "CursorMoved", "BufWritePost", "TextChanged" }, {
				callback = function(args)
					schedule_blame(args.buf)
				end,
			})
			vim.api.nvim_create_autocmd("InsertEnter", {
				callback = function(args)
					vim.api.nvim_buf_clear_namespace(args.buf, blame_ns, 0, -1)
				end,
			})
			vim.api.nvim_create_autocmd("InsertLeave", {
				callback = function(args)
					schedule_blame(args.buf)
				end,
			})
			vim.api.nvim_create_autocmd("BufWipeout", {
				callback = function(args)
					blame_cache[args.buf] = nil
					blame_gen[args.buf] = nil
				end,
			})
			vim.keymap.set("n", "<leader>gb", function()
				blame_enabled = not blame_enabled
				blame_gen = {}
				for buf in pairs(blame_cache) do
					if vim.api.nvim_buf_is_valid(buf) then
						vim.api.nvim_buf_clear_namespace(buf, blame_ns, 0, -1)
					end
				end
				blame_cache = {}
				if blame_enabled then
					schedule_blame(vim.api.nvim_get_current_buf())
				end
				vim.notify("Inline blame " .. (blame_enabled and "on" or "off"))
			end, { desc = "Toggle inline blame" })

			local function setup_files()
				local kind_icons = {
					class = { glyph = "\u{f1b2}", hl = "JavaKindClass" },
					interface = { glyph = "\u{f12e}", hl = "JavaKindInterface" },
					record = { glyph = "\u{f192}", hl = "JavaKindRecord" },
					enum = { glyph = "\u{f009}", hl = "JavaKindEnum" },
					annotation = { glyph = "\u{f1fa}", hl = "JavaKindAnnotation" },
					exception = { glyph = "\u{f0e7}", hl = "JavaKindException" },
				}

				local kind_cache = {}
				local kws = { "class", "interface", "enum", "record" }
				local kt_rules = {
					{ "annotation", "annotation%s+class" },
					{ "enum", "enum%s+class" },
					{ "record", "data%s+class" },
					{ "record", "value%s+class" },
					{ "interface", "interface" },
					{ "class", "class" },
					{ "class", "object" },
				}

				local kotlin_kind = function(line)
					for _, r in ipairs(kt_rules) do
						if line:find("^%s*[%w%s]-%f[%w]" .. r[2] .. "%s+%u") then
							return r[1]
						end
					end
				end

				local get_kind = function(path)
					if kind_cache[path] ~= nil then
						return kind_cache[path] or nil
					end
					local result = false
					local fname = vim.fs.basename(path)
					local is_kt = fname:match("%.kt$") ~= nil
					local f = io.open(path, "r")
					if f then
						for _ = 1, 120 do
							local line = f:read("*l")
							if not line then
								break
							end

							local k
							if is_kt then
								k = kotlin_kind(line)
							elseif line:find("^%s*[%w%s]-@interface%s+%u") then
								k = "annotation"
							else
								for _, kw in ipairs(kws) do
									if line:find("^%s*[%w%s]-%f[%w]" .. kw .. "%s+%u") then
										k = kw
										break
									end
								end
							end

							if k then
								if
									k == "class"
									and (
										fname:match("Exception%.%a+$")
										or fname:match("Error%.%a+$")
										or line:find("extends%s+[%w_%.]*Exception")
										or line:find("extends%s+[%w_%.]*Error")
										or line:find("extends%s+[%w_%.]*Throwable")
										or (
											is_kt
											and (
												line:find("%)%s*:%s*[%w_%.]*Exception")
												or line:find("%)%s*:%s*[%w_%.]*Error")
												or line:find("%)%s*:%s*[%w_%.]*Throwable")
												or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Exception")
												or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Error")
												or line:find("class%s+[%w_]+%s*:%s*[%w_%.]*Throwable")
											)
										)
									)
								then
									k = "exception"
								end
								result = k
								break
							end
						end
						f:close()
					end
					kind_cache[path] = result
					return result or nil
				end

				vim.api.nvim_create_autocmd("BufWritePost", {
					pattern = { "*.java", "*.kt" },
					callback = function(a)
						kind_cache[vim.fn.fnamemodify(a.file, ":p")] = nil
					end,
				})
				require("mini.files").setup({
					options = {
						use_as_default_explorer = true,
					},
					windows = {
						preview = false,
						width_focus = 30,
						width_preview = 40,
					},
					mappings = {
						go_in_plus = "<CR>",
					},
					content = {
						prefix = function(fs_entry)
							if
								fs_entry.fs_type == "file"
								and (fs_entry.name:match("%.java$") or fs_entry.name:match("%.kt$"))
							then
								local ki = kind_icons[get_kind(fs_entry.path) or ""]
								if ki then
									return ki.glyph .. " ", ki.hl
								end
							end
							return require("mini.files").default_prefix(fs_entry)
						end,
					},
				})
				local sev = vim.diagnostic.severity
				local diag_icons = {
					[sev.ERROR] = { "\u{f057}", "DiagnosticError" },
					[sev.WARN] = { "\u{f071}", "DiagnosticWarn" },
					[sev.INFO] = { "\u{f05a}", "DiagnosticInfo" },
					[sev.HINT] = { "\u{f0eb}", "DiagnosticHint" },
				}
				local diag_ns = vim.api.nvim_create_namespace("mini_files_diagnostics")
				local diag_map, diag_dirty = {}, true

				local rebuild_diags = function()
					diag_map = {}
					for _, d in ipairs(vim.diagnostic.get()) do
						local name = vim.api.nvim_buf_get_name(d.bufnr)
						if name ~= "" then
							local path = vim.fs.normalize(name)
							while path and path ~= "" do
								local e = diag_map[path] or { 0, 0, 0, 0 }
								e[d.severity] = e[d.severity] + 1
								diag_map[path] = e
								local parent = vim.fs.dirname(path)
								if parent == path then
									break
								end
								path = parent
							end
						end
					end
					diag_dirty = false
				end

				local decorate = function(buf_id)
					if not vim.api.nvim_buf_is_valid(buf_id) then
						return
					end
					if diag_dirty then
						rebuild_diags()
					end
					vim.api.nvim_buf_clear_namespace(buf_id, diag_ns, 0, -1)
					local MiniFiles = require("mini.files")
					for lnum = 1, vim.api.nvim_buf_line_count(buf_id) do
						local entry = MiniFiles.get_fs_entry(buf_id, lnum)
						local e = entry and diag_map[vim.fs.normalize(entry.path)]
						if e then
							local chunks = {}
							for s = 1, 4 do
								if e[s] > 0 then
									local ic = diag_icons[s]
									chunks[#chunks + 1] = { " " .. ic[1] .. " " .. e[s], ic[2] }
								end
							end
							if #chunks > 0 then
								vim.api.nvim_buf_set_extmark(buf_id, diag_ns, lnum - 1, 0, {
									virt_text = chunks,
									virt_text_pos = "eol",
								})
							end
						end
					end
				end

				vim.api.nvim_create_autocmd("User", {
					pattern = "MiniFilesBufferUpdate",
					callback = function(args)
						decorate(args.data.buf_id)
					end,
				})

				local diag_timer = vim.uv.new_timer()
				local decorate_open_explorers = vim.schedule_wrap(function()
					local state = require("mini.files").get_explorer_state()
					if not state then
						return
					end
					for _, w in ipairs(state.windows) do
						if vim.api.nvim_win_is_valid(w.win_id) then
							decorate(vim.api.nvim_win_get_buf(w.win_id))
						end
					end
				end)

				vim.api.nvim_create_autocmd("DiagnosticChanged", {
					callback = function()
						diag_dirty = true
						diag_timer:stop()
						diag_timer:start(500, 0, decorate_open_explorers)
					end,
				})

				local refresh_explorer = function()
					local MiniFiles = require("mini.files")
					local state = MiniFiles.get_explorer_state()
					if not state then
						return
					end
					for _, w in ipairs(state.windows) do
						if
							vim.api.nvim_win_is_valid(w.win_id) and vim.bo[vim.api.nvim_win_get_buf(w.win_id)].modified
						then
							return
						end
					end
					MiniFiles.refresh({})
				end

				vim.api.nvim_create_autocmd({ "FocusGained", "BufWritePost" }, {
					callback = function(args)
						if args.event == "BufWritePost" and not vim.b[args.buf]._save_had_changes then
							return
						end
						vim.schedule(refresh_explorer)
					end,
				})
				local sync_no_confirm = function()
					local orig_confirm = vim.fn.confirm
					vim.fn.confirm = function()
						return 1
					end
					local ok, err = pcall(require("mini.files").synchronize)
					vim.fn.confirm = orig_confirm
					if not ok then
						vim.notify(tostring(err), vim.log.levels.ERROR)
					end
				end

				vim.api.nvim_create_autocmd("User", {
					pattern = "MiniFilesBufferCreate",
					callback = function(args)
						local buf_id = args.data.buf_id

						vim.keymap.set("n", "<Left>", function()
							require("mini.files").go_out()
						end, { buffer = buf_id, desc = "Go out" })
						vim.keymap.set("n", "<Right>", function()
							require("mini.files").go_in()
						end, { buffer = buf_id, desc = "Go in" })

						vim.keymap.set("n", "<C-s>", sync_no_confirm, { buffer = buf_id, desc = "Save changes" })
						vim.keymap.set("n", "=", sync_no_confirm, { buffer = buf_id, desc = "Save changes" })

						vim.api.nvim_create_autocmd("BufWriteCmd", {
							buffer = buf_id,
							callback = sync_no_confirm,
						})

						vim.schedule(function()
							if vim.api.nvim_buf_is_valid(buf_id) then
								vim.bo[buf_id].buftype = "acwrite"
							end
						end)
					end,
				})
				local update_borders = function()
					local ok, state = pcall(function()
						return require("mini.files").get_explorer_state()
					end)
					if not ok or not state then
						return
					end
					local current = vim.api.nvim_get_current_win()
					for _, w in ipairs(state.windows) do
						if vim.api.nvim_win_is_valid(w.win_id) then
							local border = (w.win_id == current) and "MiniFilesBorderFocused" or "MiniFilesBorder"
							vim.wo[w.win_id].winhighlight = "NormalFloat:MiniFilesNormal,FloatBorder:" .. border
						end
					end
				end

				vim.api.nvim_create_autocmd("User", {
					pattern = "MiniFilesWindowUpdate",
					callback = function()
						vim.schedule(update_borders)
					end,
				})
				vim.api.nvim_create_autocmd("WinEnter", {
					callback = function()
						if vim.bo.filetype == "minifiles" then
							vim.schedule(update_borders)
						end
					end,
				})
			end

			vim.keymap.set("n", "<C-n>", function()
				setup_files()
				local MiniFiles = require("mini.files")
				if not MiniFiles.close() then
					local buf_name = vim.api.nvim_buf_get_name(0)
					local path = vim.uv.fs_stat(buf_name) and buf_name or vim.uv.cwd()
					MiniFiles.open(path, false)
					pcall(MiniFiles.reveal_cwd)
				end
			end, { desc = "Toggle file explorer" })

			vim.keymap.set("n", "<leader>dg", function()
				setup_diff()
				require("mini.diff").goto_hunk("next")
			end, { desc = "Next git hunk" })
			vim.api.nvim_create_autocmd("ColorScheme", { callback = set_hl })
		end,
	},
	{
		"windwp/nvim-autopairs",
		event = "InsertEnter",
		config = true,
	},
	{
		"JavaHello/lemminx-maven.nvim",
		ft = { "xml", "xsd", "xsl", "xslt", "svg" },
		cmd = "LemminxMavenInstall",
		build = ":LemminxMavenInstall",
		opts = function()
			return {
				settings = {
					fileAssociations = {
						{
							pattern = "**/kmodule.xml",
							systemId = vim.uri_from_fname(vim.fn.stdpath("config") .. "/schemas/kmodule.xsd"),
						},
					},
				},
			}
		end,
	},
	{
		"kevinhwang91/nvim-bqf",
		ft = "qf",
		config = function()
			require("bqf").setup({
				preview = {
					auto_preview = true,
					should_preview_cb = function(pbufnr, _)
						local fname = vim.fn.bufname(pbufnr)
						if vim.startswith(fname, "jdt://") then
							return vim.fn.bufloaded(pbufnr) == 1
						end
						return true
					end,
				},
				filter = {
					fzf = {
						extra_opts = { "--bind", "ctrl-o:toggle-all", "--delimiter", "│" },
					},
				},
			})
		end,
	},
	{
		"nvim-tree/nvim-web-devicons",
		lazy = true,
		opts = {
			override_by_extension = {
				properties = { icon = "\u{f013}", color = "#6d8086", name = "Properties" },
				graphqls = { icon = "\u{e662}", color = "#e535ab", name = "GraphQLSchema" },
			},
		},
	},
	{
		"rest-nvim/rest.nvim",
		event = { "BufReadPre *.http", "BufNewFile *.http" },
		cmd = "Rest",
		dependencies = {
			"j-hui/fidget.nvim",
			{
				"nvim-treesitter/nvim-treesitter",
				opts = function(_, opts)
					opts.ensure_installed = opts.ensure_installed or {}
					table.insert(opts.ensure_installed, "http")
				end,
			},
		},
		keys = {
			{ "<leader>rr", "<cmd>Rest run<cr>", ft = "http", desc = "Rest: run request under cursor" },
			{ "<leader>rl", "<cmd>Rest last<cr>", ft = "http", desc = "Rest: re-run last request" },
			{ "<leader>ro", "<cmd>Rest open<cr>", ft = "http", desc = "Rest: open result pane" },
			{ "<leader>rL", "<cmd>Rest logs<cr>", ft = "http", desc = "Rest: open logs" },
			{ "<leader>re", "<cmd>Rest env select<cr>", ft = "http", desc = "Rest: select env file" },
			{ "<leader>rs", "<cmd>Rest env show<cr>", ft = "http", desc = "Rest: show current env" },
			{
				"<leader>rc",
				function()
					for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
						local buf = vim.api.nvim_win_get_buf(win)
						if vim.bo[buf].filetype == "rest_nvim_result" then
							vim.api.nvim_win_close(win, true)
						end
					end
				end,
				desc = "Rest: close result pane",
			},
		},
		config = function()
			vim.o.splitright = true
			vim.api.nvim_create_autocmd("FileType", {
				pattern = "rest_nvim_result",
				callback = function(args)
					vim.keymap.set("n", "q", "<cmd>close<cr>", {
						buffer = args.buf,
						silent = true,
						desc = "Rest: close result pane",
					})
				end,
			})
			vim.g.rest_nvim = {
				env = {
					enable = true,
					pattern = ".*%.env.*",
				},
				result = {
					split = {
						horizontal = false,
						in_place = false,
						stay_in_current_window_after_split = false,
					},
				},
				ui = {
					winbar = true,
					keybinds = {
						prev = "<S-Tab>",
						next = "<Tab>",
					},
				},
			}
		end,
	},
	{
		"kosayoda/nvim-lightbulb",
		event = "LspAttach",
		opts = {
			autocmd = {
				enabled = true,
				updatetime = -1,
			},
			sign = { enabled = true },
			virtual_text = { enabled = false },
		},
	},
	{
		"nvim-treesitter/nvim-treesitter",
		lazy = true,
		build = ":TSUpdate | TSInstall http",
		cmd = { "TSUpdate", "TSInstall" },
	},
	{
		"folke/trouble.nvim",
		cmd = "Trouble",
		opts = {
			modes = {
				diagnostics = {
					win = {
						size = { height = 0.4 },
					},
				},
			},
			keys = {
				["<cr>"] = "jump_close",
				["<2-leftmouse>"] = "jump_close",
			},
		},
		keys = {
			{
				"<leader>ds",
				"<cmd>Trouble diagnostics toggle filter.buf=0 focus=true<cr>",
				desc = "Diagnostics (Trouble)",
			},
			{
				"<leader>dn",
				function()
					vim.diagnostic.jump({ count = 1 })
				end,
				desc = "Next diagnostic",
			},
			{
				"<leader>dp",
				function()
					vim.diagnostic.jump({ count = -1 })
				end,
				desc = "Prev diagnostic",
			},
		},
	},
	{
		"mgierada/lazydocker.nvim",
		dependencies = { "akinsho/toggleterm.nvim" },
		config = function()
			require("lazydocker").setup({
				border = "curved",
				width = 0.9,
				height = 0.9,
			})
			local group = vim.api.nvim_create_augroup("LazydockerBackground", { clear = true })
			vim.api.nvim_create_autocmd("TermOpen", {
				group = group,
				callback = function(args)
					if not vim.api.nvim_buf_get_name(args.buf):find("lazydocker", 1, true) then
						return
					end
					vim.schedule(function()
						for _, win in ipairs(vim.fn.win_findbuf(args.buf)) do
							vim.wo[win].winhighlight = "NormalFloat:Normal,FloatBorder:Normal"
						end
					end)
				end,
			})
		end,
		keys = {
			{
				"<leader>ld",
				function()
					require("lazydocker").open()
				end,
				desc = "Open Lazydocker floating window",
			},
		},
	},
	{
		"NickvanDyke/opencode.nvim",
		keys = {
			{
				"<C-o>",
				function()
					require("opencode").ask("@this: ", { submit = true })
				end,
				mode = { "n", "x" },
				desc = "Ask opencode…",
			},
			{
				"<C-x>",
				function()
					require("opencode").select()
				end,
				mode = { "n", "x" },
				desc = "Execute opencode action…",
			},
			{
				"<C-.>",
				function()
					require("opencode").toggle()
				end,
				mode = { "n", "t" },
				desc = "Toggle opencode",
			},
			{
				"go",
				function()
					return require("opencode").operator("@this ")
				end,
				mode = { "n", "x" },
				expr = true,
				desc = "Add range to opencode",
			},
			{
				"goo",
				function()
					return require("opencode").operator("@this ") .. "_"
				end,
				mode = "n",
				expr = true,
				desc = "Add line to opencode",
			},
		},
		config = function()
			vim.g.opencode_opts = {}

			vim.o.autoread = true

			vim.keymap.set({ "n", "x" }, "<C-o>", function()
				require("opencode").ask("@this: ", { submit = true })
			end, { desc = "Ask opencode…" })
			vim.keymap.set({ "n", "x" }, "<C-x>", function()
				require("opencode").select()
			end, { desc = "Execute opencode action…" })
			vim.keymap.set({ "n", "t" }, "<C-.>", function()
				require("opencode").toggle()
			end, { desc = "Toggle opencode" })

			vim.keymap.set({ "n", "x" }, "go", function()
				return require("opencode").operator("@this ")
			end, { desc = "Add range to opencode", expr = true })
			vim.keymap.set("n", "goo", function()
				return require("opencode").operator("@this ") .. "_"
			end, { desc = "Add line to opencode", expr = true })

			vim.keymap.set("n", "<S-C-u>", function()
				require("opencode").command("session.half.page.up")
			end, { desc = "Scroll opencode up" })
			vim.keymap.set("n", "<S-C-d>", function()
				require("opencode").command("session.half.page.down")
			end, { desc = "Scroll opencode down" })

			vim.keymap.set("n", "+", "<C-a>", { desc = "Increment under cursor", noremap = true })
			vim.keymap.set("n", "-", "<C-x>", { desc = "Decrement under cursor", noremap = true })
		end,
	},
	{
		"ramilito/kubectl.nvim",
		version = "2.*",
		dependencies = { "saghen/blink.lib" },
		keys = {
			{
				"<leader>lk",
				function()
					require("kubectl").toggle()
				end,
				desc = "Kubectl",
			},
		},
		config = function()
			require("kubectl").setup()
		end,
	},
	{
		"mosheavni/yaml-companion.nvim",
		ft = { "yaml", "yml" },
	},
	{
		"rachartier/tiny-inline-diagnostic.nvim",
		event = "LspAttach",
		priority = 1000,
		config = function()
			vim.diagnostic.config({ virtual_text = false })
			require("tiny-inline-diagnostic").setup({
				preset = "modern",
				options = {
					show_diags_only_under_cursor = false,
					multilines = {
						enabled = true,
						always_show = true,
					},
				},
			})
		end,
	},
	{
		"Fildo7525/pretty_hover",
		opts = {},
		keys = {
			{
				"K",
				function()
					require("pretty_hover").hover()
				end,
				desc = "Hover (pretty)",
			},
		},
	},
	{
		"skanehira/github-actions.nvim",
		config = function(_, opts)
			require("github-actions").setup(opts)
			local group = vim.api.nvim_create_augroup("GhaTweaks", { clear = true })
			local function color_logs(buf)
				if not vim.api.nvim_buf_is_valid(buf) then
					return
				end

				local links = {
					GhaLogTime = "Comment",
					GhaLogInfo = "DiagnosticOk",
					GhaLogWarn = "DiagnosticWarn",
					GhaLogError = "DiagnosticError",
					GhaLogUrl = "Underlined",
					GhaLogCommand = "Special",
					GhaLogGroup = "Title",
					GhaLogDown = "Function",
					GhaLogOk = "DiagnosticOk",
					GhaLogFail = "DiagnosticError",
				}
				for name, target in pairs(links) do
					vim.api.nvim_set_hl(0, name, { link = target, default = true })
				end

				vim.api.nvim_buf_call(buf, function()
					vim.cmd([[
      syntax clear
      syntax match GhaLogTime    /^\[\d\d:\d\d:\d\d\]/
      syntax match GhaLogUrl     /https\?:\/\/\S\+/
      syntax match GhaLogDown    /\<Download\(ing\|ed\)\>/
      syntax match GhaLogCommand /\[command\]\S\+/
      syntax match GhaLogGroup   /##\[\(group\|endgroup\)\]/
      syntax match GhaLogInfo    /\[INFO\]/
      syntax match GhaLogWarn    /\[WARNING\]/
      syntax match GhaLogWarn    /##\[warning\].*/
      syntax match GhaLogError   /\[ERROR\]/
      syntax match GhaLogError   /##\[error\].*/
      syntax match GhaLogOk      /BUILD SUCCESS/
      syntax match GhaLogFail    /BUILD FAILURE/
      syntax match GhaLogFail    /Tests run:.*\(Failures: [1-9]\|Errors: [1-9]\).*/
    ]])
				end)
			end

			vim.api.nvim_create_autocmd("FileType", {
				pattern = "github-actions-logs",
				callback = function(ev)
					vim.schedule(function()
						color_logs(ev.buf)
					end)
				end,
			})
			vim.api.nvim_create_autocmd("FileType", {
				pattern = "github-actions-logs",
				callback = function(ev)
					vim.keymap.set("n", "<CR>", function()
						vim.cmd("silent! normal! za")
					end, { buffer = ev.buf, desc = "Toggle fold" })
				end,
			})
			vim.api.nvim_create_autocmd("BufWinEnter", {
				group = group,
				callback = function(ev)
					if vim.bo[ev.buf].buftype == "" and vim.api.nvim_buf_get_name(ev.buf) ~= "" then
						return
					end
					vim.defer_fn(function()
						if not vim.api.nvim_buf_is_valid(ev.buf) then
							return
						end

						local name = vim.api.nvim_buf_get_name(ev.buf)
						local first = vim.api.nvim_buf_get_lines(ev.buf, 0, 1, false)[1] or ""
						local is_logs = first:find("^Press q to close, za") ~= nil
							or (name:find("[GitHub Actions]", 1, true) ~= nil and not name:find("Run History", 1, true))
						if not is_logs then
							return
						end

						for _, win in ipairs(vim.api.nvim_list_wins()) do
							local buf = vim.api.nvim_win_get_buf(win)
							local is_float = vim.api.nvim_win_get_config(win).relative ~= ""
							if
								is_float
								and buf ~= ev.buf
								and vim.api.nvim_buf_get_name(buf):find("Run History", 1, true)
							then
								pcall(vim.api.nvim_win_close, win, true)
							end
						end

						local wins = {}
						for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
							if vim.api.nvim_win_get_config(win).relative == "" then
								table.insert(wins, win)
							end
						end
						for _, win in ipairs(wins) do
							if #wins > 1 then
								local buf = vim.api.nvim_win_get_buf(win)
								local empty = buf ~= ev.buf
									and vim.api.nvim_buf_get_name(buf) == ""
									and vim.bo[buf].buftype == ""
									and not vim.bo[buf].modified
									and vim.api.nvim_buf_line_count(buf) == 1
									and (vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] or "") == ""
								if empty then
									pcall(vim.api.nvim_win_close, win, true)
									wins = vim.tbl_filter(function(w)
										return w ~= win
									end, wins)
								end
							end
						end
					end, 50)
				end,
			})
			vim.api.nvim_create_autocmd({ "BufEnter", "BufWinEnter" }, {
				group = group,
				callback = function(ev)
					if not vim.api.nvim_buf_get_name(ev.buf):find("Run History", 1, true) then
						return
					end

					vim.schedule(function()
						if not vim.api.nvim_buf_is_valid(ev.buf) then
							return
						end

						vim.keymap.set("n", "<CR>", function()
							local row = vim.api.nvim_win_get_cursor(0)[1]
							local line = vim.api.nvim_buf_get_lines(0, row - 1, row, false)[1] or ""
							local nxt = vim.api.nvim_buf_get_lines(0, row, row + 1, false)[1] or ""

							local key = "l"
							if line:find("#%d+") then
								local has_children = nxt ~= "" and not nxt:find("#%d+")
								if has_children then
									key = "h"
								end
							end

							vim.api.nvim_feedkeys(key, "m", false)
						end, { buffer = ev.buf, desc = "Toggle run / view logs" })
					end)
				end,
			})
			local real = vim.fn.exepath("gh")
			local dir = vim.fn.stdpath("data") .. "/gh-wrapper"
			if real == "" or real:find(dir, 1, true) then
				return
			end

			local path = dir .. "/gh"
			local log = vim.fn.stdpath("state") .. "/gh-wrapper.log"
			local script = table.concat({
				"#!/bin/sh",
				'REAL="' .. real .. '"',
				'LOG="' .. log .. '"',
				"ERR=$(mktemp)",
				'"$REAL" "$@" 2>"$ERR"',
				"code=$?",
				'if [ "$code" -ne 0 ] && grep -q "escape sequences" "$ERR"; then',
				'  rm -f "$ERR"',
				'  echo "retry: gh $*" >> "$LOG"',
				'  exec "$REAL" "$@" --allow-escape-sequences',
				"fi",
				'cat "$ERR" >&2',
				'rm -f "$ERR"',
				'exit "$code"',
				"",
			}, "\n")

			vim.fn.mkdir(dir, "p")
			vim.fn.mkdir(vim.fn.stdpath("state"), "p")
			local f = io.open(path, "r")
			local current = f and f:read("*a")
			if f then
				f:close()
			end
			if current ~= script then
				local w = assert(io.open(path, "w"))
				w:write(script)
				w:close()
				vim.uv.fs_chmod(path, tonumber("755", 8))
			end

			vim.env.PATH = dir .. ":" .. vim.env.PATH

			vim.api.nvim_create_user_command("GhWrapperLog", function()
				vim.cmd("split " .. vim.fn.fnameescape(log))
			end, {})
		end,
		event = {
			"BufReadPre */.github/workflows/*.yml",
			"BufReadPre */.github/workflows/*.yaml",
			"BufReadPre */.github/actions/*/action.yml",
			"BufReadPre */.github/actions/*/action.yaml",
			"BufNewFile */.github/workflows/*.yml",
			"BufNewFile */.github/workflows/*.yaml",
		},
		cmd = {
			"GithubActionsWatch",
			"GithubActionsHistory",
			"GithubActionsDispatch",
			"GithubActionsHistoryByPR",
		},
		keys = {
			{
				"<leader>gd",
				function()
					require("github-actions").dispatch_workflow()
				end,
				desc = "Dispatch workflow",
			},
			{
				"<leader>gh",
				function()
					require("github-actions").show_history()
				end,
				desc = "Workflow history",
			},
			{
				"<leader>gw",
				function()
					require("github-actions").watch_workflow()
				end,
				desc = "Watch workflow",
			},
		},
		dependencies = {
			"nvim-treesitter/nvim-treesitter",
			"nvim-telescope/telescope.nvim",
		},
		opts = {
			history = {
				buffer = {
					history = {
						open_mode = "float",
					},
					watch = {
						open_mode = "float",
						open_mode_history = "float",
						window_options = {},
					},
					logs = {
						open_mode = "current",
					},
				},
			},
		},
	},
	{
		"kkrampis/codex.nvim",
		lazy = true,
		cmd = { "Codex", "CodexToggle" },
		keys = {
			{
				"<leader>cc",
				function()
					require("codex").toggle()
				end,
				desc = "Toggle Codex popup or side-panel",
				mode = { "n", "t" },
			},
		},
		opts = {
			keymaps = {
				toggle = nil,
				quit = "<C-q>",
			},
			border = "rounded",
			width = 0.8,
			height = 0.8,
			model = nil,
			autoinstall = true,
			panel = false,
			use_buffer = false,
		},
	},
	{
		"zbirenbaum/copilot.lua",
		cmd = "Copilot",
		config = function()
			require("copilot").setup({
				panel = { enabled = false },
				suggestion = {
					enabled = true,
					auto_trigger = true,
					hide_during_completion = true,
					keymap = {
						accept = "<C-g>",
						accept_word = false,
						accept_line = false,
						next = "<M-]>",
						prev = "<M-[>",
						dismiss = "<C-]>",
						toggle_auto_trigger = false,
					},
				},
				filetypes = {
					["*"] = true,
					markdown = false,
					help = false,
					text = false,
					gitcommit = false,
					gitrebase = false,
					hgcommit = false,
					svn = false,
					cvs = false,
				},
				logger = {
					file_log_level = vim.log.levels.OFF,
					print_log_level = vim.log.levels.WARN,
				},
			})

			vim.api.nvim_create_autocmd("User", {
				pattern = "BlinkCmpMenuOpen",
				callback = function()
					vim.b.copilot_suggestion_hidden = true
				end,
			})
			vim.api.nvim_create_autocmd("User", {
				pattern = "BlinkCmpMenuClose",
				callback = function()
					vim.b.copilot_suggestion_hidden = false
				end,
			})
		end,
	},
	{
		"saghen/blink.cmp",
		version = "*",
		dependencies = { "rafamadriz/friendly-snippets", "Mestane/blink-cmp-deps" },

		event = "User BlinkLoad",

		init = function()
			require("compose_snippets").setup()
			vim.api.nvim_create_autocmd("InsertEnter", {
				callback = function(a)
					local ft = vim.bo[a.buf].filetype
					if vim.bo[a.buf].buftype == "" and not ft:match("^minipick") then
						vim.api.nvim_exec_autocmds("User", { pattern = "BlinkLoad" })
						return true
					end
				end,
			})
		end,

		opts = {
			enabled = function()
				local ft = vim.bo.filetype
				return not ft:match("^minipick")
					and not ft:match("^sqlleet")
					and ft ~= "TelescopePrompt"
					and vim.bo.buftype ~= "prompt"
			end,
			keymap = {
				preset = "default",
				["<CR>"] = { "select_and_accept", "fallback" },
				["<C-s>"] = { "show_signature", "hide_signature", "fallback" },

				["<Left>"] = {
					function(cmp)
						cmp.hide()
					end,
					"fallback",
				},
				["<Right>"] = {
					function(cmp)
						cmp.hide()
					end,
					"fallback",
				},
			},

			completion = {
				list = { max_items = 300, selection = { preselect = true, auto_insert = false } },
				keyword = { range = "full" },
				accept = { auto_brackets = { blocked_filetypes = { "kotlin" } } },

				menu = {
					border = "none",
					scrollbar = false,
					draw = {
						padding = 1,
						columns = {
							{ "label", "label_description", gap = 1 },
							{ "kind", "source_name", gap = 1 },
						},
						components = {
							label_description = {
								width = { max = 52 },
								text = function(ctx)
									local max = 40
									local desc = ""

									if vim.bo.filetype == "kotlin" then
										local item = ctx.item

										for _, edit in ipairs(item.additionalTextEdits or {}) do
											local full = (edit.newText or ""):match("import%s+([%w_%.]+)")
											if full then
												desc = full:match("^(.*)%.[^.]+$") or full
												break
											end
										end

										if
											desc == ""
											and type(item.detail) == "string"
											and item.detail:match("^[%w_]+[%w_%.]*$")
										then
											desc = item.detail
										end
									else
										desc = ctx.label_description or ""
										if desc == "" then
											desc = ctx.item.detail or ""
										end
									end

									if desc:find("^[⚑⚠]") then
										max = 52
									end
									if vim.fn.strdisplaywidth(desc) > max then
										desc = "…" .. vim.fn.strcharpart(desc, vim.fn.strchars(desc) - (max - 1))
									end
									return desc
								end,
								highlight = function(ctx)
									if ctx.label_description and ctx.label_description:find("^[⚑⚠]") then
										return "JavaFactoryHint"
									end
									if ctx.label_description == "required" then
										return "BlinkCmpRequired"
									end
									return "BlinkCmpLabelDescription"
								end,
							},
							kind = {
								text = function(ctx)
									local short = {
										Text = "t",
										Method = "m",
										Function = "f",
										Constructor = "c",
										Field = "m",
										Variable = "v",
										Class = "C",
										Interface = "I",
										Module = "M",
										Property = "m",
										Unit = "u",
										Value = "v",
										Enum = "E",
										Keyword = "k",
										Snippet = "S",
										Color = "c",
										File = "F",
										Reference = "r",
										Folder = "F",
										EnumMember = "e",
										Constant = "v",
										Struct = "S",
										Event = "e",
										Operator = "o",
										TypeParameter = "T",
									}
									return short[ctx.kind] or ctx.kind:sub(1, 1):lower()
								end,
								highlight = function(ctx)
									if ctx.kind == "Function" or ctx.kind == "Constructor" then
										return "BlinkCmpKindFn"
									end
									return "BlinkCmpKindOther"
								end,
							},
							source_name = {
								text = function(ctx)
									local names = {
										lsp = "LS",
										buffer = "A",
										snippets = "S",
										path = "F",
										docker_tags = "DT",
										docker_env = "DE",
										docker_volumes = "DV",
										docker_snippets = "DS",
									}
									return "[" .. (names[ctx.source_id] or ctx.source_id:upper()) .. "]"
								end,
								highlight = "BlinkCmpSource",
							},
						},
					},
				},

				documentation = {
					auto_show = false,
				},

				ghost_text = {
					enabled = false,
				},
			},

			signature = {
				enabled = true,
				window = {
					border = "rounded",
					direction_priority = { "n", "s" },
					show_documentation = true,
					max_width = 100,
					max_height = 20,
				},
			},

			cmdline = {
				sources = function()
					local t = vim.fn.getcmdtype()
					if t == "/" or t == "?" then
						return { "buffer" } -- keep word suggestions when searching
					end
					return { "cmdline" }
				end,
			},
			sources = {
				default = { "lsp", "path", "snippets" },
				per_filetype = {
					sql = { inherit_defaults = true, "dadbod" },
					mysql = { inherit_defaults = true, "dadbod" },
					plsql = { inherit_defaults = true, "dadbod" },
					yaml = {
						inherit_defaults = true,
						"docker_tags",
						"docker_env",
						"docker_volumes",
						"docker_ports",
						"docker_snippets",
					},
					yml = {
						inherit_defaults = true,
						"docker_tags",
						"docker_env",
						"docker_volumes",
						"docker_ports",
						"docker_snippets",
					},
					["yaml.docker-compose"] = {
						inherit_defaults = true,
						"docker_tags",
						"docker_env",
						"docker_volumes",
						"docker_ports",
						"docker_snippets",
					},
					dockerfile = { inherit_defaults = true, "docker_tags" },
					htmlangular = { inherit_defaults = true, "angular_tags" },
					drools = { inherit_defaults = true, "drools_packages" },
					groovy = { inherit_defaults = true, "deps" },
					kotlin = { inherit_defaults = true },
					toml = { inherit_defaults = true, "deps" },
					xml = { inherit_defaults = true, "deps" },
					dap_expr = { "dap_expr" },
					java = { inherit_defaults = true, "jpql" },
				},
				providers = {
					jpql = { name = "JPQL", module = "blink_jpql", score_offset = 100, async = true },
					deps = {
						name = "Dependencies",
						module = "blink_deps",
						async = true,
						opts = {
							enabled_sources = { "maven", "gradle", "gradle_kts", "version_catalog" },
							debounce_ms = 100,
							discovery_debounce_ms = 150,
						},
						override = {
							execute = function(_source, context, _item, resolve, default_implementation)
								default_implementation()
								local buf = vim.api.nvim_get_current_buf()
								if vim.fn.fnamemodify(vim.api.nvim_buf_get_name(buf), ":t") == "pom.xml" then
									local row = context.cursor[1]
									local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
									local first, last = nil, nil
									for i = row, 1, -1 do
										if lines[i] and lines[i]:match("^%s*<dependency>%s*$") then
											first = i
											break
										end
									end
									if first then
										for i = row, #lines do
											if lines[i] and lines[i]:match("^%s*</dependency>%s*$") then
												last = i
												break
											end
										end
									end
									if first and last then
										local cursor = vim.api.nvim_win_get_cursor(0)
										if pcall(_G.pom_reindent_range, buf, first, last) then
											local line = vim.api.nvim_buf_get_lines(
												buf,
												cursor[1] - 1,
												cursor[1],
												false
											)[1] or ""
											pcall(
												vim.api.nvim_win_set_cursor,
												0,
												{ cursor[1], math.min(cursor[2], #line) }
											)
										end
									end
								end
								resolve()
							end,
						},
					},
					dadbod = { name = "Dadbod", module = "vim_dadbod_completion.blink" },
					dap_expr = {
						name = "DAP expr",
						module = "dap_expr",
						score_offset = 10,
					},
					angular_tags = {
						name = "Angular tags",
						module = "angular_tags",
						score_offset = 100,
					},
					drools_packages = {
						name = "Drools packages",
						module = "drools_packages",
						score_offset = 100,
					},
					docker_tags = {
						name = "Docker tags",
						module = "docker_compose",
						opts = { mode = "tags" },
						async = true,
						score_offset = 10,
					},
					docker_env = {
						name = "Docker env",
						module = "docker_compose",
						opts = { mode = "env" },
						async = true,
						score_offset = 5,
					},
					docker_volumes = {
						name = "Docker volumes",
						module = "docker_compose",
						opts = { mode = "volumes" },
						async = true,
						score_offset = 5,
					},
					docker_ports = {
						name = "Docker ports",
						module = "docker_compose",
						opts = { mode = "ports" },
						async = true,
						score_offset = 5,
					},
					docker_snippets = {
						name = "Docker snippets",
						module = "compose_snippets",
						async = true,
						score_offset = 10,
					},
					buffer = {
						min_keyword_length = 1,
						enabled = function()
							return not require("angular_tags").in_text_content()
						end,
					},
					path = {
						enabled = function()
							return not require("angular_tags").in_text_content()
						end,
					},
					snippets = {
						enabled = function()
							if vim.bo.filetype == "java" and require("blink_jpql").query_node() then
								return false
							end
							return not require("angular_tags").in_text_content()
						end,
					},
					lsp = {
						async = true,
						transform_items = function(ctx, items)
							if vim.bo.filetype == "java" and require("blink_jpql").query_node() then
								return {}
							end
							local Snippet = vim.lsp.protocol.InsertTextFormat.Snippet
							local PlainText = vim.lsp.protocol.InsertTextFormat.PlainText
							if require("angular_tags").in_text_content() then
								return vim.tbl_filter(function(it)
									local client = vim.lsp.get_client_by_id(it.client_id)
									return client ~= nil and client.name == "emmet"
								end, items)
							end
							-- In pom.xml coordinates, blink-cmp-deps suggests better than
							-- lemminx-maven; drop its items there only (hover/diagnostics unaffected).
							if vim.fn.fnamemodify(vim.api.nvim_buf_get_name(0), ":t") == "pom.xml" then
								local cur = vim.api.nvim_win_get_cursor(0)
								local line = vim.api.nvim_buf_get_lines(0, cur[1] - 1, cur[1], false)[1] or ""
								local tag = line:sub(1, cur[2]):match("<(%a+)>[^<]*$")
								local gav_tags = { artifactId = true, version = true, scope = true, phase = true }
								if tag and gav_tags[tag] then
									return vim.tbl_filter(function(it)
										local client = vim.lsp.get_client_by_id(it.client_id)
										return not (client and client.name == "lemminx-maven")
									end, items)
								end
							end
							local gh = vim.bo.filetype == "yaml.github"

							local required = {}
							if gh then
								local buf = vim.api.nvim_get_current_buf()
								local row = vim.api.nvim_win_get_cursor(0)[1] - 1
								local lines = vim.api.nvim_buf_get_lines(buf, 0, row + 1, false)
								local uses_row
								for i = #lines, 1, -1 do
									if lines[i]:match("^%s*%-?%s*uses:") then
										uses_row = i - 1
										break
									end
								end
								if uses_row then
									for _, d in ipairs(vim.diagnostic.get(buf)) do
										if
											d.lnum >= uses_row
											and d.lnum <= row
											and d.message:find("Missing required inputs", 1, true)
										then
											for name in d.message:gmatch("`([^`]+)`") do
												required[name] = true
											end
										end
									end
								end
							end

							for _, it in ipairs(items) do
								if type(it.insertText) == "string" then
									it.insertText = it.insertText:gsub("%s+$", "")
								end
								if type(it.textEdit) == "table" and type(it.textEdit.newText) == "string" then
									it.textEdit.newText = it.textEdit.newText:gsub("%s+$", "")
								end

								local text = (type(it.textEdit) == "table" and it.textEdit.newText)
									or it.insertText
									or ""
								if it.insertTextFormat == Snippet and text:find("%${[%w_%-]*%.[^}]*}") then
									it.insertTextFormat = PlainText
								end

								if gh and required[it.label] then
									it.labelDetails = vim.tbl_extend("force", it.labelDetails or {}, {
										description = "required",
									})
								end
							end
							if vim.bo.filetype == "java" then
								items = require("java_factory").transform(ctx, items)
							end
							if vim.bo.filetype == "drools" then
								items = require("drools_imports").transform(ctx, items)
							end
							return items
						end,
						override = {
							get_trigger_characters = function(self)
								local chars = self:get_trigger_characters()
								-- drools-lsp advertises no trigger characters; '.'
								-- makes member completion pop up after `$order.`.
								for _, c in ipairs({ "@", "." }) do
									if not vim.tbl_contains(chars, c) then
										table.insert(chars, c)
									end
								end
								return chars
							end,
							get_completions = function(module, context, callback)
								if context.bufnr == nil or vim.bo[context.bufnr].filetype ~= "kotlin" then
									return module:get_completions(context, callback)
								end

								local annotation_pkgs =
									{ "annotation", "stereotype", "lombok", "jakarta", "javax", "junit", "jackson" }

								local function item_package(it)
									for _, edit in ipairs(it.additionalTextEdits or {}) do
										local full = (edit.newText or ""):match("import%s+([%w_%.]+)")
										if full then
											return full:match("^(.*)%.[^.]+$") or full
										end
									end
									return ""
								end

								local function is_annotation(it)
									local detail = type(it.detail) == "string" and it.detail or ""
									if detail:match("^annotation class") then
										return true
									end
									local pkg = item_package(it)
									if pkg == "" and detail:match("^[%w_]+[%w_%.]*$") then
										pkg = detail
									end
									for _, p in ipairs(annotation_pkgs) do
										if pkg:find(p, 1, true) then
											return true
										end
									end
									return false
								end

								local function pkg_of(it)
									local pkg = item_package(it)
									if
										pkg == ""
										and type(it.detail) == "string"
										and it.detail:match("^[%w_]+[%w_%.]*$")
									then
										pkg = it.detail
									end
									return pkg
								end

								local function refine(items, line, col)
									local out, seen = {}, {}
									local after_at = line:sub(1, col):match("@[%w_]*$") ~= nil
									for _, it in ipairs(items) do
										local label = it.label or ""
										local keep = not label:find("$", 1, true)
										if keep then
											if after_at then
												keep = true
											else
												keep = not pkg_of(it):match("%.annotation$")
											end
										end
										if keep then
											local key = label .. "|" .. pkg_of(it) .. "|" .. tostring(it.kind)
											if not seen[key] then
												seen[key] = true
												out[#out + 1] = it
											end
										end
									end
									return out
								end
								local cached = kotlin_prefetch_cache[context.bufnr]
								if
									cached
									and type(cached.items) == "table"
									and cached.at
									and vim.uv.now() - cached.at < 5000
								then
									local adapted = vim.deepcopy(refine(cached.items, context.line, context.cursor[2]))
									for _, item in ipairs(adapted) do
										item.source_id = "lsp"
										item.source_name = "LSP"
										item.kind = item.kind or require("blink.cmp.types").CompletionItemKind.Property
										item.cursor_column = context.cursor[2]
										if type(item.detail) == "string" then
											item.detail = item.detail:gsub("import from ", "")
										end
										if
											item.insertTextFormat ~= vim.lsp.protocol.InsertTextFormat.Snippet
											and type(item.textEdit) == "table"
											and type(item.textEdit.range) == "table"
										then
											local start_col = item.textEdit.range.start
													and item.textEdit.range.start.character
												or 0
											local new_end = context.cursor[2]
											item.textEdit.range["end"] = item.textEdit.range["end"]
												or { line = 0, character = 0 }
											item.textEdit.range["end"].character = new_end
											item.textEdit.newText = context.line:sub(start_col + 1, new_end)
										end
									end
									local to_emit = adapted
									vim.schedule(function()
										local trigger = require("blink.cmp.completion.trigger")
										if trigger.context ~= nil and trigger.context.id == context.id then
											require("blink.cmp.sources.lib").emit_completions(
												context,
												{ lsp = to_emit }
											)
										end
									end)
								end

								return module:get_completions(context, function(response)
									if response and type(response.items) == "table" then
										for _, it in ipairs(response.items) do
											if type(it.detail) == "string" then
												it.detail = it.detail:gsub("import from ", "")
											end
										end
										kotlin_prefetch_cache[context.bufnr] =
											{ items = response.items, at = vim.uv.now() }
										response.items = refine(response.items, context.line, context.cursor[2])
									end
									return callback(response)
								end)
							end,
						},
					},
				},
			},
			fuzzy = {
				sorts = {
					function(a, b)
						if not sql_ft[vim.bo.filetype] then
							return nil
						end
						local pa = sql_source_priority[a.source_id] or 3
						local pb = sql_source_priority[b.source_id] or 3
						if pa ~= pb then
							return pa < pb
						end
					end,
					"exact",
					"score",
					function(a, b)
						local la, lb = #(a.label or ""), #(b.label or "")
						if la ~= lb then
							return la < lb
						end
						return nil
					end,
					"sort_text",
				},
			},
		},

		config = function(_, opts)
			require("blink.cmp").setup(opts)
			-- show overloads of the same method with the fewest arguments first
			local sorter = require("blink.cmp.fuzzy.sort")
			local blink_sort = sorter.sort

			local function signature(item)
				local detail = item.labelDetails and item.labelDetails.detail or ""
				local text = item.label .. detail
				local name = text:match("^([%w_$]+)%s*%(")
				local params = name and text:match("%b()")
				if not params then
					return
				end
				-- drop generics so Map<K, V> counts as one argument
				params = params:sub(2, -2):gsub("%b<>", "")
				local count = params:match("%S") and select(2, params:gsub(",", "")) + 1 or 0
				return name, count
			end

			sorter.sort = function(list, funcs)
				list = blink_sort(list, funcs)
				-- reorder overloads only within the slots they already occupy
				local groups = {}
				for i, item in ipairs(list) do
					local name, count = signature(item)
					if name then
						local group = groups[name] or {}
						groups[name] = group
						group[#group + 1] = { slot = i, count = count, item = item }
					end
				end
				for _, group in pairs(groups) do
					local ordered = vim.list_extend({}, group)
					table.sort(ordered, function(a, b)
						if a.count ~= b.count then
							return a.count < b.count
						end
						return a.slot < b.slot
					end)
					for i, entry in ipairs(ordered) do
						list[group[i].slot] = entry.item
					end
				end
				return list
			end
			-- blink-cmp-deps calls context.get_pos(), which blink 1.10.2's
			-- completion context does not provide; shim it (0-indexed row/col).
			local blink_context = require("blink.cmp.completion.trigger.context")
			if blink_context.get_pos == nil then
				blink_context.get_pos = function()
					local cursor = vim.api.nvim_win_get_cursor(0)
					return { row = cursor[1] - 1, col = cursor[2] }
				end
			end
			require("java_factory").setup()

			local function set_max_items(args)
				local ft = vim.bo[args.buf].filetype
				require("blink.cmp.config").completion.list.max_items = (ft == "java" or ft == "kotlin") and 100 or 300
			end
			vim.api.nvim_create_autocmd({ "InsertEnter", "FileType" }, {
				group = vim.api.nvim_create_augroup("BlinkMaxItemsByFiletype", { clear = true }),
				callback = set_max_items,
			})
			set_max_items({ buf = vim.api.nvim_get_current_buf() })

			local function hl()
				local set = vim.api.nvim_set_hl
				set(0, "BlinkCmpMenu", { bg = "#303030", fg = "#d4d4d4" })
				set(0, "BlinkCmpMenuBorder", { bg = "#303030", fg = "#303030" })
				set(0, "BlinkCmpMenuSelection", { bg = "#4a4a4a" })
				set(0, "BlinkCmpLabel", { fg = "#d4d4d4" })
				set(0, "BlinkCmpLabelMatch", { fg = "#00bfbf" })
				set(0, "BlinkCmpKindFn", { fg = "#f38ba8" })
				set(0, "BlinkCmpKindOther", { fg = "#00bfbf" })
				set(0, "BlinkCmpSource", { fg = "#808080", italic = true, bold = true })
				set(0, "BlinkCmpLabelDescription", { fg = "#808080", italic = true })
				set(0, "JavaFactoryHint", { fg = "#f9e2af", bold = true })
			end

			hl()
			vim.api.nvim_create_autocmd("ColorScheme", {
				group = vim.api.nvim_create_augroup("BlinkCustomHl", { clear = true }),
				callback = hl,
			})
		end,
	},
	{
		"hat0uma/csvview.nvim",
		ft = { "csv", "tsv" },
		---@type CsvView.Options
		opts = {
			parser = { comments = { "#", "//" } },
			keymaps = {
				textobject_field_inner = { "if", mode = { "o", "x" } },
				textobject_field_outer = { "af", mode = { "o", "x" } },
				jump_next_field_end = { "<Tab>", mode = { "n", "v" } },
				jump_prev_field_end = { "<S-Tab>", mode = { "n", "v" } },
				jump_next_row = { "<Enter>", mode = { "n", "v" } },
				jump_prev_row = { "<S-Enter>", mode = { "n", "v" } },
			},
		},
		cmd = { "CsvViewEnable", "CsvViewDisable", "CsvViewToggle" },
	},
	{
		"folke/flash.nvim",
		opts = {},
		keys = {
			{
				"s",
				mode = { "n", "x", "o" },
				function()
					require("flash").jump()
				end,
				desc = "Flash",
			},
		},
	},
	{
		"kdheepak/lazygit.nvim",
		cmd = {
			"LazyGit",
			"LazyGitConfig",
			"LazyGitCurrentFile",
			"LazyGitFilter",
			"LazyGitFilterCurrentFile",
		},
		dependencies = { "nvim-lua/plenary.nvim" },
		keys = {
			{ "<leader>lg", "<cmd>LazyGit<CR>", desc = "LazyGit" },
		},
	},
	{
		"kawre/leetcode.nvim",
		cmd = "Leet",
		dependencies = {
			"nvim-telescope/telescope.nvim",
			"nvim-lua/plenary.nvim",
			"MunifTanjim/nui.nvim",
			"3rd/image.nvim",
		},
		keys = {
			{ "<leader>lr", "<cmd>Leet run<cr>", desc = "Run LeetCode solution" },
			{ "<leader>ls", "<cmd>Leet submit<cr>", desc = "Submit LeetCode solution" },
		},
		config = function()
			local function unpin_windows()
				vim.defer_fn(function()
					for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
						if vim.api.nvim_win_is_valid(win) then
							vim.wo[win].winfixbuf = false
						end
					end
				end, 100)
			end

			require("leetcode").setup({
				lang = "java",
				image_support = true,
				hooks = {
					["enter"] = { unpin_windows },
					["question_enter"] = { unpin_windows },
				},
			})
		end,
	},
	{
		"ariedov/android-nvim",
		cmd = {
			"AndroidRun",
			"AndroidBuildRelease",
			"AndroidClean",
			"AndroidRefreshDependencies",
			"AndroidUninstall",
			"LaunchAvd",
		},
		config = function()
			-- Only override paths that exist on this machine
			local avd_home = vim.fn.expand("~/.config/.android/avd")
			if vim.fn.isdirectory(avd_home) == 1 then
				vim.env.ANDROID_AVD_HOME = avd_home
			end
			local sdk = vim.fn.expand(vim.env.ANDROID_HOME or "~/Android/Sdk")
			vim.g.android_sdk = sdk

			-- Also detect modules that use the version catalog
			local path = vim.api.nvim_get_runtime_file("lua/android-nvim.lua", false)[1]
			local src = table.concat(vim.fn.readfile(path), "\n")
			local old = [[content:find("com%.android%.application") ~= nil]]
			local new = old .. [[ or content:find("libs%.plugins%.android%.application") ~= nil]]
			local patched, count = src:gsub(vim.pesc(old), function()
				return new
			end, 1)
			if count == 0 then
				vim.notify("android-nvim patch no longer applies", vim.log.levels.WARN)
			end
			package.loaded["android-nvim"] = assert(loadstring(patched, "@" .. path))()

			require("android-nvim").setup()

			-- Launch with the SDK's emulator binary, so the `android` CLI isn't needed
			vim.api.nvim_create_user_command("LaunchAvd", function()
				local emulator = sdk .. "/emulator/emulator"
				if vim.fn.executable(emulator) == 0 then
					return vim.notify("Emulator not found: " .. emulator, vim.log.levels.ERROR)
				end

				local res = vim.system({ emulator, "-list-avds" }, { text = true }):wait()
				if res.code ~= 0 then
					return vim.notify(res.stderr, vim.log.levels.ERROR)
				end

				-- Skip any log lines mixed into the list
				local avds = vim.tbl_filter(function(line)
					return line:match("^[%w%._%-]+$") ~= nil
				end, vim.split(res.stdout, "[\r\n]+", { trimempty = true }))

				if #avds == 0 then
					return vim.notify("No emulators found.", vim.log.levels.WARN)
				end

				vim.ui.select(avds, { prompt = "AVD to start" }, function(choice)
					if not choice then
						return
					end
					-- Detached, so the emulator stays open when you quit Neovim
					vim.fn.jobstart({ emulator, "-avd", choice }, { detach = true })
					vim.notify("Launching " .. choice)
				end)
			end, { force = true })
		end,
	},
	{
		"vuki656/package-info.nvim",
		event = { "BufReadPre package.json" },
		dependencies = { "MunifTanjim/nui.nvim" },
		config = function()
			require("package-info").setup({
				autostart = true,
				hide_up_to_date = false,
				hide_unstable_versions = false,
			})
			vim.api.nvim_create_autocmd("BufReadPost", {
				group = vim.api.nvim_create_augroup("PackageInfoAutoShow", { clear = true }),
				pattern = "package.json",
				callback = function()
					pcall(function()
						require("package-info").show({ force = true })
					end)
				end,
			})
		end,
	},
	{
		"saecki/crates.nvim",
		event = { "BufRead Cargo.toml" },
		config = function()
			require("crates").setup({
				popup = {
					border = "rounded",
				},
			})
		end,
	},
	{
		"mfussenegger/nvim-dap",
		cmd = { "DapContinue", "DapToggleBreakpoint" },
		dependencies = {
			"docker/nvim-dap-docker",
			{ "mfussenegger/nvim-dap-python", lazy = true },
			"rcarriga/nvim-dap-ui",
			"nvim-neotest/nvim-nio",
			"theHamsta/nvim-dap-virtual-text",
			{
				"julianolf/nvim-dap-lldb",
				opts = function()
					return { codelldb_path = vim.fn.stdpath("data") .. "/mason/bin/codelldb" }
				end,
			},
		},
		keys = {
			{
				"<leader>db",
				function()
					require("dap").toggle_breakpoint()
				end,
				desc = "Debug: toggle breakpoint",
			},
			{
				"<leader>do",
				function()
					require("dap").step_over()
				end,
				desc = "Debug: step over",
			},
			{
				"<leader>di",
				function()
					require("dap").step_into()
				end,
				desc = "Debug: step into",
			},
			{
				"<leader>du",
				function()
					require("dap").step_out()
				end,
				desc = "Debug: step out",
			},
			{
				"<leader>dc",
				function()
					local dap = require("dap")
					if require("config.dap.javascript-dap").resume() then
						return
					elseif vim.bo.filetype == "java" then
						require("config.dap.java-dap").launch()
					elseif vim.bo.filetype == "kotlin" then
						require("config.dap.kotlin-dap").launch()
					elseif vim.bo.filetype:match("^javascript") or vim.bo.filetype:match("^typescript") then
						require("config.dap.javascript-dap").launch()
					else
						dap.continue()
					end
				end,
				desc = "Debug: launch / continue",
			},
			{
				"<leader>dq",
				function()
					local dap = require("dap")
					local session = dap.session()
					dap.terminate({ all = true })
					if package.loaded["dapui"] then
						require("dapui").close()
					end
					local ok, jd = pcall(require, "config.dap.java-dap")
					if ok then
						jd.cleanup_terminal(session)
					end
				end,
				desc = "Debug: stop",
			},
		},
		config = function()
			local dap = require("dap")
			local dapui = require("dapui")

			local ok, jd = pcall(require, "config.dap.java-dap")
			if ok then
				jd.setup()
			end
			local okk, kd = pcall(require, "config.dap.kotlin-dap")
			if okk then
				kd.setup()
			end
			local console_partial = {}
			local console_seen = {}
			local function append_intellij_console(session, category, output)
				if not output or output == "" or category == "telemetry" then
					return
				end
				local ok_test, test_mod = pcall(require, "intellij-lsp.test")
				if ok_test and test_mod.owns(session) then
					return -- raw runner stream; test.lua renders it in the panel
				end
				if category == "console" then
					local text = vim.trim(output)
					if text == "" then
						return
					end
					output = text .. "\n"
				end
				local ok_ui, ui = pcall(require, "dapui")
				if not ok_ui or not ui.elements or not ui.elements.console then
					return
				end
				local buf = ui.elements.console.buffer()
				if not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				-- Fresh log per launch, like the new terminal buffer a Java
				-- session gets: clear on the first output of a session. (Not
				-- on terminated -- the finished run's log stays readable
				-- until the next <leader>dc.) Build output arrives before
				-- initialized, so first-output is the earliest safe hook.
				if not console_seen[session.id] then
					console_seen[session.id] = true
					console_partial[session.id] = nil
					console_partial[session.id .. ":started"] = nil
					vim.bo[buf].modifiable = true
					vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "" })
					vim.bo[buf].modifiable = false
				end
				local text = (console_partial[session.id] or "") .. output:gsub("\r\n", "\n")
				local lines = vim.split(text, "\n", { plain = true })
				console_partial[session.id] = table.remove(lines) or ""
				if #lines == 0 then
					return
				end
				-- The console buffer is created non-modifiable (terminal
				-- output normally bypasses that); toggle like dap-ui's canvas.
				local count = vim.api.nvim_buf_line_count(buf)
				local first = not console_partial[session.id .. ":started"]
					and count == 1
					and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == ""
				if first then
					console_partial[session.id .. ":started"] = true
				end
				vim.bo[buf].modifiable = true
				if first then
					vim.api.nvim_buf_set_lines(buf, 0, 1, false, lines)
				else
					vim.api.nvim_buf_set_lines(buf, count, count, false, lines)
				end
				vim.bo[buf].modifiable = false
				-- Follow the tail in every console window, like follow_console
				-- does for Java term_buf below. dap-ui's own autoscroll only
				-- fires when the console window is the current one, which it
				-- normally is not while debugging.
				local last = vim.api.nvim_buf_line_count(buf)
				for _, win in ipairs(vim.fn.win_findbuf(buf)) do
					pcall(vim.api.nvim_win_set_cursor, win, { last, 0 })
				end
			end
			dap.defaults.intellij_jvm.on_output = function(session, body)
				if body then
					append_intellij_console(session, body.category, body.output)
				end
			end

			-- The JetBrains adapter launches the debuggee via a runInTerminal
			-- reverse request. nvim-dap's default handler termopens it in the
			-- dap-ui console buffer -- which now already holds the build log
			-- (and termopen refuses modified buffers, then clears the lines).
			-- Emulate the VSCode internalConsole semantics the plugin asks
			-- for: spawn the process detached and stream its stdout/stderr
			-- into the same console buffer, interleaved with output events.
			-- Patch the per-session handler table instead of the adapter's:
			-- new_session merges adapter handlers over the defaults with
			-- tbl_extend('error', ...), so an adapter-level runInTerminal
			-- override fails session creation. on_session fires at session
			-- activation, before initialize/launch, hence before any
			-- runInTerminal reverse request can arrive.
			dap.listeners.on_session["user-intellij-run-in-terminal"] = function(_, session)
				if not session or not session.config or session.config.type ~= "intellij_jvm" then
					return
				end
				session.handlers.reverse_requests.runInTerminal = function(_, request)
					local body = request.arguments or {}
					local function feed(category)
						return function(_, data)
							if data and #data > 0 then
								append_intellij_console(session, category, table.concat(data, "\n"))
							end
						end
					end
					local jobid = vim.fn.jobstart(body.args or {}, {
						cwd = (body.cwd and body.cwd ~= "") and body.cwd or nil,
						env = body.env or {},
						on_stdout = feed("stdout"),
						on_stderr = feed("stderr"),
					})
					if jobid <= 0 then
						session:response(request, { success = false, message = "Could not spawn process" })
					else
						session:response(request, {
							success = true,
							body = { processId = vim.fn.jobpid(jobid) },
						})
					end
				end
			end

			local function remove_plugin_panel_listeners()
				dap.listeners.before.event_output["intellij-lsp.run.panel"] = nil
				dap.listeners.after.event_output["intellij-lsp.run"] = nil
			end
			remove_plugin_panel_listeners()
			vim.schedule(remove_plugin_panel_listeners)

			local test_panel_opened = {}
			dap.listeners.after.event_output["user-intellij-test-panel"] = function(session, _)
				remove_plugin_panel_listeners()
				if not session or not session.config or session.config.type ~= "intellij_jvm" then
					return
				end
				local ok_test, test_mod = pcall(require, "intellij-lsp.test")
				if ok_test and test_mod.owns(session) and not test_panel_opened[session.id] then
					test_panel_opened[session.id] = true
					vim.schedule(function()
						require("intellij-lsp.output").open({ focus = false })
					end)
				end
			end
			dap.listeners.after.event_terminated["user-intellij-console"] = function(session)
				if session then
					test_panel_opened[session.id] = nil
					console_partial[session.id] = nil
					console_partial[session.id .. ":started"] = nil
					console_seen[session.id] = nil
				end
			end
			local okj, jsd = pcall(require, "config.dap.javascript-dap")
			if okj then
				pcall(jsd.setup)
			end
			local okd, dd = pcall(require, "dap-docker")
			if okd then
				dd.setup()
			end
			local mason = vim.fn.stdpath("data") .. "/mason"

			-- Python
			require("dap-python").setup(mason .. "/packages/debugpy/venv/bin/python")

			-- Bash
			local bashdb = mason .. "/packages/bash-debug-adapter/extension/bashdb_dir"
			dap.adapters.bashdb = {
				type = "executable",
				command = mason .. "/bin/bash-debug-adapter",
			}
			dap.configurations.sh = {
				{
					type = "bashdb",
					request = "launch",
					name = "Launch script",
					program = "${file}",
					cwd = "${fileDirname}",
					pathBashdb = bashdb .. "/bashdb",
					pathBashdbLib = bashdb,
					pathBash = "bash",
					pathCat = "cat",
					pathMkfifo = "mkfifo",
					pathPkill = "pkill",
					args = {},
					env = {},
					terminalKind = "integrated",
				},
			}

			dap.set_log_level("WARN")

			dap.listeners.after.event_initialized["exc-bps"] = function(session)
				if session.config.type == "java" or session.config.type == "intellij_jvm" then
					dap.set_exception_breakpoints({ "all" })
				end
			end

			dap.listeners.after.event_processid = dap.listeners.after.event_processid or {}
			dap.listeners.after.event_telemetry = dap.listeners.after.event_telemetry or {}
			dap.listeners.after.event_processid["java-dap-metadata"] = function() end
			dap.listeners.after.event_telemetry["java-dap-metadata"] = function() end

			dapui.setup({
				layouts = {
					{
						elements = {
							{ id = "scopes", size = 0.25 },
							{ id = "breakpoints", size = 0.25 },
							{ id = "stacks", size = 0.25 },
							{ id = "watches", size = 0.25 },
						},
						size = 40,
						position = "left",
					},
					{
						elements = {
							{ id = "repl", size = 0.25 },
							{ id = "console", size = 0.75 },
						},
						size = 15,
						position = "bottom",
					},
					{
						elements = { { id = "repl", size = 1 } },
						size = 15,
						position = "bottom",
					},
				},
				controls = {
					enabled = true,
					element = "console",
				},
			})

			local function is_java(session)
				return session and session.config and session.config.type == "java"
			end

			dap.listeners.after.event_initialized["dapui_config"] = function(session)
				pcall(dapui.close)
				local bottom = session.config.type == "dockerfile" and 3 or 2
				dapui.open({ layout = bottom, reset = true })
				dapui.open({ layout = 1, reset = true })
			end

			local close_dap_ui = function(session)
				pcall(dapui.close)

				if ok and is_java(session) then
					jd.cleanup_terminal(session)
				end
				local okk, kd = pcall(require, "config.dap.kotlin-dap")
				if
					okk
					and session
					and session.config
					and (session.config.type == "kotlin" or session.config.type == "intellij_jvm")
				then
					kd.cleanup_terminal(session)
				end
			end
			dap.listeners.after.event_terminated["java-dap-ui"] = close_dap_ui
			dap.listeners.after.event_exited["java-dap-ui"] = close_dap_ui

			local function follow_console()
				local session = dap.session()
				local buf = session and session.term_buf
				if not buf or not vim.api.nvim_buf_is_valid(buf) then
					return
				end
				local last = vim.api.nvim_buf_line_count(buf)
				for _, win in ipairs(vim.fn.win_findbuf(buf)) do
					pcall(vim.api.nvim_win_set_cursor, win, { last, 0 })
				end
			end

			local function follow_console_soon()
				for _, delay in ipairs({ 100, 300, 800, 2000 }) do
					vim.defer_fn(follow_console, delay)
				end
			end

			dap.listeners.after.event_process["follow-console"] = follow_console_soon
			dap.listeners.after.event_initialized["follow-console"] = follow_console_soon

			require("nvim-dap-virtual-text").setup({
				enabled = true,
				commented = true,
				only_first_definition = true,
				all_references = false,
				highlight_changed_variables = true,
				virt_text_pos = vim.fn.has("nvim-0.10") == 1 and "inline" or "eol",
				display_callback = function(variable, _buf, _stackframe, _node, options)
					local value = variable.value:gsub("%s+", " ")
					if #value > 50 then
						value = value:sub(1, 47) .. "..."
					end
					if options.virt_text_pos == "inline" then
						return " = " .. value
					else
						return variable.name .. " = " .. value
					end
				end,
			})

			vim.fn.sign_define("DapBreakpoint", { text = "●", texthl = "DiagnosticOk" })
			vim.fn.sign_define("DapBreakpointCondition", { text = "Ⓒ", texthl = "DiagnosticOk" })
			vim.fn.sign_define("DapBreakpointRejected", { text = "●", texthl = "DiagnosticWarn" })
			vim.fn.sign_define("DapBreakpointConditionRejected", { text = "Ⓒ", texthl = "DiagnosticWarn" })
			vim.fn.sign_define("DapLogPoint", { text = "ⓛ", texthl = "DiagnosticOk" })
			vim.fn.sign_define("DapLogPointRejected", { text = "ⓛ", texthl = "DiagnosticWarn" })
			vim.fn.sign_define("DapStopped", { text = "➜", texthl = "DiagnosticError" })

			do
				local bps = require("dap.breakpoints")
				if not bps._letter_signs_patched then
					bps._letter_signs_patched = true
					local function letter_sign_name(bp)
						local rejected = bp.state and bp.state.verified == false
						if bp.condition and bp.condition ~= "" then
							return rejected and "DapBreakpointConditionRejected" or "DapBreakpointCondition"
						elseif bp.logMessage and bp.logMessage ~= "" then
							return rejected and "DapLogPointRejected" or "DapLogPoint"
						end
					end
					local function fix_sign(bufnr, lnum)
						for _, bp in ipairs(bps.get(bufnr)[bufnr] or {}) do
							if bp.line == lnum then
								local name = letter_sign_name(bp)
								if not name then
									return
								end
								local placed = vim.fn.sign_getplaced(bufnr, { group = "dap_breakpoints", lnum = lnum })
								for _, sign in ipairs((placed[1] or {}).signs or {}) do
									vim.fn.sign_place(
										sign.id,
										"dap_breakpoints",
										name,
										bufnr,
										{ lnum = lnum, priority = 21 }
									)
								end
								return
							end
						end
					end
					local orig_set_state = bps.set_state
					bps.set_state = function(bufnr, state)
						orig_set_state(bufnr, state)
						pcall(fix_sign, bufnr, state.line)
					end
					local orig_update = bps.update
					bps.update = function(breakpoint)
						orig_update(breakpoint)
						pcall(function()
							for bufnr, list in pairs(bps.get()) do
								for _, bp in ipairs(list) do
									if bp.state and bp.state.id == breakpoint.id then
										fix_sign(bufnr, bp.line)
										return
									end
								end
							end
						end)
					end
				end
			end
		end,
	},
	{
		"nvim-neotest/neotest",
		dependencies = {
			"nvim-neotest/nvim-nio",
			"nvim-lua/plenary.nvim",
			{ "rcasia/neotest-java", build = ":NeotestJava setup" },
			"marilari88/neotest-vitest",
			"nvim-neotest/neotest-jest",
		},
		cmd = { "Neotest" },
		keys = {
			{
				"<leader>tr",
				function()
					require("neotest").run.run()
				end,
				desc = "Test: run nearest",
			},
			{
				"<leader>tf",
				function()
					require("neotest").run.run(vim.fn.expand("%"))
				end,
				desc = "Test: file",
			},
			{
				"<leader>tl",
				function()
					require("neotest").run.run_last()
				end,
				desc = "Test: last",
			},
			{
				"<leader>td",
				function()
					if vim.bo.filetype == "kotlin" and #vim.lsp.get_clients({ name = "intellij" }) > 0 then
						vim.cmd("IntellijLspTestDebug")
						return
					end
					require("neotest").run.run({ strategy = "dap" })
				end,
				desc = "Test: debug nearest",
			},
			{
				"<leader>ts",
				function()
					require("neotest").summary.toggle({ enter = true })
				end,
				desc = "Test: summary",
			},
			{
				"<leader>to",
				function()
					require("neotest").output.open({ enter = true })
				end,
				desc = "Test: output",
			},
			{
				"<leader>tO",
				function()
					require("neotest").output_panel.toggle()
				end,
				desc = "Test: output panel",
			},
			{
				"<leader>tx",
				function()
					require("neotest").run.stop()
				end,
				desc = "Test: stop",
			},
		},
		config = function()
			local java_adapter
			do
				local ok_st, st = pcall(require, "spring-tools.neotest")
				if ok_st and st and st.adapter then
					local ok_a, a = pcall(st.adapter, { jvm_args = { "-Dspring.config.additional-location=" } })
					if ok_a then
						java_adapter = a
					end
				end
				if not java_adapter then
					java_adapter = require("neotest-java")({
						jvm_args = { "-Dspring.config.additional-location=" },
					})
				end
			end
			local original_is_test_file = java_adapter.is_test_file
			java_adapter.is_test_file = function(file_path)
				if type(file_path) == "string" and not file_path:match("%.java$") then
					return false
				end
				return original_is_test_file(file_path)
			end

			local ok_cov, java_coverage = pcall(require, "config.test.java-coverage")
			if ok_cov then
				java_coverage.setup(java_adapter)
			end

			local adapters = { java_adapter }
			local ok_kotlin, kotlin_adapter = pcall(require, "config.test.neotest-kotlin")
			if ok_kotlin then
				table.insert(adapters, kotlin_adapter)
			end
			local ok_spock, spock_adapter = pcall(require, "config.test.neotest-spock")
			if ok_spock then
				table.insert(adapters, spock_adapter)
			end
			local ok_vitest, vitest_adapter = pcall(function()
				return require("neotest-vitest")({})
			end)
			if not ok_vitest then
				ok_vitest, vitest_adapter = pcall(require, "neotest-vitest")
			end
			if ok_vitest and vitest_adapter then
				table.insert(adapters, vitest_adapter)
			end
			local ok_jest, jest_adapter = pcall(function()
				local function nearest_package_json(path)
					local dir = vim.fs.dirname(path)
					local found = vim.fs.find("package.json", { path = dir, upward = true })[1]
					return found
				end
				local function parse_pkg(path)
					local found = nearest_package_json(path)
					if not found then
						return nil, nil
					end
					local f = io.open(found)
					if not f then
						return nil, vim.fs.dirname(found)
					end
					local text = f:read("*a")
					f:close()
					local ok, decoded = pcall(vim.json.decode, text or "")
					return (ok and type(decoded) == "table") and decoded or nil, vim.fs.dirname(found)
				end
				local function has_dep(pkg, name)
					if not pkg then
						return false
					end
					for _, field in ipairs({ "dependencies", "devDependencies" }) do
						if type(pkg[field]) == "table" and pkg[field][name] ~= nil then
							return true
						end
					end
					return false
				end
				local jest_config_markers = {
					"jest.config.js",
					"jest.config.mjs",
					"jest.config.ts",
					"jest.config.mts",
					"jest.config.cjs",
					"jest.config.cts",
					"jest.config.json",
				}
				local function has_upward(dir, markers)
					return vim.fs.root(dir, markers) ~= nil
				end
				local adapter = require("neotest-jest")({
					jestCommand = function(path)
						local pkg = parse_pkg(path or "")
						local root = pkg and nearest_package_json(path or "")
						local root_dir = root and vim.fs.dirname(root) or nil
						local has_jest_config = root_dir ~= nil
							and has_upward(root_dir, jest_config_markers)
							and vim.fs.root(root_dir, jest_config_markers) == root_dir
						if has_dep(pkg, "react-scripts") and not has_jest_config and not (pkg and pkg.jest ~= nil) then
							return "npm test -- --watchAll=false"
						end
						return "npx jest"
					end,
					cwd = function(path)
						local _, root = parse_pkg(path or "")
						return root or vim.fn.getcwd()
					end,
				})
				local original_is_test_file = adapter.is_test_file
				adapter.is_test_file = function(file_path)
					if type(file_path) ~= "string" then
						return false
					end
					if not file_path:match("%.jsx?$") and not file_path:match("%.tsx?$") then
						return false
					end
					local pkg, root = parse_pkg(file_path)
					if not root then
						return false
					end
					local has_jest_config = has_upward(vim.fs.dirname(file_path), jest_config_markers)
					local is_jest_project = has_jest_config
						or (pkg ~= nil and pkg.jest ~= nil)
						or has_dep(pkg, "jest")
						or has_dep(pkg, "@jest/core")
						or has_dep(pkg, "react-scripts")
					local vitest_markers = {
						"vitest.config.js",
						"vitest.config.mjs",
						"vitest.config.ts",
						"vitest.config.mts",
						"vitest.config.cjs",
						"vitest.workspace.js",
						"vitest.workspace.ts",
					}
					if
						not is_jest_project
						and (has_dep(pkg, "vitest") or has_upward(vim.fs.dirname(file_path), vitest_markers))
					then
						return false
					end
					if not original_is_test_file(file_path) then
						return false
					end
					return is_jest_project
				end
				return adapter
			end)
			if ok_jest and jest_adapter then
				table.insert(adapters, jest_adapter)
			end
			require("neotest").setup({
				adapters = adapters,
				consumers = { duration = require("config.test.duration") },
			})
		end,
	},
	{
		"andythigpen/nvim-coverage",
		dependencies = { "nvim-lua/plenary.nvim" },
		cmd = {
			"Coverage",
			"CoverageLoad",
			"CoverageShow",
			"CoverageHide",
			"CoverageToggle",
			"CoverageClear",
			"CoverageSummary",
			"JavaCoverageStatus",
			"JavaCoverageMethods",
		},
		keys = {
			{
				"<leader>tv",
				function()
					require("config.test.java-coverage").toggle()
				end,
				desc = "Test: toggle coverage",
			},
			{
				"<leader>tm",
				function()
					require("config.test.java-coverage").methods()
				end,
				desc = "Test: coverage per method",
			},
			{
				"<leader>tC",
				function()
					require("config.test.java-coverage").command()
				end,
				desc = "Test: coverage summary",
			},
		},
		config = function()
			local ok, jc = pcall(require, "config.test.java-coverage")
			if ok then
				jc.setup_plugin()
			else
				require("coverage").setup({
					auto_reload = false,
					summary = {
						window = {
							winblend = 0,
						},
					},
					highlights = {
						summary_normal = { link = "Normal" },
					},
				})
			end
		end,
	},
	{
		"mason-org/mason.nvim",
		build = ":MasonInstall " .. table.concat({
			"autotools-language-server",
			"taplo",
			"helm-ls",
			"groovy-language-server",
			"gh-actions-language-server",
			"graphql-language-service-cli",
			"bash-debug-adapter",
			"debugpy",
			"angular-language-server",
			"html-lsp",
			"actionlint",
			"css-lsp",
			"emmet-language-server",
			"eslint-lsp",
			"js-debug-adapter",
			"prettier",
			"prettierd",
			"tailwindcss-language-server",
			"typescript-language-server",
			"basedpyright",
			"ruff",
			"vue-language-server",
			"bash-language-server",
			"buf",
			"clang-format",
			"clangd",
			"codelldb",
			"docker-compose-language-service",
			"docker-language-server",
			"dockerfile-language-server",
			"drools-lsp",
			"java-debug-adapter",
			"java-test",
			"jdtls",
			"json-lsp",
			"kotlin-debug-adapter",
			"ktlint",
			"lemminx",
			"lua-language-server",
			"neocmakelsp",
			"nil",
			"nixfmt",
			"shellcheck",
			"shfmt",
			"stylua",
			"terraform-ls",
			"vscode-spring-boot-tools",
		}, " "),
		lazy = true,
		cmd = {
			"Mason",
			"MasonInstall",
			"MasonUninstall",
			"MasonUninstallAll",
			"MasonLog",
		},

		opts = {},
		config = function(_, opts)
			require("mason").setup(opts)
		end,
	},
	{
		"jkeresman01/spring-initializr.nvim",
		dependencies = {
			"nvim-lua/plenary.nvim",
			"MunifTanjim/nui.nvim",
		},
		config = function()
			require("spring-initializr").setup()
		end,
		keys = {
			{ "<leader>si", "<CMD>SpringInitializr<CR>", desc = "Spring Initializr" },
			{ "<leader>sg", "<CMD>SpringGenerateProject<CR>", desc = "Spring Generate Project" },
		},
	},
	{
		"oclay1st/maven.nvim",
		cmd = { "Maven", "MavenInit", "MavenExec", "MavenFavorites" },
		dependencies = {
			"nvim-lua/plenary.nvim",
		},
		opts = {},
		keys = {
			{ "<leader>M", desc = "+Maven", mode = { "n", "v" } },
			{ "<leader>Mm", "<cmd>Maven<cr>", desc = "Maven Projects" },
			{ "<leader>Mf", "<cmd>MavenFavorites<cr>", desc = "Maven Favorite Commands" },
		},
	},
	{
		"oclay1st/gradle.nvim",
		cmd = { "Gradle", "GradleExec", "GradleInit", "GradleFavorites" },
		dependencies = {
			"nvim-lua/plenary.nvim",
			"MunifTanjim/nui.nvim",
		},
		opts = {},
		keys = {
			{ "<leader>Gg", "<cmd>Gradle<cr>", desc = "Gradle Projects" },
			{ "<leader>Gf", "<cmd>GradleFavorites<cr>", desc = "Gradle Favorite Commands" },
		},
	},
	{
		"rachartier/tiny-cmdline.nvim",
		event = "VeryLazy",
		config = function()
			local cmdline = require("tiny-cmdline")

			cmdline.setup({
				width = { value = "28%" },
				native_types = {},
				on_reposition = cmdline.adapters.blink,
			})

			local function set_border_hl()
				vim.api.nvim_set_hl(0, "TinyCmdlineBorder", { link = "FloatBorder" })
			end

			set_border_hl()
			vim.api.nvim_create_autocmd("ColorScheme", {
				group = vim.api.nvim_create_augroup("TinyCmdlineBorder", { clear = true }),
				callback = set_border_hl,
			})
		end,
	},
	{
		"MunifTanjim/nui.nvim",
		lazy = true,
	},
	{
		dir = vim.fn.stdpath("config") .. "/vendor/spring-tools.nvim",
		name = "spring-tools.nvim",
		opts = {
			workspace_filter = true,
			sidebar = {
				width = 60,
			},
		},
		config = function(_, opts)
			require("spring-tools").setup(opts)
		end,
		keys = {
			{ "<leader>st", "<cmd>SpringTools<CR>", desc = "Spring Tools" },
			{ "<leader>sc", "<cmd>SpringConfig<CR>", desc = "Spring Configs" },
			{ "<leader>sT", "<cmd>SpringTest<CR>", desc = "Spring Tests" },
			{ "<leader>sb", "<cmd>SpringBeans<CR>", desc = "Spring Beans" },
			{ "<leader>se", "<cmd>SpringEndpoints<CR>", desc = "Spring Endpoints" },
			{ "<leader>sa", "<cmd>SpringActuator<CR>", desc = "Spring Actuator Live" },
			{ "<leader>sD", "<cmd>SpringDoctor<CR>", desc = "Spring Doctor" },
			{ "<leader>sP", "<cmd>SpringData<CR>", desc = "Spring Persistence" },
		},
	},
	{
		"nvim-telescope/telescope.nvim",
		cmd = "Telescope",
		keys = {
			{
				"<leader>mv",
				function()
					require("config.homemade.mvn_search").search()
				end,
				desc = "Maven search",
			},
			{
				"<leader>gs",
				function()
					require("gh_actions").search()
				end,
				desc = "GitHub Actions search",
			},
		},
		tag = "v0.2.0",
		dependencies = { "nvim-lua/plenary.nvim" },
	},
	{
		url = "https://gitlab.com/schrieveslaach/sonarlint.nvim",
		name = "sonarlint.nvim",
		lazy = true,
		config = function()
			if not vim.g.sonarlint_attach_guard then
				vim.g.sonarlint_attach_guard = true
				local orig_attach = vim.lsp.buf_attach_client
				vim.lsp.buf_attach_client = function(bufnr, client_id, ...)
					local client = vim.lsp.get_client_by_id(client_id)
					if client and client.name == "sonarlint.nvim" and vim.api.nvim_buf_is_valid(bufnr) then
						local name = vim.api.nvim_buf_get_name(bufnr)
						if vim.bo[bufnr].buftype ~= "" or name == "" or name:match("^%a[%w+.-]*://") then
							return false
						end
					end
					return orig_attach(bufnr, client_id, ...)
				end
			end

			local analyzers = vim.fn.stdpath("data") .. "/mason/share/sonarlint-analyzers/"
			local cmd = {
				vim.fn.stdpath("data") .. "/mason/bin/sonarlint-language-server",
				"-stdio",
				"-analyzers",
			}
			for _, jar in ipairs({
				"sonarjava.jar",
				"sonarjavasymbolicexecution.jar",
				"sonarxml.jar",
				"sonartext.jar",
			}) do
				cmd[#cmd + 1] = analyzers .. jar
			end

			require("sonarlint").setup({
				server = {
					cmd = cmd,
					capabilities = require("blink.cmp").get_lsp_capabilities(),
					settings = {
						sonarlint = {
							rules = {
								["java:S1135"] = { level = "off" },
								["java:S1186"] = { level = "off" },
							},
						},
					},
				},
				filetypes = { "java", "xml" },
			})
		end,
	},
	{
		"kristijanhusak/vim-dadbod-ui",
		dependencies = {
			{ "tpope/vim-dadbod", ft = { "sql", "mysql", "plsql" } },
			{ "kristijanhusak/vim-dadbod-completion", ft = { "sql", "mysql", "plsql" }, lazy = true },
		},
		cmd = {
			"DBUI",
			"DBUIToggle",
			"DBUIAddConnection",
			"DBUIFindBuffer",
		},
		init = function()
			vim.g.db_ui_use_nerd_fonts = 1
		end,
		config = function()
			pcall(function()
				require("dadbod_compose").setup()
			end)
			local function is_dbui_buf(buf)
				local ft = vim.bo[buf].filetype
				return ft == "dbui" or ft == "dbout" or vim.b[buf].dbui_db_key_name ~= nil
			end
			local function close_dbui()
				local tab = vim.api.nvim_get_current_tabpage()
				local wins = vim.api.nvim_tabpage_list_wins(tab)
				local targets = {}
				for _, win in ipairs(wins) do
					local buf = vim.api.nvim_win_get_buf(win)
					if is_dbui_buf(buf) then
						targets[#targets + 1] = { win = win, buf = buf }
					end
				end
				if #targets == 0 then
					return
				end
				if #targets == #wins then
					for _, t in ipairs(targets) do
						if vim.bo[t.buf].filetype == "dbui" then
							pcall(vim.api.nvim_buf_delete, t.buf, { force = true })
						end
					end
					return
				end
				for _, t in ipairs(targets) do
					if vim.api.nvim_win_is_valid(t.win) then
						pcall(vim.api.nvim_win_close, t.win, true)
					end
				end
				for _, t in ipairs(targets) do
					if vim.api.nvim_buf_is_valid(t.buf) then
						local name = vim.api.nvim_buf_get_name(t.buf)
						if name == "" or vim.uv.fs_stat(name) == nil then
							pcall(vim.api.nvim_buf_delete, t.buf, { force = true })
						end
					end
				end
			end
			vim.api.nvim_create_autocmd("FileType", {
				group = vim.api.nvim_create_augroup("DadbodUiCloseQ", { clear = true }),
				pattern = { "dbui", "dbout" },
				callback = function(args)
					vim.b[args.buf].minindentscope_disable = true
					vim.b[args.buf].miniindentscope_config = {
						draw = {
							predicate = function()
								return false
							end,
						},
					}
					pcall(function()
						require("mini.indentscope").undraw()
					end)
					vim.api.nvim_buf_clear_namespace(args.buf, vim.api.nvim_create_namespace("MiniIndentscope"), 0, -1)
					vim.keymap.set(
						"n",
						"q",
						close_dbui,
						{ buffer = args.buf, silent = true, nowait = true, desc = "Close DBUI" }
					)
				end,
			})

			local avail_ns = vim.api.nvim_create_namespace("DadbodUiAvailability")
			local avail_state = { status = {}, inflight = {}, conns = nil, timer = nil, changedtick = {} }
			local default_ports = {
				postgres = 5432,
				postgresql = 5432,
				mysql = 3306,
				mariadb = 3306,
				mongodb = 27017,
				redis = 6379,
				rediss = 6379,
				clickhouse = 9000,
				oracle = 1521,
				sqlserver = 1433,
				presto = 8080,
				impala = 21050,
			}
			local file_schemes = { sqlite = true, duckdb = true, osquery = true, jq = true }

			local function parse_target(url)
				local scheme = url:match("^([%w%+%-]+)://") or url:match("^([%w%+%-]+):")
				if not scheme then
					return { unknown = true }
				end
				scheme = scheme:lower()
				if file_schemes[scheme] then
					local path = url:match("^[%w%+%-]+://(.+)$") or url:match("^[%w%+%-]+:(.+)$")
					if path then
						path = path:gsub("[?#].*$", "")
					end
					return { file = path }
				end
				if scheme == "bigquery" or scheme == "snowflake" then
					return { unknown = true }
				end
				local rest = url:match("^[%w%+%-]+://(.+)$")
				if not rest then
					return { unknown = true }
				end
				local authority = rest:match("^([^/]+)") or rest
				local hostport = authority:match("^.*@(.+)$") or authority
				local host, port = hostport:match("^(.+):(%d+)$")
				host = host or hostport
				host = host:gsub("^%[(.+)%]$", "%1")
				port = tonumber(port) or default_ports[scheme]
				if host == "" or not port then
					return { unknown = true }
				end
				return { host = host, port = port }
			end

			local function drawer_db_lines(buf)
				local out = {}
				for i, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
					local first = line:sub(1, 3)
					if first == "▸" or first == "▾" then
						local rest = line:match("^%S+%s+%S+%s+(.+)$")
						if rest then
							-- dadbod-ui itself appends " ✓"/" ✕" after the
							-- name once a real connect attempt happened
							-- (conn/conn_error); keep that mark and don't
							-- duplicate it with a probe mark
							local stripped = rest:gsub("%s*%(.*%)$", "")
							-- Lua patterns are byte-based: test the 4-byte
							-- suffix (" " + 3-byte glyph) literally
							local suffix = stripped:sub(-4)
							local builtin = suffix == " ✓" or suffix == " ✕"
							local nm = builtin and stripped:sub(1, -5) or stripped
							out[#out + 1] = { lnum = i - 1, name = nm, builtin = builtin }
						end
					end
				end
				return out
			end

			local function apply_avail_marks(buf, conns)
				if not (vim.api.nvim_buf_is_valid(buf) and conns) then
					return
				end
				local lines = drawer_db_lines(buf)
				if #lines == 0 then
					return
				end
				vim.api.nvim_buf_clear_namespace(buf, avail_ns, 0, -1)
				for idx, conn in ipairs(conns) do
					local entry = lines[idx]
					if entry and not entry.builtin and (entry.name == conn.name or #lines == #conns) then
						local st = avail_state.status[conn.url]
						-- eol virt_text lands exactly where dadbod-ui's own
						-- " ✓"/" ✕" suffix sits, so probe marks and the
						-- built-in mark look identical (never both)
						if st == true then
							pcall(vim.api.nvim_buf_set_extmark, buf, avail_ns, entry.lnum, 0, {
								virt_text = { { " ✓", "DiagnosticOk" } },
								virt_text_pos = "eol",
								priority = 100,
							})
						elseif st == false then
							pcall(vim.api.nvim_buf_set_extmark, buf, avail_ns, entry.lnum, 0, {
								virt_text = { { " ✗", "DiagnosticError" } },
								virt_text_pos = "eol",
								priority = 100,
							})
						end
					end
				end
			end

			local function drawer_bufs()
				local bufs = {}
				for _, buf in ipairs(vim.api.nvim_list_bufs()) do
					if vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].filetype == "dbui" then
						bufs[#bufs + 1] = buf
					end
				end
				return bufs
			end

			local function probe_all(conns)
				for _, conn in ipairs(conns) do
					local url = conn.url
					if not avail_state.inflight[url] then
						local target = parse_target(url)
						if target.file then
							avail_state.status[url] = target.file ~= nil and vim.uv.fs_stat(target.file) ~= nil
						elseif target.host then
							avail_state.inflight[url] = true
							local client = vim.uv.new_tcp()
							local timer = vim.uv.new_timer()
							local done = false
							local finish = vim.schedule_wrap(function(ok)
								if done then
									return
								end
								done = true
								avail_state.inflight[url] = nil
								pcall(function()
									timer:stop()
									timer:close()
								end)
								pcall(function()
									client:close()
								end)
								avail_state.status[url] = ok
								for _, b in ipairs(drawer_bufs()) do
									apply_avail_marks(b, avail_state.conns)
								end
							end)
							timer:start(2000, 0, function()
								finish(false)
							end)
							local ok = pcall(function()
								client:connect(target.host, target.port, function(err)
									finish(err == nil)
								end)
							end)
							if not ok then
								finish(false)
							end
						end
					end
				end
			end

			local function avail_tick()
				local bufs = drawer_bufs()
				if #bufs == 0 then
					return
				end
				local ok, conns = pcall(vim.fn["db_ui#connections_list"])
				if not ok or type(conns) ~= "table" then
					return
				end
				avail_state.conns = conns
				for _, b in ipairs(bufs) do
					apply_avail_marks(b, conns)
				end
				probe_all(conns)
			end

			avail_state.timer = vim.uv.new_timer()
			avail_state.timer:start(500, 3000, vim.schedule_wrap(avail_tick))
			vim.api.nvim_create_autocmd("FileType", {
				group = vim.api.nvim_create_augroup("DadbodUiAvailability", { clear = true }),
				pattern = "dbui",
				callback = function(args)
					local buf = args.buf
					vim.api.nvim_buf_attach(buf, false, {
						on_lines = function()
							if avail_state.conns then
								local ok = pcall(apply_avail_marks, buf, avail_state.conns)
								if not ok then
									vim.schedule(function()
										apply_avail_marks(buf, avail_state.conns)
									end)
								end
							end
						end,
					})
					vim.schedule(avail_tick)
				end,
			})
		end,
	},
	{
		"christoomey/vim-tmux-navigator",
		cmd = {
			"TmuxNavigateLeft",
			"TmuxNavigateDown",
			"TmuxNavigateUp",
			"TmuxNavigateRight",
			"TmuxNavigatePrevious",
			"TmuxNavigatorProcessList",
		},
		keys = {
			{ "<c-h>", "<cmd><C-U>TmuxNavigateLeft<cr>" },
			{ "<c-j>", "<cmd><C-U>TmuxNavigateDown<cr>" },
			{ "<c-k>", "<cmd><C-U>TmuxNavigateUp<cr>" },
			{ "<c-l>", "<cmd><C-U>TmuxNavigateRight<cr>" },
			{ "<c-\\>", "<cmd><C-U>TmuxNavigatePrevious<cr>" },
		},
	},
	{
		"folke/which-key.nvim",
		cmd = "WhichKey",
		opts = {},
	},

	{
		"axonde/delombok.nvim",
		keys = {
			{ "<leader>dL", desc = "Delombok File/Selection" },
		},
		opts = {
			split = "vsplit",
			keymaps = {
				delombok_file = "<leader>dL",
				delombok_range = "<leader>dL",
			},
		},
	},
	{
		"esmuellert/codediff.nvim",
		cmd = "CodeDiff",
		keys = {
			{ "<leader>df", "<cmd>CodeDiff<cr>", desc = "CodeDiff" },
		},
		opts = {
			diff = {
				compact = true,
				compact_context_lines = 3,
			},
			explorer = {
				line_stats = {
					enabled = true,
					count_untracked = true,
				},
			},
		},
	},
	{
		"3rd/image.nvim",
		lazy = true,
		opts = {
			backend = "ueberzug",
			integrations = {
				markdown = {
					enabled = true,
					filetypes = { "markdown" },
				},
			},
		},
	},
	{
		"HakonHarnes/img-clip.nvim",
		keys = {
			{ "<leader>p", "<cmd>PasteImage<cr>", desc = "Paste image from clipboard" },
		},
		opts = {
			default = {
				dir_path = "assets",
				prompt_for_file_name = true,
				file_type = "png",
				template = "$FILE_PATH",
			},
		},
	},
}

-- Blink source + floating prompt for nvim-dap conditional breakpoints and
-- logpoints: LSP completion while typing the "Break when:" condition, and
-- inside {...} placeholders of a log message.
--
-- vim.ui.input() opens a buftype=prompt buffer that Blink is disabled in
-- (see plugins/all.lua), and no LSP client is attached to it, so neither
-- works there. Instead we open a floating scratch buffer (filetype=dap_expr)
-- and proxy completion requests to the clients attached to the *original*
-- buffer.
--
-- Querying the original buffer at the breakpoint position would complete
-- whatever is on that line, not the expression being typed (e.g. members
-- after `foo.`). So we keep a hidden "shadow" copy of the original file --
-- same directory, `<name>.dap<ext>` -- with the expression inserted as its
-- own line just above the breakpoint line, attach the original buffer's
-- clients to it, and ask them for completion at the matching column. The
-- shadow is deleted on submit/cancel; the original buffer is never touched.

local api = vim.api

---@class dap_expr.State
---@field orig_buf integer
---@field orig_win integer
---@field prompt_buf integer
---@field shadow_buf integer
---@field shadow_name string
---@field shadow_row integer 0-indexed line of the inserted expression in the shadow
---@field indent string
---@field mode "condition"|"log"
---@field clients table[]
---@field on_submit fun(text: string)
---@field done boolean

local sessions = {} ---@type table<integer, dap_expr.State>

local function session_for(bufnr)
	return sessions[bufnr]
end

--- Byte column -> column in the client's offset encoding.
local function encode_col(prefix, encoding)
	if encoding == "utf-8" or encoding == nil then
		return #prefix
	end
	local cols = 0
	for i = 1, #prefix do
		local b = prefix:byte(i)
		if b and (b & 0xC0) ~= 0x80 then -- start of a codepoint
			if encoding == "utf-16" and b >= 0xF0 then
				cols = cols + 2 -- surrogate pair
			else
				cols = cols + 1
			end
		end
	end
	return cols
end

--- For log mode: locate the {...} placeholder enclosing the cursor.
--- Returns fragment text and the cursor's byte offset within it, or nil
--- when the cursor is not inside braces.
local function log_fragment(line, col)
	local before = line:sub(1, col)
	local open
	local i = 1
	while i <= #before do
		local c = before:sub(i, i)
		if c == "{" then
			open = i
		elseif c == "}" then
			open = nil
		end
		i = i + 1
	end
	if not open then
		return nil
	end
	local close = line:find("}", col + 1, true)
	local fragment = close and line:sub(open + 1, close - 1) or line:sub(open + 1)
	return fragment, col - open
end

local function fragment_at(state, line, col)
	if state.mode == "log" then
		return log_fragment(line, col)
	end
	return line, col
end

local function sync_shadow(state, fragment)
	if not api.nvim_buf_is_valid(state.shadow_buf) then
		return
	end
	local text = state.indent .. fragment
	local row = state.shadow_row
	if api.nvim_buf_get_lines(state.shadow_buf, row, row + 1, false)[1] ~= text then
		api.nvim_buf_set_lines(state.shadow_buf, row, row + 1, false, { text })
	end
end

--- Rewrite a shadow-buffer completion item for the prompt buffer: point its
--- textEdit at the keyword being typed, and drop additionalTextEdits /
--- command (imports or workspace edits must never be applied to the prompt).
local function adapt_item(item, row0, start_col, end_col)
	item = vim.deepcopy(item)
	item.additionalTextEdits = nil
	item.command = nil
	item.data = nil
	item.source_id = "dap_expr"
	item.source_name = "DAP"
	if type(item.textEdit) == "table" and item.textEdit.insert then
		-- InsertReplaceEdit
		item.textEdit = {
			newText = item.textEdit.insert.newText,
			range = {
				start = { line = row0, character = start_col },
				["end"] = { line = row0, character = end_col },
			},
		}
	elseif type(item.textEdit) == "table" then
		item.textEdit.range = {
			start = { line = row0, character = start_col },
			["end"] = { line = row0, character = end_col },
		}
	else
		item.textEdit = {
			newText = item.insertText or item.label,
			range = {
				start = { line = row0, character = start_col },
				["end"] = { line = row0, character = end_col },
			},
		}
	end
	return item
end

local source = {}

function source.new(_)
	return setmetatable({}, { __index = source })
end

function source:enabled()
	return session_for(api.nvim_get_current_buf()) ~= nil
end

function source:get_trigger_characters()
	local chars, seen = {}, {}
	local function add(c)
		if c and not seen[c] then
			seen[c] = true
			chars[#chars + 1] = c
		end
	end
	add(".")
	local state = session_for(api.nvim_get_current_buf())
	if state then
		for _, client in ipairs(state.clients) do
			local provider = client.server_capabilities.completionProvider
			for _, c in ipairs(provider and provider.triggerCharacters or {}) do
				add(c)
			end
		end
	end
	return chars
end

function source:get_completions(ctx, callback)
	local function empty()
		callback({ items = {}, is_incomplete_forward = false, is_incomplete_backward = false })
	end

	local state = session_for(ctx.bufnr)
	if not state or state.done then
		empty()
		return
	end

	local line = ctx.line or ""
	local col = ctx.cursor[2] -- 0-indexed byte column
	local fragment, frag_col = fragment_at(state, line, col)
	if not fragment then
		empty()
		return
	end

	-- Keep the shadow's inserted line identical to what the user typed, so
	-- the server completes the actual expression in the actual scope.
	sync_shadow(state, fragment)

	local row0 = ctx.cursor[1] - 1
	local start_col = (ctx.bounds and ctx.bounds.start_col or (col + 1)) - 1
	-- In log mode the keyword bounds are relative to the whole line, but
	-- the fragment starts after '{'; bounds already account for that since
	-- blink computed them on the prompt line. Clamp to the fragment start.
	local frag_start_col = col - frag_col
	if start_col < frag_start_col then
		start_col = frag_start_col
	end
	local end_col = start_col + (ctx.bounds and ctx.bounds.length or 0)
	if end_col < start_col then
		end_col = start_col
	end

	local trigger_kind, trigger_char = 3, nil -- TriggerForIncomplete
	if ctx.trigger then
		if ctx.trigger.kind == "manual" then
			trigger_kind = 1 -- Invoked
		elseif ctx.trigger.kind == "trigger_character" then
			trigger_kind = 2
			trigger_char = ctx.trigger.character
		end
	end

	local clients = state.clients
	if #clients == 0 then
		empty()
		return
	end

	local items, pending, incomplete = {}, #clients, false
	local shadow_uri = vim.uri_from_fname(state.shadow_name)
	local shadow_line = state.indent .. fragment
	for _, client in ipairs(clients) do
		local params = {
			textDocument = { uri = shadow_uri },
			position = {
				line = state.shadow_row,
				character = encode_col(
					shadow_line:sub(1, #state.indent + frag_col),
					client.offset_encoding
				),
			},
			context = { triggerKind = trigger_kind },
		}
		if trigger_char then
			params.context.triggerCharacter = trigger_char
		end
		client:request(
			"textDocument/completion",
			params,
			function(err, result)
				pending = pending - 1
				if not err and result then
					local list = result.items or result
					if result.isIncomplete then
						incomplete = true
					end
					if type(list) == "table" then
						for _, item in ipairs(list) do
							items[#items + 1] = adapt_item(item, row0, start_col, end_col)
						end
					end
				end
				if pending == 0 then
					callback({
						items = items,
						is_incomplete_forward = incomplete,
						is_incomplete_backward = false,
					})
				end
			end,
			state.shadow_buf
		)
	end
end

local M = { source = source }

local function cleanup(state)
	if state.done then
		return
	end
	state.done = true
	sessions[state.prompt_buf] = nil
	if api.nvim_buf_is_valid(state.shadow_buf) then
		local shadow = state.shadow_buf
		vim.schedule(function()
			if api.nvim_buf_is_valid(shadow) then
				pcall(api.nvim_buf_delete, shadow, { force = true })
			end
		end)
	end
	if state.shadow_name ~= "" then
		vim.uv.fs_unlink(state.shadow_name)
	end
end

local function finish_close(state, submit, text)
	if state.done then
		return
	end
	local on_submit = state.on_submit
	local win = vim.fn.win_findbuf(state.prompt_buf)[1]
	cleanup(state)
	if win and api.nvim_win_is_valid(win) then
		pcall(api.nvim_win_close, win, true)
	end
	if api.nvim_win_is_valid(state.orig_win) then
		pcall(api.nvim_set_current_win, state.orig_win)
		-- Restore the exact cursor saved when the prompt opened.
		if state.orig_cursor then
			local cur = state.orig_cursor
			local buf = api.nvim_win_get_buf(state.orig_win)
			local line = api.nvim_buf_get_lines(buf, cur[1] - 1, cur[1], false)[1] or ""
			pcall(api.nvim_win_set_cursor, state.orig_win, { cur[1], math.min(cur[2], #line) })
			-- The deferred Insert exit can land after this restore (its
			-- cursor-back-one is applied when the exit is finally processed),
			-- so re-check shortly after: only if the cursor sits exactly at
			-- the shifted column, put it back.
			vim.defer_fn(function()
				if not api.nvim_win_is_valid(state.orig_win) then
					return
				end
				local now = api.nvim_win_get_cursor(state.orig_win)
				if now[1] == cur[1] and now[2] == cur[2] - 1 then
					pcall(api.nvim_win_set_cursor, state.orig_win, { cur[1], math.min(cur[2], #line) })
				end
			end, 10)
		end
	end
	if submit and text ~= "" then
		on_submit(text)
	end
end

--- Close the prompt. Mode changes requested from an Insert mapping are
--- deferred until the callback returns, so exiting Insert and switching
--- windows in the same callback makes the exit (and its cursor-back-one
--- shift) land in the original window and can desync the reported mode.
--- Instead: stopinsert while the prompt is still current, then finish the
--- close from a short timer, once Normal mode has actually taken effect in
--- the prompt window (a plain vim.schedule would run before the deferred
--- mode exit is processed).
local function close_prompt(state, submit)
	if state.done or state.closing then
		return
	end
	local text = ""
	if submit and api.nvim_buf_is_valid(state.prompt_buf) then
		text = api.nvim_buf_get_lines(state.prompt_buf, 0, 1, false)[1] or ""
	end
	if api.nvim_get_mode().mode ~= "n" then
		state.closing = true
		pcall(vim.cmd, "stopinsert")
		vim.defer_fn(function()
			finish_close(state, submit, text)
		end, 5)
		return
	end
	finish_close(state, submit, text)
end

--- Open the floating expression prompt; falls back to vim.ui.input when
--- there is no file-backed buffer / no completion-capable LSP client.
---@param opts { prompt: string, mode: "condition"|"log" }
---@param on_submit fun(text: string)
function M.input(opts, on_submit)
	local orig_buf = api.nvim_get_current_buf()
	local orig_name = api.nvim_buf_get_name(orig_buf)
	local clients = vim.lsp.get_clients({ bufnr = orig_buf, method = "textDocument/completion" })

	if orig_name == "" or #clients == 0 then
		vim.ui.input({ prompt = opts.prompt }, on_submit)
		return
	end

	local row, col = unpack(api.nvim_win_get_cursor(0))
	local lines = api.nvim_buf_get_lines(orig_buf, 0, -1, false)
	local indent = (lines[row] or ""):match("^%s*") or ""

	-- Shadow file: same directory (same project/package/relative imports),
	-- `<stem>.dap<ext>`, with the typed expression inserted above the
	-- breakpoint line.
	local dir = vim.fs.dirname(orig_name)
	local stem, ext = vim.fn.fnamemodify(orig_name, ":t:r"), vim.fn.fnamemodify(orig_name, ":e")
	local shadow_name = dir .. "/" .. stem .. ".dap" .. (ext ~= "" and "." .. ext or "")
	for n = 1, 9 do
		if not vim.uv.fs_stat(shadow_name) then
			break
		end
		shadow_name = dir .. "/" .. stem .. ".dap" .. n .. (ext ~= "" and "." .. ext or "")
	end
	local shadow_lines = vim.deepcopy(lines)
	table.insert(shadow_lines, row, indent) -- 1-indexed insert position == row (0-indexed bp line)
	local ok, fd = pcall(vim.uv.fs_open, shadow_name, "w", 420)
	if not ok then
		vim.ui.input({ prompt = opts.prompt }, on_submit)
		return
	end
	vim.uv.fs_write(fd, table.concat(shadow_lines, "\n") .. "\n", 0)
	vim.uv.fs_close(fd)

	local shadow_buf = api.nvim_create_buf(false, true)
	pcall(api.nvim_buf_set_name, shadow_buf, shadow_name)
	api.nvim_buf_set_lines(shadow_buf, 0, -1, false, shadow_lines)
	vim.bo[shadow_buf].buftype = "nofile"
	vim.bo[shadow_buf].swapfile = false
	vim.bo[shadow_buf].filetype = vim.bo[orig_buf].filetype
	for _, client in ipairs(clients) do
		pcall(vim.lsp.buf_attach_client, shadow_buf, client.id)
	end

	-- Prompt buffer/window.
	local prompt_buf = api.nvim_create_buf(false, true)
	vim.bo[prompt_buf].buftype = "nofile"
	vim.bo[prompt_buf].bufhidden = "wipe"
	vim.bo[prompt_buf].swapfile = false
	vim.bo[prompt_buf].filetype = "dap_expr"

	local state = {
		orig_buf = orig_buf,
		orig_win = api.nvim_get_current_win(),
		orig_cursor = { row, col },
		prompt_buf = prompt_buf,
		shadow_buf = shadow_buf,
		shadow_name = shadow_name,
		shadow_row = row - 1,
		indent = indent,
		mode = opts.mode or "condition",
		clients = clients,
		on_submit = on_submit,
		done = false,
	}
	sessions[prompt_buf] = state

	-- Same look as the old vim.ui.input() prompt ("Break when: <text>") and
	-- the centered rounded floats in options.lua (vim.ui.select): centered
	-- on screen, prompt shown inline before the cursor. The prompt is a
	-- virtual-text prefix, so the buffer line itself stays clean for
	-- submission and for blink's keyword bounds.
	local prompt_text = opts.prompt
	local width = math.min(
		80,
		math.max(
			vim.fn.strdisplaywidth(prompt_text) + 24,
			math.floor(vim.o.columns * 0.6),
			20
		)
	)
	local height = 1
	local win = api.nvim_open_win(prompt_buf, true, {
		relative = "editor",
		width = width,
		height = height,
		row = math.floor((vim.o.lines - height) / 2),
		col = math.floor((vim.o.columns - width) / 2),
		style = "minimal",
		border = "rounded",
	})
	-- Match the editor background instead of the (grey) NormalFloat default.
	vim.wo[win].winhighlight = "NormalFloat:Normal"
	api.nvim_buf_set_extmark(prompt_buf, api.nvim_create_namespace("dap_expr_prompt"), 0, 0, {
		priority = 200,
		-- Keep the mark at column 0 when text is typed there, so the prompt
		-- stays left of the typed text instead of trailing it.
		right_gravity = false,
		virt_text = { { prompt_text } },
		virt_text_pos = "inline",
	})
	vim.wo[win].wrap = false

	-- Blink loads lazily on InsertEnter in normal buffers; force it here so
	-- completion is available even if the dap prompt is the first insert.
	pcall(api.nvim_exec_autocmds, "User", { pattern = "BlinkLoad" })

	local function blink_visible()
		local ok, cmp = pcall(require, "blink.cmp")
		return ok and cmp.is_visible and cmp.is_visible()
	end

	vim.keymap.set("i", "<CR>", function()
		if blink_visible() then
			local ok, cmp = pcall(require, "blink.cmp")
			if ok and cmp.accept then
				cmp.accept()
				return
			end
		end
		close_prompt(state, true)
	end, { buffer = prompt_buf, desc = "DAP expr: submit" })
	vim.keymap.set("i", "<Esc>", function()
		if blink_visible() then
			pcall(function()
				require("blink.cmp").hide()
			end)
			return
		end
		close_prompt(state, false)
	end, { buffer = prompt_buf, desc = "DAP expr: cancel" })
	vim.keymap.set("i", "<C-c>", function()
		close_prompt(state, false)
	end, { buffer = prompt_buf, desc = "DAP expr: cancel" })
	for _, mode in ipairs({ "n" }) do
		vim.keymap.set(mode, "<CR>", function()
			close_prompt(state, true)
		end, { buffer = prompt_buf, desc = "DAP expr: submit" })
		vim.keymap.set(mode, "<Esc>", function()
			close_prompt(state, false)
		end, { buffer = prompt_buf, desc = "DAP expr: cancel" })
		vim.keymap.set(mode, "<C-c>", function()
			close_prompt(state, false)
		end, { buffer = prompt_buf, desc = "DAP expr: cancel" })
	end

	api.nvim_create_autocmd("BufWipeout", {
		buffer = prompt_buf,
		once = true,
		callback = function()
			cleanup(state)
		end,
	})
	-- Don't leave the shadow file behind if Neovim exits with the prompt open.
	api.nvim_create_autocmd("VimLeavePre", {
		once = true,
		callback = function()
			for _, s in pairs(sessions) do
				cleanup(s)
			end
			sessions = {}
		end,
	})

	api.nvim_win_set_cursor(win, { 1, 0 })
	vim.cmd("startinsert")
end

--- Convenience wrappers used by mappings.lua.
function M.conditional_breakpoint()
	M.input({ prompt = "Break when: ", mode = "condition" }, function(cond)
		if cond and cond ~= "" then
			require("dap").set_breakpoint(cond)
		end
	end)
end

function M.logpoint()
	M.input({ prompt = "Log message: ", mode = "log" }, function(msg)
		if msg and msg ~= "" then
			require("dap").set_breakpoint(nil, nil, msg)
		end
	end)
end

-- Blink provider interface (module is also the provider module).
M.new = source.new
M.enabled = source.enabled
M.get_trigger_characters = source.get_trigger_characters
M.get_completions = source.get_completions

return M

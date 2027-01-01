local api = vim.api
local uv = vim.uv or vim.loop

local TTL_MS = 30 * 60 * 1000
local DEBOUNCE_MS = 250
local MIN_CHARS = 3
local SEARCH_RESULTS = 6

local ALIASES = {
	kafka = "apache/kafka",
}

local CUSTOM = {}

local cache = {}
local waiting = {}

local function get_json(url, callback)
	local hit = cache[url]
	if hit and uv.now() - hit.at < TTL_MS then
		return callback(hit.data)
	end
	if waiting[url] then
		table.insert(waiting[url], callback)
		return
	end
	waiting[url] = { callback }
	local cmd = { "curl", "-sSL", "--max-time", "10", "-H", "User-Agent: nvim-docker-compose", url }
	vim.system(
		cmd,
		{ text = true },
		vim.schedule_wrap(function(result)
			local ok, data = pcall(vim.json.decode, result.stdout or "")
			data = ok and type(data) == "table" and data or nil
			if
				result.code == 0
				and data
				and not tostring(data.message or data.detail or ""):lower():find("rate limit")
			then
				cache[url] = { at = uv.now(), data = data }
			end
			local callbacks = waiting[url]
			waiting[url] = nil
			for _, cb in ipairs(callbacks) do
				cb(data)
			end
		end)
	)
end

local function indent_of(line)
	return #line:match("^ *")
end

local function is_content(line)
	return not (line:match("^%s*$") or line:match("^%s*#"))
end

local function repo_of(ref)
	ref = (ref or ""):gsub("[\"']", ""):gsub("@.*$", ""):gsub(":[^/]*$", "")
	ref = ref:gsub("^docker%.io/", ""):lower()
	if ref ~= "" and not ref:find("/", 1, true) then
		ref = "library/" .. ref
	end
	return ref
end

local function split_entries(lines)
	local entries, base, current = {}, nil, nil
	for _, line in ipairs(lines) do
		if is_content(line) then
			base = base or indent_of(line)
			if indent_of(line) == base then
				local key = line:match("^%s*([%w_.-]+)%s*:")
				current = key and { key = key, head = line:sub(base + 1), body = {} } or nil
				if current then
					entries[#entries + 1] = current
				end
			elseif current then
				current.body[#current.body + 1] = line
			end
		end
	end
	return entries
end

local function dedent(lines)
	local min
	for _, line in ipairs(lines) do
		min = math.min(min or math.huge, indent_of(line))
	end
	return vim.tbl_map(function(line)
		return line:sub((min or 0) + 1)
	end, lines)
end

local function parse_compose(block, repo)
	local snippet = { services = {}, sections = {}, text = table.concat(block, "\n") }
	for _, top in ipairs(split_entries(block)) do
		if top.key == "services" then
			snippet.services = split_entries(top.body)
		elseif top.key:match("^x%-") then
			return nil
		elseif top.key ~= "version" and top.key ~= "name" then
			snippet.sections[#snippet.sections + 1] = top
		end
	end
	for _, service in ipairs(snippet.services) do
		service.body = dedent(service.body)
		for _, line in ipairs(service.body) do
			local image = line:match("^image%s*:%s*([^%s#]+)")
			if image and repo_of(image) == repo then
				snippet.main, snippet.image = snippet.main or service, snippet.image or image
			end
		end
	end
	return snippet.main and snippet or nil
end

local function mentions(text, word)
	return text:find("%f[%w_-]" .. vim.pesc(word) .. "%f[^%w_-]") ~= nil
end

local function solo(snippet)
	if #snippet.services < 2 then
		return nil
	end
	local body = table.concat(snippet.main.body, "\n")
	for _, service in ipairs(snippet.services) do
		if service ~= snippet.main and mentions(body, service.key) then
			return nil
		end
	end
	local text = { "services:", "  " .. snippet.main.head }
	for _, l in ipairs(snippet.main.body) do
		text[#text + 1] = "    " .. l
	end
	local sections = {}
	for _, section in ipairs(snippet.sections) do
		local lines = {}
		for _, entry in ipairs(split_entries(section.body)) do
			if mentions(body, entry.key) then
				lines[#lines + 1] = "  " .. entry.head
				for _, l in ipairs(dedent(entry.body)) do
					lines[#lines + 1] = "    " .. l
				end
			end
		end
		if #lines > 0 then
			sections[#sections + 1] = { key = section.key, body = lines }
			vim.list_extend(text, vim.list_extend({ section.key .. ":" }, lines))
		end
	end
	return {
		services = { snippet.main },
		sections = sections,
		main = snippet.main,
		image = snippet.image,
		text = table.concat(text, "\n"),
	}
end

local function extract_snippets(markdown, repo)
	local snippets, block, fence, strip = {}, nil, nil, 0
	for line in (markdown:gsub("\r", "") .. "\n"):gmatch("([^\n]*)\n") do
		local space, ticks = line:match("^(%s*)(```+)")
		if not block and ticks then
			block, fence, strip = {}, ticks, #space
		elseif block and ticks and #ticks >= #fence then
			local snippet = parse_compose(block, repo)
			if snippet then
				snippets[#snippets + 1] = solo(snippet)
				snippets[#snippets + 1] = snippet
			end
			block = nil
		elseif block then
			block[#block + 1] = line:sub(math.min(strip, indent_of(line)) + 1)
		end
	end
	return snippets
end

local function build_edits(lines, row, value_start, value_end, snippet)
	local line = lines[row + 1]
	local indent = indent_of(line)

	local header, header_indent = nil, 0
	for i = row, 1, -1 do
		if is_content(lines[i]) and indent_of(lines[i]) < indent then
			header, header_indent = i - 1, indent_of(lines[i])
			break
		end
	end
	if not header or header_indent == 0 then
		return nil
	end

	local last = row
	for i = row + 1, #lines - 1 do
		local l = lines[i + 1]
		if is_content(l) then
			if indent_of(l) <= header_indent then
				break
			end
			last = i
		end
	end

	local present = { image = true }
	for i = header + 1, last do
		local key = indent_of(lines[i + 1]) == indent and lines[i + 1]:match("^%s*([%w_.-]+)%s*:")
		if key then
			present[key] = true
		end
	end

	local main, skipping = {}, false
	for _, l in ipairs(snippet.main.body) do
		local key = l:match("^([%w_.-]+)%s*:")
		if key then
			skipping = present[key] == true
		end
		if not skipping then
			main[#main + 1] = string.rep(" ", indent) .. l
		end
	end

	local after = {}
	local function add(at, new)
		after[at] = after[at] or {}
		vim.list_extend(after[at], new)
	end

	local names = {}
	for _, l in ipairs(lines) do
		if indent_of(l) == header_indent then
			names[l:match("^%s*([%w_.-]+)%s*:") or ""] = true
		end
	end
	for _, service in ipairs(snippet.services) do
		if service ~= snippet.main and not names[service.key] then
			local new = { "", string.rep(" ", header_indent) .. service.head }
			for _, l in ipairs(service.body) do
				new[#new + 1] = string.rep(" ", indent) .. l
			end
			add(last, new)
		end
	end

	local eof = #lines - 1
	while eof > last and not lines[eof + 1]:match("%S") do
		eof = eof - 1
	end
	for _, section in ipairs(snippet.sections) do
		local at, inline
		for i, l in ipairs(lines) do
			local rest = l:match("^" .. vim.pesc(section.key) .. "%s*:(.*)$")
			if rest then
				at, inline = i - 1, is_content(rest)
			end
		end
		local have, child_indent = {}, nil
		for i = (at or #lines) + 2, #lines do
			local l = lines[i]
			if is_content(l) then
				if indent_of(l) == 0 then
					break
				end
				child_indent = child_indent or indent_of(l)
				have[l:match("^%s*([%w_.-]+)%s*:") or ""] = true
			end
		end
		local pad = string.rep(" ", child_indent or header_indent)
		local new = {}
		for _, entry in ipairs(split_entries(section.body)) do
			if not have[entry.key] then
				new[#new + 1] = pad .. entry.head
				for _, l in ipairs(dedent(entry.body)) do
					new[#new + 1] = pad .. "  " .. l
				end
			end
		end
		if #new > 0 and not inline then
			if at then
				add(at, new)
			else
				add(eof, vim.list_extend({ "", section.key .. ":" }, new))
			end
		end
	end

	local start_col, end_col = value_start, value_end
	local quote = line:sub(start_col, start_col)
	if (quote == '"' or quote == "'") and line:sub(end_col + 1, end_col + 1) == quote then
		start_col, end_col = start_col - 1, end_col + 1
	end

	local text = { snippet.image }
	vim.list_extend(text, main)
	if after[row] and end_col >= #line then
		vim.list_extend(text, after[row])
		after[row] = nil
	end

	local extra = {}
	for at, new in pairs(after) do
		local pos = { line = at, character = #lines[at + 1] }
		extra[#extra + 1] = { range = { start = pos, ["end"] = pos }, newText = "\n" .. table.concat(new, "\n") }
	end

	return {
		range = {
			start = { line = row, character = start_col },
			["end"] = { line = row, character = end_col },
		},
		newText = table.concat(text, "\n"),
	},
		extra
end

local function hub_repo_url(repo)
	return "https://hub.docker.com/v2/repositories/" .. repo .. "/"
end

local function find_repos(query, callback)
	local repos, seen = {}, {}
	local function add(name)
		if type(name) ~= "string" then
			return
		end
		local repo = repo_of(name)
		if not seen[repo] then
			seen[repo] = true
			repos[#repos + 1] = repo
		end
	end
	add(ALIASES[query])
	add(query)
	local host = query:match("^([^/]+)/")
	if host and host:find(".", 1, true) then
		return callback(repos)
	end
	local encoded = query:gsub("[^%w%-%._]", function(c)
		return ("%%%02X"):format(c:byte())
	end)
	local url = ("https://hub.docker.com/v2/search/repositories/?query=%s&page_size=%d"):format(encoded, SEARCH_RESULTS)
	get_json(url, function(data)
		for _, result in ipairs(data and data.results or {}) do
			add(result.repo_name)
		end
		callback(repos)
	end)
end

local source = {}

function source.new()
	return setmetatable({ ticket = 0 }, { __index = source })
end

function source:enabled()
	local bufnr = api.nvim_get_current_buf()
	local name = vim.fs.basename(api.nvim_buf_get_name(bufnr))
	return vim.bo[bufnr].filetype == "yaml.docker-compose"
		or name:match("^docker%-compose.*%.ya?ml$") ~= nil
		or name:match("^compose[%.%-]?.*%.ya?ml$") ~= nil
end

function source:get_trigger_characters()
	return { "/" }
end

function source:get_completions(ctx, callback)
	local function reply(items)
		callback({ items = items, is_incomplete_forward = true, is_incomplete_backward = true })
	end

	local row, col = ctx.cursor[1] - 1, ctx.cursor[2]
	local lines = api.nvim_buf_get_lines(ctx.bufnr, 0, -1, false)
	local line = lines[row + 1] or ""
	local prefix = line:match("^%s+image%s*:%s*[\"']?")
	local value = prefix and line:sub(#prefix + 1):match("^[%w_./-]*")
	if not value or #value < MIN_CHARS or col ~= #prefix + #value or line:sub(col + 1, col + 1) == ":" then
		return reply({})
	end

	self.ticket = self.ticket + 1
	local ticket, cancelled = self.ticket, false

	vim.defer_fn(function()
		if cancelled or ticket ~= self.ticket then
			return
		end
		find_repos(value:lower(), function(repos)
			local found, pending = {}, #repos
			local function finish()
				if cancelled then
					return
				end
				local items = {}
				local kind = require("blink.cmp.types").CompletionItemKind.Snippet
				for order, repo in ipairs(repos) do
					local name = repo:gsub("^library/", "")
					for n, snippet in ipairs(found[repo] or {}) do
						local edit, extra = build_edits(lines, row, #prefix, col, snippet)
						if edit then
							local count = #snippet.services
							items[#items + 1] = {
								label = ("%s setup %d"):format(name, n),
								filterText = name,
								sortText = ("%02d%02d"):format(order, n),
								score_offset = 20 - order,
								kind = kind,
								labelDetails = { description = count == 1 and "1 service" or (count .. " services") },
								documentation = { kind = "markdown", value = "```yaml\n" .. snippet.text .. "\n```" },
								insertTextFormat = 1,
								textEdit = edit,
								additionalTextEdits = extra,
							}
						end
					end
				end
				reply(items)
			end
			if pending == 0 then
				return finish()
			end
			for _, repo in ipairs(repos) do
				local function handle(markdown)
					found[repo] = extract_snippets(markdown, repo)
					pending = pending - 1
					if pending == 0 then
						finish()
					end
				end
				if CUSTOM[repo] then
					handle("```yaml\n" .. CUSTOM[repo] .. "\n```")
				else
					get_json(hub_repo_url(repo), function(data)
						handle(data and type(data.full_description) == "string" and data.full_description or "")
					end)
				end
			end
		end)
	end, DEBOUNCE_MS)

	return function()
		cancelled = true
	end
end

local ns = api.nvim_create_namespace("compose_snippets_hint")
local KEY = "<leader>cs"

local function is_compose(bufnr)
	local name = vim.fs.basename(api.nvim_buf_get_name(bufnr))
	return vim.bo[bufnr].filetype == "yaml.docker-compose"
		or name:match("^docker%-compose.*%.ya?ml$") ~= nil
		or name:match("^compose[%.%-]?.*%.ya?ml$") ~= nil
end

local function image_on(line)
	local prefix = line:match("^%s+image%s*:%s*[\"']?")
	local ref = prefix and line:sub(#prefix + 1):match("^[%w_./:-]+")
	if ref then
		return #prefix, ref
	end
end

local function lookup(ref, callback)
	local name = ref:gsub(":[^/]*$", ""):lower()
	local repo = repo_of(ALIASES[name] or name)
	local function handle(markdown)
		callback(extract_snippets(markdown, repo))
	end
	if CUSTOM[repo] then
		return handle("```yaml\n" .. CUSTOM[repo] .. "\n```")
	end
	get_json(hub_repo_url(repo), function(data)
		handle(data and type(data.full_description) == "string" and data.full_description or "")
	end)
end

local function is_bare(lines, row)
	local indent = indent_of(lines[row + 1])
	for _, step in ipairs({ -1, 1 }) do
		local i = row + 1 + step
		while lines[i] do
			if is_content(lines[i]) then
				if indent_of(lines[i]) < indent then
					break
				end
				return false
			end
			i = i + step
		end
	end
	return true
end

local function refresh(bufnr)
	if not api.nvim_buf_is_valid(bufnr) then
		return
	end
	api.nvim_buf_clear_namespace(bufnr, ns, 0, -1)
	local tick = api.nvim_buf_get_changedtick(bufnr)
	local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
	for i, line in ipairs(lines) do
		local _, ref = image_on(line)
		if ref and is_bare(lines, i - 1) then
			lookup(ref, function(snippets)
				if
					#snippets == 0
					or not api.nvim_buf_is_valid(bufnr)
					or api.nvim_buf_get_changedtick(bufnr) ~= tick
				then
					return
				end
				local text = ("  %d setup%s available · %s"):format(#snippets, #snippets == 1 and "" or "s", KEY)
				api.nvim_buf_set_extmark(bufnr, ns, i - 1, 0, { id = i, virt_text = { { text, "DiagnosticHint" } } })
			end)
		end
	end
end

local pick_ns = api.nvim_create_namespace("compose_snippets_pick")

local function set_highlights()
	local bg = api.nvim_get_hl(0, { name = "Normal", link = false }).bg
	local border = api.nvim_get_hl(0, { name = "Comment", link = false }).fg
	local title = api.nvim_get_hl(0, { name = "Title", link = false }).fg
	api.nvim_set_hl(0, "ComposePickBorder", { fg = border, bg = bg })
	api.nvim_set_hl(0, "ComposePickTitle", { fg = title, bg = bg, bold = true })
end

local function open_picker(choices, on_choice)
	set_highlights()
	local text, marks, by_line, option_lines = {}, {}, {}, {}

	local function push(parts)
		local line = ""
		for _, part in ipairs(parts) do
			if part[2] then
				marks[#marks + 1] = { #text, #line, #line + #part[1], part[2] }
			end
			line = line .. part[1]
		end
		text[#text + 1] = line
	end

	local current, number = nil, 0
	for _, choice in ipairs(choices) do
		if choice.image ~= current then
			current = choice.image
			if #text > 0 then
				push({})
			end
			push({ { " " }, { current.service, "Function" }, { "  " }, { current.ref, "String" }, { " " } })
		end
		number = number + 1
		local parts = { { "   " }, { ("%2d"):format(number), "Number" }, { "  " } }
		for i, service in ipairs(choice.snippet.services) do
			if i > 1 then
				parts[#parts + 1] = { " + ", "Comment" }
			end
			parts[#parts + 1] = { service.key, "Identifier" }
		end
		parts[#parts + 1] = { " " }
		push(parts)
		by_line[#text] = choice
		option_lines[#option_lines + 1] = #text
	end

	local width = 44
	for _, line in ipairs(text) do
		width = math.max(width, api.nvim_strwidth(line))
	end
	width = math.max(1, math.min(width, vim.o.columns - 4))
	local height = math.max(1, math.min(#text, vim.o.lines - 6))

	-- size the preview for the largest snippet so it doesn't jump around
	local preview_width, preview_height = 40, 1
	for _, choice in ipairs(choices) do
		local yaml = vim.split(choice.snippet.text, "\n", { plain = true })
		preview_height = math.max(preview_height, #yaml)
		for _, line in ipairs(yaml) do
			preview_width = math.max(preview_width, api.nvim_strwidth(line))
		end
	end

	-- beside the list if there is room, otherwise below it
	local row, col, preview_row, preview_col
	local room = vim.o.columns - width - 6
	if room >= 40 then
		preview_width = math.min(preview_width, room)
		preview_height = math.max(1, math.min(preview_height, vim.o.lines - 6))
		height = math.max(height, math.min(preview_height, vim.o.lines - 6))
		preview_height = height
		row = math.max(0, math.floor((vim.o.lines - height) / 2) - 1)
		col = math.max(0, math.floor((vim.o.columns - width - preview_width - 4) / 2))
		preview_row, preview_col = row, col + width + 2
	else
		height = math.max(1, math.min(height, math.floor(vim.o.lines / 3)))
		preview_width = width
		preview_height = math.max(1, math.min(preview_height, vim.o.lines - height - 6))
		row = math.max(0, math.floor((vim.o.lines - height - preview_height - 4) / 2))
		col = math.max(0, math.floor((vim.o.columns - width) / 2))
		preview_row, preview_col = row + height + 2, col
	end

	local buf = api.nvim_create_buf(false, true)
	api.nvim_buf_set_lines(buf, 0, -1, false, text)
	vim.bo[buf].modifiable = false
	vim.bo[buf].bufhidden = "wipe"
	for _, mark in ipairs(marks) do
		api.nvim_buf_set_extmark(buf, pick_ns, mark[1], mark[2], { end_col = mark[3], hl_group = mark[4] })
	end

	local win = api.nvim_open_win(buf, true, {
		relative = "editor",
		row = row,
		col = col,
		width = width,
		height = height,
		style = "minimal",
		border = "rounded",
		title = " Compose setups ",
		title_pos = "center",
	})

	local preview_buf = api.nvim_create_buf(false, true)
	vim.bo[preview_buf].bufhidden = "wipe"
	-- highlight without setting filetype, so no LSP or FileType autocmds attach
	if not pcall(vim.treesitter.start, preview_buf, "yaml") then
		vim.bo[preview_buf].syntax = "yaml"
	end
	local preview = api.nvim_open_win(preview_buf, false, {
		relative = "editor",
		row = preview_row,
		col = preview_col,
		width = preview_width,
		height = preview_height,
		style = "minimal",
		border = "rounded",
		title = " Preview ",
		title_pos = "center",
		focusable = false,
	})
	vim.wo[preview].winhighlight = "NormalFloat:Normal,FloatBorder:ComposePickBorder,FloatTitle:ComposePickTitle"
	vim.wo[preview].wrap = false

	local shown
	local function update_preview()
		local choice = by_line[api.nvim_win_get_cursor(win)[1]]
		if not choice or choice == shown or not api.nvim_win_is_valid(preview) then
			return
		end
		shown = choice
		api.nvim_buf_set_lines(preview_buf, 0, -1, false, vim.split(choice.snippet.text, "\n", { plain = true }))
		api.nvim_win_set_cursor(preview, { 1, 0 })
	end
	api.nvim_create_autocmd("CursorMoved", { buffer = buf, callback = update_preview })

	vim.wo[win].winhighlight =
		"NormalFloat:Normal,FloatBorder:ComposePickBorder,FloatTitle:ComposePickTitle,CursorLine:Visual"
	vim.wo[win].cursorline = true
	vim.wo[win].wrap = false

	local index = 1
	local function go(to)
		index = (to - 1) % #option_lines + 1
		api.nvim_win_set_cursor(win, { option_lines[index], 0 })
		update_preview()
	end
	local function close()
		if api.nvim_win_is_valid(win) then
			api.nvim_win_close(win, true)
		end
		if api.nvim_win_is_valid(preview) then
			api.nvim_win_close(preview, true)
		end
	end
	local function map(keys, fn)
		for _, key in ipairs(keys) do
			vim.keymap.set("n", key, fn, { buffer = buf, nowait = true })
		end
	end
	map({ "j", "<Down>", "<Tab>", "<C-n>" }, function()
		go(index + 1)
	end)
	map({ "k", "<Up>", "<S-Tab>", "<C-p>" }, function()
		go(index - 1)
	end)
	local function scroll(key)
		if api.nvim_win_is_valid(preview) then
			api.nvim_win_call(preview, function()
				vim.cmd.normal({ api.nvim_replace_termcodes(key, true, false, true), bang = true })
			end)
		end
	end
	map({ "<C-d>" }, function()
		scroll("<C-d>")
	end)
	map({ "<C-u>" }, function()
		scroll("<C-u>")
	end)
	map({ "<CR>" }, function()
		local choice = by_line[api.nvim_win_get_cursor(win)[1]]
		if choice then
			close()
			on_choice(choice)
		end
	end)
	map({ "q", "<Esc>" }, close)
	api.nvim_create_autocmd("BufLeave", { buffer = buf, once = true, callback = vim.schedule_wrap(close) })
	go(1)
end

function source.pick()
	local bufnr = api.nvim_get_current_buf()
	local lines = api.nvim_buf_get_lines(bufnr, 0, -1, false)
	local tick = api.nvim_buf_get_changedtick(bufnr)

	local images = {}
	for i, line in ipairs(lines) do
		local value_start, ref = image_on(line)
		if ref then
			local service
			for j = i - 1, 1, -1 do
				if is_content(lines[j]) and indent_of(lines[j]) < indent_of(line) then
					service = lines[j]:match("^%s*([%w_.-]+)%s*:")
					break
				end
			end
			images[#images + 1] = { row = i - 1, value_start = value_start, ref = ref, service = service or "?" }
		end
	end

	local pending = #images
	local function show()
		local choices = {}
		for _, image in ipairs(images) do
			for _, snippet in ipairs(image.snippets) do
				choices[#choices + 1] = { image = image, snippet = snippet }
			end
		end
		if #choices == 0 then
			return vim.notify("No setups found for the images in this file")
		end
		open_picker(choices, function(choice)
			if not choice or api.nvim_buf_get_changedtick(bufnr) ~= tick then
				return
			end
			local image, snippet = choice.image, choice.snippet
			if image.ref:match(":[^/]*$") then
				snippet.image = image.ref
			end
			local edit, extra =
				build_edits(lines, image.row, image.value_start, image.value_start + #image.ref, snippet)
			if edit then
				vim.lsp.util.apply_text_edits(vim.list_extend({ edit }, extra), bufnr, "utf-8")
				refresh(bufnr)
			end
		end)
	end

	if pending == 0 then
		return vim.notify("No image: lines in this file")
	end
	for _, image in ipairs(images) do
		lookup(image.ref, function(snippets)
			image.snippets = snippets
			pending = pending - 1
			if pending == 0 then
				show()
			end
		end)
	end
end

function source.setup()
	local group = api.nvim_create_augroup("ComposeSnippetsHint", { clear = true })
	api.nvim_create_autocmd({ "BufWinEnter", "FileType", "InsertLeave", "TextChanged" }, {
		group = group,
		callback = function(args)
			if is_compose(args.buf) then
				vim.keymap.set("n", KEY, source.pick, { buffer = args.buf, desc = "Compose setups" })
				refresh(args.buf)
			end
		end,
	})
end

return source

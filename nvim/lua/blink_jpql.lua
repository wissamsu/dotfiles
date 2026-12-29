local source = {}

local KEYWORDS = {
	"SELECT",
	"DISTINCT",
	"FROM",
	"WHERE",
	"AND",
	"OR",
	"NOT",
	"IN",
	"IS",
	"NULL",
	"LIKE",
	"BETWEEN",
	"EXISTS",
	"JOIN",
	"LEFT JOIN",
	"JOIN FETCH",
	"ON",
	"AS",
	"GROUP BY",
	"HAVING",
	"ORDER BY",
	"ASC",
	"DESC",
	"UPDATE",
	"SET",
	"DELETE",
	"COUNT",
	"SUM",
	"AVG",
	"MIN",
	"MAX",
	"LOWER",
	"UPPER",
	"CONCAT",
	"COALESCE",
}

function source.new()
	return setmetatable({}, { __index = source })
end
function source:get_trigger_characters()
	return { ".", ":" }
end

local function text_of(node, src)
	return vim.treesitter.get_node_text(node, src)
end

-- returns the string node if the cursor is inside @Query("...")
function source.query_node()
	local ok, parser = pcall(vim.treesitter.get_parser, 0, "java")
	if not ok or not parser then
		return
	end
	parser:parse()
	local cursor = vim.api.nvim_win_get_cursor(0)
	local node = vim.treesitter.get_node({ pos = { cursor[1] - 1, math.max(cursor[2] - 1, 0) } })
	local str
	while node do
		if node:type() == "string_literal" then
			str = node
		elseif node:type() == "annotation" then
			local name = node:field("name")[1]
			if str and name and text_of(name, 0) == "Query" then
				return str
			end
			return
		end
		node = node:parent()
	end
end

-- reads every class under the project: fields, superclass, whether it is an @Entity
local cache, waiting = {}, {}

-- forget the cache when a Java file changes
vim.api.nvim_create_autocmd({ "BufWritePost", "FileChangedShellPost" }, {
	group = vim.api.nvim_create_augroup("BlinkJpqlCache", { clear = true }),
	callback = function(args)
		if args.file:match("%.java$") then
			cache, waiting = {}, {}
		end
	end,
})

local function parse(files)
	local classes = {}
	local query = vim.treesitter.query.parse("java", "(class_declaration) @class")

	for _, path in ipairs(files) do
		local src = table.concat(vim.fn.readfile(path), "\n")
		if src:find("@Entity") or src:find("@MappedSuperclass") or src:find("@Embeddable") then
			local tree = vim.treesitter.get_string_parser(src, "java"):parse()[1]
			for _, node in query:iter_captures(tree:root(), src) do
				local name = text_of(node:field("name")[1], src)
				local class = { fields = {}, entity = false }
				for child in node:iter_children() do
					if child:type() == "modifiers" then
						class.entity = text_of(child, src):match("@Entity%f[%W]") ~= nil
					end
				end
				local super = node:field("superclass")[1]
				if super then
					class.super = text_of(super, src):match("extends%s+([%w_]+)")
				end

				for member in node:field("body")[1]:iter_children() do
					if member:type() == "field_declaration" then
						local full = text_of(member, src)
						if not full:match("%f[%a]static%f[%A]") and not full:match("@Transient") then
							local type_text = text_of(member:field("type")[1], src)
							-- List<Answers> points at Answers
							local target = type_text:match("([%w_]+)%s*>") or type_text:match("([%w_]+)$")
							for _, decl in ipairs(member:field("declarator")) do
								table.insert(
									class.fields,
									{ name = text_of(decl:field("name")[1], src), type = type_text, target = target }
								)
							end
						end
					end
				end
				classes[name] = class
			end
		end
	end
	return classes
end

-- finds the JPA files in the background, then calls cb(classes)
local function index(cb)
	local root = vim.fs.root(0, { "pom.xml", "build.gradle", "build.gradle.kts" })
	if not root then
		return cb({})
	end
	if cache[root] then
		return cb(cache[root])
	end
	if waiting[root] then
		return table.insert(waiting[root], cb)
	end

	if vim.fn.executable("rg") == 0 then
		vim.notify_once("blink_jpql: ripgrep (rg) is required", vim.log.levels.WARN)
		return cb({})
	end

	local queue, store, pending = { cb }, cache, waiting
	pending[root] = queue
	vim.system(
		{ "rg", "-l", "--glob", "*.java", "@(Entity|MappedSuperclass|Embeddable)\\b", root },
		{ text = true },
		vim.schedule_wrap(function(res)
			local classes = parse(vim.split(res.stdout or "", "\n", { trimempty = true }))
			store[root] = classes
			pending[root] = nil
			for _, f in ipairs(queue) do
				f(classes)
			end
		end)
	)
end

local function fields_of(classes, name, seen)
	local class, out = classes[name], {}
	seen = seen or {}
	if not class or seen[name] then
		return out
	end
	seen[name] = true
	vim.list_extend(out, class.fields)
	if class.super then
		vim.list_extend(out, fields_of(classes, class.super, seen))
	end
	return out
end

local function target_of(classes, class, field)
	for _, f in ipairs(fields_of(classes, class)) do
		if f.name == field then
			return f.target
		end
	end
end

-- follows a path like b.answers.question to the class it ends on
local function walk(classes, aliases, path)
	local parts = vim.split(path, ".", { plain = true })
	local class = aliases[parts[1]]
	for i = 2, #parts do
		class = class and target_of(classes, class, parts[i])
	end
	return class
end

local function aliases_in(classes, query)
	local aliases = {}
	query = query:gsub("%s[Aa][Ss]%s", " ")
	for entity, alias in query:gmatch("%f[%w_](%u[%w_]*)%s+([%a_][%w_]*)") do
		if classes[entity] then
			aliases[alias] = entity
		end
	end
	-- JOIN b.answers a
	for path, alias in query:gmatch("[Jj][Oo][Ii][Nn]%s+([%w_%.]+)%s+([%a_][%w_]*)") do
		if alias:upper() == "FETCH" then
			alias = nil
		end
		if alias and path:find(".", 1, true) then
			aliases[alias] = walk(classes, aliases, path)
		end
	end
	for path, alias in query:gmatch("[Ff][Ee][Tt][Cc][Hh]%s+([%w_]+%.[%w_%.]+)%s+([%a_][%w_]*)") do
		aliases[alias] = walk(classes, aliases, path)
	end
	return aliases
end

function source.complete(done)
	local node = source.query_node()
	if not node then
		return done({})
	end

	local items = {}
	local function add(label, kind, detail)
		items[#items + 1] = { label = label, kind = kind, detail = detail }
	end
	-- LSP CompletionItemKind numbers
	local FIELD, CLASS, KEYWORD = 5, 7, 14

	local col = vim.api.nvim_win_get_cursor(0)[2]
	local before = vim.api.nvim_get_current_line():sub(1, col)
	local path = before:match("([%a_][%w_%.]*)%.[%w_]*$")
	local previous = (before:match("([%a]+)%s+[%w_]*$") or ""):upper()

	if before:match(":[%w_]*$") then
		local seen = {}
		local function param(name, detail)
			if not seen[name] then
				seen[name] = true
				add(name, 6, detail) -- 6 = Variable
			end
		end
		-- parameters of the method under the annotation
		local method = node
		while method and method:type() ~= "method_declaration" do
			method = method:parent()
		end
		if method then
			for p in method:field("parameters")[1]:iter_children() do
				if p:type() == "formal_parameter" then
					param(text_of(p:field("name")[1], 0), text_of(p:field("type")[1], 0))
				end
			end
		end
		-- no method written yet: go by the field being compared, as in b.email = :email
		local field = before:match("%.([%a_][%w_]*)%s*[=<>!]+%s*:[%w_]*$")
			or before:match("%.([%a_][%w_]*)%s+[Ll][Ii][Kk][Ee]%s+:[%w_]*$")
		if field then
			param(field)
		end
	elseif path then
		local query = text_of(node, 0) -- read now, the buffer may change while we wait
		return index(function(classes)
			local class = walk(classes, aliases_in(classes, query), path)
			for _, f in ipairs(fields_of(classes, class)) do
				add(f.name, FIELD, f.type)
			end
			done(items)
		end)
	elseif previous == "FROM" or previous == "UPDATE" or previous == "JOIN" then
		return index(function(classes)
			for name, class in pairs(classes) do
				if class.entity then
					add(name, CLASS)
				end
			end
			done(items)
		end)
	else
		for _, word in ipairs(KEYWORDS) do
			add(word, KEYWORD)
		end
	end
	done(items)
end

function source:get_completions(_, callback)
	local cancelled = false
	source.complete(function(items)
		if cancelled then
			return
		end
		callback({ items = items, is_incomplete_forward = false, is_incomplete_backward = false })
	end)
	return function()
		cancelled = true
	end
end

return source

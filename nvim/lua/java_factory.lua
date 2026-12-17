-- Blink hint for Java type completions: tell the user when a class cannot be
-- created with `new` and there is a static factory instead, e.g.
--   Logger ⚑ Logger.getLogger() · java.util.logging
-- and, in expression position (`var x = <here>`), offer a snippet item
-- `Logger.getLogger(${1:String})`.
-- Info per FQCN comes from `javap` on the jdtls classpath (falling back to
-- parsing the .java source for not-yet-compiled project classes), disk-cached
-- in stdpath('cache')/java_factory_hints.json.
local api = vim.api
local uv = vim.uv or vim.loop

local M = {}

local CACHE_FILE = vim.fn.stdpath('cache') .. '/java_factory_hints.json'
local MAX_LOOKUPS_PER_MENU = 25
local NEG_TTL_MS = 5 * 60 * 1000

local disk_cache = nil -- fqcn -> info
local save_timer = nil
local neg_cache = {} -- fqcn -> expiry ms (failures, session only)
local pending = {} -- fqcn -> true (queued or running)
local queue = {}
local running = 0
local cp_cache = {} -- root -> { at = ms, paths = {string} }
local javap_cmd = nil -- nil=unchecked, ''=missing, string=path
local last_ctx = nil
local last_fqcns = {} -- fqcn set from the latest menu transform
local refresh_dirty = false -- a hint-relevant lookup landed since last refresh
local last_transform_at = 0 -- uv.now() of the last menu transform (typing activity)
local last_fqcns_buf = nil
local hint_for -- forward decl, defined below
local reemit_timer = nil
local setup_done = false

local function load_disk()
  if disk_cache then return disk_cache end
  disk_cache = {}
  local f = io.open(CACHE_FILE, 'r')
  if f then
    local text = f:read('*a')
    f:close()
    local ok, decoded = pcall(vim.json.decode, text or '')
    if ok and type(decoded) == 'table' then disk_cache = decoded end
  end
  return disk_cache
end

local function save_disk()
  local cache = load_disk()
  vim.fn.mkdir(vim.fs.dirname(CACHE_FILE), 'p')
  local tmp = CACHE_FILE .. '.tmp'
  local f = io.open(tmp, 'w')
  if not f then return end
  f:write(vim.json.encode(cache))
  f:close()
  os.rename(tmp, CACHE_FILE)
end

local function schedule_save()
  if save_timer then save_timer:stop() end
  if not save_timer then save_timer = uv.new_timer() end
  save_timer:start(1000, 0, vim.schedule_wrap(save_disk))
end

local function simple_of(fqcn)
  return (fqcn:gsub('.*[.%$]', ''))
end

local function norm_type(t)
  if not t then return nil end
  t = t:gsub('%s+', '')
  -- strip generic arguments, nested <> included
  t = t:gsub('%b<>', '')
  t = t:gsub('%[%]$', ''):gsub('%.%.%.$', '')
  return (t:gsub('%$', '.'))
end

local function split_params(s)
  local params, depth, cur = {}, 0, {}
  for i = 1, #s do
    local c = s:sub(i, i)
    if c == '<' then depth = depth + 1 end
    if c == '>' then depth = depth - 1 end
    if c == ',' and depth <= 0 then
      params[#params + 1] = table.concat(cur)
      cur = {}
    else
      cur[#cur + 1] = c
    end
  end
  local last = table.concat(cur)
  if last:match('%S') then params[#params + 1] = last end
  if #params == 1 and params[1]:match('^%s*$') then params = {} end
  return params
end

local function placeholder_for(param)
  -- last whitespace-separated token, minus annotations/final/varargs markers
  local tok = param:match('(%S+)%s+$') or param
  if tok == 'final' or tok:match('^@') then tok = param:match('(%S+)%s+%S+%s*$') or 'arg' end
  local simple = simple_of((tok:gsub('<.*$', ''):gsub('[%[%]]+$', ''):gsub('%.%.%.$', '')))
  if #simple == 1 then return 'value' end -- T, E, K...
  return simple
end

local PREF = { 'getLogger', 'getInstance', 'get', 'of', 'valueOf', 'create', 'from', 'copyOf', 'build' }
local function factory_score(f)
  for i, name in ipairs(PREF) do
    if f.name == name then return i * 1000 + f.nargs end
  end
  if f.name:sub(1, 3) == 'get' then return 50000 + f.nargs end
  return 100000 + f.nargs
end

local MODIFIERS = {
  public = true, protected = true, private = true, static = true, final = true,
  abstract = true, synchronized = true, native = true, strictfp = true,
  transient = true, volatile = true, default = true, throws = true,
}

-- Parse one member line from javap/source. Returns kind, name, rettype, paramsstr.
local function parse_member(line)
  local open = line:find('(', 1, true)
  if not open then return nil end
  -- drop generics first: `Map<K, V> of` would otherwise split on the space
  local before = line:sub(1, open - 1):gsub('%b<>', '')
  -- member name = last token before '(' that is a plain identifier
  local name = before:match('([%w_%.%$]+)%s*$')
  if not name then return nil end
  local params = line:sub(open + 1):match('^([^)]*)%)') or ''
  local tokens = {}
  for tok in before:gmatch('%S+') do tokens[#tokens + 1] = tok end
  -- drop name token (or qualified ctor name) from the tail
  local rettype = nil
  if #tokens >= 2 then rettype = tokens[#tokens - 1] end
  local is_static = false
  for _, tok in ipairs(tokens) do
    if tok == 'static' then is_static = true end
  end
  return name, rettype, params, tokens, is_static
end

local function finish_info(info)
  -- dedupe factories by name (keep fewest params), rank, trim fields
  local by_name = {}
  for _, f in ipairs(info.factories) do
    local cur = by_name[f.name]
    if not cur or f.nargs < cur.nargs then by_name[f.name] = f end
  end
  local list = {}
  for _, f in pairs(by_name) do list[#list + 1] = f end
  table.sort(list, function(a, b)
    local sa, sb = factory_score(a), factory_score(b)
    if sa ~= sb then return sa < sb end
    return a.name < b.name
  end)
  info.factories = list
  return info
end

local function add_factory(info, name, params)
  local plist = split_params(params)
  local placeholders = {}
  for _, p in ipairs(plist) do placeholders[#placeholders + 1] = placeholder_for(p) end
  info.factories[#info.factories + 1] =
      { name = name, nargs = #plist, params = placeholders }
end

local function parse_javap(text, fqcn)
  local info = { pub = false, nonpriv = false, factories = {}, type = 'class' }
  local simple = simple_of(fqcn)
  local fqcn_norm = norm_type(fqcn)
  local saw_ctor, class_public = false, false
  for line in text:gmatch('[^\n]+') do
    local t = line:match('^%s*(.-)%s*$')
    if t:match('^Compiled from') then
      -- skip header separator handled below (class line has no leading spaces)
    elseif not line:match('^%s') and (t:find('%f[%w]class%s') or t:find('%f[%w]interface%s')
        or t:find('%f[%w]enum%s') or t:find('%f[%w]record%s')) then
      class_public = t:match('^public%s') ~= nil or t:find('%f[%w]public%s') ~= nil
      if t:find('%f[%w]interface%s') and not t:find('%f[%w]class%s') then
        info.type = 'interface'
      elseif t:find('extends%s+[%w_%.]*Enum[%s<%(]') or t:find('extends%s+Enum') then
        info.type = 'enum'
      elseif t:find('extends%s+[%w_%.]*Record[%s<%(]') then
        info.type = 'record'
      elseif t:find('%f[%w]abstract%s') then
        info.type = 'abstract'
      end
    elseif t ~= '' and t:sub(1, 1) ~= '}' then
      local name, rettype, params, tokens, is_static = parse_member(t)
      if name then
        local name_simple = simple_of(norm_type(name) or name)
        local ret_norm = norm_type(rettype)
        local first = tokens[1]
        if name_simple == simple and (rettype == nil or MODIFIERS[rettype]) then
          saw_ctor = true
          if first == 'public' then info.pub = true end
          if first ~= 'private' then info.nonpriv = true end
        elseif is_static and first == 'public' and ret_norm
            and (ret_norm == fqcn_norm or simple_of(ret_norm) == simple) then
          add_factory(info, name_simple, params)
        end
      end
    end
  end
  if not saw_ctor and info.type == 'class' then
    -- implicit default constructor takes the class's visibility
    if class_public then info.pub = true end
    info.nonpriv = true
  end
  return finish_info(info)
end

local function parse_source(text, fqcn)
  local info = { pub = false, nonpriv = false, factories = {}, type = 'class' }
  local simple = simple_of(fqcn)
  local saw_ctor, class_public = false, false
  for _, raw in ipairs(vim.split(text, '\n')) do
    local t = raw:match('^%s*(.-)%s*$') or ''
    -- strip leading annotations so `public Foo(` parsing sees modifiers first
    t = t:gsub('^@%S+%s*', '')
    if t:match('^class%s') or t:match('^public%s+.*class%s') or t:match('[%w]+%s+class%s+' .. simple) then
      class_public = t:find('%f[%w]public%s') ~= nil
    elseif t:match('%f[%w]interface%s+' .. simple) then
      info.type = 'interface'
      class_public = t:find('%f[%w]public%s') ~= nil
    elseif t:match('%f[%w]enum%s+' .. simple) then
      info.type = 'enum'
    elseif t:match('%f[%w]record%s+' .. simple) then
      info.type = 'record'
    elseif t ~= '' and not t:match('^//') and not t:match('^%*') then
      local name, rettype, params, tokens, is_static = parse_member(t)
      if name and t:find('(', 1, true) and not t:find('=', 1, true) then
        local ret_norm = norm_type(rettype)
        if simple_of(name) == simple and (rettype == nil or MODIFIERS[rettype]) then
          saw_ctor = true
          if tokens[1] == 'public' then info.pub = true end
          if tokens[1] ~= 'private' then info.nonpriv = true end
        elseif is_static and tokens[1] == 'public' and ret_norm
            and (ret_norm == norm_type(fqcn) or (ret_norm and simple_of(ret_norm) == simple)) then
          add_factory(info, simple_of(name), params)
        end
      end
    end
  end
  if not saw_ctor and info.type == 'class' then
    if class_public then info.pub = true end
    info.nonpriv = true
  end
  return finish_info(info)
end

-- jdtls classpath for a buffer, cached per root.
local function project_root(bufnr)
  local name = api.nvim_buf_get_name(bufnr)
  local dir = name ~= '' and vim.fs.dirname(name) or vim.fn.getcwd()
  return vim.fs.root(dir, {
    'mvnw', 'pom.xml', 'gradlew', 'build.gradle', 'build.gradle.kts',
    'settings.gradle', 'settings.gradle.kts', '.git',
  }) or dir
end

-- 'test' scope already includes main and runtime, so one request is enough.
local function fetch_classpath(bufnr, cb)
  local root = project_root(bufnr)
  local hit = cp_cache[root]
  if hit and uv.now() - hit.at < 120000 then return cb(hit.paths) end
  local name = api.nvim_buf_get_name(bufnr)
  local client = vim.lsp.get_clients({ bufnr = bufnr, name = 'jdtls' })[1]
  -- don't cache the empty result: jdtls may attach a moment later
  if not client or not client.initialized or name == '' then return cb({}) end

  local finished = false
  local function finish(result)
    if finished then return end
    finished = true
    local paths = {}
    if type(result) == 'table' then
      vim.list_extend(paths, result.classpaths or {})
      vim.list_extend(paths, result.modulepaths or {})
      cp_cache[root] = { at = uv.now(), paths = paths }
    end
    cb(paths)
  end
  local sent = client:request('workspace/executeCommand', {
    command = 'java.project.getClasspaths',
    arguments = { vim.uri_from_fname(name), vim.json.encode({ scope = 'test' }) },
  }, function(_, result)
    vim.schedule(function() finish(result) end)
  end, bufnr)
  if not sent then return finish(nil) end
  vim.defer_fn(function() finish(nil) end, 5000) -- never stall the queue
end

-- The package says where the file is, so no recursive tree walk is needed.
local function from_source(fqcn, bufnr)
  local rel = fqcn:gsub('%.', '/') .. '.java'
  local root = project_root(bufnr)
  local dirs = { root .. '/src/main/java', root .. '/src/test/java', root .. '/src' }
  local own = api.nvim_buf_get_name(bufnr):match('^(.*/src/[%w_]+/java)/')
  if own then table.insert(dirs, 1, own) end
  for _, dir in ipairs(dirs) do
    local f = io.open(dir .. '/' .. rel, 'r')
    if f then
      local text = f:read('*a') or ''
      f:close()
      return parse_source(text, fqcn)
    end
  end
end

-- Split multi-class javap output into one chunk per class, keyed by dotted name.
local function split_javap(text)
  local out, chunk, name = {}, {}, nil
  for line in text:gmatch('[^\r\n]+') do
    chunk[#chunk + 1] = line
    if not name and line:match('^%S') and line:match('{%s*$') then
      local decl = line:gsub('%b<>', '')
      name = decl:match('class%s+([%w_%.%$]+)') or decl:match('interface%s+([%w_%.%$]+)')
    elseif line == '}' then
      if name then out[name:gsub('%$', '.')] = table.concat(chunk, '\n') end
      chunk, name = {}, nil
    end
  end
  return out
end

-- One JVM for many classes. javap resolves nested names (a.Outer.Inner) itself.
local function lookup_batch(fqcns, bufnr, cb)
  if javap_cmd == nil then javap_cmd = vim.fn.exepath('javap') end
  fetch_classpath(bufnr, function(paths)
    local function finish(stdout)
      local found, results = split_javap(stdout or ''), {}
      local valid = api.nvim_buf_is_valid(bufnr)
      for _, fqcn in ipairs(fqcns) do
        if found[fqcn] then
          results[fqcn] = parse_javap(found[fqcn], fqcn)
        elseif valid then
          results[fqcn] = from_source(fqcn, bufnr)
        end
      end
      cb(results)
    end
    if javap_cmd == '' then return finish() end
    local cmd = { javap_cmd, '-J-XX:TieredStopAtLevel=1', '-J-XX:+UseSerialGC', '-p' }
    if #paths > 0 then
      cmd[#cmd + 1] = '-classpath'
      cmd[#cmd + 1] = table.concat(paths, ':')
    end
    vim.list_extend(cmd, fqcns)
    -- exit code is 1 if any one class is missing, so parse stdout regardless
    local ok = pcall(vim.system, cmd, { text = true, timeout = 8000 },
      vim.schedule_wrap(function(res) finish(res.stdout) end))
    if not ok then finish() end
  end)
end

-- used by :JavaFactoryInfo
local function lookup(fqcn, bufnr, done)
  lookup_batch({ fqcn }, bufnr, function(results) done(results[fqcn]) end)
end

local function pump()
  while #queue > 0 and not api.nvim_buf_is_valid(queue[#queue].bufnr) do
    pending[table.remove(queue).fqcn] = nil
  end
  if running > 0 or #queue == 0 then return end
  running = 1
  local bufnr, batch = queue[#queue].bufnr, {}
  -- newest first: those are most likely still on screen
  while #queue > 0 and #batch < MAX_LOOKUPS_PER_MENU and queue[#queue].bufnr == bufnr do
    batch[#batch + 1] = table.remove(queue).fqcn
  end
  lookup_batch(batch, bufnr, function(results)
    running = 0
    for _, fqcn in ipairs(batch) do
      pending[fqcn] = nil
      local info = results[fqcn]
      if info then
        load_disk()[fqcn] = info
        neg_cache[fqcn] = nil
        if last_fqcns[fqcn] and hint_for(info, fqcn, nil) then refresh_dirty = true end
      else
        neg_cache[fqcn] = uv.now() + NEG_TTL_MS
      end
    end
    schedule_save()
    M._schedule_reemit()
    pump()
  end)
end

local function enqueue(fqcn, bufnr)
  if load_disk()[fqcn] or pending[fqcn] then return false end
  local neg = neg_cache[fqcn]
  if neg and uv.now() < neg then return false end
  pending[fqcn] = true
  queue[#queue + 1] = { fqcn = fqcn, bufnr = bufnr }
  -- run after the current menu transform, so all its classes share one JVM
  vim.schedule(pump)
  return true
end

-- Once lookups land, refresh the still-open menu with a fresh completion
-- request (now cache-warm, so decoration is synchronous). Deliberately NOT
-- emit_completions(): re-emitting blink-internal items re-runs
-- transform_items (hint would stack) and mangles the item list.
-- Timing: wait for a quiet moment (no menu transform for 350ms, i.e. the
-- user paused typing) instead of comparing cursor positions -- comparing
-- positions aborted the refresh whenever the user typed one more character
-- during the debounce, and the dirty flag was lost with it. The reopened
-- request always targets the *current* position, so no position check is
-- needed. Refresh only if a visible item actually lacks a hint we now have.
function M._schedule_reemit()
  if not refresh_dirty then return end
  if reemit_timer then reemit_timer:stop() end
  if not reemit_timer then reemit_timer = uv.new_timer() end
  reemit_timer:start(350, 0, vim.schedule_wrap(function()
    if not refresh_dirty then return end
    if uv.now() - last_transform_at < 350 then
      return M._schedule_reemit() -- still typing; retry after a quiet gap
    end
    local ctx = last_ctx
    if not ctx or not api.nvim_buf_is_valid(ctx.bufnr)
        or api.nvim_get_current_buf() ~= ctx.bufnr
        or vim.bo[ctx.bufnr].filetype ~= 'java'
        or api.nvim_get_mode().mode:sub(1, 1) ~= 'i' then
      refresh_dirty = false -- next menu open decorates synchronously anyway
      return
    end
    local ok, list = pcall(require, 'blink.cmp.completion.list')
    if not ok or not list.items or #list.items == 0 then
      refresh_dirty = false
      return
    end
    local needs = false
    for _, it in ipairs(list.items) do
      local kind = it.kind
      if (kind == 7 or kind == 8 or kind == 'Class' or kind == 'Interface')
          and type(it.detail) == 'string' then
        local fqcn = it.detail:match('^([%w_%.%$]+)')
        local desc = it.labelDetails and it.labelDetails.description or ''
        if fqcn and not desc:find('^[⚑⚠]') then
          local info = load_disk()[fqcn]
          if info and hint_for(info, fqcn, nil) then needs = true; break end
        end
      end
    end
    if not needs then
      refresh_dirty = false
      return
    end
    refresh_dirty = false
    local ok_cmp, cmp = pcall(require, 'blink.cmp')
    if not ok_cmp then return end
    -- show() alone is a no-op while the menu is open; cycle it so a fresh
    -- request runs transform_items against the now-warm cache.
    cmp.hide()
    vim.defer_fn(function()
      if api.nvim_get_current_buf() ~= ctx.bufnr then return end
      if api.nvim_get_mode().mode:sub(1, 1) ~= 'i' then return end
      cmp.show()
    end, 60)
  end))
end

local function buffer_package(bufnr)
  local lines = api.nvim_buf_get_lines(bufnr, 0, math.min(60, api.nvim_buf_line_count(bufnr)), false)
  for _, l in ipairs(lines) do
    local pkg = l:match('^%s*package%s+([%w_%.]+)%s*;')
    if pkg then return pkg end
  end
  return nil
end

hint_for = function(info, fqcn, buf_pkg)
  if not info or info.type == 'enum' then return nil, nil end
  local simple = simple_of(fqcn)
  local last_dot = fqcn:match('^(.*)[.%$][^.%$]+$')
  local same_pkg = buf_pkg ~= nil and last_dot == buf_pkg
  local accessible = info.pub or (same_pkg and info.nonpriv)
  -- A factory is worth surfacing even when a public ctor exists
  -- (UUID.randomUUID(), String.valueOf()): the hint is informational,
  -- the synthetic snippet only appears in expression position.
  if info.factories and #info.factories > 0 then
    local best = info.factories[1]
    local extra = #info.factories > 1 and (' +' .. (#info.factories - 1)) or ''
    return ('⚑ %s.%s()' .. extra):format(simple, best.name), best
  end
  if accessible or info.type == 'interface' or info.type == 'abstract' then return nil, nil end
  return '⚠ no public ctor', nil
end

-- Only offer the snippet where an expression is expected: after =, (, comma,
-- `return`, or at a fresh position. Not after `new`, in imports/declarations.
local function expression_position(ctx)
  local line = ctx.line or ''
  local col = ctx.cursor and ctx.cursor[2] or 0
  local before = line:sub(1, col):gsub('[%w_]*$', '')
  if before:match('[=(:,]%s*$') then return true end
  if before:match('%f[%w]return%s+$') then return true end
  if before:match('^%s*$') then return true end
  return false
end

local function snippet_for(simple, factory)
  local params = {}
  for i, p in ipairs(factory.params or {}) do
    params[#params + 1] = ('${%d:%s}'):format(i, p)
  end
  return ('%s.%s(%s)'):format(simple, factory.name, table.concat(params, ', '))
end

function M._decorate(ctx, items)
  local bufnr = ctx.bufnr or api.nvim_get_current_buf()
  if not api.nvim_buf_is_valid(bufnr) or vim.bo[bufnr].filetype ~= 'java' then return items end
  local buf_pkg = nil
  local expr_pos = expression_position(ctx)
  local lookups = 0
  local out = {}
  local present = {} -- labels already in the list (synthetic dup guard)
  for _, it in ipairs(items) do present[it.label] = true end
  -- accumulate FQCNs across menus of this buffer (don't reset per menu:
  -- a lookup enqueued by an earlier, broader menu must still mark dirty
  -- when it lands after the user narrowed the menu by typing more)
  if last_fqcns_buf ~= bufnr then
    last_fqcns = {}
    last_fqcns_buf = bufnr
  end
  for _, item in ipairs(items) do
    out[#out + 1] = item
    local kind = item.kind
    local is_type = kind == 7 or kind == 8 or kind == 'Class' or kind == 'Interface'
    local fqcn = type(item.detail) == 'string' and item.detail:match('^([%w_%.%$]+)') or nil
    if is_type and fqcn and fqcn:find('%.') then last_fqcns[fqcn] = true end
    if is_type and fqcn and fqcn:find('%.') and not item._factory_item then
      local info = load_disk()[fqcn]
      if info then
        if buf_pkg == nil then buf_pkg = buffer_package(bufnr) or '' end
        local hint, best = hint_for(info, fqcn, buf_pkg)
        local pkg = item.labelDetails and item.labelDetails.description or ''
        -- idempotent: never stack a hint onto an already-hinted description
        if hint and not pkg:find('^[⚑⚠]') then
          item._factory_hint = true
          item.labelDetails = { description = pkg ~= '' and (hint .. ' · ' .. pkg) or hint }
          if best and expr_pos and ctx.bounds and not present[('%s.%s()'):format(item.label or '', best.name)] then
            local simple = item.label or simple_of(fqcn)
            local text = snippet_for(simple, best)
            local row = ctx.cursor[1] - 1
            local start_col = ctx.bounds.start_col - 1
            local synth = {
              label = ('%s.%s()'):format(simple, best.name),
              detail = 'static factory → ' .. fqcn,
              kind = 3, -- Function
              filterText = simple,
              sortText = (item.sortText or '') .. '~factory',
              textEdit = {
                newText = text,
                range = {
                  start = { line = row, character = start_col },
                  ['end'] = { line = row, character = ctx.cursor[2] },
                },
              },
              insertText = text,
              insertTextFormat = 2, -- Snippet
              labelDetails = { description = 'factory' },
              source_id = 'lsp',
              source_name = 'LSP',
              -- blink-internal fields the accept path relies on
              cursor_column = ctx.cursor[2],
              client_id = item.client_id,
              _factory_item = true,
            }
            if item.additionalTextEdits then
              synth.additionalTextEdits = vim.deepcopy(item.additionalTextEdits)
            end
            out[#out + 1] = synth
          end
        end
      elseif lookups < MAX_LOOKUPS_PER_MENU then
        if enqueue(fqcn, bufnr) then lookups = lookups + 1 end
      end
    end
  end
  return out
end

-- blink LSP transform_items hook (ctx, items) -> items
function M.transform(ctx, items)
  if not ctx or not ctx.bufnr or vim.bo[ctx.bufnr].filetype ~= 'java' then return items end
  last_ctx = ctx
  last_transform_at = uv.now()
  return M._decorate(ctx, items)
end

function M.setup()
  if setup_done then return end
  setup_done = true
  vim.api.nvim_create_user_command('JavaFactoryInfo', function(opts)
    local fqcn = opts.args ~= '' and opts.args or vim.fn.expand('<cword>')
    if not fqcn:find('[%.%$]') then
      vim.notify('JavaFactoryInfo: give an FQCN, e.g. :JavaFactoryInfo java.util.logging.Logger', vim.log.levels.WARN)
      return
    end
    local info = load_disk()[fqcn]
    if info then
      vim.notify(('%s: type=%s public_ctor=%s factories=%s'):format(fqcn, info.type,
        tostring(info.pub), #info.factories > 0 and table.concat(vim.tbl_map(function(f) return f.name end, info.factories), ', ') or 'none'))
      return
    end
    vim.notify('Looking up ' .. fqcn .. ' …')
    lookup(fqcn, api.nvim_get_current_buf(), vim.schedule_wrap(function(res)
      if res then
        load_disk()[fqcn] = res
        neg_cache[fqcn] = nil
        schedule_save()
        vim.notify(('%s: type=%s public_ctor=%s factories=%s'):format(fqcn, res.type, tostring(res.pub),
          #res.factories > 0 and table.concat(vim.tbl_map(function(f) return f.name end, res.factories), ', ') or 'none'))
      else
        vim.notify('JavaFactoryInfo: could not resolve ' .. fqcn, vim.log.levels.WARN)
      end
    end))
  end, { nargs = '?', desc = 'Show constructor/factory info for a Java class' })
  vim.api.nvim_create_user_command('JavaFactoryClearCache', function()
    disk_cache = {}
    neg_cache = {}
    local f = io.open(CACHE_FILE, 'w')
    if f then f:close() end
    vim.notify('JavaFactory: cache cleared')
  end, { desc = 'Clear Java factory hint cache' })
end

-- exposed for tests
M._parse_javap = parse_javap
M._parse_source = parse_source
M._cache = load_disk

return M

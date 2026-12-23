local utils = require("spring-tools.utils")
local jp = require("spring-tools.java_parser")

local M = {}

-- "Hidden behavior" annotations: they change runtime behavior invisibly at the call site.
M.annotations = {
  Transactional = { kind = "transaction", label = "Transactional (all-or-nothing DB work)" },
  Cacheable = { kind = "cache", label = "Cacheable (memoized result)" },
  CachePut = { kind = "cache", label = "CachePut (refresh cache entry)" },
  CacheEvict = { kind = "cache", label = "CacheEvict (invalidate cache entry)" },
  Async = { kind = "async", label = "Async (runs on another thread)" },
  Retryable = { kind = "retry", label = "Retryable (retried on failure)" },
  CircuitBreaker = { kind = "resilience", label = "CircuitBreaker" },
  RateLimiter = { kind = "resilience", label = "RateLimiter" },
  Timed = { kind = "metrics", label = "Timed (measured)" },
  PreAuthorize = { kind = "security", label = "PreAuthorize (security check)" },
  PostAuthorize = { kind = "security", label = "PostAuthorize (security check)" },
  Secured = { kind = "security", label = "Secured (security check)" },
  RolesAllowed = { kind = "security", label = "RolesAllowed (security check)" },
  Synchronized = { kind = "concurrency", label = "Synchronized (lock)" },
  Lock = { kind = "concurrency", label = "Lock" },
  Valid = { kind = "validation", label = "Valid (bean validation)" },
  Validated = { kind = "validation", label = "Validated (bean validation)" },
}

M.items = {}

local function cache_valid(cached, root)
  if not cached or not cached.mtimes then return false end
  for file, mtime in pairs(cached.mtimes) do
    if utils.file_modified_since(file, mtime) then return false end
  end
  -- also notice new/deleted files (mtime check alone misses them)
  if root then
    local current = utils.find_java_files(root)
    local n = 0
    for _ in pairs(cached.mtimes) do n = n + 1 end
    if n ~= #current then return false end
    for _, f in ipairs(current) do
      if cached.mtimes[f] == nil then return false end
    end
  end
  return true
end

function M.build_index(root)
  root = root or utils.find_project_root(vim.fn.getcwd())
  M.items = {}
  if not root then return M.items end
  local cache_key = "aspects_index_v1:" .. root
  local cached = utils.cache.data and utils.cache.data[cache_key]
  if cached and cache_valid(cached, root) then
    M.items = cached.items or {}
    return M.items
  end
  local mtimes = {}
  for _, file in ipairs(utils.find_java_files(root)) do
    mtimes[file] = vim.fn.getftime(file)
    local parsed = jp.parse_file_cached(file)
    if parsed then
      local function collect(ann_list, owner_name, owner_line, target_kind)
        for _, ann in ipairs(ann_list or {}) do
          local spec = M.annotations[ann.name]
          if spec then
            M.items[#M.items + 1] = {
              kind = spec.kind,
              annotation = ann.name,
              label = spec.label,
              name = owner_name,
              target_kind = target_kind, -- "class" | "method"
              type_name = owner_name,
              annotation_text = ann.text,
              file = file,
              line = owner_line,
            }
          end
        end
      end
      for _, t in ipairs(jp.collect_types(parsed)) do
        collect(t.annotations, t.name, t.line, "class")
      end
      for _, m in ipairs(jp.collect_methods(parsed)) do
        collect(m.annotations, m.name, m.line, "method")
        -- annotate with parent type for display
        local it = M.items[#M.items]
        if it and m.parent_name then it.type_name = m.parent_name; it.name = m.parent_name .. "." .. m.name end
      end
      -- shared parse: cache owns cleanup (indexer)
    end
  end
  table.sort(M.items, function(a, b)
    if a.kind ~= b.kind then return a.kind < b.kind end
    if a.annotation ~= b.annotation then return a.annotation < b.annotation end
    return (a.name or "") < (b.name or "")
  end)
  if not utils.cache.data then utils.cache.data = {} end
  utils.cache.data[cache_key] = { items = M.items, mtimes = mtimes }
  utils.mark_dirty(); utils.save_cache()
  return M.items
end

function M.pick()
  local items = M.build_index()
  if #items == 0 then utils.notify("No @Transactional/@Cacheable/@Async/... annotations found", vim.log.levels.INFO); return end
  utils.pick(items, {
    prompt_title = " Hidden Behavior (" .. #items .. ") ",
    entry_maker = function(it)
      return {
        value = it,
        display = ("%-14s @%-14s %s.%s"):format(it.kind, it.annotation, it.type_name or "?", it.target_kind == "method" and (it.name:match("%.(%w+)$") or it.name) or it.name),
        ordinal = it.annotation .. " " .. (it.name or ""),
      }
    end,
  }, function(it)
    require("spring-tools.ui.sidebar").open_in_main(it.file, it.line)
  end)
end

return M

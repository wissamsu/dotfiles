local utils = require("spring-tools.utils")

local M = {}

--- Build a neotest-java adapter configured for spring-tools projects.
--- When the user's config.test.java-coverage module is present, the adapter
--- is wrapped with it so neotest runs are JaCoCo-instrumented and coverage
--- signs load automatically in nvim-coverage.
---@param opts table|nil neotest-java options (e.g. { jvm_args = { ... } })
---@return table|nil adapter
function M.adapter(opts)
  local ok, factory = pcall(require, "neotest-java")
  if not ok then
    utils.notify("spring-tools: neotest-java is not available", vim.log.levels.WARN)
    return nil
  end
  local adapter = factory(opts or {})
  local ok_cov, jc = pcall(require, "config.test.java-coverage")
  if ok_cov and jc and jc.setup then
    pcall(jc.setup, adapter)
  end
  M._mirror_results(adapter)
  return adapter
end

--- Mirror neotest results into spring-tools' own test state so the
--- spring-tools Tests view shows pass/fail icons after neotest runs.
function M._mirror_results(adapter)
  if adapter._spring_tools_mirrored then return end
  adapter._spring_tools_mirrored = true
  local original_results = adapter.results
  adapter.results = function(spec, result, tree)
    local results = original_results(spec, result, tree)
    pcall(function()
      local tests_mod = require("spring-tools.tests")
      local passed, failed = 0, 0
      for id, res in pairs(result or {}) do
        local status = res.status
        if status == "passed" then passed = passed + 1
        elseif status == "failed" then failed = failed + 1 end
        -- neotest ids look like "path::Class::method" or contain the class/method names
        local class = tostring(id):match("::(%w+)::") or tostring(id):match("(%w+Test)")
        local method = tostring(id):match("::(%w+)$")
        if class and method then
          tests_mod.method_results = tests_mod.method_results or {}
          tests_mod.method_results[class] = tests_mod.method_results[class] or {}
          tests_mod.method_results[class][method] = status == "failed" and "failed" or (status == "passed" and "passed" or tests_mod.method_results[class][method])
        end
      end
      tests_mod.results = { passed = passed, failed = failed, skipped = 0, tests = {}, duration = 0, stack_traces = {} }
      pcall(function() tests_mod.place_status_signs() end)
      local sidebar = require("spring-tools.ui.sidebar")
      if sidebar.win and vim.api.nvim_win_is_valid(sidebar.win) then sidebar.refresh() end
    end)
    return results
  end
end

--- Register the adapter with neotest.
---@param opts table|nil { adapter_opts = {...}, adapters = { extra... } }
---@return boolean
function M.setup(opts)
  opts = opts or {}
  local adapter = M.adapter(opts.adapter_opts or (opts.jvm_args and opts or {}))
  if not adapter then return false end
  local adapters = { adapter }
  for _, extra in ipairs(opts.adapters or {}) do
    adapters[#adapters + 1] = extra
  end
  local ok, neotest = pcall(require, "neotest")
  if not ok then
    utils.notify("spring-tools: neotest is not available", vim.log.levels.WARN)
    return false
  end
  neotest.setup({ adapters = adapters })
  return true
end

return M

local ok_telescope, telescope = pcall(require, "telescope")
if not ok_telescope then
  return nil
end

local M = {}

local function make_picker(title, entries, opts)
  opts = opts or {}
  local pickers = require("telescope.pickers")
  local finders = require("telescope.finders")
  local conf = require("telescope.config").values
  local actions = require("telescope.actions")
  local action_state = require("telescope.actions.state")
  pickers.new(opts, {
    prompt_title = title .. " (" .. #entries .. " results)",
    finder = finders.new_table({
      results = entries,
      entry_maker = function(e)
        return {
          value = e,
          display = e.display or e.label,
          ordinal = (e.label or "") .. " " .. (e.detail or ""),
        }
      end,
    }),
    sorter = conf.generic_sorter({}),
    attach_mappings = function(prompt_bufnr, _)
      actions.select_default:replace(function()
        local selection = action_state.get_selected_entry()
        actions.close(prompt_bufnr)
        if selection then
          local e = selection.value
          if e.file then
            vim.schedule(function()
              require("spring-tools.ui.sidebar").open_in_main(e.file, e.line)
            end)
          else
            require("spring-tools.utils").notify("No file location for " .. (e.label or ""), vim.log.levels.WARN)
          end
        end
      end)
      return true
    end,
  }):find()
end

local function filtered(types)
  local entries = require("spring-tools.search").collect()
  local out = {}
  for _, e in ipairs(entries) do
    if vim.tbl_contains(types, e.type) then out[#out + 1] = e end
  end
  return out
end

function M.search(opts) make_picker("Spring Search", require("spring-tools.search").collect(), opts) end
function M.endpoints(opts) make_picker("Spring Endpoints", filtered({ "endpoint" }), opts) end
function M.beans(opts) make_picker("Spring Beans", filtered({ "bean", "bean_method" }), opts) end
function M.tests(opts) make_picker("Spring Tests", filtered({ "test_class", "test_method" }), opts) end
function M.config(opts) make_picker("Spring Config", filtered({ "config", "metadata" }), opts) end
function M.events(opts) make_picker("Spring Events", filtered({ "event" }), opts) end

return telescope.register_extension({
  setup = function(ext_config, config) end,
  exports = {
    search = M.search,
    endpoints = M.endpoints,
    beans = M.beans,
    tests = M.tests,
    config = M.config,
    events = M.events,
  },
})

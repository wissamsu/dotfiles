local utils = require("spring-tools.utils")
local ports = require("spring-tools.ports")

local M = {}

function M.current(root)
  return ports.get_active_profile(root)
end

function M.pick()
  local root = utils.find_project_root(vim.fn.getcwd())
  if not root then
    utils.notify("No Spring project found", vim.log.levels.WARN)
    return
  end
  local profiles = ports.list_profiles(root)
  local current = ports.get_active_profile(root)
  local items = {}
  for _, profile in ipairs(profiles) do
    items[#items + 1] = {
      profile = profile,
      label = profile == current and (profile .. "  (active)") or profile,
    }
  end
  utils.pick(items, {
    prompt_title = " Spring Profiles ",
    entry_maker = function(item)
      return { value = item, display = item.label, ordinal = item.profile }
    end,
  }, function(item)
    local profile = item.profile
    local actions = {
      { label = "Set active profile (used for next run)", fn = function()
        ports.set_active_profile(root, profile)
        utils.notify("Active profile: " .. profile)
      end },
      { label = "Copy environment variable", fn = function()
        local value = profile == "default" and "" or profile
        vim.fn.setreg("+", "export SPRING_PROFILES_ACTIVE=" .. value)
        utils.notify("Copied: export SPRING_PROFILES_ACTIVE=" .. value)
      end },
    }
    local file = ports.profile_file(root, profile)
    if file then
      actions[#actions + 1] = { label = "Open profile config", fn = function()
        vim.cmd("edit " .. vim.fn.fnameescape(file))
      end }
    end
    if current ~= "default" then
      actions[#actions + 1] = { label = "Clear profile override", fn = function()
        ports.set_active_profile(root, "default")
        utils.notify("Profile override cleared")
      end }
    end
    utils.pick(actions, { prompt_title = "Profile: " .. profile }, function(action)
      if action then action.fn() end
    end)
  end)
end

return M

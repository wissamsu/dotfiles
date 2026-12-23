-- Lazy startup (#3): setup() registers only lightweight stub commands.
-- The heavy module graph (commands/sidebar/output/java_parser + its
-- Tree-sitter queries) is required on FIRST use of any Spring* command,
-- keymap, or require("spring-tools").open(). Stubs re-dispatch to the
-- real command after loading it (real commands replace the stubs).
local config = require("spring-tools.config")
local utils = require("spring-tools.utils")

local M = {}

M._real_loaded = false

-- name -> nargs (0 = no args, "?" = optional arg, 1 = one arg)
local COMMANDS = {
  { "SpringBoot", 0 }, { "SpringBeans", 0 }, { "SpringEndpoints", 0 },
  { "SpringTest", 0 }, { "SpringConfig", 0 }, { "SpringTools", 0 },
  { "SpringRefresh", 0 }, { "SpringClearCache", 0 },
  { "SpringTestClass", 0 }, { "SpringTestMethod", 0 },
  { "SpringConfigSearch", 1 }, { "SpringConfigDiff", 0 },
  { "SpringSearch", 0 }, { "SpringCommands", 0 }, { "SpringEvents", 0 },
  { "SpringFavorites", 0 }, { "SpringRecent", 0 }, { "SpringRequests", 0 },
  { "SpringProfiles", 0 }, { "SpringConfigMetadata", 0 },
  { "SpringBeanCycles", 0 }, { "SpringUnusedBeans", 0 },
  { "SpringLiveSync", 0 }, { "SpringGrpcReflect", 0 },
  { "SpringGraphqlIntrospect", 0 }, { "SpringRuntimeHealth", 0 },
  { "SpringOpenApi", "?" }, { "SpringScaffold", "?" },
  { "SpringRerunFailed", 0 }, { "SpringCoverage", 0 }, { "SpringCoverageLoad", 0 },
  { "SpringActuator", 0 }, { "SpringActuatorRefresh", 0 }, { "SpringActuatorProfile", "?" },
  { "SpringEureka", "?" }, { "SpringEurekaRefresh", 0 }, { "SpringStartAll", 0 },
  { "SpringDebug", 0 }, { "SpringDebugTest", 0 }, { "SpringDebugTestMethod", 0 },
  { "SpringDebugAttach", 0 }, { "SpringDebugFlags", 0 }, { "SpringDoctor", 0 },
  { "SpringConfigEffective", "?" }, { "SpringConfigUsages", "?" },
  { "SpringDependencies", 0 }, { "SpringDependencyTree", 0 },
  { "SpringOutdated", 0 }, { "SpringUnusedDeps", 0 },
  { "SpringEntities", 0 }, { "SpringData", 0 },
  { "SpringRedis", 0 }, { "SpringRedisPing", 0 }, { "SpringRedisInfo", 0 },
  { "SpringRedisKeys", "?" }, { "SpringRedisGet", "?" },
  { "SpringOpenApiEndpoints", 0 }, { "SpringOpenApiDrift", 0 }, { "SpringOpenApiImport", 0 },
  { "SpringBeanGraph", "?" }, { "SpringAspects", 0 },
  { "SpringTestTag", "?" }, { "SpringTestFlaky", 0 }, { "SpringTestSlow", 0 },
  { "SpringRequestHistory", 0 }, { "SpringGraphqlInvoke", "?" },
  { "SpringGrpcInvoke", 1 }, { "SpringWebSocket", "?" },
  { "SpringKeycloakToken", "?" }, { "SpringKeycloakStatus", 0 }, { "SpringKeycloakClear", 0 },
  { "SpringSecurityMap", 0 }, { "SpringSchemaDrift", 0 }, { "SpringGatewayTrace", "?" },
  { "SpringKafkaLag", "?" }, { "SpringKafkaDrift", 0 }, { "SpringKafkaGroups", 0 },
  { "SpringWarmIndex", 0 },
  { "SpringScaffoldFeature", "?" }, { "SpringScaffoldTest", 0 },
}

function M._ensure_real()
  if M._real_loaded then return end
  local commands = require("spring-tools.commands")
  require("spring-tools.ui.components").setup_highlights()
  commands.setup()
  commands.setup_keymaps()
  commands.setup_autocommands()
  M._real_loaded = true
end

function M.setup(opts)
  config.setup(opts)
  utils.load_cache()
  if M._real_loaded then return end
  for _, c in ipairs(COMMANDS) do
    local name, nargs = c[1], c[2]
    if vim.fn.exists(":" .. name) == 0 then
      vim.api.nvim_create_user_command(name, function(o)
        M._ensure_real()
        local cmdline = name .. (o.args and o.args ~= "" and (" " .. o.args) or "")
        local ok, err = pcall(vim.cmd, cmdline)
        if not ok then
          utils.notify("Failed to run " .. cmdline .. ": " .. tostring(err), vim.log.levels.ERROR)
        end
      end, { nargs = nargs, desc = "Spring Tools (lazy-loaded)" })
    end
  end
end

function M.get_config()
  return config.options
end

function M.open()
  M._ensure_real()
  require("spring-tools.commands").open_sidebar("dashboard")
end

function M.flush_cache()
  utils.flush_cache()
end

M.version = "0.5.0"

return M

local M = {}

M.defaults = {
  java_command = "java",
  terminal = "float",
  cache_dir = vim.fn.stdpath("cache") .. "/spring-tools",
  icons = {
    running = "\u{f144}",
    stopped = "\u{f04d}",
    failed = "\u{f071}",
    active = "\u{f00c}",
  },
  sidebar = {
    position = "left",
    width = 48,
    keymaps = {
      move_down = "j",
      move_up = "k",
      move_down_alt = "<Down>",
      move_up_alt = "<Up>",
      activate = "<CR>",
      close = "q",
      refresh = "R",
      remove = "d",
      switch_dashboard = "1",
      switch_beans = "2",
      switch_endpoints = "3",
      switch_tests = "4",
      switch_config = "5",
      switch_events = "6",
      switch_actuator = "7",
      switch_data = "8",
      switch_eureka = "9",
      tab_next = "l",
      tab_prev = "h",
      show_help = "?",
      search = "/",
      preview = "p",
      toggle_output = "o",
      collapse_fold = "c",
      expand_fold = "O",
      jump_fold_prev = "<",
      jump_fold_next = ">",
      collapse_all = "C",
      expand_all = "E",
    },
  },
  endpoints = {
    grpc_port = "9090",
    graphql_path = "/graphql",
  },
  actuator = {
    base_url = nil,        -- e.g. "http://localhost:8080" or a remote https URL
    profiles = {},         -- { staging = "https://staging.example.com", prod = "https://..." }
    timeout = 10,          -- seconds
    poll_seconds = 2,      -- auto-refresh while the Actuator tab is visible (0 = off)
    auth_profile = nil,    -- http_client.auth_profiles name sent as Authorization (e.g. "dev")
  },
  eureka = {
    url = nil,             -- Eureka server base, e.g. "http://localhost:8761/eureka" (nil = from application.yaml)
    timeout = 10,          -- seconds
    poll_seconds = 1,      -- auto-refresh while the Eureka tab is visible (0 = off)
  },
  redis = {
    -- Live Redis access (:SpringRedisPing/Info/Keys/Get) prefers
    -- `docker exec <container> redis-cli`, falling back to a host cli.
    container = nil,       -- force this container name (nil = autodetect from compose)
    cli = "redis-cli",     -- host cli fallback (valkey-cli auto-detected)
    max_keys = 200,        -- cap for :SpringRedisKeys / Data-tab key scans
    host = nil,            -- explicit connection override (else application config/compose)
    port = nil,
    password = nil,
    database = nil,
    profile = nil,         -- named entry in profiles to use for live commands
    profiles = {},         -- { staging = "redis://:pass@host:6379/0" }
  },
  startup = {
    timeout_seconds = 120, -- per-service wait-for-responding budget in :SpringStartAll
    poll_seconds = 2,      -- health probe interval while waiting
  },
  dashboard = {
    poll_seconds = 1,      -- auto-refresh (statuses only, no re-detect) while Dashboard is visible (0 = off)
  },
  http_client = {
    -- .env files (relative to project root) used for {{var}} / ${var} substitution
    env_files = { ".env", ".env.local" },
    -- Named auth profiles applied via :SpringRequests / endpoint send actions.
    -- auth_profiles = {
    --   dev = { bearer = "token" },                       -- or { token_env = "DEV_TOKEN" }
    --   basic = { username = "user", password_env = "APP_PASSWORD" },
    --   apikey = { header = "X-API-Key", env = "API_KEY" },
    -- }
    auth_profiles = {},
  },
  debug = {
    host = "localhost",
    port = 5005,
    vm_args = "",
  },
  indexer = {
    max_cached_files = 400, -- shared treesitter parses kept in memory
    cache_write_debounce_ms = 1200, -- coalesce cache writes (0 = immediate)
  },
  keycloak = {
    -- All optional: defaults are detected from application config
    -- (spring.security.oauth2.resourceserver.jwt.issuer-uri,
    --  spring.security.oauth2.client.registration.<name>.*,
    --  keycloak.auth-server-url + keycloak.realm).
    issuer = nil,        -- e.g. "http://localhost:8180/realms/myrealm"
    token_url = nil,     -- override; default <issuer>/protocol/openid-connect/token
    client_id = nil,
    client_secret = nil,
    client_secret_env = nil,  -- env var holding the secret
    username = nil,
    username_env = nil,
    password = nil,
    password_env = nil,       -- env var holding the password (password grant)
    grant_type = nil,    -- "password" | "client_credentials" (auto-detected)
    scopes = nil,        -- space-separated string, optional
    auto_attach = true,  -- after a successful fetch, attach the fresh token
                         -- to endpoint sends (via auth_profiles.keycloak)
    refresh_skew_seconds = 60,
  },
  config_metadata = {
    diagnostics = false,
  },
  keymaps = {
    enable = true,
    boot = "<leader>sb",
    beans = "<leader>be",
    endpoints = "<leader>se",
    tests = "<leader>st",
    config = "<leader>sc",
    search = "<leader>ss",
  },
  telescope = {
    enable = true,
  },
  output = {
    height = 0.3,  -- fraction of vim.o.lines (default 30%). Use integer for fixed rows.
    keymaps = {
      close = "q",
      close_alt = "<Esc>",
      copy = "c",
      filter_error = "e",
      filter_warn = "w",
      filter_info = "i",
      filter_debug = "d",
      filter_trace = "t",
      toggle_fullscreen = "f",
    },
  },
  log = {
    levels = {},   -- extra patterns: { pattern = "[AUDIT]", hl = "SpringToolsLogWarn" }
    custom = {},   -- one toggleable: { pattern = "[AUDIT]", hl = "SpringToolsLogWarn", key = "a" }
                   --   pick a key not already used (not e, w, i, d, t, c)
    service_colors = {},  -- { "SpringToolsRainbow1", ..., "SpringToolsRainbow7" } (indexed 1..N, rainbow by default)
  },
  diff = {
    highlights = {
      changed = "SpringToolsDiffChanged",
      same = "SpringToolsDiffSame",
      left_only = "SpringToolsDiffRemoved",
      right_only = "SpringToolsDiffAdded",
    },
  },
  jdtls = {
    enable = false,
  },
  command_input = {
    position = "center",  -- "top", "center", or "bottom"
    keymaps = {
      complete = "<Tab>",
      trigger = "<C-Space>",
      popup_next = "<C-j>",
      popup_prev = "<C-k>",
      close = "<Esc>",
      close_alt = "q",
    },
  },
  search = {
    icons = {
      bean = "",              -- bean class
      bean_method = "",       -- @Bean method
      endpoint = "",          -- REST endpoint
      test_class = "",        -- test class
      test_method = "",       -- test method
      config = "",            -- config property
    },
  },
  auto_refresh = true,
  workspace_filter = false,          -- true = only show projects under cwd (less noise)
  auto_restart = {
    enable = true,       -- master switch (off = disabled for all projects)
    delay = 500,         -- debounce delay in ms
    cooldown = 3000,     -- minimum ms between restarts
    clean = false,       -- run "mvn clean" / "gradle clean" before restart
    skip_tests = true,   -- ignore saves in src/test/** directories
  },
  log_level = vim.log.levels.INFO,
  highlights = {},
}

M.options = vim.deepcopy(M.defaults)

function M.setup(opts)
  opts = opts or {}
  M.options = vim.tbl_deep_extend("keep", opts, vim.deepcopy(M.defaults))
  vim.fn.mkdir(M.options.cache_dir, "p")
end

return M

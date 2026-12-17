-- Shared row/tab glyphs (FontAwesome 4 codepoints, already used across
-- the plugin's search/dashboard icons; safe in Nerd Font terminals).
local M = {}

M.tabs = {
  dashboard = "\u{f009}",
  beans = "\u{f0b4}",
  endpoints = "\u{f0ac}",
  tests = "\u{f0c3}",
  config = "\u{f013}",
  initializer = "\u{f0d0}",
  events = "\u{f0a1}",
  actuator = "\u{f0e4}",
  data = "\u{f1c0}",
  eureka = "\u{f135}",
}

M.bean_types = {
  controllers = "\u{f0ac}",
  services = "\u{f0ad}",
  entities = "\u{f1c0}",
  repositories = "\u{f1c0}",
  components = "\u{f1e6}",
  configurations = "\u{f013}",
  beans = "\u{f0b4}",
}

M.bean_type_hl = {
  controllers = "SpringToolsGet",
  services = "SpringToolsAccent",
  entities = "SpringToolsAccent",
  repositories = "SpringToolsConfigKey",
  components = "SpringToolsScheduled",
  configurations = "SpringToolsConfigSection",
  beans = "SpringToolsBeanMethod",
}

M.event_kinds = {
  scheduled = "\u{23f1}",
  messaging = "\u{f0e0}",
  listener = "\u{f0e7}",
}

M.data_kinds = {
  entity = "\u{f1c0}",
  repo = "\u{f0c8}",
  migration = "\u{f15c}",
  kafka_topic = "\u{f086}",
  kafka_broker = "\u{f233}",
  websocket = "\u{f1e6}",
  redis = "\u{f1c7}",
  redis_hash = "\u{f1c7}",
  redis_cache = "\u{f0e7}",
  redis_repo = "\u{f0c8}",
  redis_template = "\u{f013}",
  redis_listener = "\u{f086}",
  redis_server = "\u{f233}",
}

M.misc = {
  file = "\u{f15c}",
  gear = "\u{f013}",
  -- Not FontAwesome brands (U+F4E4/U+F395): the Docker brand glyph is
  -- missing from many fonts. ☕ (DejaVu) + 🐳 (color emoji) are universal.
  java = "\u{2615}",
  docker = "\u{1f433}",
}

return M

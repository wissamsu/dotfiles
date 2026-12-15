local mason_bin = vim.fn.stdpath('data') .. '/mason/bin/'

local function resolve_command(mason_name, system_names)
  local mason_path = mason_bin .. mason_name
  if vim.fn.executable(mason_path) == 1 then
    return mason_path
  end

  for _, name in ipairs(system_names or { mason_name }) do
    local path = vim.fn.exepath(name)
    if path ~= '' then return path end
  end

  return mason_path
end

return { mason_bin = mason_bin, resolve_command = resolve_command }

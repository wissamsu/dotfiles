local _shared = require('config.lsp.shared')
local resolve_command = _shared.resolve_command
local function angular_cmd(dispatchers, config)
  local root = (config and config.root_dir) or vim.fn.getcwd()
  local probes = {}
  for _, p in ipairs({
    root .. '/node_modules',
    vim.fn.stdpath('data') .. '/mason/packages/angular-language-server/node_modules',
  }) do
    if vim.uv.fs_stat(p) then probes[#probes + 1] = p end
  end
  local ng_probes = vim.tbl_map(function(p)
    return p .. '/@angular/language-server/node_modules'
  end, probes)

  return vim.lsp.rpc.start({
    resolve_command('ngserver'), '--stdio',
    '--tsProbeLocations', table.concat(probes, ','),
    '--ngProbeLocations', table.concat(ng_probes, ','),
  }, dispatchers)
end

vim.lsp.config('angularls', {
  cmd = angular_cmd,
  filetypes = { 'typescript', 'html', 'typescriptreact', 'htmlangular' },
  root_markers = { 'angular.json', 'nx.json' },
  workspace_required = true,
})

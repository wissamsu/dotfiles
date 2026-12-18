local drools_lsp_jar = vim.fn.stdpath('data') .. '/drools-lsp/drools-lsp-server-jar-with-dependencies.jar'
if vim.fn.filereadable(drools_lsp_jar) == 0 then
  drools_lsp_jar = vim.fn.stdpath('data') .. '/mason/packages/drools-lsp/drools-lsp-server-jar-with-dependencies.jar'
end

vim.lsp.config('drools_lsp', {
  cmd = {
    'java',
    '-Ddrools.lsp.logLevel=INFO',
    '-Ddrools.lsp.lint.missingEnd=warning',
    '-Ddrools.lsp.lint.missingSeparator=warning',
    '-Ddrools.lsp.lint.missingSemicolon=warning',
    '-Ddrools.lsp.lint.unbalancedParens=warning',
    '-Ddrools.lsp.lint.unknownTypes=warning',
    '-Ddrools.lsp.lint.unknownImports=warning',
    '-Ddrools.lsp.lint.unknownMembers=warning',
    '-Ddrools.lsp.lint.undefinedVariables=warning',
    '-Ddrools.lsp.lint.mvelPropertyAccess=off',
    '-jar',
    drools_lsp_jar,
  },
  filetypes = { 'drools' },
  root_markers = { 'pom.xml', 'kmodule.xml', '.git' },
})
vim.api.nvim_create_autocmd('FileType', {
  group = vim.api.nvim_create_augroup('DroolsTS', { clear = true }),
  pattern = 'drools',
  callback = function() pcall(vim.treesitter.start, 0, 'java') end,
})

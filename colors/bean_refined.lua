-- Start with Bean's own groups; only these text roles need more contrast.
require('bean_theme').setup()
vim.g.colors_name = 'bean_refined'

local function foreground(colour, groups)
  for _, group in ipairs(groups) do
    local opts = vim.api.nvim_get_hl(0, { name = group, link = false, create = false })
    opts.fg = colour
    vim.api.nvim_set_hl(0, group, opts)
  end
end

foreground('#7f7569', { 'Operator' })
foreground('#866c9d', { 'Number', 'Float' })
foreground('#a16865', { 'Boolean' })
foreground('#6e787d', { 'Statement', 'Conditional', 'Repeat', 'Keyword', 'Exception', 'StorageClass', 'Include' })
vim.api.nvim_set_hl(0, 'BlinkCmpMenu', { fg = '#807769', bg = '#090909' })
vim.api.nvim_set_hl(0, 'BlinkCmpMenuSelection', { fg = '#d4a27b', bg = '#42372d', bold = true })
foreground('#82796d', { 'Comment' })
foreground('#6c7c70', { 'String', 'Character' })
foreground('#b7606a', {
  'DiagnosticError', 'DiagnosticVirtualTextError', 'DiagnosticSignError', 'Error', '@comment.error',
})
foreground('#c56e77', {
  'DiagnosticWarn', 'DiagnosticVirtualTextWarn', 'DiagnosticSignWarn', 'WarningMsg', '@comment.warning',
})
vim.api.nvim_set_hl(0, 'BeanRefinedStatusLine', { fg = '#ad727a', bg = require('bean_theme.palette').bg0 })

local oil_directory = '#788269'
local oil_repository = '#854c54'
foreground(oil_directory, { 'BeanOilDirectoryIcon' })
foreground(oil_repository, { 'BeanOilRepositoryIcon' })

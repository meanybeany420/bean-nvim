local M = {}

function M.reload()
  if vim.bo.modified then
    vim.notify('Unsaved changes: save or undo them before :reload', vim.log.levels.WARN)
    return
  end
  if vim.bo.filetype == 'oil' then
    require('oil.actions').refresh.callback()
  else
    vim.cmd.checktime()
  end
end

function M.setup()
  vim.api.nvim_create_user_command('Reload', M.reload, { desc = 'Refresh folder or check file changes safely' })
  vim.cmd([[cnoreabbrev <expr> reload getcmdtype() == ':' && getcmdline() ==# 'reload' ? 'Reload' : 'reload']])
end

return M

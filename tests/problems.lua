-- Full Bean with the real floating picker, using synthetic editor data.
local api, fn = vim.api, vim.fn
local ui = dofile(fn.stdpath('config') .. '/tests/picker.lua')
local ok, err = xpcall(function()
  local dir = fn.tempname() .. ' $USER'
  fn.mkdir(dir, 'p')
  local function edit(name)
    local path = dir .. '/' .. name
    fn.writefile({'one', 'old', 'three'}, path)
    vim.cmd.edit(fn.fnameescape(path))
    return api.nvim_get_current_buf()
  end
  local target = edit('a:b $HOME.txt')
  api.nvim_buf_set_lines(target, 1, 2, false, {'λ unsaved'})
  local src = edit('note.txt')
  api.nvim_set_current_line('pending')
  local ns = api.nvim_create_namespace('BeanProblemTest')
  vim.diagnostic.set(ns, target, {{ lnum = 1, col = 3, severity = 1, source = 'sample', message = 'wrong type\nextra' }})
  fn.setqflist({}, ' ', { title = 'Test locations', items = {
    {bufnr = src, lnum = 3, col = 2, text = 'compile error'},
    {bufnr = src, lnum = 3, col = 2, text = 'compile error'},
    {text = 'non-location banner', valid = 0},
  }})
  local id = fn.getqflist({id = 0}).id
  assert(fn.exists(':Problems') == 2, 'missing Problems picker')
  api.nvim_feedkeys(' p', 'xt', false)
  ui.screen('Problems>'); ui.screen('2/2'); ui.screen('compile error'); ui.preview('λ unsaved', 2)
  ui.send('\10'); ui.preview('three', 3); ui.send('\11'); ui.preview('λ unsaved', 2)
  ui.close(src)
  assert(api.nvim_get_current_line() == 'pending' and fn.getqflist({id = 0}).id == id)
  vim.cmd.Problems()
  ui.screen('Problems>'); ui.send("'wrong"); ui.screen('1/2'); ui.send('\r')
  assert(vim.wait(2500, function() return api.nvim_get_current_buf() == target end), 'Enter must jump')
  assert(fn.line('.') == 2 and fn.col('.') == 4 and vim.bo[src].modified and vim.bo[target].modified)
  vim.cmd.Problems(); ui.screen('Problems>'); ui.send("'compile"); ui.screen('1/2'); ui.send('\r')
  assert(vim.wait(2500, function() return api.nvim_get_current_buf() == src end) and fn.line('.') == 3)
  assert(fn.getqflist({id = 0}).id == id and vim.bo[target].modified, 'do not replace quickfix')
  vim.cmd.Problems(); ui.screen('Problems>'); ui.send("'wrong"); ui.screen('1/2')
  api.nvim_buf_set_lines(target, 0, 0, false, {'another change'})
  -- Wait for the Enter action, not just the picker window closing.
  local notify, stale = vim.notify, false
  vim.notify = function(message, level, ...)
    if message == 'Buffer changed; reopen Problems' then stale = level == vim.log.levels.WARN end
    return notify(message, level, ...)
  end
  ui.send('\r')
  local warned = vim.wait(2500, function() return stale end)
  vim.notify = notify
  assert(warned and api.nvim_get_current_buf() == src, 'expected stale warning and no diagnostic jump')
  vim.diagnostic.reset(ns); fn.setqflist({})
  vim.cmd.Problems(); assert(api.nvim_get_current_buf() == src, 'empty list keeps editing')
end, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
io.stdout:write('PASS Problems: merged locations, dedupe, dirty preview, Esc, byte column, Enter, empty\n')
vim.cmd('qa!')

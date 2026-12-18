local ui = dofile(vim.fn.stdpath("config") .. "/tests/picker.lua")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
local first = root .. "/first $USER file.txt"
local second = root .. "/second.txt"
vim.fn.writefile({ "first" }, first)
vim.fn.writefile({ "second" }, second)

local ok, err = pcall(function()
  local recent = require("config.recent_files")
  vim.v.oldfiles = { second, first, second, root .. "/missing", root, "oil://" .. root }
  assert(vim.deep_equal(recent.files(), { second, first }), "History must preserve order, dedupe, and skip missing files/directories/URIs")

  vim.cmd.edit(vim.fn.fnameescape(first))
  local original = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(0, 0, -1, false, {'unsaved first', 'dirty target'})
  local old_number, old_cursorline = vim.wo.number, vim.wo.cursorline
  recent.open()
  local rows = ui.screen('second.txt')
  assert(rows:find('second.txt', 1, true) < rows:find('first $USER file.txt', 1, true), 'Preserve MRU order')
  assert(rows:find(require('config.file_icons').get(second), 1, true), 'Show file icons')
  ui.preview('second', 1)
  ui.close(original)
  assert(vim.api.nvim_get_current_buf() == original and vim.bo.modified, 'Keep unsaved work')
  assert(vim.wo.number == old_number and vim.wo.cursorline == old_cursorline, "Restore original window options")

  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  local source_view = vim.fn.winsaveview()
  recent.open()
  local term, channel = vim.api.nvim_get_current_buf(), vim.bo.channel
  assert(ui.screen('Recent>'):find('>', 1, true) == 10, 'Keep the same query column as Find and Grep')
  ui.send('/second'); ui.screen('1/2'); ui.preview('second', 1)
  assert(term == vim.api.nvim_get_current_buf() and channel == vim.bo.channel)
  ui.close(original)
  assert(vim.api.nvim_get_current_buf() == original, "Esc must return to the original buffer")
  assert(vim.deep_equal(vim.api.nvim_win_get_cursor(0), { 1, 3 }), "Esc must restore the cursor position")
  assert(vim.fn.winsaveview().topline == source_view.topline and vim.bo.modified, "Esc must preserve viewport and unsaved changes")

  recent.open()
  ui.screen('Recent>'); ui.send("'first"); ui.screen('1/2'); ui.preview('unsaved first', 1)
  ui.send('\r')
  assert(vim.wait(3000, function() return vim.api.nvim_buf_get_name(0) == first end), 'Open a filename containing spaces')
  assert(vim.bo.modified, "Opening must never discard unsaved changes")

  vim.v.oldfiles = {}
  recent.open()
  ui.screen('No recent files'); ui.send('\r')
  assert(vim.wait(3000, function() return vim.api.nvim_get_current_buf() == original end), 'Empty list cannot replace buffer')

  recent.setup()
  vim.cmd("hide edit " .. vim.fn.fnameescape(second))
  vim.cmd("hide edit " .. vim.fn.fnameescape(first))
  assert(vim.deep_equal(recent.files(), { first, second }), "Current-session visits must be most-recent-first")
  assert(vim.deep_equal(vim.list_slice(recent.ranking_history(), 1, 3), { first, second, first }),
    'Ranking keeps repeat visits without duplicating Recents')
  vim.cmd("RecentFiles")
  ui.screen('Recent>'); ui.close(original)
  vim.cmd("hide edit " .. vim.fn.fnameescape(second))
  assert(vim.deep_equal(recent.files(), { second, first }), "Revisiting must move a file to the top without duplicating it")
end)
vim.fn.delete(root, "rf")
if not ok then
  io.stderr:write(tostring(err) .. "\n")
  vim.cmd("cquit 1")
end
print("PASS recent files history")
vim.cmd("qa!")
local ui = dofile(vim.fn.stdpath("config") .. "/tests/picker.lua")
local root = vim.fn.tempname()
vim.fn.mkdir(root, "p")
vim.fn.writefile({ "a" }, root .. "/a.txt")
vim.fn.writefile({ "b" }, root .. "/b.txt")
local ok, err = pcall(function()
  local oil = require("oil")
  local recent = require('config.recent_files')
  if vim.fn.exists(':RecentFiles') == 0 then recent.setup() end
  local ready = false
  oil.open(root, {}, function() ready = true end)
  assert(vim.wait(3000, function() return ready end), "Oil must load")
  for line = 1, vim.api.nvim_buf_line_count(0) do
    local entry = oil.get_entry_on_line(0, line)
    if entry and entry.name == "b.txt" then
      vim.api.nvim_win_set_cursor(0, { line, 0 })
    end
  end
  local origin = vim.api.nvim_get_current_buf()
  local url = vim.api.nvim_buf_get_name(origin)
  vim.v.oldfiles = { root .. '/a.txt' }
  assert(recent.ranking_history()[1] == oil.get_current_dir(), 'Missing Oil visit in ranking')
  assert(not vim.tbl_contains(recent.files(), root) and not vim.tbl_contains(recent.files(), oil.get_current_dir()),
    'Keep folders out of Recents')
  recent.open()
  ui.screen('Recent>'); ui.screen('a.txt')
  require('oil.view').delete_hidden_buffers()
  assert(vim.api.nvim_buf_is_valid(origin), 'Oil remains visible under picker')
  ui.close(origin)
  assert(vim.wait(3000, function()
    local entry = vim.bo.filetype == "oil" and oil.get_cursor_entry()
    return entry and entry.name == "b.txt"
  end), "Esc must reopen Oil and restore the selected entry after cleanup")
  assert(vim.api.nvim_buf_get_name(0) == url, "Return to the same Oil directory")
end)
vim.fn.delete(root, "rf")
if not ok then
  io.stderr:write(tostring(err) .. "\n")
  vim.cmd("cquit 1")
end
print("PASS Esc restores Oil directory and selected entry after hidden-buffer cleanup")
vim.cmd("qa!")

local M = {}
local api = vim.api
vim.opt.rtp:prepend(vim.fn.stdpath('config'))
if not package.loaded['fzf-lua'] then vim.cmd.packadd('fzf-lua') end
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.fn.mkdir(vim.fn.stdpath('state'), 'p')

function M.screen(text)
  local rows
  assert(vim.wait(3500, function()
    if vim.bo.filetype ~= 'fzf' then return end
    rows = table.concat(api.nvim_buf_get_lines(0, 0, -1, false), '\n')
    return rows:find(text, 1, true)
  end), text .. ': ' .. (rows or vim.bo.filetype))
  assert(api.nvim_win_get_config(0).relative ~= '', 'Picker must float over the editor')
  return rows
end

function M.send(keys) api.nvim_chan_send(vim.bo.channel, keys) end
function M.close(origin)
  M.send('\27')
  assert(vim.wait(3000, function() return api.nvim_get_current_buf() == origin end), 'One Esc returns to source')
end

function M.preview(text, line)
  assert(vim.wait(3000, function()
    for _, win in ipairs(api.nvim_list_wins()) do
      if win ~= api.nvim_get_current_win() and api.nvim_win_get_config(win).relative ~= '' then
        local buf = api.nvim_win_get_buf(win)
        if api.nvim_buf_get_lines(buf, line-1, line, false)[1] == text and api.nvim_win_get_cursor(win)[1] == line then return true end
      end
    end
  end), 'Expected preview at ' .. line .. ': ' .. text)
end
return M

local api, fn = vim.api, vim.fn
local ui = require('config.picker')
local M = {}

function M.open()
  if vim.bo.filetype == 'fzf' then return end
  if fn.executable('fzf') ~= 1 then return vim.notify('Problems requires fzf', vim.log.levels.ERROR) end
  local state = { win = api.nvim_get_current_win(), origin = api.nvim_get_current_buf() }
  local qf = fn.getqflist({ items = 0, id = 0, changedtick = 0 })
  local rows, entries, seen = {}, {}, {}
  local function add(item, index)
    local buf, line, col = item.bufnr, item.lnum, math.max(item.col or 1, 1)
    if item.valid ~= 1 or line < 1 or buf < 1 or not api.nvim_buf_is_valid(buf) then return end
    local key = table.concat({ buf, line, col, item.text }, ':')
    if seen[key] then return end
    seen[key] = true
    local path = api.nvim_buf_get_name(buf)
    local file = path == '' and '[No Name]' or fn.fnamemodify(path, ':~:.')
    local kind = index and 'QF' or item.type
    entries[#entries + 1] = { path = path, bufnr = buf, line = line, col = col, index = index,
      tick = api.nvim_buf_is_loaded(buf) and api.nvim_buf_get_changedtick(buf) }
    rows[#rows + 1] = ('%d\t%s %s  %s:%d:%d'):format(#entries, kind,
      fn.strtrans((item.text:gsub('%s+', ' '))), fn.strtrans(file), line, col)
  end
  for _, item in ipairs(vim.diagnostic.toqflist(vim.diagnostic.get())) do add(item) end
  for index, item in ipairs(qf.items) do add(item, index) end
  if #rows == 0 then return vim.notify('No problem locations') end

  -- Only the hidden row ID identifies a result; paths and messages are display text.
  local function decode(row) return row and entries[tonumber(row:match('^(%d+)\t'))] end
  local opts = ui.options('problems', 'Problems', nil, decode)
  opts.actions = {
    enter = function(selected)
      local entry = decode(selected[1])
      if not entry or not ui.owns(state) then return end
      local buf = entry.bufnr
      if not api.nvim_buf_is_valid(buf) or api.nvim_buf_get_name(buf) ~= entry.path
          or (not api.nvim_buf_is_loaded(buf) and fn.filereadable(entry.path) ~= 1) then
        return vim.notify('Problem location no longer available', vim.log.levels.WARN)
      end
      if entry.tick and entry.tick ~= api.nvim_buf_get_changedtick(buf) then
        return vim.notify('Buffer changed; reopen Problems', vim.log.levels.WARN)
      end
      if entry.index then
        local now = fn.getqflist({ id = 0, changedtick = 0 })
        if now.id ~= qf.id or now.changedtick ~= qf.changedtick then
          return vim.notify('Quickfix changed; reopen Problems', vim.log.levels.WARN)
        end
        vim.cmd('hide cc ' .. entry.index)
      else
        vim.cmd('hide buffer ' .. buf)
        api.nvim_win_set_cursor(0, { math.min(entry.line, api.nvim_buf_line_count(buf)), entry.col - 1 })
      end
      vim.cmd.normal({ 'zvzz', bang = true })
    end,
  }
  require('fzf-lua').fzf_exec(rows, opts)
end

return M

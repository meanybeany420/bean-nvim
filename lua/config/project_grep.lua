local ui = require('config.picker')
local M = { root = ui.root }
local api, fn = vim.api, vim.fn
local scopes = { 'Project', 'Global', 'Document' }
local last

-- One private snapshot per picker, never a copy on each keystroke.
local function snapshot(dir, root, document, origin)
  local buffers, ticks = {}, {}
  for _, buf in ipairs(document and { origin } or api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) and (document or (vim.bo[buf].buftype == '' and vim.bo[buf].modified)) then
      local path = api.nvim_buf_get_name(buf)
      if document or path == '' or vim.startswith(path, root == '/' and '/' or root .. '/') then
        local file = dir .. '/' .. buf
        local count = api.nvim_buf_line_count(buf)
        for start = 0, count - 1, 4096 do
          local chunk = api.nvim_buf_get_lines(buf, start, math.min(count, start + 4096), false)
          assert(fn.writefile(chunk, file, 'a') == 0, 'Cannot snapshot buffer')
        end
        ticks[buf] = api.nvim_buf_get_changedtick(buf)
        table.insert(buffers, { bufnr = buf, path = path, file = file })
      end
    end
  end
  local data = { root = root, document = document, buffers = buffers }
  assert(fn.writefile({ vim.json.encode(data) }, dir .. '/manifest') == 0)
  return ticks
end

local function decode(root, row)
  local raw = row and row:match('^({.-})\t')
  if not raw then return end
  local entry = vim.json.decode(raw)
  local path = vim.base64.decode(entry.path)
  entry.path = path:sub(1, 1) == '/' and path or vim.fs.joinpath(root, (path:gsub('^%./', '')))
  entry.col = entry.column
  return entry
end

local function jump(entry, ticks)
  if entry.bufnr then
    if not api.nvim_buf_is_loaded(entry.bufnr) or ticks[entry.bufnr] ~= api.nvim_buf_get_changedtick(entry.bufnr) then
      return vim.notify('Buffer changed; resume search to refresh', vim.log.levels.WARN)
    end
    api.nvim_set_current_buf(entry.bufnr)
  elseif fn.filereadable(entry.path) == 1 then
    vim.cmd('hide edit ' .. fn.fnameescape(entry.path))
  else
    return vim.notify('Search result no longer readable', vim.log.levels.WARN)
  end
  api.nvim_win_set_cursor(0, { math.min(entry.line, api.nvim_buf_line_count(0)), entry.col - 1 })
  vim.cmd.normal({ 'zvzz', bang = true })
end

local function picker(state)
  if not ui.owns(state) then return end
  local scope = scopes[state.scope]
  local root = scope == 'Global' and state.global or state.project
  local dir = fn.tempname()
  assert(fn.mkdir(dir, '', 448) == 1, 'Cannot create private search directory')
  local function cleanup() fn.delete(dir, 'rf') end
  local ok, ticks = pcall(snapshot, dir, root, scope == 'Document', state.origin)
  if not ok then cleanup(); error(ticks) end

  local function finish(rows, opts)
    local entry = decode(root, rows[1])
    local query = opts.last_query or ''
    -- fzf leaves old rows visible until the replacement stream starts.
    if entry and entry.stamp ~= fn.sha256(query):sub(1, 16) then entry = nil end
    if query ~= state.query then state.positions = {} end
    state.query = query
    state.positions[scope] = entry and entry.rank
    if query ~= '' then last = vim.deepcopy(state) end
    return entry
  end
  local function cycle(rows, opts)
    finish(rows, opts)
    state.scope = state.scope % #scopes + 1
    picker(state)
  end

  local script = fn.stdpath('config') .. '/scripts/bean-grep.py'
  local cmd = 'python3 ' .. fn.shellescape(script) .. ' matches <query> ' .. fn.shellescape(dir .. '/manifest')
  local options = ui.options('search', scope, scope ~= 'Document' and root, function(row) return decode(root, row) end)
  options.query, options.query_delay = state.query, 65
  options.winopts.on_close = cleanup
  options.fzf_opts['--no-sort'] = true
  local position = state.positions[scope]
  if position and position > 1 then options.keymap.fzf.load = ('pos(%d)+unbind(load)'):format(position) end
  options.actions = {
    tab = cycle, ['ctrl-o'] = ui.directory(state, 2, finish, picker), esc = finish,
    enter = function(rows, opts)
      local entry = finish(rows, opts)
      if not entry then return picker(state) end
      if ui.owns(state) then jump(entry, ticks) end
    end,
  }
  local started, err = pcall(require('fzf-lua').fzf_live, cmd, options)
  if not started then cleanup(); error(err) end
end

function M.open(resume)
  if vim.bo.filetype == 'fzf' then return end
  for _, exe in ipairs({ 'rg', 'fzf', 'python3' }) do
    if fn.executable(exe) ~= 1 then return vim.notify('Content search requires ' .. exe, vim.log.levels.ERROR) end
  end
  local state = resume and last and vim.deepcopy(last) or { scope = 1, query = '', positions = {}, global = vim.uv.os_homedir() }
  state.win, state.origin = api.nvim_get_current_win(), api.nvim_get_current_buf()
  state.project = vim.fs.normalize(M.root() or fn.getcwd(), { expand_env = false })
  picker(state)
end

return M
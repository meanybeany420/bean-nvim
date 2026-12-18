local ui = require('config.picker')
local M = { root = ui.root }
local api, fn = vim.api, vim.fn
local scopes = { 'Project', 'Global', 'Document' }
local last

-- One private snapshot per picker, never a copy on each keystroke.
local function snapshot(dir, root, document, origin, prefix)
  local buffers, ticks = {}, {}
  for _, buf in ipairs(document and { origin } or api.nvim_list_bufs()) do
    if api.nvim_buf_is_loaded(buf) and (document or (vim.bo[buf].buftype == '' and vim.bo[buf].modified)) then
      local path = api.nvim_buf_get_name(buf)
      if document or path == '' or vim.startswith(path, root == '/' and '/' or root .. '/') then
        local file = dir .. '/' .. buf
        local count = api.nvim_buf_line_count(buf)
        for start = 0, count - 1, 4096 do
          local chunk = api.nvim_buf_get_lines(buf, start, math.min(count, start + 4096), false)
          assert(fn.writefile(chunk, file, start == 0 and '' or 'a') == 0, 'Cannot snapshot buffer')
        end
        ticks[buf] = api.nvim_buf_get_changedtick(buf)
        table.insert(buffers, { bufnr = buf, path = path, file = file })
      end
    end
  end
  local data = { root = root, scope = prefix, document = document, buffers = buffers,
    origin = api.nvim_buf_get_name(origin) }
  assert(fn.writefile({ vim.json.encode(data) }, dir .. '/manifest') == 0)
  return ticks
end

local function decode(root, prefix, row)
  local raw = row and row:match('^({.-})\t')
  if not raw then return end
  local entry = vim.json.decode(raw)
  if not vim.startswith(entry.stamp, prefix) then return end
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
  local worker
  local function cleanup()
    if worker and not worker:is_closing() then worker:write(nil) end
    worker = nil
    fn.delete(dir, 'rf')
  end
  local generation = 1
  local function prefix() return scope .. generation .. ':' end
  local ok, ticks = pcall(snapshot, dir, root, scope == 'Document', state.origin, prefix())
  if not ok then cleanup(); error(ticks) end

  local function finish(rows, opts)
    local entry = decode(root, prefix(), rows[1])
    local query = opts.last_query or ''
    -- fzf leaves old rows visible until the replacement stream starts.
    if entry and entry.stamp ~= prefix() .. fn.sha256(query):sub(1, 16) then entry = nil end
    if query ~= state.query then state.positions = {} end
    state.query = query
    state.positions[scope] = entry and entry.rank
    if query ~= '' then last = vim.deepcopy(state) end
    return entry
  end

  local script = fn.stdpath('config') .. '/scripts/bean-grep.py'
  local manifest, socket = dir .. '/manifest', dir .. '/grep.sock'
  local cmd = 'python3 ' .. fn.shellescape(script) .. ' matches <query> ' .. fn.shellescape(manifest)
  -- Keep one interpreter warm per picker; fall back during startup or without Unix nc.
  if vim.uv.os_uname().sysname == 'Linux' and #socket < 108 and fn.executable('nc') == 1 then
    worker = vim.system({ 'python3', script, 'serve', manifest }, { stdin = true })
    cmd = [[printf '%s\0' <query> | nc -U ]] .. fn.shellescape(socket) .. ' 2>/dev/null || ' .. cmd
  end
  local options = ui.options('search', scope, scope ~= 'Document' and root, function(row) return decode(root, prefix(), row) end)
  options.query, options.query_delay = state.query, worker and 10 or 30
  options.fzf_opts['--footer'] = 'Up to 1000 · fuzzy below 24 hits'
  options.winopts.on_close = cleanup
  options.fzf_opts['--no-sort'] = true
  -- Restore rank once on scope entry, not on every live query.
  options.keymap.fzf.load = 'unbind(load)+transform:' .. require('fzf-lua').shell.stringify_data(function(args)
    local pos = args[1] == state.query and state.positions[scope]
    return pos and ('pos(%d)'):format(pos) or ''
  end, options, '{q}')
  ui.cycle(options, state, #scopes, finish, function(i)
    scope = scopes[i]
    root = scope == 'Global' and state.global or state.project
    local previous = ticks
    generation = generation + 1
    ticks = snapshot(dir, root, scope == 'Document', state.origin, prefix())
    for buf in pairs(previous) do
      if not ticks[buf] then fn.delete(dir .. '/' .. buf) end
    end
    return scope, scope ~= 'Document' and root, (cmd:gsub('<query>', '{q}'))
  end)
  options.actions = {
    ['ctrl-o'] = ui.directory(state, 2, finish, picker), esc = finish,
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
local M = {}
local api, fn = vim.api, vim.fn
local ui = require('config.picker')
local last

function M.scopes()
  local oil = vim.bo.filetype == 'oil' and require('oil').get_current_dir() or nil
  return {
    { label = 'Project', path = ui.root(oil) },
    { label = 'Directory', path = oil or fn.getcwd() },
    { label = 'Global', path = vim.uv.os_homedir() },
  }, oil and 2 or 1
end

local function entry(root, row)
  local key = row and row:match('^([%w+/=]+)\t')
  if not key then return end
  local path = vim.base64.decode(key)
  if root then path = vim.fs.joinpath(root, path) end
  local item = { path = path, key = key }
  local buf = fn.bufnr(path)
  if buf > 0 and api.nvim_buf_get_name(buf) == path then
    if api.nvim_buf_is_loaded(buf) then item.bufnr = buf end
    local win = fn.win_findbuf(buf)[1]
    local pos = win and api.nvim_win_get_cursor(win) or api.nvim_buf_get_mark(buf, '"')
    item.line, item.col = pos[1], pos[2] + 1
  end
  return item
end

local function preview(root, row)
  local item = entry(root, row)
  if not item then return end
  local dirty = item.bufnr and vim.bo[item.bufnr].modified
  local stat = not dirty and vim.uv.fs_stat(item.path)
  if not dirty and (not stat or stat.type ~= 'file') then return item end
  local size = dirty and api.nvim_buf_get_offset(item.bufnr, api.nvim_buf_line_count(item.bufnr)) or stat.size
  if size > 8 * 1024 * 1024 then
    return { path = item.path, content = { 'No preview: size limit (8 MiB)' } }
  end
  if dirty then return item end
  local file = io.open(item.path, 'rb')
  if file then
    local prefix = file:read(4096)
    file:close()
    if prefix and prefix:find('\0', 1, true) then
      return { path = item.path, content = { 'No preview: binary file' } }
    end
  end
  return item
end

local function open(item, split)
  if not item.bufnr and fn.filereadable(item.path) ~= 1 then
    return vim.notify('File no longer available: ' .. fn.strtrans(item.path), vim.log.levels.WARN)
  end
  local buf = item.bufnr or fn.bufadd(item.path)
  if split then vim.cmd(split) end
  if buf ~= api.nvim_get_current_buf() then vim.cmd('hide buffer ' .. buf) end
end

local function options(state, scope, root, finish)
  local opts = ui.options(root and 'find' or 'recent', scope, root, function(row) return preview(root, row) end)
  opts.actions = {}
  opts.query = state.query
  opts.fzf_opts['--tiebreak'] = 'begin,chunk,length'
  -- Present names first, but keep slash queries in literal path order.
  local names, paths = '{2} {3}  {4}', '{2} {4}{3}'
  opts.fzf_opts['--with-nth'] = state.query:find('/') and paths or names
  -- A slash typed before the first fd row needs the same transform on load.
  opts.keymap.fzf.change = [[transform@
    [ "$FZF_TOTAL_COUNT" != 0 ] || exit 0
    case "$FZF_QUERY" in
      */*) fmt=$(printf '{%s} {%s}{%s}' 2 4 3);;
      *)   fmt=$(printf '{%s} {%s}  {%s}' 2 3 4);;
    esac
    [ "$FZF_WITH_NTH" = "$fmt" ] || echo "change-with-nth($fmt)"@]]
  opts.keymap.fzf.load = opts.keymap.fzf.change
  for key, split in pairs({ enter = false, ['ctrl-v'] = 'vsplit', ['ctrl-x'] = 'split', ['ctrl-t'] = 'tab split' }) do
    opts.actions[key] = function(rows, options)
      local item = finish(rows, options)
      if item and ui.owns(state) then open(item, split) end
    end
  end
  return opts
end

function M.recent(rows)
  local state = { win = api.nvim_get_current_win(), origin = api.nvim_get_current_buf(), query = '' }
  local opts = options(state, 'Recent', nil, function(items) return entry(nil, items[1]) end)
  if #rows == 0 then opts.fzf_opts['--header'] = 'No recent files yet' end
  require('fzf-lua').fzf_exec(rows, opts)
end

local function show(state)
  if not ui.owns(state) then return end
  local scope = state.scopes[state.scope]
  local root = scope.label == 'Global' and state.global or scope.path
  local function finish(rows, options)
    local item = entry(root, rows[1])
    local query = options.last_query or ''
    if query ~= state.query then state.positions = {} end
    state.query = query
    state.positions[scope.label] = item and item.key
    last = vim.deepcopy(state)
    return item
  end
  local opts = options(state, scope.label, root, finish)
  local selected = state.positions[scope.label]
  if selected then
    -- fd order can change; restore the selected path, not a stale row number.
    opts.keymap.fzf.load = opts.keymap.fzf.load .. '+' .. ([[transform:awk '$1 == "%s" {print "pos(" NR ")"; exit}' {*f1}]]):format(selected)
  end

  opts.actions.esc = finish
  opts.actions.tab = function(rows, options)
    finish(rows, options)
    state.scope = state.scope % #state.scopes + 1
    show(state)
  end
  opts.actions['ctrl-o'] = ui.directory(state, 3, finish, show)
  local icons = fn.tempname()
  assert(fn.writefile({ vim.json.encode(require('config.file_icons').export()) }, icons) == 0)
  opts.winopts.on_close = function() fn.delete(icons) end
  local script = fn.stdpath('config') .. '/scripts/bean-fzf.sh'
  local command = 'sh ' .. fn.shellescape(script) .. ' ' .. fn.shellescape(root) .. ' ' .. fn.shellescape(icons)
  local ok, err = pcall(require('fzf-lua').fzf_exec, command, opts)
  if not ok then opts.winopts.on_close(); error(err) end
end

function M.open(resume)
  if vim.bo.filetype == 'fzf' then return end
  for _, exe in ipairs({ 'fd', 'fzf', 'python3' }) do
    if fn.executable(exe) ~= 1 then return vim.notify('File finder requires ' .. exe, vim.log.levels.ERROR) end
  end
  local scopes, selected = M.scopes()
  local state = resume and last and vim.deepcopy(last) or {
    scopes = scopes, scope = selected, global = scopes[3].path, query = '', positions = {},
  }
  state.win, state.origin = api.nvim_get_current_win(), api.nvim_get_current_buf()
  show(state)
end

return M

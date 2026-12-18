local M = {}
local api, fn = vim.api, vim.fn
local ui = require('config.picker')
local last

function M.scopes()
  local oil = vim.bo.filetype == 'oil' and require('oil').get_current_dir() or nil
  local scopes = {
    { label = 'Project', path = ui.root(oil) },
    { label = 'Directory', path = oil or fn.getcwd() },
    { label = 'Home', path = vim.uv.os_homedir() },
    { label = 'Root', path = '/' },
  }
  local seen = {}
  for _,i in ipairs(oil and {2,1,3,4} or {1,2,3,4}) do
    local path = scopes[i].path:gsub('/+$','')
    scopes[i].skip = seen[path]
    seen[path] = true
  end
  return scopes, oil and 2 or 1
end

local function folder_preview(path, hidden)
  local lines = { fn.strtrans(vim.fs.basename(path:gsub('/$', ''))) .. '/' }
  local dir = vim.uv.fs_opendir(path, nil, 64)
  if not dir then return { lines[1], 'Cannot read directory' } end
  local names = {}
  for _ = 1, 4 do
    local entries = vim.uv.fs_readdir(dir)
    if not entries then break end
    for _,e in ipairs(entries) do
      if hidden or e.name:sub(1,1) ~= '.' then
        names[#names+1] = fn.strtrans(e.name) .. (e.type == 'directory' and '/' or '')
      end
    end
    if #names > 60 then break end
  end
  vim.uv.fs_closedir(dir)
  table.sort(names)
  for i=1,math.min(#names,60) do lines[#lines+1] = '  ' .. names[i] end
  if #names > 60 then lines[#lines+1] = '  …' end
  return lines
end

local function entry(state, row)
  local root = state and state.root
  local prefix = root and state.generation .. ':' or ''
  local key = row and row:match('^' .. prefix .. '([%w+/=-]+)\t')
  if not key then return end
  local path = vim.base64.decode((key:gsub('-', '/')))
  if root then path = vim.fs.joinpath(root, path) end
  local item = { path = path, key = key }
  if path:sub(-1) == '/' then return item end
  local buf = fn.bufnr(path)
  if buf > 0 and api.nvim_buf_get_name(buf) == path then
    if api.nvim_buf_is_loaded(buf) then item.bufnr = buf end
    local win = fn.win_findbuf(buf)[1]
    local pos = win and api.nvim_win_get_cursor(win) or api.nvim_buf_get_mark(buf, '"')
    item.line, item.col = pos[1], pos[2] + 1
  end
  return item
end

local function preview(state, row)
  local item = entry(state, row)
  if not item then return end
  if item.path:sub(-1) == '/' then
    item.content = folder_preview(item.path, state.hidden)
    item.tick = state.generation
    return item
  end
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
  if item.path:sub(-1) == '/' then
    if fn.isdirectory(item.path) == 0 then return vim.notify('Directory no longer available', vim.log.levels.WARN) end
    if not split and vim.bo.modified then return vim.notify('Save or undo edits before changing folders', vim.log.levels.WARN) end
    if split then vim.cmd(split) end
    require('oil').open('oil://' .. item.path)
    return
  end
  if not item.bufnr and fn.filereadable(item.path) ~= 1 then
    return vim.notify('File no longer available: ' .. fn.strtrans(item.path), vim.log.levels.WARN)
  end
  local buf = item.bufnr or fn.bufadd(item.path)
  if split then vim.cmd(split) end
  if buf ~= api.nvim_get_current_buf() then vim.cmd('hide buffer ' .. buf) end
end

local function options(state, scope, root, finish)
  local opts = ui.options(root and 'find' or 'recent', scope, root, function(row) return preview(state, row) end)
  opts.actions = {}
  opts.query = state.query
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
  opts.fzf_opts['--tiebreak'] = 'begin,chunk,length'
  -- Keep names first until a slash or another term needs the full path.
  opts.fzf_opts['--with-nth'] = '{2} {3}  {4}'
  opts.keymap.fzf.change = [[transform@
    [ "$FZF_TOTAL_COUNT" != 0 ] || exit 0
    case "$FZF_QUERY" in
      */*|*' '*) fmt=$(printf '{%s} {%s}{%s}' 2 4 3);;
      *)   fmt=$(printf '{%s} {%s}  {%s}' 2 3 4);;
    esac
    [ "$FZF_WITH_NTH" = "$fmt" ] || printf 'change-with-nth(%s)' "$fmt"@]]
  opts.keymap.fzf.load = opts.keymap.fzf.change
  if #rows == 0 then opts.fzf_opts['--header'] = 'No recent files yet' end
  require('fzf-lua').fzf_exec(rows, opts)
end

local function show(state)
  if not ui.owns(state) then return end
  local scope = state.scopes[state.scope]
  state.root = scope.path
  state.generation = 1
  local function slot()
    return scope.label .. (state.folders and ':d' or ':f') .. (state.hidden and 'h' or '') .. (state.ignored and 'i' or '')
  end
  local function title()
    local mode = state.folders and 'Folders' or 'Files'
    local flags = (state.hidden and ' +hidden' or '') .. (state.ignored and ' +ignored' or '')
    return ui.title(scope.label, state.root) .. '│ ' .. mode .. flags .. ' '
  end
  local function finish(rows, options)
    local item = entry(state, rows[1])
    local query = options.last_query or ''
    if query ~= state.query then state.positions = {} end
    state.query = query
    state.positions[slot()] = item and item.key
    last = vim.deepcopy(state)
    return item
  end
  local opts = options(state, scope.label, state.root, finish)
  opts.fzf_opts['--keep-right'] = true
  -- --scheme resets --tiebreak; fzf_opts is an unordered table.
  opts.fzf_cli_args = '--scheme=path --tiebreak=pathname,index'
  -- Match the last path component without changing the displayed path.
  opts.fzf_opts['--delimiter'] = '\\t|/'
  opts.fzf_opts['--with-nth'] = '{2} ./{3..}'
  local function nth()
    return (state.query:find('/') or state.query:find('%S%s+%S')) and '..' or '-1'
  end
  opts.fzf_opts['--nth'] = nth()
  opts.actions.esc = finish
  opts.actions['ctrl-o'] = ui.directory(state, 5, finish, show)
  opts.winopts.title = title()
  opts.winopts.on_create = function(ev)
    vim.keymap.set('t', '<C-.>', function() api.nvim_chan_send(vim.bo[ev.bufnr].channel, '\27h') end,
      { buffer = ev.bufnr, desc = 'Toggle hidden files' })
  end
  opts.fzf_opts['--footer'] = 'Tab/⇧Tab scope  ^F type  M-h hidden  Alt-i ignored'
  local icons = fn.tempname()
  local mapping = require('config.file_icons').export()
  local name = api.nvim_buf_get_name(state.origin)
  mapping.origin = name:sub(1,1) == '/' and vim.fs.dirname(name) or state.scopes[2].path
  mapping.visits = require('config.recent_files').ranking_history()
  assert(fn.writefile({ vim.json.encode(mapping) }, icons) == 0)
  -- fd order can change. Restore the path key, not the previous row number.
  local position = icons .. '.pos'
  opts.winopts.on_close = function() fn.delete(icons); fn.delete(position) end
  local function command(args)
    local field = args and args[1] or nth()
    return ('BEAN_PATH=%d BEAN_SCOPE=%d sh %s %s %s %s %d %d'):format(
      field == '..' and 1 or 0, state.generation, fn.shellescape(ui.scripts .. 'bean-fzf.sh'),
      fn.shellescape(state.root), fn.shellescape(icons), state.folders and 'd' or 'f', state.hidden and 1 or 0, state.ignored and 1 or 0)
  end
  -- Keep literal roots out of fzf's action and placeholder parser.
  local reload = require('fzf-lua').shell.stringify_cmd(command, opts)
  opts.keymap.fzf.change = [=[transform@
    [ "$FZF_TOTAL_COUNT" != 0 ] || exit 0
    case "$FZF_QUERY" in
      */*|*[![:space:]][[:space:]]*[![:space:]]*) nth=..;;
      *) nth=-1;;
    esac
    [ "$FZF_NTH" = "$nth" ] || printf 'change-nth(%s)+reload-sync:%s %s' "$nth" ]=]
      .. fn.shellescape(reload) .. ' "$nth"@'
  local function restore()
    local key = state.positions[slot()]
    assert(fn.writefile({key and state.generation .. ':' .. key or ''}, position) == 0)
  end
  restore()
  local locate = [[transform:awk 'NR==1 {key=$1;next} $1==key {print "pos(" FNR ")";exit}' %s {*f1}]]
  -- Reload can retain FZF_NTH but match against the startup field. Reapply it.
  local reapply = [=[transform@
    if [ "$FZF_NTH" = '..' ]; then other=-1; else other=..; fi
    printf 'change-nth(%s)+change-nth(%s)' "$other" "$FZF_NTH"@]=]
  opts.keymap.fzf.load = opts.keymap.fzf.change .. '+' .. reapply .. '+' .. locate:format(fn.shellescape(position))
  ui.cycle(opts, state, #state.scopes, finish, function(i)
    scope = state.scopes[i]
    state.root = scope.path
    state.generation = state.generation + 1
    restore()
    return scope.label, state.root, reload, title()
  end)
  local ok, err = pcall(require('fzf-lua').fzf_exec, command(), opts)
  if not ok then opts.winopts.on_close(); error(err) end
end

function M.open(resume, folders)
  if vim.bo.filetype == 'fzf' then return end
  for _, exe in ipairs({ 'fd', 'fzf', 'python3' }) do
    if fn.executable(exe) ~= 1 then return vim.notify('File finder requires ' .. exe, vim.log.levels.ERROR) end
  end
  local scopes, selected = M.scopes()
  local state = resume and last and vim.deepcopy(last) or {
    scopes = scopes, scope = selected, global = scopes[3].path, query = '', positions = {}, folders = folders,
  }
  state.win, state.origin = api.nvim_get_current_win(), api.nvim_get_current_buf()
  show(state)
end

return M

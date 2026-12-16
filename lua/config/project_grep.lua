local M = {}
local markers = { '.git', 'go.mod', 'package.json', 'pyproject.toml', 'Cargo.toml',
  'Makefile', 'CMakeLists.txt', 'pom.xml', 'build.gradle', 'build.gradle.kts' }

function M.root()
  if vim.bo.filetype == 'oil' then
    return require('oil').get_current_dir()
  end
  local filename = vim.api.nvim_buf_get_name(0)
  local start = vim.bo.buftype == '' and filename ~= '' and vim.fs.dirname(filename) or vim.fn.getcwd()
  -- A dotfiles marker in HOME must not turn Project into Global.
  local directory, home = start, vim.uv.os_homedir()
  while directory and directory ~= home do
    for _, marker in ipairs(markers) do
      if vim.uv.fs_stat(vim.fs.joinpath(directory, marker)) then return directory end
    end
    local parent = vim.fs.dirname(directory)
    directory = parent ~= directory and parent or nil
  end
  return start
end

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
  if not api.nvim_win_is_valid(state.win) or api.nvim_get_current_win() ~= state.win
      or api.nvim_get_current_buf() ~= state.origin then return end
  local scope = scopes[state.scope]
  local root = scope == 'Global' and state.global or state.project
  local dir = fn.tempname()
  assert(fn.mkdir(dir, '', 448) == 1, 'Cannot create private search directory')
  local function cleanup() fn.delete(dir, 'rf') end
  local ok, ticks = pcall(snapshot, dir, root, scope == 'Document', state.origin)
  if not ok then cleanup(); error(ticks) end

  -- Keep the real path and byte offset separate from the printable result.
  local function preview(_, opts, config)
    local base = require('fzf-lua.previewer.builtin').buffer_or_file
    local instance = base:new(opts, config)
    function instance:entry_to_file(row)
      return decode(root, row) or {}
    end
    return instance
  end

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
  local function directory(rows, opts)
    finish(rows, opts)
    vim.ui.input({ prompt = 'Search in: ', completion = 'dir', default = state.global .. '/' }, function(path)
      if path and path ~= '' then
        if path == '~' or path:sub(1, 2) == '~/' then path = vim.uv.os_homedir() .. path:sub(2) end
        if path:sub(1, 1) ~= '/' then path = vim.fs.joinpath(fn.getcwd(), path) end
        path = vim.fs.normalize(path, { expand_env = false })
        if fn.isdirectory(path) == 1 then
          state.scope, state.global, state.positions.Global = 2, path, nil
        else
          vim.notify('Not a directory: ' .. fn.strtrans(path), vim.log.levels.WARN)
        end
      end
      vim.schedule(function() picker(state) end)
    end)
  end

  local script = fn.stdpath('config') .. '/scripts/bean-grep.py'
  local cmd = 'python3 ' .. fn.shellescape(script) .. ' matches <query> ' .. fn.shellescape(dir .. '/manifest')
  local history = fn.stdpath('state') .. '/bean-search-history'
  if fn.filereadable(history) == 0 then fn.writefile({}, history, 's'); fn.setfperm(history, 'rw-------') end
  local position = state.positions[scope]
  local options = {
    prompt = scope .. '> ', query = state.query, query_delay = 65, multiprocess = false,
    no_resume = true, no_hide = true, multi = false, stderr_to_stdout = false,
    previewer = { new = preview, syntax_limit_b = 8 * 1024 * 1024, treesitter = { enabled = true } },
    hls = { normal = 'Normal', border = 'WinSeparator', preview_normal = 'Normal', live_prompt = 'Normal',
      preview_border = 'WinSeparator', cursorline = 'Visual', cursor = 'Search' },
    winopts = {
      height = 0.96, width = 0.98, backdrop = false, on_close = cleanup,
      title = scope ~= 'Document' and (' ' .. fn.strtrans(vim.fs.basename(root)) .. ' ') or nil,
      border = { '┌', '─', '┬', '', '┴', '─', '└', '│' },
      preview = { layout = 'horizontal', horizontal = 'right:56%', scrollbar = false,
        border = { '┬', '─', '┐', '│', '┘', '─', '┴', '│' }, delay = 35 },
    },
    fzf_opts = {
      ['--delimiter'] = '\\t', ['--with-nth'] = '2..', ['--no-sort'] = true,
      ['--layout'] = 'reverse', ['--info'] = 'inline-right', ['--no-separator'] = true,
      ['--pointer'] = '›', ['--no-multi-line'] = true,
      ['--history'] = history, ['--history-size'] = '100', ['--highlight-line'] = true,
      ['--color'] = require('config.file_finder').view.colours(),
    },
    keymap = {
      builtin = { ['<C-d>'] = 'preview-half-page-down', ['<C-u>'] = 'preview-half-page-up' },
      fzf = { ['ctrl-j'] = 'down', ['ctrl-k'] = 'up', ['ctrl-p'] = 'prev-history', ['ctrl-n'] = 'next-history',
        load = position and position > 1 and ('pos(%d)+unbind(load)'):format(position) or nil },
    },
    actions = {
      tab = cycle, ['ctrl-o'] = directory, esc = finish,
      enter = function(rows, opts)
        local entry = finish(rows, opts)
        if not entry then return picker(state) end
        if api.nvim_get_current_win() == state.win and api.nvim_get_current_buf() == state.origin then jump(entry, ticks) end
      end,
    },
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

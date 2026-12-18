local M = { scripts = vim.fn.stdpath('config') .. '/scripts/' }
local markers = { '.git', 'go.mod', 'package.json', 'pyproject.toml', 'Cargo.toml',
  'Makefile', 'CMakeLists.txt', 'pom.xml', 'build.gradle', 'build.gradle.kts' }

function M.root(start)
  if not start and vim.bo.filetype == 'oil' then
    return require('oil').get_current_dir()
  end
  local filename = vim.api.nvim_buf_get_name(0)
  start = start or (vim.bo.buftype == '' and filename ~= '' and vim.fs.dirname(filename)) or vim.fn.getcwd()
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

function M.owns(state)
  return api.nvim_get_current_win() == state.win and api.nvim_get_current_buf() == state.origin
end

function M.title(scope, root)
  if not root then return '' end
  local name = vim.fs.basename((root:gsub('/+$', '')))
  return ' ' .. scope .. ' · ' .. (name == '' and '/' or fn.strtrans(name)) .. ' '
end

local function prompt(scope) return ('%9s> '):format(scope) end

-- Keep fzf and its terminal alive: restarting either clears the query line.
function M.cycle(opts, state, count, finish, switch)
  local fzf = require('fzf-lua')
  local cleanup = opts.winopts.on_close
  local closed = false
  opts.winopts.on_close = function() closed = true; cleanup() end
  local function bind(key, toggle)
    opts.keymap.fzf[key] = 'transform:' .. fzf.shell.stringify_data(function(args)
      if closed or not api.nvim_win_is_valid(state.win) or api.nvim_win_get_buf(state.win) ~= state.origin then
        return 'abort'
      end
      finish({args[2]}, {last_query = args[1]})
      if toggle then
        state[toggle] = not state[toggle]
      else
        local step = key == 'shift-tab' and -1 or 1
        repeat
          state.scope = (state.scope - 1 + step) % count + 1
        until not state.scopes or not state.scopes[state.scope].skip
      end
      local ok, label, root, command, title = pcall(switch, state.scope)
      if not ok then vim.notify(tostring(label), vim.log.levels.ERROR); return 'abort' end
      local win = fzf.win.__SELF()
      if win then win:update_main_title(title or M.title(label, root)) end
      return 'change-prompt(' .. prompt(label) .. ')+rebind(load)+reload:' .. command
    end, opts, '{q} {}')
  end
  bind('tab')
  bind('shift-tab')
  if state.scopes then
    bind('ctrl-f', 'folders')
    bind('alt-h', 'hidden')
    bind('alt-i', 'ignored')
  end
end

function M.directory(state, global, finish, picker)
  return function(rows, opts)
    finish(rows, opts)
    vim.ui.input({ prompt = 'Search in: ', completion = 'dir', default = state.global .. '/' }, function(path)
      if path and path ~= '' then
        if path == '~' or path:sub(1, 2) == '~/' then path = vim.uv.os_homedir() .. path:sub(2) end
        if path:sub(1, 1) ~= '/' then path = vim.fs.joinpath(fn.getcwd(), path) end
        path = vim.fs.normalize(path, { expand_env = false })
        if fn.isdirectory(path) == 1 then
          if state.scopes then
            state.scopes[global] = {label = 'Custom', path = path}
            state.positions = {}
          end
          state.scope, state.global, state.positions.Global = global, path, nil
        else
          vim.notify('Not a directory: ' .. fn.strtrans(path), vim.log.levels.WARN)
        end
      end
      vim.schedule(function() picker(state) end)
    end)
  end
end

local function fzf_colours()
  local normal = vim.api.nvim_get_hl(0, { name = "Normal", link = false })
  local function colour(group, field, fallback)
    local value = vim.api.nvim_get_hl(0, { name = group, link = false })[field] or fallback
    return string.format("#%06x", value)
  end
  local fg = normal.fg or 0xcccccc
  local bg = normal.bg or 0x101010
  return table.concat({
    "fg:" .. colour("Normal", "fg", fg), "bg:" .. colour("Normal", "bg", bg),
    "fg+:" .. colour("Normal", "fg", fg), "bg+:" .. colour("Visual", "bg", bg),
    "hl:" .. colour("Title", "fg", fg), "hl+:" .. colour("Title", "fg", fg),
    "header:" .. colour("Comment", "fg", fg), "info:" .. colour("Comment", "fg", fg),
    "prompt:" .. colour("Title", "fg", fg), "pointer:" .. colour("Title", "fg", fg),
    "spinner:" .. colour("Title", "fg", fg), "gutter:" .. colour("Normal", "bg", bg),
  }, ",")
end

function M.options(name, scope, root, decode)
  local function preview(_, opts, config)
    local base = require('fzf-lua.previewer.builtin').buffer_or_file
    local instance = base:new(opts, config)
    local parse = instance.parse_entry
    function instance:parse_entry(row, cb)
      -- fzf-lua otherwise replaces folder previews with unbounded ls -la output.
      local entry = parse(self, row, cb)
      if entry.content and entry.path and entry.path:sub(-1) == '/' then
        entry.cmd = nil
      end
      return entry
    end
    function instance:entry_to_file(row)
      return decode(row) or {}
    end
    return instance
  end

  local history = fn.stdpath('state') .. '/bean-' .. name .. '-history'
  if fn.filereadable(history) == 0 then fn.writefile({}, history, 's'); fn.setfperm(history, 'rw-------') end

  return {
    prompt = name == 'problems' and scope .. '> ' or prompt(scope), multiprocess = false,
    no_resume = true, no_hide = true, multi = false, stderr_to_stdout = false,
    previewer = { new = preview, syntax_limit_b = 8 * 1024 * 1024, treesitter = { enabled = true } },
    hls = { normal = 'Normal', border = 'WinSeparator', preview_normal = 'Normal', live_prompt = 'Normal',
      preview_border = 'WinSeparator', cursorline = 'Visual', cursor = 'Search' },
    winopts = {
      height = 0.96, width = 0.98, backdrop = false,
      title = root and M.title(scope, root) or nil,
      border = { '┌', '─', '┬', '', '┴', '─', '└', '│' },
      preview = { layout = 'horizontal', horizontal = 'right:56%', scrollbar = false,
        border = { '┬', '─', '┐', '│', '┘', '─', '┴', '│' }, delay = 35 },
    },
    fzf_opts = {
      ['--delimiter'] = '\\t', ['--with-nth'] = '2..',
      ['--layout'] = 'reverse', ['--info'] = 'inline-right', ['--no-separator'] = true,
      ['--pointer'] = '›', ['--no-multi-line'] = true,
      ['--history'] = history, ['--history-size'] = '100', ['--highlight-line'] = true,
      ['--color'] = fzf_colours(),
    },
    keymap = {
      builtin = { ['<C-d>'] = 'preview-half-page-down', ['<C-u>'] = 'preview-half-page-up' },
      fzf = { ['ctrl-j'] = 'down', ['ctrl-k'] = 'up', ['ctrl-p'] = 'prev-history', ['ctrl-n'] = 'next-history' },
    },
  }
end

return M

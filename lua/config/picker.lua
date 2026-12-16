local M = {}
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

function M.directory(state, global, finish, picker)
  return function(rows, opts)
    finish(rows, opts)
    vim.ui.input({ prompt = 'Search in: ', completion = 'dir', default = state.global .. '/' }, function(path)
      if path and path ~= '' then
        if path == '~' or path:sub(1, 2) == '~/' then path = vim.uv.os_homedir() .. path:sub(2) end
        if path:sub(1, 1) ~= '/' then path = vim.fs.joinpath(fn.getcwd(), path) end
        path = vim.fs.normalize(path, { expand_env = false })
        if fn.isdirectory(path) == 1 then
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
    function instance:entry_to_file(row)
      return decode(row) or {}
    end
    return instance
  end

  local history = fn.stdpath('state') .. '/bean-' .. name .. '-history'
  if fn.filereadable(history) == 0 then fn.writefile({}, history, 's'); fn.setfperm(history, 'rw-------') end

  return {
    prompt = scope .. '> ', multiprocess = false,
    no_resume = true, no_hide = true, multi = false, stderr_to_stdout = false,
    previewer = { new = preview, syntax_limit_b = 8 * 1024 * 1024, treesitter = { enabled = true } },
    hls = { normal = 'Normal', border = 'WinSeparator', preview_normal = 'Normal', live_prompt = 'Normal',
      preview_border = 'WinSeparator', cursorline = 'Visual', cursor = 'Search' },
    winopts = {
      height = 0.96, width = 0.98, backdrop = false,
      title = root and (' ' .. fn.strtrans(vim.fs.basename(root)) .. ' ') or nil,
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

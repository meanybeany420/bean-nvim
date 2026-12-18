-- Leave room for the aligned prompt, long query and inline count.
vim.o.columns = 114
vim.opt.rtp:prepend(vim.fn.getcwd())
vim.cmd.packadd('fzf-lua')
local home = vim.fn.tempname()
vim.env.XDG_CONFIG_HOME = vim.fs.dirname(vim.fn.stdpath('config'))
vim.env.XDG_DATA_HOME = vim.fs.dirname(vim.fn.stdpath('data'))
vim.env.XDG_STATE_HOME = vim.fn.tempname()
vim.fn.mkdir(vim.fn.stdpath('state'), 'p')
vim.env.HOME = home
local root = home .. "/quote's $USER project"
local source = root .. '/src/source.txt'
local target = root .. "/src/needle 'file': [1].txt"
vim.fn.mkdir(root .. '/.git', 'p')
vim.fn.mkdir(root .. '/src/deep', 'p')
vim.fn.writefile({ 'source' }, source)
vim.fn.writefile({ 'first line', 'prefix check_password(value)' }, target)
local cwd = vim.fn.getcwd()
local ok, err = pcall(function()
  assert(vim.fn.filereadable(cwd .. '/lua/config/project_grep.lua') == 1, 'Implement project content search')
  local search = require('config.project_grep')
  vim.cmd.edit(vim.fn.fnameescape(source))
  assert(search.root() == root, 'Find nearest ancestor marker, preserving literal dollar signs')
  vim.fn.writefile({ '{}' }, root .. '/src/package.json')
  assert(search.root() == root .. '/src', 'Nearest nested project marker wins')
  vim.fn.delete(root .. '/src/package.json')
  vim.fn.delete(root .. '/.git', 'd')
  vim.fn.mkdir(home .. '/.git', 'p')
  assert(search.root() == root .. '/src', 'A home dotfiles repo must not turn Project into Global')
  vim.fn.mkdir(root .. '/.git', 'p')
  local origin = vim.api.nvim_get_current_buf()
  vim.api.nvim_buf_set_lines(origin, 0, -1, false, { 'unsaved source' })
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  local function launch(query)
    search.open()
    assert(vim.wait(3000, function() return vim.bo.filetype == 'fzf' end), 'Open fzf-lua directly')
    local term = vim.api.nvim_get_current_buf()
    assert(vim.wait(5000, function()
      return table.concat(vim.api.nvim_buf_get_lines(term, 0, -1, false), '\n'):find('Project>', 1, true)
    end), 'Real fzf must show its prompt')
    local channel = vim.bo.channel
    if query then vim.api.nvim_chan_send(channel, query) end
    return channel, term
  end
  local system, worker, socket = vim.system
  vim.system = function(argv, ...)
    local job = system(argv, ...)
    if argv[3] == 'serve' then
      worker, socket = job, vim.fs.dirname(argv[4]) .. '/grep.sock'
    end
    return job
  end
  local channel, term = launch('check_password')
  vim.system = system
  if vim.fn.executable('nc') == 1 and vim.uv.os_uname().sysname == 'Linux' and #vim.fn.tempname() < 96 then
    assert(worker and vim.wait(2000, function() return vim.uv.fs_stat(socket) ~= nil end), 'Warm grep not started')
  end
  assert(vim.wait(5000, function()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      local lines = vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 1, 2, false)
      if vim.api.nvim_win_get_cursor(win)[1] == 2 and lines[1] == 'prefix check_password(value)' then return true end
    end
  end), 'Typing must reload real ripgrep results')
  vim.api.nvim_chan_send(channel, '\r')
  assert(vim.wait(5000, function() return vim.api.nvim_buf_get_name(0) == target end), 'Enter must open the exact filename')
  assert(vim.api.nvim_win_get_cursor(0)[1] == 2 and vim.api.nvim_win_get_cursor(0)[2] == 7, 'Jump to matching line and byte column')
  assert(vim.bo[origin].modified, 'Preserve unsaved source')
  if worker then
    assert(worker:wait(2000).code == 0 and not vim.uv.fs_stat(socket), 'Grep worker leaked after Enter')
  end
  local literal = "$(touch OWNED) ' [x] $USER; & |"
  local literal_path = root .. '/literal.txt'
  vim.fn.writefile({ literal }, literal_path)
  channel, term = launch(literal)
  assert(vim.wait(5000, function()
    return table.concat(vim.api.nvim_buf_get_lines(term, 0, -1, false), '\n'):find('literal.txt', 1, true)
  end), 'Live reload must quote shell metacharacters and use literal text search')
  assert(vim.fn.filereadable(root .. '/OWNED') == 0, 'Query text must never execute as shell code')
  vim.api.nvim_chan_send(channel, '\r')
  assert(vim.wait(5000, function() return vim.api.nvim_buf_get_name(0) == literal_path end), 'Open literal-query match')
  vim.api.nvim_win_set_buf(0, origin)
  vim.api.nvim_win_set_cursor(0, { 1, 3 })
  channel, term = launch('no_such_content')
  vim.api.nvim_chan_send(channel, '\27')
  assert(vim.wait(5000, function() return vim.api.nvim_get_current_buf() == origin end), 'One Esc restores original file')
  assert(vim.api.nvim_win_get_cursor(0)[2] == 3 and vim.bo.modified, 'Restore cursor and unsaved work')
  assert(not vim.api.nvim_buf_is_valid(term), 'Cancellation wipes the terminal')
  local function screen(text)
    assert(vim.wait(3500, function()
      return vim.bo.filetype == 'fzf' and table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), '\n'):find(text, 1, true)
    end), 'Missing ' .. text .. ': ' .. table.concat(vim.api.nvim_buf_get_lines(0, 0, 3, false), ' '))
    channel = vim.bo.channel
  end
  local function send(s) vim.api.nvim_chan_send(channel, s) end
  vim.fn.writefile({ 'oceanSignal' }, home .. '/outer.txt')
  vim.fn.writefile({ 'oceanSignal' }, root .. '/other.txt')
  vim.api.nvim_buf_set_lines(origin, 0, -1, false, { 'oceanSignal', 'oceanSignal second' })
  local function preview(line)
    assert(vim.wait(3000, function()
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        local buf = vim.api.nvim_win_get_buf(win)
        if buf ~= origin and vim.bo[buf].buftype ~= 'terminal' and vim.api.nvim_win_get_cursor(win)[1] == line
            and vim.api.nvim_buf_get_lines(buf, 0, 1, false)[1] == 'oceanSignal' then return true end
      end
    end), 'Preview did not follow selection ' .. line)
  end
  -- Replay a real Project row after returning to the same query and scope.
  local ui = require('config.picker')
  local cycle, finish_row, old_row = ui.cycle
  ui.cycle = function(opts, state, count, finish, switch)
    finish_row = finish
    cycle(opts, state, count, function(rows, options)
      old_row = old_row or rows[1]
      return finish(rows, options)
    end, switch)
  end
  channel, term = launch('oceanSignal')
  ui.cycle = cycle
  local original_channel = channel
  screen('3/3')
  send('\t'); screen('Global> oceanSignal'); screen('4/4')
  send('\t'); screen('Document> oceanSignal'); screen('2/2')
  assert(term == vim.api.nvim_get_current_buf() and original_channel == channel, 'Tab restarted grep')
  send('\10'); preview(2)
  send('\11'); preview(1)
  send('\10'); preview(2)
  send('\t'); screen('Project> oceanSignal'); screen('3/3')
  assert(old_row and not finish_row({old_row}, {last_query = 'oceanSignal'}), 'Accepted stale Project row')
  send('\27[Z'); screen('Document> oceanSignal'); screen('› 2  oceanSignal'); preview(2)
  assert(term == vim.api.nvim_get_current_buf() and original_channel == channel, 'Shift-Tab restarted grep')
  send('\27')
  assert(vim.wait(3000, function() return vim.api.nvim_get_current_buf() == origin end))
  search.open(true); screen('Document> oceanSignal'); screen('› 2  oceanSignal'); preview(2)
  send('\r')
  assert(vim.wait(3000, function() return vim.api.nvim_get_current_buf() == origin end))
  assert(vim.fn.line('.') == 2 and vim.bo.modified, 'Resume must jump to the restored selection')
  channel, term = launch()
  send('\16'); screen('oceanSignal')
  send('\14')
  assert(vim.wait(2000, function()
    return not vim.api.nvim_buf_get_lines(term, 0, 1, false)[1]:find('oceanSignal', 1, true)
  end), 'Ctrl-n must return to the empty query')
  send('oceanSignal'); screen('3/3')
  send('absent\r'); screen('Project> oceanSignalabsent'); screen('0/0')
  assert(vim.bo.filetype == 'fzf', 'Immediate Enter must not accept the obsolete row')
  term = vim.api.nvim_get_current_buf()
  vim.cmd.stopinsert()
  vim.api.nvim_win_close(0, true)
  assert(vim.wait(3000, function() return not vim.api.nvim_buf_is_valid(term) end), 'Abandonment cleans scratch buffer')
  assert(vim.wait(3000, function() return vim.fn.jobwait({channel}, 0)[1] ~= -1 end), 'Abandonment stops actual process')
  assert(vim.api.nvim_get_current_buf() == origin, 'Late callbacks cannot resurrect search')
end)
vim.uv.chdir(cwd)
vim.fn.delete(home, 'rf')
vim.fn.delete(vim.env.XDG_STATE_HOME, 'rf')
if not ok then io.stderr:write(tostring(err) .. '\n'); vim.cmd('cquit 1') end
io.stdout:write('PASS content search: roots, live rg/fzf, exact file/line/column, unsaved work, Esc and abandonment\n')
vim.cmd('qa!')
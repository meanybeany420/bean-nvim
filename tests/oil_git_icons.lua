-- Run after startup in a disposable Bean instance, with Git on PATH.
local api, uv = vim.api, vim.uv
local root = vim.fn.tempname()
local function git(...)
  local result = vim.system({ 'git', '-C', root, ... }, { text = true }):wait()
  assert(result.code == 0, result.stderr)
end
local function open(dir)
  local ready = false
  require('oil').open(dir, {}, function() ready = true end)
  assert(vim.wait(4000, function() return ready end), 'Oil did not open ' .. dir)
  return api.nvim_get_current_buf()
end
local function icon(buf, name)
  local ns = api.nvim_get_namespaces().BeanOilDirectoryIcons
  if not ns then return end
  for _, mark in ipairs(api.nvim_buf_get_extmarks(buf, ns, 0, -1, { details = true })) do
    local row, start, details = mark[2], mark[3], mark[4]
    local entry = require('oil').get_entry_on_line(buf, row + 1)
    if entry and entry.name == name then
      local line = api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
      assert(line:sub(start + 1, details.end_col):match('^%S+$'), 'mark must cover only the icon')
      return details.hl_group
    end
  end
end
local function expect(buf, name, group)
  assert(vim.wait(6500, function() return icon(buf, name) == group end), name .. ' did not become ' .. tostring(group))
end
local function test()
  vim.fn.mkdir(root .. '/plain', 'p')
  vim.fn.mkdir(root .. '/dummy/.git', 'p')
  vim.fn.writefile({ 'not a gitfile' }, root .. '/plain/.git')
  vim.fn.writefile({ 'return true' }, root .. '/sample.lua')
  git('init', '-q', 'repo')
  git('-C', 'repo', '-c', 'user.name=Bean Fixture', '-c', 'user.email=bean@example.invalid',
    'commit', '--allow-empty', '-qm', 'fixture')
  git('-C', 'repo', 'worktree', 'add', '-q', '--detach', root .. '/linked')
  git('init', '-q', '--bare', 'bare.git')
  vim.fn.mkdir(root .. '/repo/subdir')
  vim.cmd.colorscheme('bean_theme')
  local buf = open(root)
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local cursor = api.nvim_win_get_cursor(0)
  local relative = vim.wo.relativenumber
  local dir_fg = api.nvim_get_hl(0, { name = 'OilDir', link = false }).fg
  vim.cmd.colorscheme('bean_refined')
  local ordinary, repo = 'BeanOilDirectoryIcon', 'BeanOilRepositoryIcon'
  expect(buf, 'plain', ordinary)
  expect(buf, 'dummy', ordinary)
  expect(buf, 'repo', repo)
  expect(buf, 'linked', repo)
  expect(buf, 'bare.git', repo)
  assert(icon(buf, 'sample.lua') == nil, 'regular file icon overridden')
  assert(vim.deep_equal(lines, api.nvim_buf_get_lines(buf, 0, -1, false)), 'listing text changed')
  assert(vim.deep_equal(cursor, api.nvim_win_get_cursor(0)) and vim.wo.relativenumber == relative)
  assert(api.nvim_get_hl(0, { name = 'OilDir', link = false }).fg == dir_fg)
  assert(api.nvim_get_hl(0, { name = ordinary }).fg == 0x788269)
  assert(api.nvim_get_hl(0, { name = repo }).fg == 0x854c54)
  vim.bo[buf].modifiable = true
  api.nvim_buf_set_lines(buf, -1, -1, false, { 'unsaved-folder/' })
  expect(buf, 'plain', nil)
  assert(vim.bo[buf].modified and api.nvim_buf_get_lines(buf, -2, -1, false)[1] == 'unsaved-folder/')
  vim.cmd('undo')
  vim.bo[buf].modified = false
  expect(open(root .. '/repo'), 'subdir', ordinary)
  buf = open(root)
  vim.fn.delete(root .. '/plain/.git')
  git('init', '-q', 'plain')
  expect(buf, 'plain', repo)
  assert(uv.fs_rename(root .. '/plain/.git', root .. '/dummy/saved-git'))
  expect(buf, 'plain', ordinary)
  vim.fn.delete(root .. '/dummy/.git', 'rf')
  assert(uv.fs_rename(root .. '/dummy/saved-git', root .. '/dummy/.git'))
  expect(buf, 'dummy', repo)
  git('-C', 'repo', 'worktree', 'move', root .. '/linked', root .. '/moved')
  vim.cmd('Reload')
  expect(buf, 'moved', repo)
  vim.cmd.colorscheme('bean_theme')
  assert(vim.wait(2500, function() return icon(buf, 'moved') == nil end), 'original theme retained overlay')

  vim.fn.mkdir(root .. '/large')
  for i = 1, 1500 do vim.fn.mkdir(('%s/large/folder-%04d'):format(root, i)) end
  git('-C', 'large', 'init', '-q', 'folder-1500')
  local probes, stat = 0, uv.fs_stat
  uv.fs_stat = function(path, ...)
    if path:match('/large/folder%-%d+/%.git$') then probes = probes + 1 end
    return stat(path, ...)
  end
  vim.cmd.colorscheme('bean_refined')
  buf = open(root .. '/large')
  expect(buf, 'folder-0001', ordinary)
  assert(api.nvim_buf_line_count(buf) >= 1500 and probes < 100, 'probed off-screen folders')
  vim.cmd('normal! G')
  expect(buf, 'folder-1500', repo)
  uv.fs_stat = stat
end
local ok, err = xpcall(test, debug.traceback)
vim.fn.delete(root, 'rf')
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
io.stdout:write('PASS Oil icons: themes, real Git roots/worktree/bare, external changes, viewport-bounded probes\n')
io.stdout:flush()
vim.cmd('qa!')

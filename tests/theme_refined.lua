-- Full-config check: start with a disposable file argument and schedule this test after startup.
local api = vim.api
local function highlights()
  local groups = api.nvim_get_hl(0, {})
  -- Plugin-owned and language-specific groups can be created on demand.
  for name in pairs(groups) do
    if name:match('^lualine') or name == 'BeanRefinedStatusLine' then groups[name] = nil end
  end
  return groups
end
local function colour(name)
  return api.nvim_get_hl(0, { name = name, link = false }).fg
end
local function filename_colour(expected)
  local status = api.nvim_eval_statusline(vim.o.statusline, { highlights = true })
  local position = assert(status.str:find(vim.fn.expand('%:t'), 1, true)) - 1
  local group
  for _, item in ipairs(status.highlights) do
    if item.start <= position then group = item.group end
  end
  assert(colour(assert(group)) == expected, 'unexpected filename foreground')
end

local ok, err = xpcall(function()
  assert(vim.g.colors_name == 'bean', 'original Bean must still be the default')
  filename_colour(0x5d3036)
  local original = highlights()
  vim.cmd.colorscheme('bean_refined')
  assert(vim.g.colors_name == 'bean_refined')
  filename_colour(0xad727a)
  local updated = highlights()
  local changed = {
    Comment = 0x82796d, String = 0x6c7c70, Character = 0x6c7c70,
    Operator = 0x7f7569, Number = 0x866c9d, Float = 0x866c9d, Boolean = 0xa16865,
    Statement = 0x6e787d, Conditional = 0x6e787d, Repeat = 0x6e787d, Keyword = 0x6e787d,
    Exception = 0x6e787d, StorageClass = 0x6e787d, Include = 0x6e787d,
    Error = 0xb7606a, WarningMsg = 0xc56e77,
    ['@comment.error'] = 0xb7606a, ['@comment.warning'] = 0xc56e77,
  }
  for _, prefix in ipairs({ 'Diagnostic', 'DiagnosticVirtualText', 'DiagnosticSign', 'DiagnosticFloating' }) do
    changed[prefix .. 'Error'] = 0xb7606a
    changed[prefix .. 'Warn'] = 0xc56e77
  end
  for name, fg in pairs(changed) do
    assert(colour(name) == fg, name)
    -- Floating diagnostics inherit the base diagnostic colour by link.
    if updated[name] and not updated[name].link then updated[name].fg = original[name].fg end
  end
  for _, name in ipairs({ 'Normal', 'Title', 'WinSeparator', 'OilDir', 'Visual', 'Search' }) do
    assert(vim.deep_equal(original[name], updated[name]), name .. ' changed')
  end
  for _, name in ipairs({ 'NoiceCmdlineIcon', 'NoiceCmdlineIconCmdline', 'NoiceCmdlineIconSearch' }) do
    assert(vim.deep_equal(original[name], updated[name]), name .. ' changed')
  end
  assert(colour('BlinkCmpMenu') == 0x807769 and colour('BlinkCmpMenuSelection') == 0xd4a27b)
  assert(updated.BlinkCmpMenuSelection.bg == 0x42372d and updated.BlinkCmpMenuSelection.bold)
  for _, group in ipairs({ 'BlinkCmpMenu', 'BlinkCmpMenuSelection' }) do updated[group] = original[group] end
  for name, value in pairs(original) do
    if not name:match('^Noice') then
      assert(vim.deep_equal(value, updated[name]), 'unexpected highlight change: ' .. name)
    end
  end
  local fzf = require('config.picker').options('theme-test', 'Project', nil, function() end)
  assert(fzf.fzf_opts['--color']:find('header:#82796d,info:#82796d', 1, true))
  vim.cmd.colorscheme('bean_theme')
  assert(vim.g.colors_name == 'bean' and colour('Comment') == 0x524c44)
  assert(colour('Operator') == 0x524c44 and colour('BlinkCmpMenuSelection') == 0x968b7a)
  filename_colour(0x5d3036)
end, debug.traceback)
if not ok then io.stderr:write(err .. '\n'); vim.cmd('cquit 1') end
io.stdout:write('PASS Bean/theme round-trip, filename, picker metadata, preserved highlights\n')
io.stdout:flush()
vim.cmd('qa!')

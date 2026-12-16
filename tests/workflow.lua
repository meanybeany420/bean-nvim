-- Full startup: run both with desktop hooks and a disposable HOME without them.
local ok, err=xpcall(function()
  for _,key in ipairs({'<C-h>','<C-j>','<C-k>','<C-l>'}) do
    local m=vim.fn.maparg(key,'n',false,true)
    assert(not m.desc or not m.desc:find('Move to split'),key..' still mapped')
  end
  local api=vim.api
  local a=api.nvim_get_current_win()
  vim.cmd.vsplit()
  local b=api.nvim_get_current_win()
  local function key(s) api.nvim_feedkeys(vim.keycode(s),'xt',false) end
  key('<C-w>h');assert(api.nvim_get_current_win()==a)
  key('<C-w>l');assert(api.nvim_get_current_win()==b)
  vim.cmd.split();key('<C-w>k');assert(api.nvim_get_current_win()==b)
  key('<C-w>j');assert(api.nvim_get_current_win()~=b)
  assert(vim.o.timeoutlen==1000 and vim.o.ttimeoutlen==10)
  assert(vim.fn.maparg(' cf','n',false,true).desc=='Format buffer')
  assert(vim.fn.maparg('grr','n',false,true).desc:find('references'))
  assert(not vim.lsp.is_enabled('stylua'))
  local blink = require('blink.cmp.config')
  assert(not blink.completion.documentation.auto_show and blink.keymap['<M-k>'])
  local selection = blink.completion.list.selection
  assert(not selection.preselect() and not selection.auto_insert())
  vim.cmd.only()
  assert(vim.v.errmsg == '', vim.v.errmsg)
  assert(vim.o.confirm and vim.o.swapfile and vim.o.undofile, 'recovery and quit protection')
  if vim.fn.exists(':WindowClose') == 2 and vim.env.HYPRLAND_INSTANCE_SIGNATURE and vim.v.servername ~= '' then
    assert(vim.o.titlestring:find('[nvim-close:',1,true), 'close marker was overwritten')
  end
  local file = vim.fn.tempname()
  vim.fn.writefile({'original'},file)
  vim.cmd.edit(file)
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_set_current_line('dirty')
  vim.cmd.enew()
  if vim.fn.exists(':WindowClose') == 2 then
    assert(vim.fn.maparg(' qq','n',false,true).desc == 'Save/discard and quit')
    vim.cmd.WindowClose()
    assert(vim.wait(1200,function() return vim.fn.maparg('n', 'n', false, true).buffer == 1 end),'no save prompt')
    vim.api.nvim_feedkeys(vim.keycode('<Esc>'),'xt',false)
  else
    vim.o.confirm = false
    local success = pcall(vim.cmd,'qa')
    assert(not success,'quit must refuse dirty hidden buffer')
  end
  assert(vim.bo[buf].modified and vim.fn.readfile(file)[1]=='original','draft was written')
end,debug.traceback)
if not ok then io.stderr:write(err .. '\n');vim.cmd('cquit 1')end
io.stdout:write('PASS native splits, timeouts, completion policy and hidden draft protection\n');vim.cmd('qa!')

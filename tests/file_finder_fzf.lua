local ui = dofile(vim.fn.stdpath("config") .. "/tests/picker.lua")
local root = vim.fn.tempname() .. " quote's $USER directory"
vim.fn.mkdir(root .. "/.git", "p")
local source = root .. "/source.txt"
local target = root .. "/needle 'file' [1].txt"
vim.fn.writefile({ "source" }, source)
vim.fn.writefile({ "target" }, target)
vim.fn.writefile({ "hidden" }, root .. "/.hidden-file")
local cwd = vim.fn.getcwd()
local ok, err = pcall(function()
  local finder = require("config.file_finder")
  assert(vim.uv.chdir(root))
  vim.cmd("edit " .. vim.fn.fnameescape(source))
  local origin = vim.api.nvim_get_current_buf()
  vim.bo.modified = true
  local function launch()
    assert(finder.scopes()[1].path == root, 'Project scope must preserve a literal dollar sign')
    finder.open()
    local rows = ui.screen('needle')
    assert(rows:find(require('config.file_icons').get(target), 1, true), 'Oil icons')
    return vim.bo.channel, vim.api.nvim_get_current_buf()
  end
  launch()
  ui.send('needle'); ui.screen('1/2'); ui.preview('target', 1)
  ui.send('\r')
  assert(vim.wait(3000, function() return vim.api.nvim_buf_get_name(0) == target end), 'Open escaped path')
  assert(vim.bo[origin].modified, 'Keep source changes')
  local active = vim.api.nvim_get_current_buf()
  launch(); ui.close(active)

  launch()
  local input = vim.ui.input
  vim.ui.input = function(opts, callback)
    assert(opts.completion == 'dir', 'Directory completion')
    callback(root)
  end
  ui.send('\15'); ui.screen('Custom>'); vim.ui.input = input
  ui.send('\27h'); ui.screen('.hidden-file'); ui.close(active)

  vim.fn.mkdir(root .. '/src')
  vim.fn.mkdir(root .. '/node_modules')
  vim.fn.writefile({'skip.txt'}, root .. '/.gitignore')
  for _, path in ipairs({'src/skip.txt', 'src/other.lua', 'node_modules/ignore.lua', 'src/main.lua'}) do
    vim.fn.writefile({path}, root .. '/' .. path)
  end
  finder.open(); ui.screen('Project>'); ui.send('src/main')
  ui.screen('1/4'); ui.preview('src/main.lua', 1)
  ui.close(active)
  launch(); ui.send('.lua'); ui.screen('2/4'); ui.send('\10'); ui.preview('src/other.lua', 1)
  ui.close(active)
  finder.open(true); ui.screen('Project> .lua'); ui.preview('src/other.lua', 1); ui.close(active)
  for keys, command in pairs({['\22']='close', ['\24']='close', ['\20']='tabclose'}) do
    launch(); ui.send('main'); ui.screen('1/4'); ui.send(keys)
    assert(vim.wait(3000, function() return vim.api.nvim_buf_get_name(0) == root .. '/src/main.lua' end), 'Split opens target')
    if command == 'tabclose' then
      assert(vim.fn.tabpagenr('$') == 2, 'Ctrl-t creates a new tab')
    else
      local layout = vim.fn.winlayout()
      assert(layout[1] == (keys == '\22' and 'row' or 'col') and #layout[2] == 2, 'Open the right split')
    end
    vim.cmd(command)
    assert(vim.api.nvim_get_current_buf() == active, 'Keep original window')
  end
  local odd = root .. '/aa?unusual:\t$USER\nfile.txt'
  vim.fn.writefile({'unusual path'}, odd)
  launch(); ui.send('unusual'); ui.screen('1/5'); ui.preview('unusual path', 1); ui.send('\r')
  assert(vim.wait(3000, function() return vim.api.nvim_buf_get_name(0) == odd end), 'Open literal tabs and newlines')
  vim.api.nvim_set_current_buf(active)
  vim.fn.writefile({'\n\1\n\255'}, root .. '/demo.bin', 'b')
  launch(); ui.send('demo.bin'); ui.screen('1/6'); ui.preview('No preview: binary file', 1); ui.close(active)
  local binary = vim.fn.bufadd(root .. '/demo.bin')
  vim.fn.bufload(binary)
  vim.api.nvim_buf_set_lines(binary, 0, -1, false, { 'now text' })
  launch(); ui.send('demo.bin'); ui.screen('1/6'); ui.preview('now text', 1); ui.close(active)
  for _,name in ipairs({'config','config.lua','configuration.md','user_config.lua','src/config'}) do
    vim.fn.writefile({name}, root .. '/' .. name)
  end
  launch(); ui.send('config'); ui.screen('5/11'); ui.preview('config', 1)
  ui.send('\21srcmain'); ui.screen('0/11')
  ui.send("\21'src"); ui.screen('0/11'); ui.send('\6'); ui.screen('src/'); ui.preview('src/',1)
  ui.send('\6'); ui.screen('0/11'); ui.send(' main'); ui.screen('1/11'); ui.preview('src/main.lua',1)
  ui.send('\21src/main'); ui.screen('Project> src/main'); ui.preview('src/main.lua',1)
  ui.close(active)
  finder.open(true); ui.screen('Project> src/main'); ui.screen('1/11'); ui.preview('src/main.lua',1)
  ui.send("\21'src"); ui.screen('0/11'); ui.send('/main'); ui.screen('1/11'); ui.preview('src/main.lua',1)
  ui.send('\21skip.txt'); ui.screen('0/11'); ui.send('\27i'); ui.preview('src/skip.txt',1)
  ui.close(active)
  vim.fn.writefile({'visited'}, root .. '/src/config.lua')
  vim.v.oldfiles = {root .. '/bad-\255', root .. '/src/config.lua'}
  launch(); ui.send('config.lua'); ui.screen('Project> config.lua'); ui.preview('visited',1); ui.close(active)
  vim.fn.mkdir(root .. '/tests')
  vim.fn.writefile({'implementation'}, root .. '/src/twin.lua')
  vim.fn.writefile({'test twin'}, root .. '/tests/twin.lua')
  vim.v.oldfiles = {root .. '/tests/twin.lua'}
  launch(); ui.send('twin.lua'); ui.preview('implementation', 1)
  ui.send('\21/twin.lua'); ui.preview('test twin', 1)
  ui.send('\21twin.lua'); ui.preview('implementation', 1); ui.close(active)
  local running, term = launch()
  vim.cmd.stopinsert()
  vim.api.nvim_win_close(0, true)
  assert(vim.wait(3000, function() return not vim.api.nvim_buf_is_valid(term) end), 'Wipe terminal on close')
  assert(vim.wait(3000, function() return vim.fn.jobwait({ running }, 0)[1] ~= -1 end), 'Stop fzf process')
  assert(vim.api.nvim_get_current_buf() == active, 'Do not steal focus')
end)
assert(vim.uv.chdir(cwd))
vim.fn.delete(root, 'rf')
if not ok then io.stderr:write(tostring(err) .. '\n'); vim.cmd('cquit 1') end
print('PASS finder: paths, filtering, previews, scope, resume, splits, cancellation')
vim.cmd('qa!')

local M = {}
local visited, visits = {}, {}

-- The picker needs repeated visits, but Recents must stay deduplicated.
function M.ranking_history()
  return vim.list_extend(vim.deepcopy(visits), vim.list_slice(vim.v.oldfiles, 1, 100))
end

function M.files()
  local files, seen = {}, {}
  for _, path in ipairs(vim.list_extend(vim.deepcopy(visited), vim.v.oldfiles)) do
    if not path:match("^%w[%w+.-]*://") then
      if path:sub(1, 1) ~= '/' then path = vim.fs.joinpath(vim.fn.getcwd(), path) end
      path = vim.fs.normalize(path, { expand_env = false })
      if not seen[path] and vim.fn.filereadable(path) == 1 then
        seen[path] = true
        files[#files + 1] = path
      end
    end
  end
  return files
end

function M.open()
  if vim.bo.filetype == 'fzf' then return end
  local files = M.files()
  local icons = require('config.file_icons')
  local home = vim.uv.os_homedir() .. '/'
  local rows = {}
  for _, path in ipairs(files) do
    local dir, name = path:match('^(.*/)([^/]+)$')
    if vim.startswith(dir, home) then dir = '~/' .. dir:sub(#home + 1) end
    rows[#rows + 1] = table.concat({ vim.base64.encode(path), icons.get(path), vim.fn.strtrans(name),
      '\27[2m' .. vim.fn.strtrans(dir) .. '\27[0m' }, '\t')
  end
  require('config.file_finder').recent(rows)
end

function M.setup()
  local function visit(path)
    table.insert(visits, 1, path)
    visits[257] = nil
  end
  local function record(event)
    local buf = event and event.buf or vim.api.nvim_get_current_buf()
    if vim.bo[buf].filetype == 'oil' then
      local dir = require('oil').get_current_dir(buf)
      if dir and (not event or event.event == 'BufEnter') then visit(dir) end
      return
    end
    local path = vim.api.nvim_buf_get_name(buf)
    if vim.bo[buf].buftype ~= "" or path == "" or vim.fn.filereadable(path) ~= 1 then
      return
    end
    path = vim.fs.normalize(path, { expand_env = false })
    if not event or event.event == 'BufEnter' then visit(path) end
    for i = #visited, 1, -1 do
      if visited[i] == path then
        table.remove(visited, i)
      end
    end
    table.insert(visited, 1, path)
  end
  local group = vim.api.nvim_create_augroup("BeanRecentFiles", { clear = true })
  vim.api.nvim_create_autocmd({ "BufEnter", "BufWritePost" }, { group = group, callback = record })
  vim.api.nvim_create_user_command("RecentFiles", M.open, { desc = "Browse recently opened files" })
  -- User commands must start uppercase; expand only the exact typed :recent command.
  vim.cmd([[cnoreabbrev <expr> recent getcmdtype() == ':' && getcmdline() ==# 'recent' ? 'RecentFiles' : 'recent']])
  record()
end

return M

local M = {}
local api, uv = vim.api, vim.uv
local ns = api.nvim_create_namespace('BeanOilDirectoryIcons')
local refresh_ms = 1500
local icon_priority = 4097 -- Above Oil's default extmark priority (4096).
local join = vim.fs.joinpath

local function read_metadata(path, done)
  local flags = uv.constants.O_RDONLY + uv.constants.O_NONBLOCK
  uv.fs_open(path, flags, 0, function(err, fd)
    if err or not fd then return done() end
    local function finish(text)
      uv.fs_close(fd, function() done(text) end)
    end
    uv.fs_fstat(fd, function(_, stat)
      if not stat or stat.type ~= 'file' then return finish() end
      uv.fs_read(fd, 4096, 0, function(read_err, text)
        finish(not read_err and text and #text < 4096 and text or nil)
      end)
    end)
  end)
end

local function from(base, path)
  return path:sub(1, 1) == '/' and path or join(base, path)
end

local function probe_repository(path, done)
  local function check(gitdir, linked)
    read_metadata(join(gitdir, 'HEAD'), function(head)
      head = head and head:match('^([^\r\n]+)')
      if not head or not (head:match('^ref: refs/%S+$')
        or ((#head == 40 or #head == 64) and head:match('^%x+$'))) then return done(false) end
      local function check_common(common)
        uv.fs_stat(join(common, 'objects'), function(_, objects)
          if not objects or objects.type ~= 'directory' then return done(false) end
          uv.fs_stat(join(common, 'refs'), function(_, refs)
            done(refs ~= nil and refs.type == 'directory')
          end)
        end)
      end
      if not linked then return check_common(gitdir) end
      read_metadata(join(gitdir, 'commondir'), function(common)
        common = common and common:match('^([^\r\n%z]+)')
        check_common(common and from(gitdir, common) or gitdir)
      end)
    end)
  end
  local dotgit = join(path, '.git')
  uv.fs_stat(dotgit, function(_, stat)
    if not stat then return check(path, false) end -- Bare repository, if it has Git's layout.
    if stat.type == 'directory' then return check(dotgit, false) end
    if stat.type ~= 'file' then return done(false) end
    read_metadata(dotgit, function(text)
      local gitdir = text and text:match('^gitdir: ([^\r\n%z]+)')
      if gitdir then check(from(path, gitdir), true) else done(false) end
    end)
  end)
end

function M.setup(oil)
  local cache, painted = {}, {}
  local queued, ticking = false, false
  local function refresh()
    if queued then return end
    queued = true
    vim.schedule(function()
      queued = false
      for buf in pairs(painted) do
        if api.nvim_buf_is_valid(buf) then api.nvim_buf_clear_namespace(buf, ns, 0, -1) end
      end
      painted = {}
      if vim.g.colors_name ~= 'bean_refined' then cache = {}; return end

      local now, visible = uv.now(), {}
      for _, win in ipairs(vim.fn.getwininfo()) do
        local buf = win.bufnr
        local dir = vim.bo[buf].filetype == 'oil' and not vim.bo[buf].modified and oil.get_current_dir(buf)
        if dir then
          painted[buf] = true
          local lines = api.nvim_buf_get_lines(buf, win.topline - 1, win.botline, false)
          for i, line in ipairs(lines) do
            -- Oil's concealed /ID precedes its native icon column. Exclude padding.
            local first, last = line:match('^/%d+%s+()%S+()%s+')
            local row = win.topline + i - 2
            local entry = first and oil.get_entry_on_line(buf, row + 1)
            if entry and (entry.type == 'directory' or (entry.meta and entry.meta.link_stat
              and entry.meta.link_stat.type == 'directory')) then
              local path = entry.name ~= '..' and join(dir, entry.name)
              local hit = path and (visible[path] or cache[path])
              if path and (not hit or (not hit.pending and now >= hit.expires)) then
                hit = { is_repo = hit and hit.is_repo, pending = true }
                local requested = hit
                probe_repository(path, vim.schedule_wrap(function(is_repo)
                  if cache[path] ~= requested then return end
                  local changed = (requested.is_repo == true) ~= is_repo
                  requested.is_repo, requested.pending, requested.expires = is_repo, false, uv.now() + refresh_ms
                  if changed then refresh() end
                end))
              end
              if path then visible[path] = hit end
              api.nvim_buf_set_extmark(buf, ns, row, first - 1, {
                end_col = last - 1, priority = icon_priority, invalidate = true, undo_restore = false,
                hl_group = hit and hit.is_repo and 'BeanOilRepositoryIcon' or 'BeanOilDirectoryIcon',
              })
            end
          end
        end
      end
      cache = visible
      -- Parent-only filesystem watches don't see child .git changes. Recheck
      -- just the visible paths, with no listing reload or per-folder watcher.
      if next(painted) and not ticking then
        ticking = true
        vim.defer_fn(function()
          ticking = false
          refresh()
        end, refresh_ms + 50)
      end
    end)
  end

  local group = api.nvim_create_augroup('BeanOilDirectoryIcons', { clear = true })
  api.nvim_create_autocmd({ 'BufWinEnter', 'BufWinLeave', 'WinScrolled', 'TextChanged', 'FocusGained', 'ColorScheme' }, {
    group = group,
    callback = function(event)
      if vim.g.colors_name == 'bean_refined' or event.event == 'ColorScheme' then refresh() end
    end,
  })
  api.nvim_create_autocmd('User', { group = group, pattern = { 'OilEnter', 'OilMutationComplete' }, callback = refresh })
end

return M

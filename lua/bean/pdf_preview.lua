local M = { sessions = {} }
local uv = vim.uv
local viewers = {}
local cache = vim.fn.stdpath('cache') .. '/bean-pdf/' .. uv.os_getpid() .. '-' .. uv.hrtime()

local function warn(message)
  vim.notify('PDF preview: ' .. message, vim.log.levels.WARN)
end

local function viewer(session)
  session.job = viewers[session.source]
  if session.job then return end
  local argv = vim.deepcopy(M.viewer_command or {
    'python3', vim.fn.stdpath('config') .. '/scripts/pdf-viewer.py',
  })
  argv[#argv + 1] = session.pdf
  local job
  job = vim.fn.jobstart(argv, {
    on_exit = function()
      if session.job == job then session.job = nil end
      if viewers[session.source] == job then viewers[session.source] = nil end
      local active = M.sessions[session.source]
      if active and active.job == job then active.job = nil end
    end,
  })
  if job > 0 then
    session.job, viewers[session.source] = job, job
  else warn('could not launch viewer') end
end

local function build(session)
  if session.running then session.pending = true; return end
  session.pending, session.running = false, true
  session.generation = (session.generation or 0) + 1
  local stage = session.dir .. '/build-' .. uv.hrtime()
  vim.fn.mkdir(stage, 'p', 448)
  local output = stage .. '/document.pdf'
  local argv = { 'pandoc', '--pdf-engine=pdflatex', '--pdf-engine-opt=-no-shell-escape',
    session.source, '-o', output }
  if session.source:lower():match('%.tex$') then
    -- latexmk rejects literal $ filenames; give it a private saved-byte alias.
    local copied, copy_error = uv.fs_copyfile(session.source, stage .. '/document.tex')
    if not copied then
      session.running, session.error = false, tostring(copy_error)
      vim.fn.writefile({session.error}, session.log)
      warn('could not stage source; see ' .. session.log)
      return
    end
    argv = { 'latexmk', '-norc', '-pdf', '-interaction=nonstopmode', '-halt-on-error',
      '-no-shell-escape', '-outdir=' .. stage, stage .. '/document.tex' }
  end
  local started, process = pcall(vim.system, argv, {
    cwd = vim.fs.dirname(session.source), text = true,
  }, function(result)
    vim.schedule(function()
      if M.sessions[session.source] ~= session then return end
      session.running, session.process = false, nil
      vim.fn.writefile(vim.split((result.stdout or '') .. (result.stderr or ''), '\n'), session.log)
      local published, err
      if result.code == 0 then published, err = uv.fs_rename(output, session.pdf) end
      session.error = not published and ('build failed; see ' .. session.log .. (err and (': ' .. err) or '')) or nil
      if session.error then warn(session.error) else viewer(session) end
      if session.pending then build(session) end
    end)
  end)
  if started then
    session.process = process
  else
    session.running, session.error = false, tostring(process)
    vim.fn.writefile({session.error}, session.log)
    warn('could not start build; see ' .. session.log)
  end
end

function M.start(bufnr)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if bufnr == 0 then bufnr = vim.api.nvim_get_current_buf() end
  local source = vim.api.nvim_buf_get_name(bufnr)
  if source == '' or vim.fn.filereadable(source) ~= 1 then
    warn('save the file before rendering'); return
  end
  if vim.bo[bufnr].modified then warn('save unsaved changes before rendering'); return end
  if not source:lower():match('%.md$') and not source:lower():match('%.markdown$')
    and not source:lower():match('%.tex$') then
    warn('only Markdown and TeX files are supported'); return
  end
  local session = M.sessions[source]
  if not session then
    local dir = cache .. '/' .. vim.fn.sha256(source)
    vim.fn.mkdir(dir, 'p', 448)
    session = {source = source, bufnr = bufnr, dir = dir, pdf = dir .. '/preview.pdf', log = dir .. '/build.log'}
    M.sessions[source] = session
  end
  build(session)
  return session
end

local function stop_session(source, session)
  M.sessions[source] = nil
  session.pending, session.running = false, false
  if session.process then session.process:kill(15); session.process = nil end
  -- Viewers can outlive tracking; never terminate an existing reader.
end

function M.stop()
  for source, session in pairs(M.sessions) do stop_session(source, session) end
end

function M.setup()
  local group = vim.api.nvim_create_augroup('BeanPdfPreview', {clear = true})
  vim.api.nvim_create_autocmd('BufWritePost', {group = group, callback = function(event)
    local session = M.sessions[vim.api.nvim_buf_get_name(event.buf)]
    if session then build(session) end
  end})
  vim.api.nvim_create_autocmd('BufWipeout', {group = group, callback = function(event)
    for source, session in pairs(M.sessions) do
      if session.bufnr == event.buf then stop_session(source, session) end
    end
  end})
  vim.api.nvim_create_autocmd('VimLeavePre', {group = group, callback = M.stop})
end

return M

local M = {}

function M.setup()
  -- Extend the generated page locally; leave the installed plugin untouched.
  local template = require('livepreview.template')
  template.bean_base_md2html = template.bean_base_md2html or template.md2html
  local assets = vim.fn.stdpath('config') .. '/scripts/markdown-reader'
  local css = table.concat(vim.fn.readfile(assets .. '.css'), '\n')
  local navigation = table.concat(vim.fn.readfile(assets .. '.js'), '\n')
  local function colour(group, attribute, fallback)
    return string.format('#%06x', vim.api.nvim_get_hl(0, {name = group, link = false})[attribute] or fallback)
  end
  local palette = string.format(':root{--bean-bg:%s;--bean-fg:%s;--bean-muted:%s;--bean-panel:%s;--bean-border:%s}',
    colour('Normal', 'bg', 0x050505), colour('Normal', 'fg', 0x968b7a),
    colour('Comment', 'fg', 0x746b5f), colour('CursorLine', 'bg', 0x121212),
    colour('Visual', 'bg', 0x242424))
  template.md2html = function(markdown)
    local html = template.bean_base_md2html(markdown)
    -- Also strip the previous navigation wrapper during a live configuration upgrade.
    html = html:gsub('<script id="bean%-markdown%-navigation">.-</script>', '')
    html = html:gsub('<style id="bean%-markdown%-style">.-</style>', '')
    html = html:gsub('</head>', function()
      return '<style id="bean-markdown-style">' .. palette .. '\n' .. css .. '</style></head>'
    end, 1)
    return (html:gsub('</body>', function()
      return '<script id="bean-markdown-navigation">' .. navigation .. '</script></body>'
    end, 1))
  end
  template.bean_navigation = true
  require('livepreview.config').set({
    address = '127.0.0.1',
    port = 5500,
    browser = 'python3 ' .. vim.fn.shellescape(vim.fn.stdpath('config') .. '/scripts/markdown-browser.py'),
    dynamic_root = true,
    sync_scroll = true,
  })
  vim.api.nvim_create_user_command('Render', function(args)
    if args.args ~= '' and args.args ~= 'pdf' and args.args ~= 'keep' then
      vim.notify('Usage: :render [keep|pdf]', vim.log.levels.WARN)
      return
    end
    if args.args == 'keep' and vim.bo.filetype ~= 'markdown' then
      vim.notify(':render keep requires a Markdown file', vim.log.levels.WARN)
      return
    end
    if args.args == 'pdf' or vim.bo.filetype == 'tex' or vim.bo.filetype == 'plaintex' then
      local pdf = require('bean.pdf_preview')
      pdf.setup()
      pdf.start()
      return
    end
    if vim.bo.filetype ~= 'markdown' then
      vim.notify('Open a Markdown file before running :render', vim.log.levels.WARN)
      return
    end
    -- Each editor owns its server; never route to another session's web root.
    local preview = require('livepreview')
    local config = require('livepreview.config')
    -- Per-launch mode: keep must not change the next plain render invocation.
    local browser = config.config.browser:gsub(' %-%-keep$', '')
    config.set({browser = browser .. (args.args == 'keep' and ' --keep' or '')})
    -- The plugin's is_running flag can remain true after a failed listen.
    -- Render already restarts its server; close only this editor's instance first.
    preview.close()
    do
      local probe = assert(vim.uv.new_tcp())
      local bound = probe:bind(config.config.address, config.config.port)
      if bound then bound = probe:listen(1, function() end) end
      if not bound then
        probe:close()
        probe = assert(vim.uv.new_tcp())
        local free, err = probe:bind(config.config.address, 0)
        if not free then
          probe:close()
          vim.notify('Could not allocate preview port: ' .. tostring(err), vim.log.levels.ERROR)
          return
        end
        config.set({ port = probe:getsockname().port })
      end
      local closed = false
      probe:close(function() closed = true end)
      if not vim.wait(500, function() return closed end, 5) then
        vim.notify('Could not release preview port probe', vim.log.levels.ERROR)
        return
      end
    end
    vim.cmd('LivePreview start')
  end, { nargs = '?', complete = function() return { 'keep', 'pdf' } end,
    desc = 'Preview Markdown (keep: beside editor) or Markdown/LaTeX as live PDF' })
  -- Ex user commands must start uppercase; expand only the exact typed command.
  vim.cmd([[cnoreabbrev <expr> render getcmdtype() == ':' && getcmdline() ==# 'render' ? 'Render' : 'render']])
end

return M

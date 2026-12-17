local M = {}

function M.setup()
  local dap = require('dap')
  local ui = require('dapui')
  local selected = {}

  dap.adapters.gdb = {
    type = 'executable',
    command = '/usr/bin/gdb',
    args = { '--quiet', '--nx', '--interpreter=dap' },
  }
  dap.configurations.cpp = {
    {
      name = 'C++: launch executable (GDB)',
      type = 'gdb',
      request = 'launch',
      program = function()
        local cwd = vim.fn.getcwd()
        local ok, path = pcall(vim.fn.input, {
          prompt = 'Debug executable: ',
          default = selected[cwd] or cwd .. '/build/',
          completion = 'file',
        })
        if not ok or not path or path == '' then return dap.ABORT end
        if path:sub(1, 2) == '~/' then path = vim.env.HOME .. path:sub(2) end
        if path:sub(1, 1) ~= '/' then path = cwd .. '/' .. path end
        path = vim.fs.normalize(path, { expand_env = false })
        if vim.fn.isdirectory(path) == 1 or vim.fn.executable(path) ~= 1 then
          vim.notify('Select a compiled C++ executable, not a source file or directory', vim.log.levels.WARN)
          return dap.ABORT
        end
        selected[cwd] = path
        return path
      end,
      cwd = '${workspaceFolder}',
      args = {},
      stopAtBeginningOfMainSubprogram = false,
    },
  }

  ui.setup({
    layouts = {
      {
        elements = {
          { id = 'scopes', size = 0.45 },
          { id = 'watches', size = 0.20 },
          { id = 'stacks', size = 0.20 },
          { id = 'breakpoints', size = 0.15 },
        },
        size = 36,
        position = 'right',
      },
      { elements = { 'repl' }, size = 8, position = 'bottom' },
    },
    controls = { enabled = false },
  })
  dap.listeners.after.event_initialized.bean_debug = function() ui.open() end
  dap.listeners.before.event_terminated.bean_debug = function() ui.close() end
  dap.listeners.before.event_exited.bean_debug = function() ui.close() end
  dap.listeners.after.disconnect.bean_debug = function() ui.close() end

  local function map(key, action, description)
    vim.keymap.set('n', key, action, { desc = 'Debug: ' .. description })
  end
  map('<F5>', dap.continue, 'start / continue')
  map('<leader>db', dap.toggle_breakpoint, 'toggle breakpoint')
  map('<leader>dB', function()
    vim.ui.input({ prompt = 'Breakpoint condition: ' }, function(condition)
      if condition and condition ~= '' then dap.set_breakpoint(condition) end
    end)
  end, 'conditional breakpoint')
  map('<leader>dn', dap.step_over, 'step over')
  map('<leader>di', dap.step_into, 'step into')
  map('<leader>do', dap.step_out, 'step out')
  map('<leader>de', function() ui.eval(nil, { enter = true }) end, 'evaluate expression')
  map('<leader>du', ui.toggle, 'toggle panels')
  map('<leader>dr', dap.restart, 'restart')
  map('<leader>dq', dap.terminate, 'terminate')
end

return M

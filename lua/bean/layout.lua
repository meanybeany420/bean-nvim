local M = { widths = { relaxed = 0.85, heritage = 0.65 } }
local api, fn = vim.api, vim.fn

local function editors()
  return vim.tbl_filter(function(win)
    local cfg = api.nvim_win_get_config(win)
    return cfg.relative == "" and cfg.focusable
  end, api.nvim_tabpage_list_wins(0))
end

local function clear(state)
  vim.t.bean_layout = nil
  for _, win in ipairs(state.windows) do
    if api.nvim_win_is_valid(win) and api.nvim_win_get_buf(win) == state.buf then
      api.nvim_win_close(win, false)
    end
  end
  -- winrestcmd() numbers floats too, so a closed picker can resize an editor.
  if state.tree and vim.deep_equal(state.tree, fn.winlayout()) then
    for _, item in ipairs(state.editors) do
      if state.columns == vim.o.columns and api.nvim_win_get_width(item.win) ~= item.width then
        api.nvim_win_set_width(item.win, item.width)
      end
      if state.lines == vim.o.lines and api.nvim_win_get_height(item.win) ~= item.height then
        api.nvim_win_set_height(item.win, item.height)
      end
    end
  end
end

local function frame(state, pad)
  local buf = api.nvim_create_buf(false, true)
  state.buf = buf
  vim.bo[buf].bufhidden, vim.bo[buf].modifiable = "wipe", false
  local function open(opts)
    opts.style, opts.focusable, opts.noautocmd = "minimal", false, true
    local win = api.nvim_open_win(buf, false, opts)
    table.insert(state.windows, 1, win)
    vim.wo[win].winfixbuf = true
    return win
  end

  for _, side in ipairs({ "left", "right" }) do
    local win = open({ split = side, win = -1, width = pad })
    vim.wo[win].winfixwidth = true
    if state.mode == "relaxed" then
      -- Mask only the outer seams, without changing any editor's fillchars.
      local mask = open({ relative = "win", win = win, row = 0, col = side == "left" and pad or -1,
        width = 1, height = api.nvim_win_get_height(win), border = "none", zindex = 2 })
      vim.wo[mask].winhighlight = "NormalFloat:Normal"
    end
  end
  if state.mode == "heritage" then
    -- Zero-height rows leave just Bean's native intersecting separators.
    for _, side in ipairs({ "above", "below" }) do
      local win = open({ split = side, win = -1, height = 1 })
      vim.o.winminheight = 0
      api.nvim_win_set_height(win, 0)
      vim.wo[win].winfixheight = true
    end
  end
end

local function apply(mode)
  local active, views = vim.t.bean_layout, {}
  for i, win in ipairs(editors()) do
    local buf = api.nvim_win_get_buf(win)
    local item = { win = win, buf = buf, tick = api.nvim_buf_get_changedtick(buf) }
    item.view = api.nvim_win_call(win, fn.winsaveview)
    local old = active and active.editors[i]
    -- Undo forced scrolling only if the user hasn't moved or edited since.
    if old and old.win == win and old.buf == buf and old.tick == item.tick
        and vim.deep_equal(old.actual, item.view) then
      item.view = old.view
    end
    views[i] = item
  end
  if active then clear(active) end
  local state
  if mode then
    state = { mode = mode, windows = {}, editors = views, columns = vim.o.columns, lines = vim.o.lines }
    local pad = math.floor(state.columns * (1 - M.widths[mode]) / 2 + 0.5) - 1
    if pad >= vim.o.winminwidth and state.lines >= 8 then
      if #views > 1 then
        state.tree = fn.winlayout()
        for _, item in ipairs(views) do
          item.width, item.height = api.nvim_win_get_width(item.win), api.nvim_win_get_height(item.win)
        end
      end
      local min = vim.o.winminheight
      local ok, err = pcall(frame, state, pad)
      vim.o.winminheight = min
      if not ok then
        clear(state)
        if not err:find("E36:") then error(err) end
        state.windows = {}
      end
    end
  end
  for _, item in ipairs(views) do
    api.nvim_win_call(item.win, function()
      fn.winrestview(item.view)
      fn.wincol() -- Resolve any scroll needed to keep the cursor on screen.
      item.actual = fn.winsaveview()
    end)
  end
  vim.t.bean_layout = state
end

function M.toggle(mode)
  if api.nvim_win_get_config(0).relative ~= "" then return end
  local active = vim.t.bean_layout
  if active and active.mode == mode then mode = nil end
  apply(mode)
end

api.nvim_create_autocmd({ "VimResized", "TabEnter" }, { callback = function()
  local state = vim.t.bean_layout
  if state and (state.columns ~= vim.o.columns or state.lines ~= vim.o.lines) then
    apply(state.mode)
  end
end })

-- Neovim 0.12 enters the same padding split for CTRL-W w and CTRL-W l.
local edge
local edges = { w = 1, ["\023"] = 1, t = 1, W = -1, b = -1 }
vim.on_key(function(key) edge = edges[key] end)

api.nvim_create_autocmd("WinEnter", { callback = function(ev)
  local state = vim.t.bean_layout
  if not state or ev.buf ~= state.buf then return end
  local wins = editors()
  local previous = fn.win_getid(fn.winnr("#"))
  if #wins > 0 then
    if edge then
      local index = vim.v.count > 0 and math.min(vim.v.count, #wins) or (edge == 1 and 1 or #wins)
      return api.nvim_set_current_win(wins[index])
    end
    return api.nvim_set_current_win(vim.list_contains(wins, previous) and previous or wins[1])
  end
  -- :close can remove the last real window when padding is present.
  local prev = fn.bufnr("#")
  vim.schedule(function()
    if api.nvim_get_current_buf() ~= state.buf then return end
    local buf = fn.bufloaded(prev) == 1 and prev or api.nvim_create_buf(true, false)
    api.nvim_open_win(buf, true, { split = "right" })
    clear(state)
  end)
end })

api.nvim_create_autocmd("QuitPre", { callback = function()
  local state = vim.t.bean_layout
  if state and api.nvim_win_get_config(0).relative == "" and #editors() == 1 then clear(state) end
end })

api.nvim_create_autocmd("BufWipeout", { callback = function(ev)
  local state = vim.t.bean_layout
  if state and ev.buf == state.buf then vim.t.bean_layout = nil end
end })

return M

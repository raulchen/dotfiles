local map = vim.keymap.set
local utils = require("core.utils")
local win_picker = require("core.window_picker")
local ts_yank = require("core.treesitter")
local context_cwd = require("util.context_cwd")

-- Leader configuration
vim.g.mapleader = ' '
vim.g.maplocalleader = '\\'

-- Command palette
map({ 'n', 'v', 'x' }, '<leader>p', function()
  require('core.command_palette').open()
end, { desc = 'Open command palette' })

-- Buffer management
map('n', '<leader>be', '<cmd>enew<cr>', { desc = 'Create new buffer' })
map('n', '<leader>x', '<cmd>bd<cr>', { desc = 'Delete current buffer' })
map('n', '<leader>bx', '<cmd>bd<cr>', { desc = 'Delete current buffer' })
map('n', '<leader>bw', '<cmd>w<cr>', { desc = 'Save current buffer' })
map({ 'n', 'x' }, '<tab>', '<cmd>bn<cr>', { desc = 'Next buffer' })
map({ 'n', 'x' }, '<s-tab>', '<cmd>bp<cr>', { desc = 'Previous buffer' })
map({ 'n', 'x' }, 'L', '<cmd>bn<cr>', { desc = 'Next buffer' })
map({ 'n', 'x' }, 'H', '<cmd>bp<cr>', { desc = 'Previous buffer' })
map('n', '<leader>bl', '<c-^>', { desc = 'Switch to last buffer' })

-- Tab management
map('n', '<leader><tab>e', '<cmd>tabnew<cr>', { desc = 'Create new tab' })
map({ 'n', 'x' }, '<leader><tab>n', '<cmd>tabn<cr>', { desc = 'Next tab' })
map({ 'n', 'x' }, ']<tab>', '<cmd>tabn<cr>', { desc = 'Next tab' })
map({ 'n', 'x' }, '<leader><tab>p', '<cmd>tabp<cr>', { desc = 'Previous tab' })
map({ 'n', 'x' }, '[<tab>', '<cmd>tabp<cr>', { desc = 'Previous tab' })
map('n', '<leader><tab>x', '<cmd>tabclose<cr>', { desc = 'Close current tab' })
map('n', '<leader><tab>s', '<cmd>tab split<cr>', { desc = 'Split current window into new tab' })

-- Window management
map('n', '<leader>wv', '<c-w>v', { desc = 'Vertical split window' })
map('n', '<leader>wh', '<c-w>s', { desc = 'Horizontal split window' })
map('n', '<leader>we', '<c-w>=', { desc = 'Equalize window sizes' })
map('n', '<leader>wx', '<c-w>c', { desc = 'Close current window' })
map('n', '<leader>ww', '<c-w>p', { desc = 'Previous window' })
-- Send the current buffer to a picked window, taking that window's buffer in
-- exchange. Picking a new split/tab/float instead just shows the buffer there
-- and leaves this window alone. Focus follows the buffer to the target.
local function send_buffer()
  local src = vim.api.nvim_get_current_win()
  local buf = vim.api.nvim_get_current_buf()

  local target = win_picker.pick()
  if not target then
    return
  end

  -- `displaced` is set only when the target was already open, i.e. when there is
  -- a buffer to hand back.
  local _, displaced = win_picker.show_buf(target, buf)

  if displaced and displaced ~= buf and vim.api.nvim_win_is_valid(src) and not vim.wo[src].winfixbuf then
    vim.api.nvim_win_set_buf(src, displaced)
  end
end
map('n', '<leader>wm', send_buffer, { desc = 'Send buffer to picked window (swaps with existing)' })

map('n', '<c-h>', '<c-w>h', { desc = 'Move to left window' })
map('n', '<c-l>', '<c-w>l', { desc = 'Move to right window' })
map('n', '<c-j>', '<c-w>j', { desc = 'Move to lower window' })
map('n', '<c-k>', '<c-w>k', { desc = 'Move to upper window' })

-- Window resize submode: <leader>wr enters, hjkl resize (HJKL for small steps),
-- = equalizes, <Esc> exits. Unrecognised keys are ignored rather than dropping
-- you out mid-adjustment. A floating hint stays visible.
local function resize_mode()
  local close = utils.hint_float(' Resize: hjkl: ±5  HJKL: ±1  =: equalize  <Esc>: exit ')

  while true do
    vim.cmd('redraw')
    local ok, ch = pcall(vim.fn.getcharstr)
    -- Bail on a failed read too, or an interrupt would spin here forever.
    if not ok or ch == '' or ch == '\27' then break end
    if ch == 'h' then
      vim.cmd('vertical resize -5')
    elseif ch == 'l' then
      vim.cmd('vertical resize +5')
    elseif ch == 'j' then
      vim.cmd('resize -5')
    elseif ch == 'k' then
      vim.cmd('resize +5')
    elseif ch == 'H' then
      vim.cmd('vertical resize -1')
    elseif ch == 'L' then
      vim.cmd('vertical resize +1')
    elseif ch == 'J' then
      vim.cmd('resize -1')
    elseif ch == 'K' then
      vim.cmd('resize +1')
    elseif ch == '=' then
      vim.cmd('wincmd =')
    end
  end
  close()
end
map('n', '<leader>wr', resize_mode, { desc = 'Window resize mode' })
map('n', '<c-w>r', resize_mode, { desc = 'Window resize mode' })
map('t', '<C-]>r', resize_mode, { desc = 'Window resize mode' })

local zoom_axes = {
  -- `total` excludes the command line: it's not space a window can take.
  height = {
    total = function() return vim.o.lines - vim.o.cmdheight end,
    current = vim.api.nvim_win_get_height,
    neighbours = { 'j', 'k' },
    resize = 'resize ',
    steps = { 0.1, 0.9 },
  },
  width = {
    total = function() return vim.o.columns end,
    current = vim.api.nvim_win_get_width,
    neighbours = { 'h', 'l' },
    resize = 'vertical resize ',
    steps = { 0.1, 0.9 },
  },
}

--- Toggle the current window between the `steps` fractions of the editor on
--- one axis: each call grows it to the next step up, wrapping round at the top.
--- A count picks a fraction directly instead -- 7 is 70%, 10 is the whole editor.
---@param axis 'height'|'width'
local function zoom(axis)
  local spec = zoom_axes[axis]
  return function()
    -- With no neighbour along this axis there's nobody to trade space with, and
    -- a resize would either be ignored or shove an unrelated window around.
    local this = vim.fn.winnr()
    if vim.fn.winnr(spec.neighbours[1]) == this and vim.fn.winnr(spec.neighbours[2]) == this then
      return
    end

    local total = spec.total()
    local function size_for(fraction) return math.max(1, math.floor(total * fraction)) end

    local target
    if vim.v.count > 0 then
      target = size_for(math.min(vim.v.count, 10) / 10)
    else
      -- The first step clearly larger than the current size, else the smallest,
      -- which is the wrap-around. The slack absorbs a line or two of drift from
      -- statuslines and equalisation, so a window on a step doesn't re-pick it.
      local current = spec.current(0)
      target = size_for(spec.steps[1])
      for _, fraction in ipairs(spec.steps) do
        local size = size_for(fraction)
        if size > current + 2 then
          target = size
          break
        end
      end
    end

    vim.cmd(spec.resize .. target)
  end
end

map('n', '<c-w>.', zoom('height'), { desc = 'Toggle window height (10/90%)' })
map('n', '<c-w>,', zoom('width'), { desc = 'Toggle window width (10/90%)' })
map('n', '<leader>w.', zoom('height'), { desc = 'Toggle window height (10/90%)' })
map('n', '<leader>w,', zoom('width'), { desc = 'Toggle window width (10/90%)' })
map('t', '<C-]>.', zoom('height'), { desc = 'Toggle window height (10/90%)' })
map('t', '<C-]>,', zoom('width'), { desc = 'Toggle window width (10/90%)' })

-- Cross-boundary navigation: vim splits + tmux panes.
-- Falls back to tmux when there's no vim window in that direction, or when
-- the current window is a float (don't disturb the underlying split).
local nav_tmux_flag = { h = 'L', j = 'D', k = 'U', l = 'R' }
local function nav(direction)
  return function()
    local in_float = vim.api.nvim_win_get_config(0).relative ~= ''
    local moved = false
    if not in_float then
      local prev = vim.api.nvim_get_current_win()
      pcall(vim.cmd, 'wincmd ' .. direction)
      moved = vim.api.nvim_get_current_win() ~= prev
    end
    if not moved and vim.env.TMUX and vim.env.TMUX ~= '' then
      local socket = vim.split(vim.env.TMUX, ',')[1]
      vim.fn.system({ 'tmux', '-S', socket, 'select-pane', '-t', vim.env.TMUX_PANE, '-' .. nav_tmux_flag[direction] })
    end
  end
end
map({ 'n', 't', 'i' }, '<C-M-h>', nav('h'), { desc = 'Move to left window or tmux pane' })
map({ 'n', 't', 'i' }, '<C-M-j>', nav('j'), { desc = 'Move to lower window or tmux pane' })
map({ 'n', 't', 'i' }, '<C-M-k>', nav('k'), { desc = 'Move to upper window or tmux pane' })
map({ 'n', 't', 'i' }, '<C-M-l>', nav('l'), { desc = 'Move to right window or tmux pane' })

-- UI toggles
map('n', '<leader>uh', '<cmd>set hlsearch!<cr>', { desc = 'Toggle search highlight' })
map('n', '<leader>un', function()
  -- Toggle between number/relativenumber/none
  if vim.wo.relativenumber then
    vim.wo.relativenumber = false
    vim.wo.number = true
  elseif vim.wo.number then
    vim.wo.number = false
  else
    vim.wo.relativenumber = true
  end
end, { desc = 'Toggle line number mode' })

map('n', '<leader>uw', '<cmd>set wrap!<cr>', { desc = 'Toggle line wrapping' })
map('n', '<leader>us', '<cmd>set spell!<cr>', { desc = 'Toggle spell checking' })
map('n', '<leader>um', function()
  vim.o.mouse = vim.o.mouse == '' and 'a' or ''
  vim.notify('Mouse ' .. (vim.o.mouse == '' and 'disabled' or 'enabled'))
end, { desc = 'Toggle mouse' })

-- Text manipulation
map('x', '<', '<gv', { remap = true, desc = 'Indent left (keep selection)' })
map('x', '>', '>gv', { remap = true, desc = 'Indent right (keep selection)' })
map('v', '<c-j>', ":m '>+1<cr>gv=gv", { desc = 'Move line(s) down' })
map('v', '<c-k>', ":m '<-2<cr>gv=gv", { desc = 'Move line(s) up' })

-- Yank
map({ 'n', 'x' }, 'gy', '"+y', { desc = 'Yank to clipboard' })
map({ 'n', 'x' }, 'gp', '"+p', { desc = 'Paste from clipboard' })
map({ 'n', 'x' }, 'gP', '"+P', { desc = 'Paste from clipboard (before)' })

map({ 'n' }, '<leader>yy', function()
  utils.yank_to_register(vim.fn.expand("%"))
end, { desc = 'Yank buffer path' })

map({ 'n' }, '<leader>ya', function()
  utils.yank_to_register(vim.fn.expand("%:p"))
end, { desc = 'Yank absolute buffer path' })

map({ 'n' }, '<leader>yf', function()
  utils.yank_to_register(vim.fn.expand("%:t"))
end, { desc = 'Yank buffer filename' })

map({ 'n' }, '<leader>yd', function()
  utils.yank_to_register(context_cwd.buffer_dir())
end, { desc = 'Yank buffer directory' })

map({ 'n' }, '<leader>yl', function()
  utils.yank_to_register(string.format("%s:%d", vim.fn.expand("%:p"), vim.fn.line(".")))
end, { desc = 'Yank full buffer path with line number' })

map("n", "<leader>ym", function() ts_yank.yank_ancestor_name("function") end, { desc = "Yank method/function name" })
map("n", "<leader>yc", function() ts_yank.yank_ancestor_name("class") end, { desc = "Yank class name" })
map("n", "<leader>yM", ts_yank.yank_class_method_name, { desc = "Yank class::method name" })

map({ "n", "x" }, "<leader>yg", function()
  Snacks.gitbrowse.open({
    what = "permalink",
    notify = false,
    open = function(url) utils.yank_to_register(url) end,
  })
end, { desc = "Yank GitHub permalink for current line/selection" })

map("n", "<leader>yu", function()
  local cword = vim.fn.expand("<cWORD>")
  -- Strip surrounding punctuation (brackets, parens, quotes, angle brackets)
  cword = cword:match("[%(<\"'%[]*(.-)[\")'>%]]*$") or cword
  -- Check if it looks like a URL
  if cword:match("^https?://") or cword:match("^file://") then
    utils.yank_to_register(cword)
  else
    -- Fall back to path under cursor
    local path = vim.fn.expand("<cfile>")
    if path ~= "" then
      utils.yank_to_register(path)
    else
      vim.notify("No URL or path under cursor", vim.log.levels.WARN)
    end
  end
end, { desc = "Yank URL or path under cursor" })

-- Make n/N direction consistent regardless of / or ? search
map("n", "n", "'Nn'[v:searchforward].'zv'", { expr = true, desc = "Next Search Result" })
map("x", "n", "'Nn'[v:searchforward]", { expr = true, desc = "Next Search Result" })
map("o", "n", "'Nn'[v:searchforward]", { expr = true, desc = "Next Search Result" })
map("n", "N", "'nN'[v:searchforward].'zv'", { expr = true, desc = "Prev Search Result" })
map("x", "N", "'nN'[v:searchforward]", { expr = true, desc = "Prev Search Result" })
map("o", "N", "'nN'[v:searchforward]", { expr = true, desc = "Prev Search Result" })

-- Command line mappings
-- Edit command line
vim.cmd([[set cedit=\<C-X>\<C-E>]])
-- Emacs-style navigation
map('c', '<C-A>', '<Home>', { desc = 'Start of line' })
map('c', '<C-B>', '<Left>', { desc = 'Move left' })
-- Also map <C-V> to move left, as <C-B> is taken by Tmux.
map('c', '<C-V>', '<Left>', { desc = 'Move left' })
map('c', '<C-D>', '<Del>', { desc = 'Delete character' })
map('c', '<C-E>', '<End>', { desc = 'End of line' })
map('c', '<C-F>', '<Right>', { desc = 'Move right' })
map('c', '<C-N>', '<Down>', { desc = 'Next command' })
map('c', '<C-P>', '<Up>', { desc = 'Previous command' })
map('c', '<Esc><C-B>', '<S-Left>', { desc = 'Back one word' })
map('c', '<Esc><C-F>', '<S-Right>', { desc = 'Forward one word' })
map('c', '<c-x><c-d>', [[<C-R>=v:lua.require'util.context_cwd'.buffer_dir()."/"<cr>]], { desc = 'Insert directory path' })
map('c', '<c-x><c-f>', '<C-R>=expand("%:p")<cr>', { desc = 'Insert file path' })

-- Terminal Mappings
map("t", "<c-]><c-]>", "<c-\\><c-n>", { desc = "Enter Normal Mode" })
map("t", "<c-]>]", "<c-]>", { noremap = true, desc = "Send literal C-]" })

-- Terminal window navigation
map('t', '<C-]><C-h>', '<cmd>wincmd h<cr>', { desc = 'Move to left window' })
map('t', '<C-]><C-j>', '<cmd>wincmd j<cr>', { desc = 'Move to lower window' })
map('t', '<C-]><C-k>', '<cmd>wincmd k<cr>', { desc = 'Move to upper window' })
map('t', '<C-]><C-l>', '<cmd>wincmd l<cr>', { desc = 'Move to right window' })

-- Terminal tab navigation
map('t', '<C-]><Tab>', '<cmd>tabn<cr>', { desc = 'Next tab' })
map('t', '<C-]><S-Tab>', '<cmd>tabp<cr>', { desc = 'Previous tab' })

-- Enhanced gf/gF mappings:
-- Check for line number after the filename (supports: file:10 or file line(s) 10)
local function open_file_under_cursor(pick_target)
  local cwd = vim.fn.getcwd()
  local filename = vim.fn.expand("<cfile>")
  local path = vim.fn.findfile(filename, cwd)
  if path == "" then
    path = vim.fn.finddir(filename, cwd)
  end
  if path == "" then
    vim.notify("No file or directory under cursor", vim.log.levels.WARN)
    return
  end

  -- Check if filename is followed by a line number
  local line = vim.fn.getline(".")
  local _, filename_end = line:find(filename, 1, true)
  local line_number = nil
  if filename_end then
    local after_filename = line:sub(filename_end + 1)
    -- Match :10 pattern
    local colon_match = after_filename:match("^%s*:%s*(%d+)")
    if colon_match then
      line_number = tonumber(colon_match)
    else
      -- Match " line 10" or " lines 10" pattern
      local line_match = after_filename:match("^%s*lines?%s+(%d+)")
      if line_match then
        line_number = tonumber(line_match)
      end
    end
  end

  local target = { win = vim.api.nvim_get_current_win() }
  if pick_target then
    target = win_picker.pick()
    if not target then
      return
    end
  end
  win_picker.open_file(target, path, line_number)
end

map("n", "gf", function() open_file_under_cursor(false) end, { desc = "Open file under cursor in current window" })
map("n", "gF", function() open_file_under_cursor(true) end, { desc = "Open file under cursor in picked window" })

-- Esc to clear search highlights
map({ "i", "n", "s" }, "<esc>", function()
  vim.cmd("noh")
  return "<esc>"
end, { expr = true, desc = "Escape and clear hlsearch" })

-- Clear search, diff update and redraw
map(
  "n",
  "<leader>ur",
  "<Cmd>nohlsearch<Bar>diffupdate<Bar>normal! <C-L><CR>",
  { desc = "Redraw / clear hlsearch / diff update" }
)

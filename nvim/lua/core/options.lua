local opt = vim.opt

-------------------
-- General settings
-------------------

-- Show line numbers
opt.number = true

-- Show relative line numbers
opt.relativenumber = true

-- Show incomplete commands at bottom
opt.showcmd = true
opt.showcmdloc = "statusline"

-- Time to wait for mapped sequence
opt.timeoutlen = 500

-- Disable mouse by default
opt.mouse = ''

-- Enable spell checking
opt.spell = true

-- Set spellcheck language
opt.spelllang = 'en_us'

-- Confirm to save changes before exiting modified buffer
opt.confirm = true

-- Decrease update time to make features like git signs, code diagnostics,
-- and swap file updates more responsive
opt.updatetime = 1000

-- Save and restore buffer-local and window-local options and mappings in
-- sessions, including filetypes, indentation, wrapping, and line numbers.
-- :restart restores a session; its first buffer can miss filetype detection
-- and remain untyped, preventing FileType hooks from enabling highlighting.
-- Restoring the saved filetype avoids that issue.
opt.sessionoptions:append('localoptions')

--------------------------
-- User Interface settings
--------------------------

-- Set 7 lines to the cursor - when moving vertically using j/k
opt.scrolloff = 7

-- Turn on the wild menu
opt.wildmenu = true

-- Completion behavior: longest:full,full
opt.wildmode = 'longest:full,full'

-- Ignore compiled files
opt.wildignore = {
  '*.o', '*~', '*.pyc', '*.pyo', '*.class', '*.swp',
  vim.fn.has('win32') == 1 and '.git\\*,.hg\\*,.svn\\*' or '*/.git/*,*/.hg/*,*/.svn/*,*/.DS_Store'
}

-- Always show current position
opt.ruler = true

-- Highlight current line
opt.cursorline = true
opt.cursorlineopt = "line"

-- Hide cmdline unless needed
opt.cmdheight = 0

-- Configure backspace so it acts as it should act
opt.backspace = 'eol,start,indent'

-- Allow cursor to wrap lines
opt.whichwrap:append('<,>,h,l')

-- Ignore case when searching
opt.ignorecase = true

-- When searching try to be smart about cases
opt.smartcase = true

-- Highlight search results
opt.hlsearch = true

-- Makes search act like search in modern browsers
opt.incsearch = true

-- Enable true color support
opt.termguicolors = true

-- Always show one status line across all windows
opt.laststatus = 3

-- Set the outer terminal title (or tmux pane title): the title of the last
-- focused terminal buffer while it runs, else "nvim <cwd>". Untruncated; the
-- outer terminal and tmux shorten it as they need.
opt.title = true
opt.titlestring = [[%{v:lua.require'core.utils'.title()}]]
opt.titlelen = 0

-- Always show tabline
opt.showtabline = 2

-- New horizontal splits below current
opt.splitbelow = true

-- New vertical splits right of current
opt.splitright = true

-- Min height of any window
opt.winheight = 5
-- Min height of the current window
opt.winminheight = 5

-- Merge signcolumn and number column
opt.signcolumn = 'number'

-- Preview substitutions in a split window
opt.inccommand = 'split'

-- W hides “written” messages when saving a file (“filename written”).
-- I hides the intro screen that appears on startup.
-- c hides completion messages like “match 1 of 2”.
-- C hides messages while scanning for completion items.
opt.shortmess:append({ W = true, I = true, c = true, C = true })

-- Override special fill chars
opt.fillchars = {
  diff = "╱",
}

-------------------------
-- Files/backups settings
-------------------------

-- Persistent undo history
opt.undofile = true

-- Load project-local .nvim.lua (trusted via :trust)
opt.exrc = true

---------------------
-- Text/tabs settings
---------------------

-- Use spaces instead of tabs
opt.expandtab = true

-- Smart tab handling
opt.smarttab = true

-- 1 tab == 4 spaces
opt.shiftwidth = 4
opt.tabstop = 4

-- round indentation with `>`/`<` to shiftwidth
opt.shiftround = true
-- Number of space inserted for indentation,
-- when zero the 'tabstop' value will be used
opt.shiftwidth = 0

-- Wrap indent to match line start
opt.breakindent = true

-- Automatically adjusts indentation for new lines based on programming syntax
opt.smartindent = true

-- Ensure lines break only at specific characters (like spaces or hyphens)
opt.linebreak = true

-- Wrap long lines
opt.wrap = true

-- Show line wrap indicator
opt.showbreak = '↪ '

opt.diffopt = vim.list_extend(opt.diffopt:get(), {
  -- Use histogram algorithm and line matching for more accurate diffs.
  "algorithm:histogram",
  "linematch:60",
  -- Keep 'wrap' as is in diff mode instead of forcing it off.
  "followwrap",
})

-- In a remote tmux session (ssh/mosh/et all set SSH_CONNECTION), override
-- clipboard copy to use the yank script — it targets the right tmux client
-- so OSC 52 reaches the terminal even from floating panes (popups) and
-- populates the tmux paste buffer. Outside tmux, nvim's default OSC 52
-- handling is sufficient.
if os.getenv('SSH_CONNECTION') and os.getenv('TMUX') then
  local osc52 = require('vim.ui.clipboard.osc52')
  vim.g.clipboard = {
    name = 'OSC 52 (yank)',
    copy = { ['+'] = 'yank', ['*'] = 'yank' },
    paste = { ['+'] = osc52.paste('+'), ['*'] = osc52.paste('*') },
  }
end

-- Also copy URLs and paths opened by gx or plugins to the system clipboard.
local original_ui_open = vim.ui.open
vim.ui.open = function(path, opts)
  require('core.utils').yank_to_register(path, '+')
  return original_ui_open(path, opts)
end

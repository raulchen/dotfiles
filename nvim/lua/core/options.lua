-------------------
-- General settings
-------------------

-- Show line numbers
vim.o.number = true

-- Show relative line numbers
vim.o.relativenumber = true

-- Show incomplete commands at bottom
vim.o.showcmd = true
vim.o.showcmdloc = "statusline"

-- Time to wait for mapped sequence
vim.o.timeoutlen = 500

-- Disable mouse by default
vim.o.mouse = ''

-- Enable spell checking
vim.o.spell = true

-- Set spellcheck language
vim.o.spelllang = 'en_us'

-- Confirm to save changes before exiting modified buffer
vim.o.confirm = true

-- Decrease update time to make features like git signs, code diagnostics,
-- and swap file updates more responsive
vim.o.updatetime = 1000

-- Save and restore buffer-local and window-local options and mappings in
-- sessions, including filetypes, indentation, wrapping, and line numbers.
-- :restart restores a session; its first buffer can miss filetype detection
-- and remain untyped, preventing FileType hooks from enabling highlighting.
-- Restoring the saved filetype avoids that issue.
vim.opt.sessionoptions:append('localoptions')

--------------------------
-- User Interface settings
--------------------------

-- Set 7 lines to the cursor - when moving vertically using j/k
vim.o.scrolloff = 7

-- Turn on the wild menu
vim.o.wildmenu = true

-- Completion behavior: longest:full,full
vim.o.wildmode = 'longest:full,full'

-- Ignore compiled files
vim.o.wildignore = '*.o,*~,*.pyc,*.pyo,*.class,*.swp,'
  .. (vim.fn.has('win32') == 1 and '.git\\*,.hg\\*,.svn\\*' or '*/.git/*,*/.hg/*,*/.svn/*,*/.DS_Store')

-- Always show current position
vim.o.ruler = true

-- Highlight current line
vim.o.cursorline = true
vim.o.cursorlineopt = "line"

-- Hide cmdline unless needed
vim.o.cmdheight = 0

-- Configure backspace so it acts as it should act
vim.o.backspace = 'eol,start,indent'

-- Allow cursor to wrap lines
vim.opt.whichwrap:append('<,>,h,l')

-- Ignore case when searching
vim.o.ignorecase = true

-- When searching try to be smart about cases
vim.o.smartcase = true

-- Highlight search results
vim.o.hlsearch = true

-- Makes search act like search in modern browsers
vim.o.incsearch = true

-- Enable true color support
vim.o.termguicolors = true

-- Always show one status line across all windows
vim.o.laststatus = 3

-- Set the outer terminal title (or tmux pane title): the title of the last
-- focused terminal buffer while it runs, else "nvim <cwd>". Untruncated; the
-- outer terminal and tmux shorten it as they need.
vim.o.title = true
vim.o.titlestring = [[%{v:lua.require'core.utils'.title()}]]
vim.o.titlelen = 0

-- Always show tabline
vim.o.showtabline = 2

-- New horizontal splits below current
vim.o.splitbelow = true

-- New vertical splits right of current
vim.o.splitright = true

-- Min height of any window
vim.o.winheight = 5
-- Min height of the current window
vim.o.winminheight = 5

-- Merge signcolumn and number column
vim.o.signcolumn = 'number'

-- Preview substitutions in a split window
vim.o.inccommand = 'split'

-- W hides “written” messages when saving a file (“filename written”).
-- I hides the intro screen that appears on startup.
-- c hides completion messages like “match 1 of 2”.
-- C hides messages while scanning for completion items.
vim.opt.shortmess:append('WIcC')

-- Override special fill chars
vim.o.fillchars = 'diff:╱'

-------------------------
-- Files/backups settings
-------------------------

-- Persistent undo history
vim.o.undofile = true

-- Load project-local .nvim.lua (trusted via :trust)
vim.o.exrc = true

---------------------
-- Text/tabs settings
---------------------

-- Use spaces instead of tabs
vim.o.expandtab = true

-- Smart tab handling
vim.o.smarttab = true

-- 1 tab == 4 spaces
vim.o.shiftwidth = 4
vim.o.tabstop = 4

-- round indentation with `>`/`<` to shiftwidth
vim.o.shiftround = true
-- Number of space inserted for indentation,
-- when zero the 'tabstop' value will be used
vim.o.shiftwidth = 0

-- Wrap indent to match line start
vim.o.breakindent = true

-- Automatically adjusts indentation for new lines based on programming syntax
vim.o.smartindent = true

-- Ensure lines break only at specific characters (like spaces or hyphens)
vim.o.linebreak = true

-- Wrap long lines
vim.o.wrap = true

-- Show line wrap indicator
vim.o.showbreak = '↪ '

-- Use histogram algorithm and line matching for more accurate diffs.
vim.opt.diffopt:append('algorithm:histogram,linematch:60')
-- Keep 'wrap' as is in diff mode instead of forcing it off.
vim.opt.diffopt:append('followwrap')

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

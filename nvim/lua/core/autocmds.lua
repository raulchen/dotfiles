local api = vim.api

local general_group = api.nvim_create_augroup('GeneralSettings', { clear = true })

api.nvim_create_autocmd({ 'BufEnter', 'TermOpen' }, {
  desc = 'Track the last focused terminal buffer, for the outer terminal title',
  group = general_group,
  callback = function(event)
    -- TermOpen covers a terminal opened in the current window, whose BufEnter
    -- fires before it's a terminal.
    if vim.bo[event.buf].buftype == 'terminal' and event.buf == api.nvim_get_current_buf() then
      vim.g.title_terminal = event.buf
    end
  end,
})

api.nvim_create_autocmd({ 'TermRequest', 'TermClose' }, {
  desc = 'Refresh the outer terminal title when the tracked terminal is renamed or exits',
  group = general_group,
  callback = function(event)
    -- OSC 0 and 2 change b:term_title, but only redraw the status line.
    if event.event == 'TermRequest' and not event.data.sequence:match('^\027%][02];') then return end
    vim.schedule(function()
      if event.buf == vim.g.title_terminal then
        -- Reassigning the option forces Neovim to reevaluate its expression.
        vim.o.titlestring = vim.o.titlestring
      end
    end)
  end,
})

api.nvim_create_autocmd('BufReadPost', {
  desc = 'Return to last cursor position',
  group = general_group,
  pattern = '*',
  callback = function()
    -- Skip `.git/COMMIT_EDITMSG`
    if vim.fn.expand('%:t') == 'COMMIT_EDITMSG' then return end
    local mark = vim.api.nvim_buf_get_mark(0, '"')
    local lcount = vim.api.nvim_buf_line_count(0)
    if mark[1] > 0 and mark[1] <= lcount then
      pcall(vim.api.nvim_win_set_cursor, 0, mark)
    end
  end,
})

api.nvim_create_autocmd('BufWritePre', {
  desc = 'Trim trailing whitespaces on save',
  group = general_group,
  pattern = '*',
  callback = function()
    local save = vim.fn.winsaveview()
    vim.cmd([[keepjumps keeppatterns %s/\s\+$//e]])
    vim.fn.winrestview(save)
  end,
})

vim.api.nvim_create_autocmd("TextYankPost", {
  desc = "Highlight on yank",
  group = general_group,
  callback = function()
    -- 0.13 renamed on_yank to hl_op and deprecated the old name.
    local hl_op = vim.hl.hl_op or vim.hl.on_yank
    hl_op({ higroup = "CurSearch", timeout = 300 })
  end,
})

vim.api.nvim_create_autocmd({ "BufWritePre" }, {
  desc = "Auto create parent dir when saving a file",
  group = general_group,
  callback = function(event)
    if event.match:match("^%w%w+://") then
      return
    end
    local file = vim.loop.fs_realpath(event.match) or event.match
    local dir = vim.fn.fnamemodify(file, ":p:h")
    if vim.fn.isdirectory(dir) == 0 then
      if vim.fn.confirm("Create directory: " .. dir .. "?", "&Yes\n&No") == 1 then
        vim.fn.mkdir(dir, "p")
      end
    end
  end,
})

require("util.window_resize").setup(general_group)

-- When using clangd with Bazel, "go to definition" often lands on symlinked
-- files under bazel-out/. This autocmd resolves them to the real source files.
vim.api.nvim_create_autocmd("BufReadPost", {
  desc = "Resolve bazel-out symlinks to real source files",
  group = general_group,
  callback = function(event)
    local buf_path = vim.api.nvim_buf_get_name(event.buf)
    if not buf_path:find("/bazel%-") then
      return
    end
    local real_path = vim.fn.resolve(buf_path)
    if real_path ~= buf_path then
      local cursor = vim.api.nvim_win_get_cursor(0)
      vim.api.nvim_buf_set_name(event.buf, real_path)
      vim.cmd("edit")
      pcall(vim.api.nvim_win_set_cursor, 0, cursor)
    end
  end,
})

vim.api.nvim_create_autocmd('BufWinEnter', {
  desc = "Make window irreplaceable for certain filetypes",
  group = general_group,
  pattern = '*',
  callback = function()
    local filetypes = {
      "notify",
      "qf",
      "gitsigns-blame",
      "snacks_picker_input",
      "snacks_picker_list",
      "ergoterm",
    }
    if vim.tbl_contains(filetypes, vim.bo.filetype) then
      -- Only set winfixbuf when the window is not full screen
      local win_count = #vim.api.nvim_tabpage_list_wins(0)
      if win_count > 1 then
        vim.wo.winfixbuf = true
      end
    end
  end,
})

-- Filetype specific settings

local filetype_group = api.nvim_create_augroup('FileTypeSettings', { clear = true })

-- Update formatoptions for all filetypes
vim.api.nvim_create_autocmd("FileType", {
  group = filetype_group,
  pattern = "*",
  callback = function()
    -- Use vim.schedule to ensure that the autocmd runs after the default
    -- formatoptions are set
    vim.schedule(function()
      vim.opt_local.formatoptions:remove({
        "t", -- Do not auto-wrap text using textwidth
        "c", -- Do not auto-wrap comments using textwidth
        "o", -- Do not insert comment leader after hitting o/O
      })
      -- Automatically insert the comment leader after hitting Enter
      vim.opt_local.formatoptions:append("r")
    end)
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  desc = "Close some filetypes with <q>",
  group = filetype_group,
  pattern = {
    "help",
    "man",
    "notify",
    "qf",
  },
  callback = function(event)
    vim.keymap.set("n", "q", "<cmd>close<cr>", { buffer = event.buf, silent = true })
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  desc = "Open the quickfix entry in a picked window",
  group = filetype_group,
  pattern = "qf",
  callback = function(event)
    vim.keymap.set("n", "<S-CR>", function()
      local info = vim.fn.getwininfo(vim.api.nvim_get_current_win())[1]
      local list = info.loclist == 1 and vim.fn.getloclist(0) or vim.fn.getqflist()
      local item = list[vim.fn.line(".")]
      -- Entries without a buffer are plain text (compiler notes, separators):
      -- nothing to place, so let the built-in <CR> deal with them.
      if not item or item.bufnr == 0 then
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<CR>", true, false, true), "n", false)
        return
      end
      local win_picker = require("core.window_picker")
      local target = win_picker.pick()
      if not target then return end
      win_picker.show_buf(target, item.bufnr, item.lnum, math.max(0, (item.col or 1) - 1))
    end, { buffer = event.buf, desc = "Open entry in picked window" })
  end,
})

vim.api.nvim_create_autocmd("FileType", {
  desc = "Disable buffer listing for certain filetypes",
  group = filetype_group,
  pattern = {
    "help",
    "man",
    "notify",
    "qf",
  },
  callback = function(event)
    vim.bo[event.buf].buflisted = false
  end,
})

api.nvim_create_autocmd('FileType', {
  desc = 'Python autocmd',
  group = filetype_group,
  pattern = { 'python', 'pyrex' },
  callback = function()
    -- Fold based on indentation
    vim.opt_local.foldmethod = 'indent'
    vim.opt_local.foldlevel = 99
    -- Set macro 'p' to print a debug message
    local esc = vim.api.nvim_replace_termcodes('<esc>', true, true, true)
    vim.fn.setreg('p', 'yoprint("=== "' .. esc .. 'PA, )' .. esc .. 'P')
  end
})

api.nvim_create_autocmd('FileType', {
  desc = 'C/C++: Use //-style comments',
  group = filetype_group,
  pattern = { 'c', 'cpp' },
  callback = function()
    vim.opt_local.commentstring = '// %s'
  end
})

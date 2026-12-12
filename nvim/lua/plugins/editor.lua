local vim_sleuth = {
  "tpope/vim-sleuth",
  event = "VeryLazy",
}


local which_key = {
  "folke/which-key.nvim",
  event = "VeryLazy",
  config = function()
    local wk = require("which-key")
    ---@diagnostic disable-next-line: missing-fields
    wk.setup({
      preset = "modern",
      -- Let z= reach the built-in spell suggestions, which open in the
      -- vim.ui.select picker on Nvim 0.13.
      plugins = { spelling = { enabled = false } },
    })
    wk.add({
      { "<leader>a", group = "ai" },
      { "<leader>b", group = "buffers" },
      { "<leader>c", group = "code" },
      { "<leader>d", group = "debug" },
      { "<leader>f", group = "find" },
      { "<leader>fg", group = "git" },
      { "<leader>g", group = "git" },
      { "<leader>os", group = "search" },
      { "<leader>s", group = "sessions" },
      { "<leader><tab>", group = "tabs" },
      { "<leader>u", group = "ui" },
      { "<leader>w", group = "windows" },
    })
  end,
  keys = {
    {
      "<leader>?",
      function()
        require("which-key").show({ global = false })
      end,
      desc = "List buffer local keymaps",
    },
  },
}

local flash = {
  "folke/flash.nvim",
  event = "VeryLazy",
  ---@type Flash.Config
  opts = {},
  keys = {
    { "s", mode = { "n", "x", "o" }, function() require("flash").jump() end, desc = "Flash" },
    { "S", mode = { "n", "x", "o" }, function() require("flash").treesitter() end, desc = "Flash Treesitter" },
    { "r", mode = "o", function() require("flash").remote() end, desc = "Remote Flash" },
    { "R", mode = { "o", "x" }, function() require("flash").treesitter_search() end, desc = "Treesitter Search" },
    { "<c-s>", mode = { "c" }, function() require("flash").toggle() end, desc = "Toggle Flash Search" },
  },
}

local mini_cursorword = {
  'echasnovski/mini.cursorword',
  version = '*',
  event = "VeryLazy",
  opts = {},
}

local mini_splitjoin = {
  'echasnovski/mini.splitjoin',
  version = '*',
  event = "VeryLazy",
  opts = {},
}

local mini_surround = {
  "echasnovski/mini.surround",
  version = "*",
  event = "VeryLazy",
  opts = {
    mappings = {
      add = "gsa", -- Add surrounding in Normal and Visual modes
      delete = "gsd", -- Delete surrounding
      find = "gsf", -- Find surrounding (to the right)
      find_left = "gsF", -- Find surrounding (to the left)
      highlight = "gsh", -- Highlight surrounding
      replace = "gsr", -- Replace surrounding
      update_n_lines = "gsn", -- Update `n_lines`
    },
  },
  keys = {
    { "gs", "", desc = "+surround" },
  }
}

local mini_ai = {
  "echasnovski/mini.ai",
  version = "*",
  event = "VeryLazy",
  opts = function()
    local ai = require("mini.ai")
    return {
      n_lines = 500,
      custom_textobjects = {
        k = ai.gen_spec.treesitter({ -- code block
          a = { "@block.outer", "@conditional.outer", "@loop.outer" },
          i = { "@block.inner", "@conditional.inner", "@loop.inner" },
        }),
        f = ai.gen_spec.treesitter({ a = "@function.outer", i = "@function.inner" }), -- function
        c = ai.gen_spec.treesitter({ a = "@class.outer", i = "@class.inner" }), -- class
        t = { "<([%p%w]-)%f[^<%w][^<>]->.-</%1>", "^<.->().*()</[^/]->$" }, -- tags
        d = { "%f[%d]%d+" }, -- digits
        e = { -- Word with case
          {
            "%u[%l%d]+%f[^%l%d]",
            "%f[%S][%l%d]+%f[^%l%d]",
            "%f[%P][%l%d]+%f[^%l%d]",
            "^[%l%d]+%f[^%l%d]",
          },
          "^().*()$",
        },
        g = function() -- Whole buffer, similar to `gg` and 'G' motion
          local from = { line = 1, col = 1 }
          local to = {
            line = vim.fn.line("$"),
            col = math.max(vim.fn.getline("$"):len(), 1),
          }
          return { from = from, to = to }
        end,
        u = ai.gen_spec.function_call(), -- u for "Usage"
        U = ai.gen_spec.function_call({ name_pattern = "[%w_]" }), -- without dot in function name
      },
      mappings = {
        -- Disable the following as the default mappings conflict with
        -- built-in LSP selection mappings on Neovim>=0.12
        around_next = '',
        inside_next = '',
        around_last = '',
        inside_last = '',
      },
    }
  end,
  config = function(_, opts)
    require("mini.ai").setup(opts)
  end,
}

-- Center the mini.files windows as a group, all at the same height.
-- mini.files lays them out left to right from the editor's left edge and
-- fires MiniFilesWindowUpdate after each refresh, so recompute every
-- position from the window order instead of shifting the current ones.
local function center_mini_files()
  local state = MiniFiles.get_explorer_state()
  if not state then
    return
  end
  local wins = {}
  local total_width = 0
  for _, win in ipairs(state.windows) do
    if vim.api.nvim_win_is_valid(win.win_id) then
      table.insert(wins, win.win_id)
      -- Add 2 for the left and right borders.
      total_width = total_width + vim.api.nvim_win_get_width(win.win_id) + 2
    end
  end
  local height = math.floor(vim.o.lines * 0.7)
  local row = math.floor((vim.o.lines - height) / 2) - 1
  local col = math.floor((vim.o.columns - total_width) / 2)
  for _, win in ipairs(wins) do
    local config = vim.api.nvim_win_get_config(win)
    config.row, config.col, config.height = row, col, height
    vim.api.nvim_win_set_config(win, config)
    col = col + config.width + 2
  end
end

-- Scroll the mini.files preview, the window right of the focused one, without
-- moving the cursor there: the preview is an explorer buffer whose lines
-- mini.files would read as directory entries.
local function scroll_mini_files_preview(keys)
  local state = MiniFiles.get_explorer_state()
  if not state then
    return
  end
  local cur = vim.api.nvim_get_current_win()
  for i, win in ipairs(state.windows) do
    local preview = state.windows[i + 1]
    if win.win_id == cur and preview and vim.api.nvim_win_is_valid(preview.win_id) then
      vim.api.nvim_win_call(preview.win_id, function()
        vim.cmd("normal! " .. vim.keycode(keys))
      end)
      return
    end
  end
end

-- Whether mini.files shows dot-files; read by the `content.filter` option.
local mini_files_show_hidden = true

local function mini_files_filter(entry)
  return mini_files_show_hidden or not vim.startswith(entry.name, ".")
end

-- The folder focused in the explorer.
local function mini_files_focused_dir()
  local state = MiniFiles.get_explorer_state()
  return state and state.branch[state.depth_focus]
end

-- Open the file under the cursor in a window chosen with the window picker.
-- Close the explorer first: it would close itself once the picker takes
-- focus, and the picker's splits should divide the window it was opened from.
local function mini_files_open_picked()
  local entry = MiniFiles.get_fs_entry()
  if not entry then
    return
  end
  if entry.fs_type == "directory" then
    return MiniFiles.go_in()
  end
  -- false: the user kept pending edits, so the explorer stays open.
  if MiniFiles.close() == false then
    return
  end
  local win_picker = require("core.window_picker")
  local target = win_picker.pick({ include_current = true })
  if not target then
    -- Cancelled: bring the explorer back as it was.
    MiniFiles.open(MiniFiles.get_latest_path())
    return
  end
  win_picker.open_file(target, entry.path)
end

local function mini_files_cd(cmd)
  local dir = mini_files_focused_dir()
  if dir then
    vim.cmd[cmd]({ args = { dir } })
    vim.notify((":%s %s"):format(cmd, vim.fn.fnamemodify(dir, ":~")))
  end
end

local function mini_files_toggle_hidden()
  mini_files_show_hidden = not mini_files_show_hidden
  -- Passing `content` forces the listings to be rebuilt with the filter.
  MiniFiles.refresh({ content = { filter = mini_files_filter } })
end

local function mini_files_toggle_preview()
  -- Change the config too, so the next explorer opens the same way.
  local preview = not MiniFiles.config.windows.preview
  MiniFiles.config.windows.preview = preview
  MiniFiles.refresh({ windows = { preview = preview } })
  -- A refresh keeps the shown preview as a column of the branch, so drop
  -- the columns right of the focused one.
  local state = MiniFiles.get_explorer_state()
  if not preview and state then
    MiniFiles.set_branch(vim.list_slice(state.branch, 1, state.depth_focus), { depth_focus = state.depth_focus })
  end
end

local function mini_files_open_external()
  local entry = MiniFiles.get_fs_entry()
  if entry then
    vim.ui.open(entry.path)
  end
end

-- Explorer keys, on top of mini.files' own (see `g?`).
local function map_mini_files_keys(buf)
  -- nowait: run at once instead of waiting for longer global keys that
  -- start the same way, such as mini.surround's gs* and the built-in gcc.
  local function map(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { buffer = buf, desc = desc, nowait = true })
  end
  map("J", function() scroll_mini_files_preview("<C-d>") end, "Scroll preview down")
  map("K", function() scroll_mini_files_preview("<C-u>") end, "Scroll preview up")
  -- g-prefixed keys whose built-in meanings are of no use in a listing.
  map("go", mini_files_open_picked, "Open in picked window")
  map("gc", function() mini_files_cd("cd") end, ":cd to focused folder")
  map("gC", function() mini_files_cd("tcd") end, ":tcd to focused folder")
  map("g.", mini_files_toggle_hidden, "Toggle hidden files")
  map("gp", mini_files_toggle_preview, "Toggle preview")
  map("gx", mini_files_open_external, "Open with system app")
  -- Save like a file: explorer buffers can't be written, so gs and :w
  -- apply the pending edits, as `=` does.
  map("gs", MiniFiles.synchronize, "Apply pending edits")
  vim.keymap.set("ca", "w", function()
    return (vim.fn.getcmdtype() == ":" and vim.fn.getcmdline() == "w") and "lua MiniFiles.synchronize()" or "w"
  end, { buffer = buf, expr = true, desc = "Apply pending edits" })
end

local mini_files = {
  'echasnovski/mini.files',
  -- Load at startup so `nvim <dir>` opens in the explorer.
  lazy = false,
  keys = {
    {
      "<leader>uf",
      function()
        local path = vim.api.nvim_buf_get_name(0)
        require("mini.files").open(vim.uv.fs_stat(path) and path or nil)
      end,
      desc = "Open file explorer at the current file",
    },
    {
      "<leader>uF",
      function() require("mini.files").open() end,
      desc = "Open file explorer at the working directory",
    },
  },
  opts = {
    content = {
      filter = mini_files_filter,
    },
    options = {
      -- Move deleted entries to mini.files' trash instead of deleting them.
      permanent_delete = false,
    },
    windows = {
      preview = true,
      width_preview = 60,
    },
  },
  config = function(_, opts)
    require("mini.files").setup(opts)
    -- Inside the explorer, the focused folder is the context directory, so
    -- pickers opened from it search there.
    require("util.context_cwd").register({
      dir = function()
        return vim.bo.filetype == "minifiles" and mini_files_focused_dir() or nil
      end,
      -- The explorer closes itself when it loses focus, moving focus back to
      -- its target window, which would also close a window opened over it.
      leave = function() MiniFiles.close() end,
    })
    vim.api.nvim_create_autocmd("User", {
      group = vim.api.nvim_create_augroup("MiniFilesCenter", { clear = true }),
      pattern = "MiniFilesWindowUpdate",
      callback = center_mini_files,
    })
    vim.api.nvim_create_autocmd("User", {
      group = vim.api.nvim_create_augroup("MiniFilesKeymaps", { clear = true }),
      pattern = "MiniFilesBufferCreate",
      callback = function(args) map_mini_files_keys(args.data.buf_id) end,
    })
  end,
}

return {
  vim_sleuth,
  which_key,
  flash,
  mini_cursorword,
  mini_splitjoin,
  mini_surround,
  mini_ai,
  mini_files,
}

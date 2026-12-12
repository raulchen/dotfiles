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
        if vim.bo.filetype ~= "minifiles" then
          return nil
        end
        local state = MiniFiles.get_explorer_state()
        return state and state.branch[state.depth_focus]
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

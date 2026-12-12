local context_cwd = require("util.context_cwd")

local snacks_keys = {}

-- snacks.picker configurations --

local function prompt_for_search_dir(callback)
  -- If buffer is not under cwd, prompt for the search directory.
  local buffer_dir = vim.fn.expand("%:p:h")
  local cwd = vim.fn.getcwd()
  if vim.startswith(buffer_dir, "/") and not vim.startswith(buffer_dir, cwd) then
    vim.ui.input({
      prompt = "Search directory: ",
      default = buffer_dir .. "/",
      completion = "dir",
    }, function(dir)
      if not dir then
        return
      end
      callback(dir)
    end)
    return true
  else
    return false
  end
end

local function picker_smart_files(opts)
  opts = opts or {}
  opts.cwd = opts.cwd or context_cwd.get({ leave = true })
  if not opts.cwd then
    local callback = function(dir)
      opts.cwd = dir
      picker_smart_files(opts)
    end
    if prompt_for_search_dir(callback) then
      return
    else
      opts.cwd = vim.fn.getcwd()
    end
  end
  if not opts.filter then
    opts.filter = { cwd = true, }
  end
  opts.title = opts.cwd
  -- Search dirs to cycle through.
  local search_dirs = {
    dirs = {
      opts.cwd,
    },
    current_index = 0
  }
  local buffer_dir = vim.fn.expand("%:p:h")
  if vim.startswith(buffer_dir, "/") and buffer_dir ~= opts.cwd then
    table.insert(search_dirs.dirs, buffer_dir)
  end

  opts.win = {
    input = {
      keys = {
        ["<c-g>"] = { "cycle_search_dirs", mode = { "i", "n" } },
      },
    },
  }
  opts.actions = {
    cycle_search_dirs = function(picker)
      if #search_dirs.dirs == 1 then
        return
      end
      search_dirs.current_index = (search_dirs.current_index + 1) % #search_dirs.dirs
      picker.opts.cwd = search_dirs.dirs[search_dirs.current_index + 1]
      vim.notify("Searching " .. picker.opts.cwd)
      picker:find()
    end,
  }

  ---@diagnostic disable-next-line: undefined-field
  require("snacks.picker").smart(opts)
end

local function picker_recent(opts)
  opts = opts or {}
  if not opts.filter then
    opts.filter = { cwd = false, }
  end
  if not opts.matcher then
    opts.matcher = { cwd_bonus = true, sort_empty = true }
  end
  opts.win = {
    input = {
      keys = {
        ["<c-g>"] = { "toggle_cwd", mode = { "i", "n" } },
      },
    },
  }
  opts.actions = {
    toggle_cwd = function(picker)
      picker.opts.filter.cwd = not picker.opts.filter.cwd
      if picker.opts.filter.cwd then
        vim.notify("Searching " .. vim.fn.getcwd())
      else
        vim.notify("Searching global")
      end
      picker:find()
    end,
  }
  require("snacks.picker").recent(opts)
end

local function picker_grep(opts)
  opts = opts or {}
  if not opts.dirs and not opts.cwd then
    opts.cwd = context_cwd.get({ leave = true })
  end
  if not opts.dirs and not opts.cwd then
    local callback = function(dir)
      opts.dirs = { dir }
      picker_grep(opts)
    end
    if prompt_for_search_dir(callback) then
      return
    end
  end
  require("snacks.picker").grep(opts)
end

local function picker_grep_word(opts)
  opts = opts or {}
  if not opts.dirs and not opts.cwd then
    opts.cwd = context_cwd.get({ leave = true })
  end
  if not opts.dirs and not opts.cwd then
    local callback = function(dir)
      opts.dirs = { dir }
      picker_grep_word(opts)
    end
    if prompt_for_search_dir(callback) then
      return
    end
  end
  require("snacks.picker").grep_word(opts)
end

-- Build a picker `confirm` handler that sends text to a terminal channel, then
-- restores focus and insert mode. snacks excludes the terminal window as a
-- "main" window, so on close it restores focus to a file window; re-focus the
-- terminal explicitly before startinsert, otherwise it lands in the wrong buffer.
local function terminal_send_confirm(term_win, term_chan, get_text)
  return function(picker, item)
    picker:close()
    if item and term_chan and term_chan > 0 then
      vim.api.nvim_chan_send(term_chan, get_text(item))
      vim.schedule(function()
        if vim.api.nvim_win_is_valid(term_win) then
          vim.api.nvim_set_current_win(term_win)
        end
        vim.cmd("startinsert")
      end)
    end
  end
end

local function picker_buffer_words()
  local term_win = vim.api.nvim_get_current_win()
  local term_buf = vim.api.nvim_get_current_buf()
  local term_chan = vim.bo[term_buf].channel

  local items = {}
  local seen = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      for _, line in ipairs(lines) do
        for word in line:gmatch("[%w_]+") do
          if #word >= 2 and word:match("[%a_]") and not seen[word] then
            seen[word] = true
            table.insert(items, { text = word })
          end
        end
      end
    end
  end

  require("snacks.picker").pick({
    source = "buffer_words",
    title = "Buffer words",
    items = items,
    format = function(item)
      return { { item.text } }
    end,
    preview = "none",
    layout = { preview = false },
    confirm = terminal_send_confirm(term_win, term_chan, function(item) return item.text end),
  })
end

local function picker_registers()
  local term_win = vim.api.nvim_get_current_win()
  local term_chan = vim.bo[vim.api.nvim_get_current_buf()].channel
  require("snacks.picker").registers({
    confirm = terminal_send_confirm(term_win, term_chan, function(item)
      return item.data or vim.fn.getreg(item.reg)
    end),
  })
end

local function picker_dirs(opts)
  opts = opts or {}
  -- Set default for hidden if not specified
  if opts.hidden == nil then
    opts.hidden = false
  end
  local search_dir
  opts.cwd = opts.cwd or context_cwd.get({ leave = true })
  if not opts.cwd then
    local callback = function(dir)
      opts.cwd = dir
      picker_dirs(opts)
    end
    if prompt_for_search_dir(callback) then
      return
    else
      search_dir = vim.fn.getcwd()
    end
    opts.cwd = search_dir
  end
  opts.title = "Directories in " .. (search_dir or opts.cwd)
  opts.win = {
    input = {
      keys = {
        ["<c-g>"] = { "toggle_hidden", mode = { "i", "n" } },
      },
    },
  }
  opts.actions = {
    toggle_hidden = function(picker)
      picker.opts.hidden = not (picker.opts.hidden or false)
      if picker.opts.hidden then
        vim.notify("Showing hidden directories")
      else
        vim.notify("Hiding hidden directories")
      end
      picker:find()
    end,
  }
  local search_cwd = opts.cwd -- Capture cwd in closure
  opts.finder = function(filter, ctx)
    local cmd, args

    -- Get current picker options (includes toggled hidden state)
    local picker_opts = ctx.picker.opts

    -- Simple command selection
    if vim.fn.executable("fd") == 1 then
      cmd = "fd"
      args = { "--type", "d", "--color", "never", "-E", ".git", ".", search_cwd }
    elseif vim.fn.executable("fdfind") == 1 then
      cmd = "fdfind"
      args = { "--type", "d", "--color", "never", "-E", ".git", ".", search_cwd }
    else
      cmd = "find"
      args = { search_cwd, "-type", "d", "-not", "-path", "*/.*" }
    end

    -- Handle hidden directories toggle
    if picker_opts.hidden then
      if cmd == "fd" or cmd == "fdfind" then
        table.insert(args, #args, "--hidden") -- Insert before path
      elseif cmd == "find" then
        -- Remove the hidden exclusion for find
        for i = #args, 1, -1 do
          if args[i] == "*/.*" and args[i - 1] == "-path" and args[i - 2] == "-not" then
            table.remove(args, i)
            table.remove(args, i - 1)
            table.remove(args, i - 2)
            break
          end
        end
      end
    end

    return require("snacks.picker.source.proc").proc({
      cmd = cmd,
      args = args,
      notify = not picker_opts.live,
      transform = function(item)
        item.file = item.text
        item.dir = true
      end,
    }, ctx)
  end
  require("snacks.picker")(opts)
end

local function picker_keys()
  local function p()
    return require("snacks.picker")
  end
  return {
    { "<leader>fa", function() p().pickers() end, desc = "Search all snacks.picker commands" },
    { "<leader>fR", function() p().resume() end, desc = "Resume last snacks.picker command" },
    -- Buffers and files.
    { "<leader>ff", function() picker_smart_files() end, desc = "Smart find files" },
    { "<leader>fd", function() picker_dirs() end, desc = "Find directories" },
    {
      "<leader>fz",
      function() p().zoxide({ confirm = { "edit", "close" } }) end,
      desc = "Find recent directories from zoxide"
    },
    { "<leader>fF", function() p().files() end, desc = "Find files" },
    { "<leader>fr", function() picker_recent() end, desc = "Find recent files" },
    { "<leader>fb", function() p().buffers() end, desc = "Find buffers" },
    { "<leader>fB", function() p().buffers({ hidden = true, nofile = true }) end, desc = "Find All Buffers" },
    -- Search
    { "<leader>fS", function() picker_grep() end, desc = "Search" },
    { "<leader>fs", function() picker_grep_word() end, desc = "Search word or visual selection", mode = { "n", "x" } },
    -- Lines
    { "<leader>fl", function() p().lines() end, desc = "Search lines" },
    { "<leader>fL", function() p().grep_buffers() end, desc = "Search lines from all buffers" },
    { "<c-]><c-w>", picker_buffer_words, desc = "Insert word from buffers", mode = "t" },
    { "<c-]><c-r>", picker_registers, desc = "Paste register into terminal", mode = "t" },
    --  Misc
    { "<leader>fu", function() p().undo() end, desc = "Find undo history" },
    { "<leader>f:", function() p().command_history() end, desc = "Find command history" },
    { "<leader>f/", function() p().search_history() end, desc = "Find search history" },
    { "<leader>f\"", function() p().registers() end, desc = "Find registers" },
    { "<leader>f'", function() p().marks() end, desc = "Find marks" },
    { "<leader>fj", function() p().jumps() end, desc = "Find jump list" },
    { "<leader>fn", function() p().notifications() end, desc = "Find notifications" },
    { "<leader>fh", function() p().help() end, desc = "Find help" },
    -- git
    { "<leader>fg", "+git", },
    { "<leader>fga", function() p().git_stash() end, desc = "Git stash" },
    { "<leader>fgb", function() p().git_branches() end, desc = "Git branches" },
    { "<leader>fgf", function() p().git_files() end, desc = "Git files" },
    { "<leader>fgh", function() p().git_log_file() end, desc = "Git file history" },
    { "<leader>fgH", function() p().git_log_line() end, mode = { "n", "x" }, desc = "Git line history" },
    { "<leader>fgl", function() p().git_log() end, desc = "Git log" },
    { "<leader>fgs", function() p().git_status() end, desc = "Git status" },
    { "<leader>fgd", function() p().git_diff() end, desc = "Git diffs" },
    --  quickfix
    { "<leader>ff", function() p().qflist() end, desc = "Search quickfix", ft = "qf" },
  }
end

for _, key in ipairs(picker_keys()) do
  table.insert(snacks_keys, key)
end

vim.api.nvim_create_user_command(
  "Rg",
  function(opts)
    picker_grep({
      search = opts.args,
      live = false,
      supports_live = true,
    })
  end,
  { nargs = "?" }
)

---@class snacks.picker.Config
local picker_opts = {
  layouts = {
    default = {
      layout = {
        width = 0.9,
        height = 0.9,
      },
    },
  },
  win = {
    input = {
      keys = {
        ["<c-a>"] = { "go_to_beginning_or_select_all", mode = { "n", "i" } },
        ["<c-e>"] = { "go_to_end", mode = { "i" } },
        ["<Esc>"] = false, -- disable <Esc> to close picker
        ["<c-w><c-w>"] = { "cycle_win", mode = { "n" } },
        ["<c-w>;"] = { "layout_float", mode = { "n" } },
      },
    },
    list = {
      keys = {
        ["<Esc>"] = false, -- disable <Esc> to close picker
        ["<c-w><c-w>"] = { "cycle_win", mode = { "n" } },
        ["<c-w>;"] = { "layout_float", mode = { "n" } },
      },
    },
    pipeline = {
      keys = {
        ["<Esc>"] = false, -- disable <Esc> to close picker
        ["<c-w><c-w>"] = { "cycle_win", mode = { "n" } },
      },
    },
  },
  actions = {
    go_to_beginning_or_select_all = function(picker)
      -- If in insert mode, go to beginning of line.
      -- Otherwise, select all.
      local m = vim.api.nvim_get_mode().mode
      if m == "i" then
        vim.api.nvim_feedkeys(
          vim.api.nvim_replace_termcodes("<Home>", true, false, true),
          "i",
          true
        )
      else
        picker:action("select_all")
      end
    end,
    go_to_end = function(picker)
      vim.api.nvim_feedkeys(
        vim.api.nvim_replace_termcodes("<End>", true, false, true),
        "i",
        true
      )
    end,
    -- Float counterpart of the built-in <c-w>HJKL layout_* actions: return
    -- to the picker's own float layout, or the global one for pickers that
    -- open as a split (e.g. the explorer). The layout_* actions turn off
    -- auto_close and jump.close for splits; restore the picker's own values.
    layout_float = function(picker)
      local opts = Snacks.picker.config.get(picker.init_opts)
      local layout = Snacks.picker.config.layout(opts)
      if (layout.layout.position or "float") ~= "float" then
        layout = Snacks.picker.config.layout({ layout = Snacks.picker.config.get().layout })
      end
      picker:set_layout(layout)
      picker.opts.auto_close = opts.auto_close
      picker.opts.jump.close = opts.jump.close
    end,
  },
  formatters = {
    file = {
      truncate = 80,
    },
  },
}

-- End of snacks.picker configurations --

local gitbrowse_keys = {
  { "<leader>go", function() Snacks.gitbrowse.open() end, desc = "Git browse", mode = { "n", "x" }, },
}

for _, key in ipairs(gitbrowse_keys) do
  table.insert(snacks_keys, key)
end

local explorer_keys = {
  {
    "<leader>ut",
    function()
      local buffer_dir = vim.fn.expand("%:p:h")
      local cwd = vim.fn.getcwd()
      if vim.startswith(buffer_dir, "/") and not vim.startswith(buffer_dir, cwd) then
        Snacks.explorer({ cwd = buffer_dir })
      else
        Snacks.explorer()
      end
    end,
    desc = "Toggle file explorer",
  },
}

for _, key in ipairs(explorer_keys) do
  table.insert(snacks_keys, key)
end

--@type snacks.dashboard.Config
local dashboard_opts = {
  preset = {
    keys = {
      { icon = " ", key = "f", desc = "Find File", action = function() picker_smart_files() end },
      { icon = " ", key = "r", desc = "Recent Files", action = function() picker_recent() end },
      { icon = " ", key = "n", desc = "New File", action = ":ene | startinsert" },
      { icon = " ", key = "S", desc = "Search Text", action = function() picker_grep() end },
      { icon = " ", key = "s", desc = "Restore Session", section = "session" },
      { icon = "󰒲 ", key = "L", desc = "Lazy", action = ":Lazy", enabled = package.loaded.lazy ~= nil },
      { icon = " ", key = "q", desc = "Quit", action = ":qa" },
    },
    header = table.concat({
      [[                               __                ]],
      [[  ___     ___    ___   __  __ /\_\    ___ ___    ]],
      [[ / _ `\  / __`\ / __`\/\ \/\ \\/\ \  / __` __`\  ]],
      [[/\ \/\ \/\  __//\ \_\ \ \ \_/ |\ \ \/\ \/\ \/\ \ ]],
      [[\ \_\ \_\ \____\ \____/\ \___/  \ \_\ \_\ \_\ \_\]],
      [[ \/_/\/_/\/____/\/___/  \/__/    \/_/\/_/\/_/\/_/]],
    }, "\n"),
  },
  sections = {
    { section = "header" },
    { icon = " ", title = "Keymaps", section = "keys", indent = 2, padding = 1 },
    {
      icon = " ",
      pane = 2,
      title = "Recent Files",
      section = "recent_files",
      indent = 2,
      padding = 1,
      cwd = true,
      limit = 10,
    },
    {
      icon = " ",
      pane = 2,
      title = "Projects",
      section = "projects",
      indent = 2,
      padding = 1,
    },
    { section = "startup" },
  },
}

local image_opts = {
  doc = {
    inline = false,
    float = true,
    max_width = 200,
    max_height = 200,
  }
}

-- snacks.image caches by source path with no mtime check, so reopening an
-- updated image renders the stale one. Drop its caches on attach.
--
-- PLUGIN-PATCH(snacks.nvim): overrides internal snacks.image.buf.attach.
-- Drop once snacks.image invalidates its cache on source mtime.
local function image_force_reload()
  local Buf = require("snacks.image.buf")
  local attach = Buf.attach
  Buf.attach = function(buf, opts)
    local src = opts and opts.src or vim.api.nvim_buf_get_name(buf)
    -- resolve-only: names the cache files for `src`, spawns no converter
    for _, step in ipairs(Snacks.image.convert.convert({ src = src }).steps) do
      if vim.startswith(step.file, Snacks.image.config.cache .. "/") then -- never the source itself
        vim.fn.delete(step.file)
      end
    end
    require("snacks.image.image").clear() -- forget what was already sent to the terminal
    return attach(buf, opts)
  end
end

return {
  "folke/snacks.nvim",
  priority = 1000,
  lazy = false,
  ---@type snacks.Config
  ---@diagnostic disable-next-line: missing-fields
  opts = {
    picker = picker_opts,
    indent = {},
    notifier = {},
    bigfile = {},
    scroll = { enabled = false },
    gitbrowse = {
      what = "permalink",
    },
    explorer = {
      replace_netrw = false,
    },
    dashboard = dashboard_opts,
    scope = {},
    image = image_opts,
    zen = {
      win = {
        width = 0.9,
        border = "hpad",
        backdrop = {
          transparent = false,
        },
      },
    },
  },
  keys = snacks_keys,
  init = function()
    image_force_reload() -- before snacks loads, so the session's first image is fresh too

    vim.api.nvim_create_autocmd("User", {
      pattern = "VeryLazy",
      callback = function()
        -- Setup some globals for debugging (lazy-loaded)
        _G.dd = function(...)
          Snacks.debug.inspect(...)
        end
        _G.bt = function()
          Snacks.debug.backtrace()
        end
        vim.print = _G.dd -- Override print to use snacks for `:=` command

        Snacks.toggle.zoom():map("<leader>wz"):map("<c-w>z")
        -- Zoom terminal window: leave terminal mode, toggle zoom, re-enter.
        vim.keymap.set("t", "<c-]><c-z>", function()
          vim.cmd("stopinsert")
          Snacks.toggle.zoom():toggle()
          vim.schedule(function() vim.cmd("startinsert") end)
        end, { desc = "Toggle zoom" })

        Snacks.toggle.zen():map("<leader>uz")
        Snacks.toggle.option("spell", { name = "spelling" }):map("<leader>us")
        Snacks.toggle.option("wrap", { name = "wrap" }):map("<leader>uw")
        Snacks.toggle.new({
          id = "dark_theme",
          name = "dark theme",
          get = function()
            return vim.g.colors_name == "onedark"
          end,
          set = function(state)
            vim.cmd(state and "colorscheme onedark" or "colorscheme onelight")
            -- laststatus gets reset when changing colorscheme,
            -- set it to 3 again
            vim.o.laststatus = 3
          end,
        }):map("<leader>uA") -- A for Appearance
      end,
    })
  end,
}

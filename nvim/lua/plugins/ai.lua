-- Prompt patterns per sidekick tool. agy's ">" is a common start of agent
-- output (e.g., markdown quotes), so match it only in agy terminals.
local prompt_patterns = {
  claude = [[^❯ ]],
  codex = [[^› ]],
  mirror = [[^› ]],
  agy = [[^\(> \|>$\)]],
}
local default_prompt_pattern = [[^\(❯ \|› \)]]

local function jump_to_prompt(direction)
  -- Read the tool from the window: the scrollback snapshot buffer shown in
  -- normal mode doesn't have the terminal buffer's vim.b.sidekick_cli.
  local tool = vim.w.sidekick_cli
  local pattern = prompt_patterns[tool and tool.name] or default_prompt_pattern
  local count = vim.v.count1
  -- the upper case 'W' disables wrapping around the file
  local flags = direction == "next" and "W" or "bW"
  for _ = 1, count do
    vim.fn.search(pattern, flags)
  end
end

local transcript = require("util.agent_transcript")

-- Cycle the layout (bottom -> right -> float) from terminal `t`, and give
-- every terminal the same one so the next one shown matches. focus() puts
-- back normal mode and the scrollback position; its startinsert doesn't
-- survive this keymap, so re-enter terminal mode after it if we were in it.
local function cycle_layout(t)
  local layout = ({ bottom = "right", right = "float", float = "bottom" })[t.opts.layout] or "bottom"
  for _, other in pairs(require("sidekick.cli.terminal").terminals) do
    other.opts.layout = layout
  end
  local insert = vim.fn.mode() == "t"
  t:hide()
  t:focus()
  if insert then
    vim.schedule(vim.cmd.startinsert)
  end
end

-- Lazy only updates the sidekick fork from origin: fetch upstream into
-- upstream/main and report commits the fork doesn't have. Fetch by URL, so
-- this works without an "upstream" remote in the clone.
local function check_sidekick_upstream()
  local dir = require("lazy.core.config").plugins["sidekick.nvim"].dir
  local fetch = { "git", "-C", dir, "fetch", "-q", "https://github.com/folke/sidekick.nvim.git",
    "+main:refs/remotes/upstream/main" }
  vim.system(fetch, {}, function(res)
    if res.code ~= 0 then
      return
    end
    local count = { "git", "-C", dir, "rev-list", "--count", "HEAD..upstream/main" }
    vim.system(count, { text = true }, function(out)
      local n = tonumber(vim.trim(out.stdout or "")) or 0
      if n > 0 then
        vim.schedule(function()
          vim.notify(("%d new upstream commit(s) to merge into the fork:\ngit -C %s merge upstream/main")
            :format(n, dir), vim.log.levels.WARN, { title = "sidekick.nvim" })
        end)
      end
    end)
  end)
end

local sidekick = {
  -- Fork of folke/sidekick.nvim with local changes; merge upstream by hand.
  "raulchen/sidekick.nvim",
  cmd = "Sidekick", -- e.g. `nvim +"Sidekick cli start ..."` from bin/agent-sessions
  init = function()
    vim.api.nvim_create_autocmd("User", { pattern = "LazyUpdate", callback = check_sidekick_upstream })
  end,
  opts = {
    -- Next Edit Suggestions are on by default; this config uses only the CLI.
    nes = {
      enabled = false,
    },
    cli = {
      absolute_paths = true,
      win = {
        layout = "bottom",
        float = {
          border = "single",
          width = 0.95,
          height = 0.95,
        },
        wo = {
          winfixwidth = false,
          winfixheight = false,
        },
        split = {
          width = 0, -- 0 = default split width (right/left layout)
          height = 0.8, -- 80% high for bottom/top layout
        },
        keys = {
          buffers = { "<c-]><c-b>", "buffers", mode = "nt", desc = "open buffer picker" },
          files = { "<c-]><c-f>", "files", mode = "nt", desc = "open file picker" },
          prompt = { "<c-]><c-p>", "prompt", mode = "nt", desc = "insert prompt or context" },
          next_session = { "<c-]>]", "next_session", mode = "nt", desc = "next session in cwd" },
          prev_session = { "<c-]>[", "prev_session", mode = "nt", desc = "previous session in cwd" },
          select = { "<c-]><c-s>", "select", mode = "nt", desc = "select or start a session" },
          transcript = {
            "<c-]><c-h>",
            function() transcript.open({ float = true }) end,
            mode = "nt",
            desc = "open agent transcript in float",
          },
          transcript_pick = {
            "<c-]>h",
            function() transcript.open() end,
            mode = "nt",
            desc = "open agent transcript (pick window)",
          },
          cycle_layout = { "<c-]><c-v>", cycle_layout, mode = "nt", desc = "cycle layout: bottom/right/float" },
          hide_ctrl_q = false, -- Disable hiding the terminal with Ctrl-Q in normal mode.
          hide_ctrl_z = false, -- Disable moving focus away from the terminal with Ctrl-Z.
          stopinsert = false, -- Disable entering terminal-normal mode with Ctrl-Q.
          nav_left = false, -- Disable navigating to the left window with Ctrl-H.
          nav_right = false, -- Disable navigating to the right window with Ctrl-L.
          nav_up = false, -- Disable navigating to the window above with Ctrl-K.
          nav_down = false, -- Disable navigating to the window below with Ctrl-J.
          send_selection = {
            "<leader>av",
            function()
              -- Get visual selection boundaries
              local mode = vim.fn.mode()
              local start_pos = vim.fn.getpos("v") -- where visual selection started
              local end_pos = vim.fn.getpos(".") -- current cursor position
              local lines = vim.fn.getregion(start_pos, end_pos, { type = mode })
              -- Exit visual mode
              vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
              -- Send selection to CLI
              require("sidekick.cli").send({ msg = table.concat(lines, "\n") })
            end,
            mode = "x",
            desc = "Send visual selection",
          },
        },
      },
      mux = {
        backend = "tmux",
        enabled = true,
      },
      tools = {
        agy = {
          cmd = { "agy" },
          is_proc = "\\<agy\\>",
          continue = { "--continue" },
        },
        claude = {
          cmd = { "claude", "--allow-dangerously-skip-permissions" },
        },
        mirror = {
          cmd = { "mirror" },
          is_proc = "\\<mirror\\.cli\\.main\\>",
          continue = { "--continue" },
          -- Mirror runs in alternate-screen fullscreen, so tmux capture-pane
          -- only holds the visible screen. Forward mouse wheel to Mirror and
          -- use <c-]><c-h> for Vim-native transcript navigation.
          native_scroll = true,
        },
      },
    },
  },
  keys = {
    {
      "<c-.>",
      function() require("sidekick.cli").toggle() end,
      desc = "Sidekick Toggle",
      mode = { "n", "t", "i", "x" },
    },
    {
      "<leader>aa",
      function() require("sidekick.cli").toggle() end,
      desc = "Sidekick Toggle CLI",
    },
    {
      "<leader>as",
      function() require("sidekick.cli").select() end,
      -- Or to select only installed tools:
      -- require("sidekick.cli").select({ filter = { installed = true } })
      desc = "Select CLI",
    },
    {
      "<leader>ad",
      function() require("sidekick.cli").close() end,
      desc = "Detach a CLI Session",
    },
    {
      "<leader>at",
      function() require("sidekick.cli").send({ msg = "{this}" }) end,
      mode = { "x", "n" },
      desc = "Send This",
    },
    {
      "<leader>af",
      function() require("sidekick.cli").send({ msg = "{file}" }) end,
      desc = "Send File",
    },
    {
      "<leader>al",
      function() require("sidekick.cli").send({ msg = "{line}" }) end,
      mode = { "n", "x" },
      desc = "Send Line(s)",
    },
    {
      "<leader>av",
      function() require("sidekick.cli").send({ msg = "{selection}" }) end,
      mode = { "x" },
      desc = "Send Visual Selection",
    },
    {
      "<leader>ap",
      function() require("sidekick.cli").prompt() end,
      mode = { "n", "x" },
      desc = "Sidekick Select Prompt",
    },
  },
  config = function(_, opts)
    require("sidekick").setup(opts)

    -- Mark the tmux pane of the sidekick agent whose terminal window has focus
    -- with @agent_viewing, so libexec/agents/tmux-agent-render can tell a done
    -- agent you're looking at from one whose terminal is hidden: its nested
    -- tmux client stays attached either way.
    local viewing -- The marked pane id.
    local function set_viewing(pane, wait)
      if pane == viewing or vim.fn.executable("tmux") == 0 then return end
      local cmd = { "tmux" }
      if viewing then vim.list_extend(cmd, { "set", "-pu", "-t", viewing, "@agent_viewing", ";" }) end
      if pane then
        local render = vim.fn.expand("~/dotfiles/libexec/agents/tmux-agent-render")
        vim.list_extend(cmd, { "set", "-p", "-t", pane, "@agent_viewing", "1", ";", "run-shell", "-b", render, ";" })
      end
      cmd[#cmd] = nil -- the trailing ";"
      viewing = pane
      local job = vim.system(cmd)
      if wait then job:wait(1000) end
    end
    local function focused_agent_pane()
      local id = vim.w.sidekick_session_id
      local terminal = id and require("sidekick.cli.terminal").get(id)
      local parent = terminal and terminal.parent
      return parent and parent.pane_id and parent:pane_id() or nil
    end
    local group = vim.api.nvim_create_augroup("sidekick_agent_viewing", { clear = true })
    vim.api.nvim_create_autocmd({ "WinEnter", "FocusGained" }, {
      group = group,
      callback = function() set_viewing(focused_agent_pane()) end,
    })
    vim.api.nvim_create_autocmd("FocusLost", { group = group, callback = function() set_viewing(nil) end })
    vim.api.nvim_create_autocmd("VimLeavePre", { group = group, callback = function() set_viewing(nil, true) end })

    -- Map [[ ]] for jumping between prompts in sidekick terminal buffers
    vim.api.nvim_create_autocmd("FileType", {
      pattern = "sidekick_terminal",
      callback = function(event)
        -- Defer to ensure we override the default keymaps
        vim.schedule(function()
          if not vim.api.nvim_buf_is_valid(event.buf) then return end
          vim.keymap.set("n", "]]", function() jump_to_prompt("next") end, {
            buffer = event.buf,
            noremap = true,
            desc = "Jump to next prompt",
          })
          vim.keymap.set("n", "[[", function() jump_to_prompt("prev") end, {
            buffer = event.buf,
            noremap = true,
            desc = "Jump to previous prompt",
          })
        end)
      end,
    })
  end,
}

if os.getenv("NVIM_DEV") == "0" then
  return {}
end

return {
  sidekick,
}

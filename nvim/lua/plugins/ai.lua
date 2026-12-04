local copilot_keys = {
  {
    "<leader>ac",
    function() require("copilot.suggestion").toggle_auto_trigger() end,
    desc = "Copilot: Toggle auto suggestion",
  },
}

local copilot_opts = {
  suggestion = {
    -- keymaps are managed by blink
    keymap = {
      accept = false,
      next = false,
      prev = false,
      dismiss = false,
    },
  },
  filetypes = {
    gitcommit = true,
  }
}

local copilot = {
  "zbirenbaum/copilot.lua",
  cmd = "Copilot",
  keys = copilot_keys,
  opts = copilot_opts,
}

-- Prompt patterns per sidekick tool. agy's ">" is a common start of agent
-- output (e.g., markdown quotes), so match it only in agy terminals.
local prompt_patterns = {
  claude = [[^❯ ]],
  codex = [[^› ]],
  agy = [[^\(> \|>$\)]],
}
local default_prompt_pattern = [[^\(❯ \|› \)]]

local function jump_to_prompt(direction)
  local tool = vim.b.sidekick_cli
  local pattern = prompt_patterns[tool and tool.name] or default_prompt_pattern
  local count = vim.v.count1
  -- the upper case 'W' disables wrapping around the file
  local flags = direction == "next" and "W" or "bW"
  for _ = 1, count do
    vim.fn.search(pattern, flags)
  end
end

local transcript = require("util.agent_transcript")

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
    nes = {
      enabled = false,
      diff = {
        inline = false,
      },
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
      },
    },
  },
  keys = {
    {
      "<leader>an",
      function()
        local nes = require("sidekick.nes")
        if not nes.have() then
          nes.update()
        else
          require("sidekick").nes_jump_or_apply()
        end
      end,
      expr = true,
      desc = "Request/Goto/Apply Next Edit Suggestion",
    },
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
    {
      "<c-]><c-h>",
      transcript.open,
      mode = { "n", "t" },
      ft = "sidekick_terminal",
      desc = "Open agent transcript snapshot",
    },
    {
      "<c-]><c-v>",
      function()
        local State = require("sidekick.cli.state")
        local states = State.get({ terminal = true })
        for _, state in ipairs(states) do
          if state.terminal then
            local opts = state.terminal.opts
            opts.layout = ({ bottom = "right", right = "float", float = "bottom" })[opts.layout] or "bottom"
            if state.terminal:is_open() then
              state.terminal:hide()
              state.terminal:show()
              state.terminal:focus()
              vim.schedule(vim.cmd.startinsert)
            end
          end
        end
      end,
      mode = { "n", "t" },
      ft = "sidekick_terminal",
      desc = "Cycle sidekick layout: bottom/right/float",
    },
  },
  config = function(_, opts)
    require("sidekick").setup(opts)

    Snacks.toggle({
      name = "Sidekick NES",
      get = function()
        return require("sidekick.nes").enabled
      end,
      set = function(state)
        require("sidekick.nes").enable(state)
      end,
    }):map("<leader>aN")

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
  copilot,
  sidekick,
}

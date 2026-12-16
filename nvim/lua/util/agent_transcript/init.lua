-- View agent transcripts using a shared Sidekick UI. Format modules own
-- transcript discovery and JSONL decoding; this module owns presentation.

local M = {}

local uv = vim.uv or vim.loop
local win_picker = require("core.window_picker")

function M.read_at(fd, len, offset)
  local parts, got = {}, 0
  while got < len do
    local chunk = uv.fs_read(fd, len - got, offset + got)
    if not chunk or chunk == "" then break end
    parts[#parts + 1] = chunk
    got = got + #chunk
  end
  return table.concat(parts)
end

-- Read the whole file, or only the range beginning at the latest boundary
-- reported by `find_cut(window, at_file_start, window_offset)`. Windows are
-- scanned backward in bounded chunks, with overlap for records crossing an
-- edge; the absolute window offset lets stateful finders de-duplicate it.
function M.tail(path, find_cut)
  local fd = uv.fs_open(path, "r", 438)
  if not fd then return nil end
  local stat = uv.fs_fstat(fd)
  if not stat then
    uv.fs_close(fd)
    return nil
  end

  local from = 0
  if find_cut then
    local chunk_size, overlap = 1024 * 1024, 64 * 1024
    local pos, carry = stat.size, ""
    while pos > 0 do
      local len = math.min(chunk_size, pos)
      pos = pos - len
      local chunk = M.read_at(fd, len, pos)
      local cut = find_cut(chunk .. carry, pos == 0, pos)
      if cut then
        from = pos + cut - 1
        break
      end
      carry = chunk:sub(1, overlap)
    end
  end

  local data = from < stat.size and M.read_at(fd, stat.size - from, from) or ""
  uv.fs_close(fd)
  return data
end

local function clean(value)
  return tostring(value):gsub("\27%[[0-9;?]*[ -/]*[@-~]", ""):gsub("\r", "")
end

function M.push(target, value)
  vim.list_extend(target, vim.split(clean(value), "\n", { plain = true }))
end

function M.summary(value)
  return (clean(value):match("[^\n]*")):sub(1, 120)
end

function M.fenced(lang, value)
  local lines = { "```" .. (lang or "") }
  M.push(lines, value)
  lines[#lines + 1] = "```"
  return lines
end

function M.content_text(content)
  if type(content) == "string" then return content end
  if type(content) ~= "table" then return "" end
  local parts = {}
  for _, item in ipairs(content) do
    if type(item) == "string" then
      parts[#parts + 1] = item
    elseif type(item) == "table" and item.text then
      parts[#parts + 1] = item.text
    end
  end
  return table.concat(parts, "\n")
end

function M.value_text(value)
  if type(value) == "string" then return value end
  if type(value) == "table" then
    local content = M.content_text(value)
    if content ~= "" then return content end
    local ok, encoded = pcall(vim.json.encode, value)
    return ok and encoded or vim.inspect(value)
  end
  return value == nil and "" or tostring(value)
end

function M.append_turn(out, blocks, role, body, body_blocks, has_text)
  if has_text then
    if #out > 0 and out[#out] ~= "" then out[#out + 1] = "" end
    out[#out + 1] = role == "user" and "You" or "Agent"
    out[#out + 1] = string.rep("-", 48)
  end
  local base = #out
  vim.list_extend(out, body)
  for _, block in ipairs(body_blocks or {}) do
    blocks[#blocks + 1] = { out = base + block[1], body = block[2] }
  end
  out[#out + 1] = ""
end

function M.append_block(out, blocks, label, body, opts)
  opts = opts or {}
  local line = "▸ " .. label
  if opts.preview and opts.preview ~= "" then
    line = line .. "  " .. M.summary(opts.preview)
  end
  out[#out + 1] = line
  if body and body ~= "" then
    blocks[#blocks + 1] = {
      out = #out,
      body = opts.raw_lines and body or M.fenced(opts.lang, body),
    }
  end
  if opts.blank ~= false then out[#out + 1] = "" end
end

function M.file_sig(path)
  local stat = path and uv.fs_stat(path)
  return stat and ("%s:%d:%d:%d"):format(
    path, stat.size, stat.mtime.sec, stat.mtime.nsec
  ) or nil
end

local transcript = M
---@class AgentTranscriptCandidate
---@field id string
---@field path string
---@field title string
---@field status string
---@field updated_at? number

local formats = {
  claude = require("util.agent_transcript.claude"),
  codex = require("util.agent_transcript.codex"),
  mirror = require("util.agent_transcript.mirror"),
}

-- A named Sidekick tool identifies itself directly. For the generic zsh tool,
-- inspect the pane's process tree so all supported agents share this viewer.
local function process_agent(terminal)
  local name = terminal and terminal.tool and terminal.tool.name
  if formats[name] then return name end
  local pane = terminal and terminal.parent and terminal.parent.tmux_pid
  if not pane then return "claude" end
  local procs = require("sidekick.cli.procs").new()
  local tools = require("sidekick.config").tools()
  local found
  procs:walk(pane, function(proc)
    for _, agent in ipairs({ "claude", "codex", "mirror" }) do
      if tools[agent] and tools[agent]:is_proc(proc) then
        found = agent
        return true
      end
    end
  end)
  return found or "claude"
end

local function target_sig(agent, target)
  local format = formats[agent]
  if format and format.sig then return format.sig(target) end
  local stat = target and uv.fs_stat(target)
  if not stat or stat.size == 0 then return nil end
  return transcript.file_sig(target)
end

function M.resolve(terminal, cwd, name)
  name = name or process_agent(terminal)
  local path, guessed = formats[name].resolve(terminal, cwd, transcript)
  return path, guessed, name
end

-- ── viewer (sidekick UI) ─────────────────────────────────────────────────────

-- Per-terminal viewer state, keyed by sidekick terminal id.
-- { buf = number, cursor = { lnum, col }, blocks = table?, compact_windows = number }
-- `blocks` maps a `▸` summary line number -> its stashed body lines, which are
-- shown in a float on <CR> rather than living in the (immutable) buffer.
-- Module-level so the buf (bufhidden=hide) and its buffer-local autocmds share
-- cursor state with future M.open invocations across reopens.
local transcripts = {}

-- Remember an explicit session choice for the lifetime of its Sidekick terminal
-- object. Weak keys make restarting the terminal a guaranteed escape hatch even
-- when Sidekick reuses its deterministic tool+cwd terminal id.
local selections = setmetatable({}, { __mode = "k" })

-- Namespace for the dim highlight on each `▸` summary line, so collapsed tool
-- blocks recede and the conversation prose stays prominent.
local ns = vim.api.nvim_create_namespace("agent_transcript")

local function find_focused_terminal()
  local Terminal = require("sidekick.cli.terminal")
  local current_buf = vim.api.nvim_get_current_buf()
  for _, t in pairs(Terminal.sessions()) do
    if t.buf == current_buf or t:is_focused() then return t end
  end
end

local function choose_candidate(terminal, term_cwd, agent, done)
  formats[agent].list_candidates(terminal, term_cwd, function(candidates)
    local cwd = uv.fs_realpath(term_cwd) or vim.fs.normalize(term_cwd)
    local remembered = selections[terminal]
    local match
    if remembered and remembered.agent == agent and remembered.cwd == cwd then
      for _, candidate in ipairs(candidates) do
        if candidate.id == remembered.id then
          match = candidate
          break
        end
      end
    end
    if remembered and not match then selections[terminal] = nil end

    if match then
      done(match, false)
      return
    end
    if #candidates == 0 then
      done(nil, true)
      return
    end
    if #candidates == 1 then
      done(candidates[1], false)
      return
    end
    vim.ui.select(candidates, {
      prompt = agent:gsub("^%l", string.upper) .. " session",
      kind = "agent_session",
      format_item = function(candidate)
        local title = vim.trim(tostring(candidate.title or candidate.id):gsub("%s+", " "))
        if title == "" then title = candidate.id end
        local stamp = type(candidate.updated_at) == "number"
            and os.date("%m-%d %H:%M", candidate.updated_at) or ""
        return ("%-11s  %s  %s  %s"):format(
          candidate.status or "live", stamp, vim.fn.strcharpart(title, 0, 100),
          candidate.id:sub(1, 8))
      end,
    }, function(candidate)
      if candidate then
        selections[terminal] = { agent = agent, cwd = cwd, id = candidate.id }
      end
      done(candidate, false)
    end)
  end)
end

local function open_terminal(terminal, term_cwd, agent, compact_windows, selected_path, use_float)
  local function resolve_path()
    if selected_path then return selected_path, false, agent end
    return M.resolve(terminal, term_cwd, agent)
  end

  local cache
  -- Returns (buf, blocks, sig). The signature is taken *before* the read and
  -- returned alongside the buffer, so the cache is always labelled with the
  -- content it actually holds: resolving a second time to sign it could pick up
  -- an append (or a different session) that this buffer doesn't contain, and
  -- that rebuild would then never happen.
  local function build_buf()
    local path, guessed, agent = resolve_path()
    if path and guessed and agent ~= "codex" then
      vim.notify("Couldn't identify this pane's session; showing the most recent transcript for this cwd",
        vim.log.levels.WARN)
    end
    if not path then return nil end
    local sig = target_sig(agent, path)
    local lines, blks = formats[agent].render(path, transcript, compact_windows)
    if not lines or #lines == 0 then return nil end
    local buf = vim.api.nvim_create_buf(true, true)
    vim.bo[buf].bufhidden = "hide"
    -- Snacks' bigfile detection only fires on file-backed buffers, not this
    -- scratch one, so pick the filetype ourselves. render-markdown needs a
    -- treesitter parse, and tree-sitter's markdown grammar parses the WHOLE
    -- document on first parse (~20ms/1000 lines, range hints don't help) — a
    -- one-time open-time hit. Collapsing tool bodies out of the buffer keeps
    -- this line count small, so markdown (treesitter + render-markdown) stays
    -- affordable; past 20000 lines (~200ms parse) fall back to `bigfile` (plain
    -- vim syntax, no treesitter) so opening a huge dump stays snappy.
    local big = #lines > 20000
    vim.bo[buf].filetype = big and "bigfile" or "markdown"
    local tool = terminal.tool and terminal.tool.name or "sidekick"
    local name = ("Transcript: %s"):format(tool)
    if not pcall(vim.api.nvim_buf_set_name, buf, name) then
      pcall(vim.api.nvim_buf_set_name, buf, ("%s #%d"):format(name, buf))
    end
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    -- Map each `▸` summary line to its stashed body (the buffer never mutates,
    -- so the line number is a stable key; <CR> on the line pops the body in a
    -- float) and dim it so collapsed blocks recede beneath the prose. The high
    -- priority keeps the dim above render-markdown/treesitter highlights.
    vim.api.nvim_set_hl(0, "AgentTranscriptFold", { link = "Comment", default = true })
    local by_line = {}
    for _, blk in ipairs(blks) do
      by_line[blk.out] = blk.body
      vim.api.nvim_buf_set_extmark(buf, ns, blk.out - 1, 0, {
        end_col = #lines[blk.out],
        hl_group = "AgentTranscriptFold",
        priority = 200,
      })
    end
    vim.bo[buf].modifiable = false
    vim.bo[buf].modified = false
    -- bigfile blanks `syntax`; restore cheap markdown syntax so the dump stays
    -- readable (vim regex highlighting — treesitter/render-markdown stay off).
    if big then
      vim.schedule(function()
        if vim.api.nvim_buf_is_valid(buf) then
          vim.bo[buf].syntax = "markdown"
        end
      end)
    end
    -- A normal (non-terminal) buffer: no mode-propagation or cursor-snap to
    -- fight. Persist the cursor and whether it was at the bottom across
    -- close/reopen and refresh.
    vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
      buffer = buf,
      callback = function()
        if vim.api.nvim_get_current_buf() == buf then
          local cur = vim.api.nvim_win_get_cursor(0)
          local total = vim.api.nvim_buf_line_count(buf)
          cache.cursor = cur
          cache.at_bottom = cur[1] >= math.max(1, total - 1)
        end
      end,
    })
    return buf, by_line, sig
  end

  -- Bail on a missing or empty transcript before asking where to show it. The
  -- picker then comes ahead of the (possibly slow) parse, so it appears immediately.
  local path, _, resolved_agent = resolve_path()
  local sig = target_sig(resolved_agent, path)
  if not sig then
    vim.notify("Transcript is empty", vim.log.levels.INFO)
    return
  end
  local target = use_float and { float = true } or win_picker.pick()
  if not target then return end

  -- Reuse the cached buffer when the transcript is unchanged; otherwise
  -- rebuild from fresh content. The cache entry also persists cache.cursor
  -- across close/reopen.
  cache = transcripts[terminal.id]
  local fresh = cache and cache.buf and vim.api.nvim_buf_is_valid(cache.buf)
      and sig and cache.sig == sig and cache.compact_windows == compact_windows
  if not fresh then
    local old_buf = cache and cache.buf
    local new_buf, new_blocks, new_sig = build_buf()
    if not new_buf then
      -- The file had bytes but nothing renderable (e.g. only metadata records).
      -- Don't leave behind an empty split/tab the pick made for us.
      if target.created and target.win and vim.api.nvim_win_is_valid(target.win) then
        pcall(vim.api.nvim_win_close, target.win, false)
      end
      vim.notify("Transcript is empty", vim.log.levels.INFO)
      return
    end
    if cache then
      cache.buf = new_buf
    else
      cache = { buf = new_buf }
      transcripts[terminal.id] = cache
    end
    cache.blocks = new_blocks
    cache.sig = new_sig
    cache.compact_windows = compact_windows
    if old_buf and old_buf ~= new_buf and vim.api.nvim_buf_is_valid(old_buf) then
      pcall(vim.api.nvim_buf_delete, old_buf, { force = true })
    end
  end

  local win = win_picker.show_buf(target, cache.buf)
  if not win then return end

  local function place_cursor(w)
    local total = vim.api.nvim_buf_line_count(cache.buf)
    local h = vim.api.nvim_win_get_height(w)
    local at_bottom = cache.cursor == nil or cache.at_bottom ~= false
    if at_bottom then
      cache.cursor = { total, 0 }
      cache.at_bottom = true
      vim.api.nvim_win_call(w, function()
        pcall(vim.fn.winrestview, {
          topline = math.max(1, total - h + 1),
          lnum = total,
          col = 0,
        })
      end)
    else
      local lnum = math.min(cache.cursor[1], total)
      local col = cache.cursor[2] or 0
      vim.api.nvim_win_call(w, function()
        pcall(vim.fn.winrestview, {
          topline = math.max(1, lnum - math.floor(h / 2)),
          lnum = lnum,
          col = col,
        })
      end)
    end
  end
  place_cursor(win)

  -- Pop the body of the `▸` block on the cursor line into a centred float,
  -- loaded on demand (the bodies never live in the transcript buffer). The
  -- float is a markdown scratch buffer, so its fenced code — diffs included —
  -- highlights exactly as it would inline. q/<Esc>/<CR> dismiss it.
  local function peek()
    local body = cache.blocks and cache.blocks[vim.fn.line(".")]
    if not body then return end
    local fbuf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(fbuf, 0, -1, false, body)
    vim.bo[fbuf].modifiable = false
    vim.bo[fbuf].filetype = "markdown"
    local wanted = 0
    for _, l in ipairs(body) do wanted = math.max(wanted, vim.fn.strdisplaywidth(l)) end
    local width = math.min(math.max(wanted + 1, 20), math.floor(vim.o.columns * 0.8))
    local height = math.min(#body, math.floor(vim.o.lines * 0.8))
    local fwin = vim.api.nvim_open_win(fbuf, true, {
      relative = "editor",
      width = width,
      height = height,
      row = math.floor((vim.o.lines - height) / 2),
      col = math.floor((vim.o.columns - width) / 2),
      style = "minimal",
      border = "rounded",
    })
    vim.wo[fwin].wrap = false
    local function shut()
      if vim.api.nvim_win_is_valid(fwin) then vim.api.nvim_win_close(fwin, true) end
    end
    for _, k in ipairs({ "q", "<esc>", "<cr>" }) do
      vim.keymap.set("n", k, shut, { buffer = fbuf, desc = "Close peek" })
    end
    vim.api.nvim_create_autocmd("WinLeave", { buffer = fbuf, once = true, callback = shut })
  end

  -- Pick a turn and jump to it. Turns are rendered as a speaker name over a
  -- rule, so a `You`/agent heading followed by one is the anchor; the label
  -- is that turn's first line of prose. The speaker is part of `text` so typing
  -- "agent" or "you" narrows the list.
  local function select_message()
    local lines = vim.api.nvim_buf_get_lines(cache.buf, 0, -1, false)
    local items = {}
    for i, line in ipairs(lines) do
      if (line == "You" or line == "Agent")
          and (lines[i + 1] or ""):match("^%-%-%-") then
        -- The body starts right under the rule. A blank there means the turn
        -- has no prose, so don't reach further and borrow the next one's.
        local msg = vim.trim(lines[i + 2] or "")
        if msg == "" then msg = "(empty)" end
        table.insert(items, 1, {
          buf = cache.buf,
          who = line,
          msg = msg,
          text = line .. " " .. msg,
          pos = { i, 0 },
        })
      end
    end
    if #items == 0 then
      vim.notify("No messages found", vim.log.levels.INFO)
      return
    end

    Snacks.picker.pick({
      source = "messages",
      items = items,
      format = function(item)
        return {
          { string.format("%4d", item.pos[1]), "SnacksPickerIdx" },
          { "  " },
          -- Distinct hues: SnacksPickerLabel links to SnacksPickerSpecial, so the
          -- two speakers would otherwise render identically.
          { ("%-6s"):format(item.who), item.who == "You" and "MoreMsg" or "Special" },
          { "  " },
          { item.msg },
        }
      end,
      layout = { preset = "default" },
      jump = { match = true },
      main = { current = true },
      sort = { fields = { "score:desc", "idx" } },
    })
  end

  local function close_float(w)
    w = w or vim.api.nvim_get_current_win()
    if vim.api.nvim_win_is_valid(w) and vim.api.nvim_win_get_config(w).relative ~= "" then
      vim.api.nvim_win_close(w, true)
      if terminal and terminal:is_open() and terminal:win_valid() then
        vim.api.nvim_set_current_win(terminal.win)
        vim.schedule(function()
          if terminal:win_valid() and terminal:buf_valid()
              and vim.api.nvim_get_current_win() == terminal.win
              and vim.api.nvim_win_get_buf(terminal.win) == terminal.buf then
            vim.cmd.startinsert()
          end
        end)
      end
    end
  end

  local function send_selection()
    local w = vim.api.nvim_get_current_win()
    local mode = vim.fn.mode()
    local lines = vim.fn.getregion(vim.fn.getpos("v"), vim.fn.getpos("."), { type = mode })
    vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "x", false)
    local msg = table.concat(lines, "\n")
    if msg == "" then return end
    close_float(w)
    if terminal and terminal.is_running and terminal:is_running() then
      terminal:send(msg .. "\n")
    else
      require("sidekick.cli").send({ msg = msg })
    end
  end

  local refresh
  local function bind_keys(buf, w)
    vim.keymap.set("n", "r", refresh, { buffer = buf, desc = "Refresh transcript" })
    vim.keymap.set("n", "m", select_message, { buffer = buf, desc = "Search messages" })
    -- Peek the block under the cursor in a float, loaded on demand.
    vim.keymap.set("n", "<cr>", peek, { buffer = buf, desc = "Peek block" })
    -- Jump between turn titles (works whether or not it's a bigfile, and
    -- targets speaker dividers rather than `##` content headings).
    vim.keymap.set("n", "]]", function() vim.fn.search([[\v^(You|Agent)$]], "W") end,
      { buffer = buf, desc = "Next turn" })
    vim.keymap.set("n", "[[", function() vim.fn.search([[\v^(You|Agent)$]], "bW") end,
      { buffer = buf, desc = "Prev turn" })
    vim.keymap.set("x", "<leader>av", send_selection,
      { buffer = buf, desc = "Send visual selection" })
    local is_float = w and vim.api.nvim_win_is_valid(w)
        and vim.api.nvim_win_get_config(w).relative ~= ""
    if is_float then
      vim.keymap.set("n", "q", function() close_float() end,
        { buffer = buf, desc = "Close transcript float" })
      vim.keymap.set({ "n", "x" }, "<c-]><c-h>", function() close_float() end,
        { buffer = buf, desc = "Close transcript float" })
    else
      pcall(vim.keymap.del, "n", "q", { buffer = buf })
      pcall(vim.keymap.del, "n", "<c-]><c-h>", { buffer = buf })
      pcall(vim.keymap.del, "x", "<c-]><c-h>", { buffer = buf })
    end
  end

  refresh = function()
    -- Wherever the transcript is now, which need not be the window it opened in.
    local w = vim.fn.bufwinid(cache.buf)
    if w == -1 then return end
    local old_total = vim.api.nvim_buf_line_count(cache.buf)
    local view = vim.api.nvim_win_call(w, vim.fn.winsaveview)
    local at_bottom = view.lnum >= math.max(1, old_total - 1)
    local rb, rblocks, rsig = build_buf()
    if not rb then return end
    local prev = cache.buf
    cache.buf, cache.blocks, cache.sig = rb, rblocks, rsig
    vim.api.nvim_win_set_buf(w, rb)
    pcall(vim.api.nvim_buf_delete, prev, { force = true })
    bind_keys(rb, w)
    local new_total = vim.api.nvim_buf_line_count(rb)
    local h = vim.api.nvim_win_get_height(w)
    if at_bottom then
      cache.cursor = { new_total, 0 }
      cache.at_bottom = true
      vim.api.nvim_win_call(w, function()
        pcall(vim.fn.winrestview, {
          topline = math.max(1, new_total - h + 1),
          lnum = new_total,
          col = 0,
        })
      end)
    else
      local lnum = math.min(view.lnum, new_total)
      cache.cursor = { lnum, view.col }
      cache.at_bottom = false
      vim.api.nvim_win_call(w, function()
        pcall(vim.fn.winrestview, {
          topline = math.min(view.topline, new_total),
          lnum = lnum,
          col = view.col,
        })
      end)
    end
  end

  bind_keys(cache.buf, win)

  vim.cmd.stopinsert()
end

-- Open the focused sidekick terminal's agent transcript in a read-only markdown
-- buffer. Accepts either a `compact_windows` integer or `{ compact_windows?:
-- number, float?: boolean }` (when `float` is true, opens directly in a float
-- without showing the window picker).
function M.open(opts)
  local compact_windows, use_float
  if type(opts) == "table" then
    compact_windows = opts.compact_windows
    use_float = opts.float == true
  else
    compact_windows = opts
    use_float = false
  end
  compact_windows = compact_windows == nil and 1 or compact_windows
  if type(compact_windows) ~= "number" or compact_windows < 0
      or compact_windows ~= math.floor(compact_windows) then
    vim.notify("compact_windows must be a non-negative integer", vim.log.levels.ERROR)
    return
  end
  local terminal = find_focused_terminal()
  if not terminal then
    vim.notify("No focused sidekick terminal", vim.log.levels.WARN)
    return
  end
  local term_cwd = (terminal.parent and terminal.parent.cwd)
      or terminal.cwd or vim.fn.getcwd()
  local agent = process_agent(terminal)

  choose_candidate(terminal, term_cwd, agent, function(candidate, fallback)
    if candidate then
      open_terminal(terminal, term_cwd, agent, compact_windows, candidate.path, use_float)
    elseif fallback then
      open_terminal(terminal, term_cwd, agent, compact_windows, nil, use_float)
    end
  end)
end

return M

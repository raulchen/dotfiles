-- Resolve and render Mirror transcripts stored in ~/.mirror/state.db via
-- libexec/agents/mirror-transcript.

local M = {}

local uv = vim.uv or vim.loop
local HELPER = vim.fn.expand("~/dotfiles/libexec/agents/mirror-transcript")

local function helper()
  return HELPER
end

-- Extract --conversation-id from a running `mirror.cli.main` process under
-- `pane_pid`, used as a fallback when the pane has no @agent_id marker.
local function proc_session_id(terminal)
  local pane = terminal and terminal.parent and terminal.parent.tmux_pid
  if not pane then return nil end
  local procs = require("sidekick.cli.procs").new()
  local found
  procs:walk(pane, function(proc)
    if proc.cmd:find("mirror%.cli%.main") then
      found = proc.cmd:match("%-%-conversation%-id[=%s]+([^%s]+)")
      if found then return true end
    end
  end)
  return found
end

local function finish_candidate(sid, cwd, done)
  local cmd = helper()
  if not sid or sid == "" or vim.fn.executable(cmd) ~= 1 then
    vim.schedule(function() done({}) end)
    return
  end
  local query_cwd = uv.fs_realpath(cwd) or vim.fs.normalize(cwd)
  vim.system({ cmd, "resolve", query_cwd, sid }, { text = true }, function(res)
    vim.schedule(function()
      local ok, info = pcall(vim.json.decode, res.code == 0 and res.stdout or "")
      if ok and type(info) == "table" and type(info.id) == "string" and info.id ~= "" then
        done({ {
          id = info.id,
          path = info.id,
          title = (info.title and info.title ~= "") and info.title or info.id,
          status = "live",
          updated_at = info.updated_at,
        } })
      else
        done({ {
          id = sid,
          path = sid,
          title = sid,
          status = "live",
        } })
      end
    end)
  end)
end

-- Return the exact live session belonging to this pane, from the @agent_id
-- option stamped by mirror/extensions/agent-status (falling back to
-- --conversation-id in the process's argv).
---@param done fun(candidates: AgentTranscriptCandidate[])
function M.list_candidates(terminal, cwd, done)
  local parent = terminal and terminal.parent
  local pane_id = parent and parent.pane_id and parent:pane_id() or nil
  if pane_id and vim.fn.executable("tmux") == 1 then
    vim.system(
      { "tmux", "display-message", "-p", "-t", pane_id, "#{@agent_kind}\t#{@agent_id}" },
      { text = true },
      function(res)
        vim.schedule(function()
          local out = res.code == 0 and vim.trim(res.stdout or "") or ""
          local kind, sid = out:match("^([^\t]*)\t(.*)$")
          if kind == "mirror" and sid and sid ~= "" then
            finish_candidate(sid, cwd, done)
          else
            finish_candidate(proc_session_id(terminal), cwd, done)
          end
        end)
      end
    )
    return
  end
  finish_candidate(proc_session_id(terminal), cwd, done)
end

-- Resolve the newest persisted session in `cwd` when no live id is available.
function M.resolve(_, cwd)
  local cmd = helper()
  if vim.fn.executable(cmd) ~= 1 then return nil end
  local query_cwd = uv.fs_realpath(cwd) or vim.fs.normalize(cwd)
  local res = vim.system({ cmd, "resolve", query_cwd }, { text = true }):wait(2000)
  local ok, info = pcall(vim.json.decode, res.code == 0 and res.stdout or "")
  if ok and type(info) == "table" and type(info.id) == "string" and info.id ~= "" then
    return info.id, info.guessed ~= false
  end
end

-- Mirror stores all sessions in one SQLite DB, so sign each session by its own
-- entry count and max sequence rather than stat'ing state.db.
function M.sig(session_id)
  local cmd = helper()
  if not session_id or session_id == "" or vim.fn.executable(cmd) ~= 1 then return nil end
  local res = vim.system({ cmd, "sig", session_id }, { text = true }):wait(2000)
  local sig = res.code == 0 and vim.trim(res.stdout or "") or ""
  return sig ~= "" and sig or nil
end

local function tool_render(name, input)
  if type(input) ~= "table" then
    return "", tostring(input or "")
  end
  if name == "edit" and input.new_string ~= nil then
    local ok, diff = pcall(vim.diff, (input.old_string or "") .. "\n", (input.new_string or "") .. "\n", { ctxlen = 3 })
    return "diff", (ok and diff ~= "" and diff) or vim.inspect({ old = input.old_string, new = input.new_string })
  end
  local lang = input.command and "bash" or ""
  return lang, tostring(input.command or input.content or input.file_text or vim.inspect(input))
end

function M.render(session_id, transcript, compact_windows)
  local cmd = helper()
  if not session_id or session_id == "" or vim.fn.executable(cmd) ~= 1 then return nil end
  local res = vim.system({ cmd, "dump", session_id, tostring(compact_windows or 1) }, { text = true }):wait(5000)
  if res.code ~= 0 or not res.stdout or res.stdout == "" then return nil end

  local out, blocks = {}, {}
  local push, summary, value_text = transcript.push, transcript.summary, transcript.value_text
  local agent_calls = {}

  for line in vim.gsplit(res.stdout, "\n", { plain = true }) do
    if line ~= "" then
      local ok, ev = pcall(vim.json.decode, line)
      if ok and type(ev) == "table" then
        if ev.kind == "compaction" and type(ev.summary) == "string" and ev.summary ~= "" then
          transcript.append_block(out, blocks, "context summary (compacted)", ev.summary)
        elseif ev.kind == "user" and type(ev.text) == "string" and ev.text ~= "" then
          local body = {}
          push(body, ev.text)
          transcript.append_turn(out, blocks, "user", body, nil, true)
        elseif ev.kind == "assistant" then
          local reasoning = type(ev.reasoning) == "string" and vim.trim(ev.reasoning) or ""
          if reasoning ~= "" then
            if #out > 0 and out[#out] ~= "" then out[#out + 1] = "" end
            local rlines = {}
            push(rlines, reasoning)
            for _, rl in ipairs(rlines) do
              out[#out + 1] = rl == "" and ">" or ("> " .. rl)
            end
            out[#out + 1] = ""
          end
          local body, body_blocks, has_text = {}, {}, false
          if type(ev.text) == "string" and ev.text ~= "" then
            has_text = true
            push(body, ev.text)
          end
          for _, tc in ipairs(ev.tool_calls or {}) do
            local name = tc.name or "tool"
            local input = tc.arguments or ""
            if type(input) == "string" and input ~= "" then
              local decoded_ok, decoded = pcall(vim.json.decode, input)
              if decoded_ok and type(decoded) == "table" then input = decoded end
            end
            local hint = type(input) == "table" and summary(value_text(
              input.command or input.file_path or input.path or input.pattern
              or input.query or input.queries or input.description or input.prompt
              or input.url or input.name or ""
            )) or summary(input)
            if tc.id and (name == "subagent" or name == "Agent" or name:find("agent", 1, true)) then
              agent_calls[tc.id] = true
            end
            push(body, hint ~= "" and ("▸ %s  %s"):format(name, hint) or ("▸ %s"):format(name))
            local lang, code = tool_render(name, input)
            body_blocks[#body_blocks + 1] = { #body, transcript.fenced(lang, code) }
          end
          if ev.streaming then
            if #body > 0 then
              body[#body + 1] = ""
              body[#body + 1] = "_(streaming…)_"
            elseif reasoning ~= "" then
              out[#out + 1] = "_(streaming…)_"
              out[#out + 1] = ""
            end
          end
          if #body > 0 then
            transcript.append_turn(out, blocks, "assistant", body, body_blocks, has_text)
          end
        elseif ev.kind == "tool" and type(ev.content) == "string" and ev.content ~= "" then
          local is_agent = (ev.call_id and agent_calls[ev.call_id]) or ev.name == "subagent"
          transcript.append_block(out, blocks,
            is_agent and "subagent response" or "result", ev.content, {
              preview = is_agent and nil or ev.content,
              blank = false,
            })
        elseif ev.kind == "task_result" and type(ev.content) == "string" and ev.content ~= "" then
          local is_agent = ev.name == "subagent" or ev.name == "spawn_agent"
          transcript.append_block(out, blocks,
            is_agent and "subagent response" or "result", ev.content, {
              preview = is_agent and nil or ev.content,
              blank = false,
            })
        end
      end
    end
  end
  return out, blocks
end

return M

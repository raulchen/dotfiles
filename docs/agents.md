# Coding agents

Integration of terminal coding agents with nvim, tmux and zsh.

## Features

Claude Code, Codex and Mirror support all the features below. agy runs in
sidekick.nvim terminals only.

- **Agent terminals in nvim** (sidekick.nvim): run agents in an nvim terminal
  that persists in tmux, send editor context to them, and switch between
  sessions and layouts.
- **Transcript viewer**: read the focused agent's conversation as a markdown
  buffer.
- **tmux indicators**: the window list shows which windows have agents that
  are blocked on you, finished but unseen, or working, with a count when there
  are several. The tmux switchers show the same.
- **Session picker** (`agent-sessions`): browse recent sessions of all agents,
  running ones first by urgency, and resume one or jump to a running one.
- **Session titles**: after the first turn, sessions are retitled from the
  whole turn rather than the first prompt.

## Integration framework

Each agent plugs into a few independent extension points. The hooks alone
give it the tmux indicators; the rest add features.

| Extension point | Contract | Where |
| --- | --- | --- |
| Lifecycle hooks | Call `agent-status <kind> <state>` on lifecycle events, with the hook JSON (`session_id`) on stdin. | `claude/settings.json`, `codex/hooks.json`, `mirror/extensions/agent-status/` |
| State recorder | Stores the state on the agent's tmux pane and re-renders. | `libexec/agents/agent-status` |
| tmux rendering | Agent-independent: reads pane states, keyed by pane. | `libexec/agents/tmux-agent-render` |
| Session adapter | A class with `sessions`, `session`, `preview`, `resume_command` and `running`, registered in `AGENTS`. | `bin/agent-sessions` |
| Transcript format | A module with `list_candidates`, `resolve` and `render`, registered in `formats`. | `nvim/lua/util/agent_transcript/` |
| sidekick tool | The tool's command, and its prompt pattern for `]]`/`[[`. | `nvim/lua/plugins/ai.lua` |
| Retitle (optional) | A hook script that sets the session title after the first turn. | `libexec/agents/*-retitle` |

The states:

- `working`: the agent is running a turn.
- `blocked`: it waits for you, on a permission prompt or a question.
- `done`: it finished a turn. It becomes `idle` once you see it.
- `idle`: nothing to report, e.g., after an interrupt.
- `clear`: the agent exited; forget the pane. The shell prompt also clears a
  pane's state, so a killed agent leaves no stale flag.

The pane is the key everywhere: hooks run inside the agent, so `$TMUX_PANE`
is its pane. A sidekick agent runs in a hidden tmux session, and is shown in
the window of the nvim attached to it.

## Adding an agent

1. Hooks: call `libexec/agents/agent-status <kind> <state>` from the agent's
   hook config, and accept the kind in `agent-status`, including how the agent
   marks subagent events.
2. Picker: add an `Agent` subclass to `bin/agent-sessions` and register it in
   `AGENTS`.
3. Transcripts: add `nvim/lua/util/agent_transcript/<kind>.lua` and register
   it in `formats` in `init.lua`, next to the tool names checked there.
4. sidekick: add the tool, if sidekick has no built-in one, and its prompt
   pattern in `nvim/lua/plugins/ai.lua`.
5. Optionally, a retitle script in `libexec/agents/`, hooked like the others.

"""Shared tmux and /proc helpers for the coding-agent tools.

Used by bin/agent-sessions and libexec/agents/tmux-agent-render, which import
it with the realpath-resolved libexec/agents directory on sys.path.

Agents mark their tmux pane with the pane options @agent_state, @agent_id and
@agent_kind (libexec/agents/agent-status). An agent run by sidekick.nvim lives
in its own pane in a hidden tmux session, which an nvim shows by attaching a
nested tmux client to it; showing_pane() maps such an agent to that nvim's
pane.
"""

import functools
import re
import subprocess
from collections import namedtuple

SIDEKICK_SESSION = re.compile(r"^[a-z_]+-[0-9a-f]+-")  # sidekick.nvim's tmux session names

# A row of `list-panes -a`. A window linked into several sessions lists its
# panes once per session. extra holds the values of tmux_state()'s extra formats.
Pane = namedtuple("Pane", "id pid window state agent_id agent_kind session_id session extra")
# A tmux client and the session and window it currently shows.
Client = namedtuple("Client", "pid window session")
# panes maps pane id to its first row; rows holds every row.
State = namedtuple("State", "panes rows clients")


def proc_stat(pid):
    """Fields of /proc/<pid>/stat after the command name: [0] state, [1] ppid,
    [4] tty, [19] start time in clock ticks since boot."""
    try:
        with open(f"/proc/{pid}/stat") as f:
            stat = f.read()
    except OSError:
        return None
    return stat[stat.rindex(")") + 2 :].split()


def proc_read(pid, name):
    try:
        with open(f"/proc/{pid}/{name}", "rb") as f:
            return [s.decode(errors="replace") for s in f.read().split(b"\0") if s]
    except OSError:
        return []


def tmux(socket, *args):
    """Run a tmux command on a server; return its output, or None on failure."""
    proc = subprocess.run(
        ["tmux", "-S", socket, *args], capture_output=True, text=True, encoding="utf-8", errors="replace"
    )
    return proc.stdout if proc.returncode == 0 else None


@functools.lru_cache(maxsize=None)
def tmux_state(socket, extra=()):
    """Return the State of a tmux server, or None if it isn't running.

    extra is a tuple of formats to also read for each pane, e.g. window options.
    Cached: call tmux_state.cache_clear() to read it again.
    """
    fields = ("#{pane_id}", "#{pane_pid}", "#{window_id}", "#{@agent_state}", "#{@agent_id}", "#{@agent_kind}",
              *extra, "#{session_id}", "#{session_name}")
    listing = tmux(socket, "list-panes", "-a", "-F", "\t".join(fields))
    if listing is None:
        return None
    panes, rows, clients = {}, [], []
    n = len(extra)
    for line in listing.splitlines():
        # The session name goes last, so a tab in it can't shift the fields.
        values = line.split("\t", len(fields) - 1)
        if len(values) != len(fields):
            continue
        pane_id, pane_pid, window, state, agent_id, agent_kind = values[:6]
        row = Pane(pane_id, int(pane_pid), window, state, agent_id, agent_kind, values[6 + n], values[7 + n],
                   tuple(values[6 : 6 + n]))
        rows.append(row)
        panes.setdefault(pane_id, row)
    for line in (tmux(socket, "list-clients", "-F", "#{client_pid}\t#{window_id}\t#{session_name}") or "").splitlines():
        values = line.split("\t", 2)
        if len(values) == 3:
            clients.append(Client(int(values[0]), values[1], values[2]))
    return State(panes, rows, clients)


def showing_pane(state, pane_id):
    """Return the id of the pane that shows a pane, or None.

    That is the pane itself, or for a pane in a sidekick.nvim tmux session, the
    pane whose process tree holds a client attached to that session: the nvim
    showing it. None if no nvim is attached, or the pane doesn't exist.
    """
    pane = state.panes.get(pane_id)
    if pane is None:
        return None
    if not SIDEKICK_SESSION.match(pane.session):
        return pane_id
    pane_by_pid = {p.pid: p.id for p in state.panes.values()}
    for client in state.clients:
        if client.session != pane.session:
            continue
        p = client.pid
        while p > 1:
            if p in pane_by_pid:
                return pane_by_pid[p]
            stat = proc_stat(p)
            p = int(stat[1]) if stat else 0
    return None

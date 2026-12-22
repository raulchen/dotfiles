"""Report Mirror lifecycle state to tmux via libexec/agents/agent-status."""

from __future__ import annotations

import asyncio
import contextlib
import dataclasses
import json
import os
import pathlib
from typing import override

from mirror.cli import actions, effects, extension, state

_RANK = {'idle': 0, 'working': 1, 'done': 2, 'blocked': 3}

_SYNC_ACTIONS = (
  actions.TurnStarted,
  actions.AgentTurnStarted,
  actions.TurnFinished,
  actions.SubmitRequested,
  actions.InputRejected,
  actions.InterruptDeclined,
  actions.ApprovalRequested,
  actions.ClearApproval,
  actions.DecideApproval,
  actions.RequestSecret,
  actions.ClearSecret,
  actions.OpenSelector,
  actions.SessionOpened,
  actions.SessionCreated,
  actions.SessionAttached,
  actions.ReplayFinished,
  actions.WorkerLoadingFinished,
  actions.WorkerReconnecting,
  actions.WorkerRecoveryFinished,
  actions.WorkerClosed,
  actions.WorkerFailed,
  actions.SetActive,
  actions.SetQuitting,
)


def _agent_status_path() -> pathlib.Path:
  repo_script = (
    pathlib.Path(__file__).resolve().parents[3]
    / 'libexec'
    / 'agents'
    / 'agent-status'
  )
  if repo_script.is_file():
    return repo_script
  return pathlib.Path.home() / 'dotfiles' / 'libexec' / 'agents' / 'agent-status'


@dataclasses.dataclass(frozen=True)
class _WorkspaceSnapshot:
  status: str
  session_id: str


@dataclasses.dataclass(frozen=True)
class _Sync:
  turn_finished: bool = False
  quitting: bool = False


def _workspace_status(
  current: state.State,
  *,
  turn_finished: bool,
) -> str:
  """Derive a tmux agent-status state from one workspace's reduced state."""
  if current.lifecycle.quitting:
    return 'idle'
  if current.approval.requests or current.secret.active:
    return 'blocked'
  if current.lifecycle.started and not current.session.replaying:
    working = current.activity.busy and (
      current.activity.work_started is not None
      or current.turn.agent_turn
      or bool(current.turn.queued)
    )
    if working:
      return 'working'
    if turn_finished and current.turn.outcome != 'interrupted':
      return 'done'
    if current.lifecycle.unread:
      return 'done'
  return 'idle'


class AgentStatusExtension(extension.Extension[None, _Sync, None]):
  """Publish Mirror's pane state and session id for tmux indicators."""

  def __init__(self) -> None:
    self._script = _agent_status_path()
    self._workspaces: dict[str, _WorkspaceSnapshot] = {}
    self._controller: object | None = None
    self._foreground_id: str | None = None
    self._last_sent: tuple[str, str] | None = None
    self._pending: tuple[str, str, bool] | None = None
    self._flush_task: asyncio.Task[None] | None = None
    self._unloading = False

  @classmethod
  @override
  def id(cls) -> str:
    return 'agent-status'

  @override
  async def on_foreground(self, context: extension.Context) -> None:
    if context.workspace_controller is not None:
      self._controller = context.workspace_controller
    key = self._workspace_key(context)
    self._foreground_id = key
    current = context.get_state()
    self._workspaces[key] = _WorkspaceSnapshot(
      status=_workspace_status(current, turn_finished=False),
      session_id=current.session.conversation_id,
    )
    self._schedule_publish()

  @override
  async def on_background(self, context: extension.Context) -> None:
    if context.workspace_controller is not None:
      self._controller = context.workspace_controller
    key = self._workspace_key(context)
    if self._foreground_id == key:
      self._foreground_id = None
    current = context.get_state()
    if current.lifecycle.quitting:
      self._workspaces.pop(key, None)
    else:
      self._workspaces[key] = _WorkspaceSnapshot(
        status=_workspace_status(current, turn_finished=False),
        session_id=current.session.conversation_id,
      )
    self._schedule_publish()

  @override
  async def on_unload(self, context: None) -> None:
    del context
    self._unloading = True
    self._pending = None
    if self._flush_task is not None:
      self._flush_task.cancel()
      with contextlib.suppress(asyncio.CancelledError):
        await self._flush_task
      self._flush_task = None
    self._workspaces.clear()
    self._controller = None
    self._foreground_id = None
    self._last_sent = None
    await self._run_status('clear', '')

  @override
  def reduce(
    self,
    global_state: state.State,
    action: actions.Action,
  ) -> tuple[
    None,
    tuple[effects.CoreEffect | extension.PrivateEffect[_Sync], ...],
  ]:
    if not isinstance(action, _SYNC_ACTIONS):
      return None, ()
    if isinstance(action, actions.TurnFinished) and global_state.session.replaying:
      return None, ()
    return None, (
      self.effect(
        _Sync(
          turn_finished=isinstance(action, actions.TurnFinished),
          quitting=isinstance(action, actions.SetQuitting),
        )
      ),
    )

  @override
  async def handle_effect(
    self, context: extension.Context, effect: _Sync
  ) -> None:
    if context.workspace_controller is not None:
      self._controller = context.workspace_controller
    key = self._workspace_key(context)
    current = context.get_state()
    if effect.quitting or current.lifecycle.quitting:
      self._workspaces.pop(key, None)
      if self._foreground_id == key:
        self._foreground_id = None
      self._schedule_publish()
      return

    if current.lifecycle.active:
      self._foreground_id = key
    status = _workspace_status(current, turn_finished=effect.turn_finished)
    self._workspaces[key] = _WorkspaceSnapshot(
      status=status,
      session_id=current.session.conversation_id,
    )
    self._schedule_publish(force=effect.turn_finished and status == 'done')

  @staticmethod
  def _workspace_key(context: extension.Context) -> str:
    # Remote workspaces pass workspace.id=None and share launch_workspace as
    # cwd, so distinguish them by their per-workspace dispatch closure.
    return context.workspace.id or f'host:{id(context.dispatch)}'

  def _selected_session_id(self) -> str:
    controller = self._controller
    if controller is None:
      return ''
    selected = getattr(controller, 'selected', None)
    agent = getattr(selected, 'agent', None)
    sid = getattr(agent, 'conversation_id', None)
    return sid if isinstance(sid, str) else ''

  def _aggregate(self) -> tuple[str, str] | None:
    if not self._workspaces:
      return None
    best = max(self._workspaces.values(), key=lambda snap: _RANK[snap.status])
    fg = (
      self._workspaces.get(self._foreground_id)
      if self._foreground_id is not None
      else None
    )
    if self._controller is not None:
      # Never fall back to a background workspace's session_id (e.g. an adopted
      # spawn_agent child tab) while the selected tab restarts or loads.
      session_id = self._selected_session_id() or (fg.session_id if fg else '')
    else:
      session_id = (fg.session_id if fg and fg.session_id else '') or best.session_id
    return best.status, session_id

  def _schedule_publish(self, *, force: bool = False) -> None:
    if self._unloading or not (os.environ.get('TMUX') and os.environ.get('TMUX_PANE')):
      return
    aggregated = self._aggregate()
    if aggregated is None:
      return
    status, session_id = aggregated
    if not force and self._last_sent == (status, session_id) and self._pending is None:
      return
    prev_force = self._pending[2] if self._pending is not None else False
    self._pending = (status, session_id, force or prev_force)
    if self._flush_task is None or self._flush_task.done():
      # Run on the loop directly so rapid workspace switches don't drop updates
      # when an outgoing workspace's extension boundary closes.
      self._flush_task = asyncio.get_running_loop().create_task(self._flush())

  async def _flush(self) -> None:
    while self._pending is not None and not self._unloading:
      status, session_id, force = self._pending
      self._pending = None
      if not force and self._last_sent == (status, session_id):
        continue
      await self._run_status(status, session_id)
      self._last_sent = (status, session_id)

  async def _run_status(self, status: str, session_id: str) -> None:
    if not (os.environ.get('TMUX') and os.environ.get('TMUX_PANE')):
      return
    if not os.access(self._script, os.X_OK):
      return
    payload = json.dumps({'session_id': session_id}).encode()
    try:
      proc = await asyncio.create_subprocess_exec(
        str(self._script),
        'mirror',
        status,
        stdin=asyncio.subprocess.PIPE,
        stdout=asyncio.subprocess.DEVNULL,
        stderr=asyncio.subprocess.DEVNULL,
      )
      try:
        await asyncio.wait_for(proc.communicate(payload), timeout=2.0)
      except TimeoutError:
        with contextlib.suppress(ProcessLookupError):
          proc.kill()
        await proc.wait()
    except OSError:
      return

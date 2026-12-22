"""Expose live Mirror streaming output and remote transcripts under /tmp.

Writes:
- /tmp/mirror-inflight-<uid>/<session_id>.json  (all sessions, while streaming)
- /tmp/mirror-remote-<uid>/<session_id>.jsonl   (hosted & SSH remote sessions,
  whose durable entries are not in local ~/.mirror/state.db)

Consumed by libexec/agents/mirror-transcript for the Neovim transcript viewer.
"""

from __future__ import annotations

import asyncio
from collections.abc import Sequence
import dataclasses
import json
import os
import pathlib
import tempfile
import time
from typing import override

from mirror.protocol import agent_pb2

from mirror.cli import actions, effects, extension, state

_FLUSH_INTERVAL = 0.2
_REMOTE_FLUSH_DEBOUNCE = 0.05
_CLEAR_DELTAS = frozenset({
  'stream_aborted',
  'turn_completed',
  'turn_interrupted',
  'turn_error',
})
_CLEAR_ACTIONS = (
  actions.SetQuitting,
  actions.WorkerClosed,
  actions.WorkerFailed,
)
_SYNC_REMOTE_ACTIONS = (
  actions.ReplayFinished,
  actions.TurnFinished,
  actions.WorkerRecoveryFinished,
)


def _inflight_dir() -> pathlib.Path:
  return pathlib.Path(tempfile.gettempdir()) / f'mirror-inflight-{os.getuid()}'


def _inflight_path(session_id: str) -> pathlib.Path:
  return _inflight_dir() / f'{session_id}.json'


def _remote_dir() -> pathlib.Path:
  return pathlib.Path(tempfile.gettempdir()) / f'mirror-remote-{os.getuid()}'


def _remote_path(session_id: str) -> pathlib.Path:
  return _remote_dir() / f'{session_id}.jsonl'


def _atomic_write(directory: pathlib.Path, target: pathlib.Path, payload: bytes) -> None:
  try:
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(directory, 0o700)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=f'.{target.stem}.')
    try:
      os.fchmod(fd, 0o600)
      with os.fdopen(fd, 'wb') as f:
        f.write(payload)
      os.replace(tmp, target)
    except BaseException:
      try:
        os.unlink(tmp)
      except OSError:
        pass
      raise
  except OSError:
    pass


def _write_inflight(
  session_id: str,
  text: str,
  reasoning: str,
  tool_calls: list[dict[str, str]],
) -> None:
  if not text and not reasoning and not tool_calls:
    _remove_inflight(session_id)
    return
  payload = json.dumps(
    {
      'pid': os.getpid(),
      'text': text,
      'reasoning': reasoning,
      'tool_calls': tool_calls,
    },
    ensure_ascii=False,
  ).encode('utf-8')
  _atomic_write(_inflight_dir(), _inflight_path(session_id), payload)


def _remove_inflight(session_id: str) -> None:
  try:
    _inflight_path(session_id).unlink(missing_ok=True)
  except OSError:
    pass


def _remove_remote(session_id: str) -> None:
  try:
    _remote_path(session_id).unlink(missing_ok=True)
  except OSError:
    pass


def _is_remote(context: extension.Context, current: state.State) -> bool:
  return (
    context.workspace.remote
    or current.session.remote
    or context.restart_worker is None
  )


def _remote_title(
  context: extension.Context,
  session_id: str,
  records: list[dict[str, object]],
) -> str:
  controller = context.workspace_controller
  if controller is not None:
    wid = context.workspace.id
    for ws in getattr(controller, 'workspaces', ()):
      if (wid and getattr(ws, 'id', None) == wid) or (
        getattr(getattr(ws, 'agent', None), 'conversation_id', None) == session_id
      ):
        label = getattr(ws, 'label', '') or ''
        if label:
          return ' '.join(str(label).split())
  for rec in records:
    if rec.get('kind') == 'user':
      text = str(rec.get('text') or '').strip()
      if text:
        first = ' '.join(text.splitlines()[0].split())
        return first[:80]
  return ''


def _encode_message(entry: agent_pb2.AgentMessage) -> dict[str, object] | None:
  payload = entry.WhichOneof('payload')
  if payload == 'context_window':
    cw = entry.context_window
    if cw.HasField('compaction') and cw.compaction.summary:
      return {
        'kind': 'compaction',
        'summary': cw.compaction.summary,
        'window': True,
      }
    return {'kind': 'window', 'window': True}

  if payload == 'task_result':
    tr = entry.task_result
    if tr.content:
      return {
        'kind': 'task_result',
        'name': tr.tool_name,
        'content': tr.content,
      }
    return None

  if payload == 'peer_message':
    pm = entry.peer_message
    if pm.content:
      prefix = f'[from {pm.sender_session_id}]\n' if pm.sender_session_id else ''
      return {'kind': 'user', 'text': f'{prefix}{pm.content}'}
    return None

  if payload != 'chat':
    return None

  chat = entry.chat
  msg_kind = chat.WhichOneof('message')
  if msg_kind == 'user':
    u = chat.user
    parts = [
      p.text or p.quoted_selection
      for p in u.parts
      if p.text or p.quoted_selection
    ]
    text = u.content or '\n'.join(parts) or chat.display
    if text:
      return {'kind': 'user', 'text': text}
    return None

  if msg_kind == 'assistant':
    a = chat.assistant
    tool_calls = [
      {
        'id': tc.id,
        'name': tc.function.name,
        'arguments': tc.function.arguments,
      }
      for tc in a.tool_calls
      if tc.function.name or tc.function.arguments
    ]
    text = '\n\n'.join(
      p.strip() for p in (a.content, a.refusal) if p and p.strip()
    )
    reasoning = a.reasoning_content.strip() if a.reasoning_content else ''
    if text or reasoning or tool_calls:
      return {
        'kind': 'assistant',
        'text': text,
        'reasoning': reasoning,
        'tool_calls': tool_calls,
      }
    return None

  if msg_kind == 'tool':
    t = chat.tool
    if t.content:
      return {
        'kind': 'tool',
        'call_id': t.tool_call_id,
        'name': t.name,
        'content': t.content,
      }
    return None

  return None


def _is_child_session(entries: Sequence[agent_pb2.AgentMessage]) -> bool:
  for entry in entries:
    payload = entry.WhichOneof('payload')
    if (
      payload == 'chat' and entry.chat.WhichOneof('message') == 'user'
    ) or payload == 'peer_message':
      return entry.HasField('sender') and entry.sender.WhichOneof('via') == 'session'
  return False


def _write_remote(context: extension.Context, session_id: str) -> None:
  entries = context.transcript()
  records: list[dict[str, object]] = []
  renderable = 0
  for entry in entries:
    rec = _encode_message(entry)
    if rec is not None:
      records.append(rec)
      if rec.get('kind') != 'window':
        renderable += 1
  meta = {
    'kind': 'meta',
    'pid': os.getpid(),
    'id': session_id,
    'cwd': str(context.workspace.cwd),
    'title': _remote_title(context, session_id, records),
    'updated_at': int(time.time()),
    'count': renderable,
    'child': _is_child_session(entries),
  }
  lines = [json.dumps(meta, ensure_ascii=False)]
  lines.extend(json.dumps(rec, ensure_ascii=False) for rec in records)
  payload = ('\n'.join(lines) + '\n').encode('utf-8')
  _atomic_write(_remote_dir(), _remote_path(session_id), payload)


@dataclasses.dataclass
class _StreamBuffer:
  text_parts: list[str] = dataclasses.field(default_factory=list)
  reasoning_parts: list[str] = dataclasses.field(default_factory=list)
  tool_names: dict[int, str] = dataclasses.field(default_factory=dict)
  tool_args: dict[int, list[str]] = dataclasses.field(default_factory=dict)
  last_flush: float = 0.0
  timer: asyncio.TimerHandle | None = None

  def snapshot(self) -> tuple[str, str, list[dict[str, str]]]:
    text = ''.join(self.text_parts)
    reasoning = ''.join(self.reasoning_parts)
    calls: list[dict[str, str]] = []
    for idx in sorted(self.tool_names.keys() | self.tool_args.keys()):
      name = self.tool_names.get(idx, '')
      args = ''.join(self.tool_args.get(idx, ()))
      if name or args:
        calls.append({'id': '', 'name': name, 'arguments': args})
    return text, reasoning, calls


@dataclasses.dataclass(frozen=True)
class _ClearSession:
  session_id: str


@dataclasses.dataclass(frozen=True)
class _SyncRemote:
  session_id: str


type _Effect = _ClearSession | _SyncRemote


class LiveTranscriptExtension(extension.Extension[None, _Effect, None]):
  """Expose Mirror's streaming output and remote transcripts to mirror-transcript."""

  def __init__(self) -> None:
    self._buffers: dict[str, _StreamBuffer] = {}
    self._remote_timers: dict[str, asyncio.TimerHandle] = {}
    self._remote_sessions: set[str] = set()

  @classmethod
  @override
  def id(cls) -> str:
    return 'live-transcript'

  @override
  async def on_foreground(self, context: extension.Context) -> None:
    current = context.get_state()
    sid = current.session.conversation_id
    if sid and not current.session.replaying and _is_remote(context, current):
      self._sync_remote(context, sid)

  @override
  async def on_unload(self, context: None) -> None:
    del context
    for sid in tuple(self._buffers):
      self._clear(sid)
    for sid in tuple(self._remote_timers):
      timer = self._remote_timers.pop(sid, None)
      if timer is not None:
        timer.cancel()
    for sid in tuple(self._remote_sessions):
      self._remote_sessions.discard(sid)
      _remove_remote(sid)

  @override
  def handle_message(
    self, context: extension.Context, message: agent_pb2.SessionMessage
  ) -> None:
    current = context.get_state()
    if current.session.replaying:
      return
    sid = current.session.conversation_id
    if not sid:
      return

    payload = message.WhichOneof('payload')
    if payload == 'agent_message':
      if message.stream_final:
        self._clear(sid)
      if _is_remote(context, current):
        self._schedule_remote_sync(context, sid)
      return
    if payload != 'runtime_delta':
      return

    delta = message.runtime_delta
    kind = delta.WhichOneof('payload')
    if kind == 'rewound' and _is_remote(context, current):
      self._schedule_remote_sync(context, sid)
      return
    if kind in _CLEAR_DELTAS:
      self._clear(sid)
      return

    if kind == 'stream_content' and delta.stream_content.content:
      buf = self._buffers.setdefault(sid, _StreamBuffer())
      buf.text_parts.append(delta.stream_content.content)
      self._schedule_flush(sid, buf)
    elif kind == 'stream_reasoning' and delta.stream_reasoning.reasoning:
      buf = self._buffers.setdefault(sid, _StreamBuffer())
      buf.reasoning_parts.append(delta.stream_reasoning.reasoning)
      self._schedule_flush(sid, buf)
    elif kind == 'stream_refusal' and delta.stream_refusal.refusal:
      buf = self._buffers.setdefault(sid, _StreamBuffer())
      buf.text_parts.append(delta.stream_refusal.refusal)
      self._schedule_flush(sid, buf)
    elif kind == 'stream_tool_call':
      tc = delta.stream_tool_call
      buf = self._buffers.setdefault(sid, _StreamBuffer())
      if tc.name:
        buf.tool_names[tc.index] = tc.name
      if tc.arguments:
        buf.tool_args.setdefault(tc.index, []).append(tc.arguments)
      self._schedule_flush(sid, buf)

  @override
  def reduce(
    self,
    global_state: state.State,
    action: actions.Action,
  ) -> tuple[
    None,
    tuple[effects.CoreEffect | extension.PrivateEffect[_Effect], ...],
  ]:
    sid = global_state.session.conversation_id
    if not sid:
      return None, ()
    if isinstance(action, _CLEAR_ACTIONS):
      return None, (self.effect(_ClearSession(sid)),)
    if isinstance(action, _SYNC_REMOTE_ACTIONS):
      return None, (self.effect(_SyncRemote(sid)),)
    return None, ()

  @override
  async def handle_effect(
    self, context: extension.Context, effect: _Effect
  ) -> None:
    if isinstance(effect, _ClearSession):
      self._clear(effect.session_id)
      self._clear_remote(effect.session_id)
      return
    current = context.get_state()
    sid = current.session.conversation_id or effect.session_id
    if sid and not current.session.replaying and _is_remote(context, current):
      self._sync_remote(context, sid)

  def _schedule_flush(self, sid: str, buf: _StreamBuffer) -> None:
    now = time.monotonic()
    elapsed = now - buf.last_flush
    if elapsed >= _FLUSH_INTERVAL:
      if buf.timer is not None:
        buf.timer.cancel()
        buf.timer = None
      self._flush(sid)
      return
    if buf.timer is None:
      try:
        loop = asyncio.get_running_loop()
      except RuntimeError:
        self._flush(sid)
        return
      buf.timer = loop.call_later(_FLUSH_INTERVAL - elapsed, self._flush, sid)

  def _flush(self, sid: str) -> None:
    buf = self._buffers.get(sid)
    if buf is None:
      return
    buf.timer = None
    buf.last_flush = time.monotonic()
    text, reasoning, calls = buf.snapshot()
    _write_inflight(sid, text, reasoning, calls)

  def _clear(self, sid: str) -> None:
    buf = self._buffers.pop(sid, None)
    if buf is not None and buf.timer is not None:
      buf.timer.cancel()
    _remove_inflight(sid)

  def _schedule_remote_sync(self, context: extension.Context, sid: str) -> None:
    # handle_message runs before cli._append_entry updates self._transcript, so
    # defer slightly to read the committed entries from context.transcript().
    existing = self._remote_timers.pop(sid, None)
    if existing is not None:
      existing.cancel()
    try:
      loop = asyncio.get_running_loop()
    except RuntimeError:
      self._sync_remote(context, sid)
      return
    self._remote_timers[sid] = loop.call_later(
      _REMOTE_FLUSH_DEBOUNCE, self._sync_remote, context, sid
    )

  def _sync_remote(self, context: extension.Context, sid: str) -> None:
    timer = self._remote_timers.pop(sid, None)
    if timer is not None:
      timer.cancel()
    current = context.get_state()
    if current.session.replaying or current.session.conversation_id != sid:
      return
    self._remote_sessions.add(sid)
    _write_remote(context, sid)

  def _clear_remote(self, sid: str) -> None:
    timer = self._remote_timers.pop(sid, None)
    if timer is not None:
      timer.cancel()
    self._remote_sessions.discard(sid)
    _remove_remote(sid)

"""Write in-flight streaming assistant output to /tmp for the transcript viewer."""

from __future__ import annotations

import asyncio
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


def _inflight_dir() -> pathlib.Path:
  return pathlib.Path(tempfile.gettempdir()) / f'mirror-inflight-{os.getuid()}'


def _inflight_path(session_id: str) -> pathlib.Path:
  return _inflight_dir() / f'{session_id}.json'


def _write_inflight(
  session_id: str,
  text: str,
  reasoning: str,
  tool_calls: list[dict[str, str]],
) -> None:
  if not text and not reasoning and not tool_calls:
    _remove_inflight(session_id)
    return
  directory = _inflight_dir()
  try:
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(directory, 0o700)
    payload = json.dumps(
      {
        'pid': os.getpid(),
        'text': text,
        'reasoning': reasoning,
        'tool_calls': tool_calls,
      },
      ensure_ascii=False,
    ).encode('utf-8')
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=f'.{session_id}.')
    try:
      os.fchmod(fd, 0o600)
      with os.fdopen(fd, 'wb') as f:
        f.write(payload)
      os.replace(tmp, _inflight_path(session_id))
    except BaseException:
      try:
        os.unlink(tmp)
      except OSError:
        pass
      raise
  except OSError:
    pass


def _remove_inflight(session_id: str) -> None:
  try:
    _inflight_path(session_id).unlink(missing_ok=True)
  except OSError:
    pass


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


class LiveTranscriptExtension(extension.Extension[None, _ClearSession, None]):
  """Expose Mirror's in-flight streaming response to libexec/agents/mirror-transcript."""

  def __init__(self) -> None:
    self._buffers: dict[str, _StreamBuffer] = {}

  @classmethod
  @override
  def id(cls) -> str:
    return 'live-transcript'

  @override
  async def on_unload(self, context: None) -> None:
    del context
    for sid in tuple(self._buffers):
      self._clear(sid)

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
    if payload == 'agent_message' and message.stream_final:
      self._clear(sid)
      return
    if payload != 'runtime_delta':
      return

    delta = message.runtime_delta
    kind = delta.WhichOneof('payload')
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
    tuple[effects.CoreEffect | extension.PrivateEffect[_ClearSession], ...],
  ]:
    if isinstance(action, _CLEAR_ACTIONS) and global_state.session.conversation_id:
      return None, (self.effect(_ClearSession(global_state.session.conversation_id)),)
    return None, ()

  @override
  async def handle_effect(
    self, context: extension.Context, effect: _ClearSession
  ) -> None:
    del context
    self._clear(effect.session_id)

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

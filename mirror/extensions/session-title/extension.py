"""Show the session title in the Mirror TUI and terminal title, and retitle turn 1.

Set `"terminal_title": false` in ~/.mirror/config.json so Mirror's built-in
workspace title (`Mirror · <folder>`) does not overwrite the session title.
"""

from __future__ import annotations

import asyncio
import contextlib
import dataclasses
import os
import pathlib
import re
import sqlite3
from collections.abc import Sequence
from typing import override

from prompt_toolkit.application import current as pt_current
from prompt_toolkit.layout import containers, controls
from prompt_toolkit.output import vt100

from mirror.cli import actions, commands, effects, extension, state


def _db_path() -> pathlib.Path:
  configured = os.environ.get('MIRROR_STATE_DB')
  return pathlib.Path(configured) if configured else pathlib.Path.home() / '.mirror' / 'state.db'


def _retitle_script() -> pathlib.Path:
  repo_script = (
    pathlib.Path(__file__).resolve().parents[3]
    / 'libexec'
    / 'agents'
    / 'mirror-retitle'
  )
  if repo_script.is_file():
    return repo_script
  return pathlib.Path.home() / 'dotfiles' / 'libexec' / 'agents' / 'mirror-retitle'


def _read_title(session_id: str) -> str:
  if not session_id:
    return ''
  path = _db_path()
  if not path.is_file():
    return ''
  try:
    conn = sqlite3.connect(f'file:{path}?mode=ro', uri=True, timeout=2)
    try:
      row = conn.execute(
        'SELECT title FROM react_session WHERE id = ?', (session_id,)
      ).fetchone()
    finally:
      conn.close()
  except sqlite3.Error:
    return ''
  return ' '.join((row[0] or '').split()) if row and row[0] else ''


def _truncate(text: str, width: int) -> str:
  return text if len(text) <= width else text[: max(1, width - 1)] + '…'


def _clean_terminal_title(text: str, max_len: int = 80) -> str:
  cleaned = re.sub(r'[\x00-\x1f\x7f]', ' ', text)
  cleaned = ' '.join(cleaned.split())
  return _truncate(cleaned, max_len) if cleaned else ''


@dataclasses.dataclass(frozen=True)
class TitleState:
  """Cached session title for one workspace."""

  session_id: str = ''
  title: str = ''


@dataclasses.dataclass(frozen=True)
class _TitleLoaded(actions.ExtensionAction):
  session_id: str
  title: str


@dataclasses.dataclass(frozen=True)
class _SetTitleCommand(actions.ExtensionAction):
  title: str


@dataclasses.dataclass(frozen=True)
class _Refresh:
  session_id: str
  retitle: bool = False


@dataclasses.dataclass(frozen=True)
class _SetTitleEffect:
  session_id: str
  title: str


type _Effect = _Refresh | _SetTitleEffect


class SessionTitleExtension(extension.Extension[TitleState, _Effect, None]):
  """Display the session title in the footer, retitle turn 1, and add /title."""

  def __init__(self) -> None:
    self._script = _retitle_script()
    self._retitle_tasks: dict[str, asyncio.Task[None]] = {}
    self._terminal_title: str | None = None

  @classmethod
  @override
  def id(cls) -> str:
    return 'session-title'

  @staticmethod
  @override
  def initial_state() -> TitleState:
    return TitleState()

  @override
  def render_region(self) -> extension.RenderRegion:
    return extension.RenderRegion.STATUS_LEFT

  @override
  def render_order(self) -> int:
    return 100

  @override
  def status_separator(self) -> str:
    return ' · '

  @override
  def slash_commands(self) -> Sequence[commands.CommandDef]:
    return (
      commands.CommandDef(
        'title',
        'Set the current session title',
        self._handle_title_command,
        arguments=commands.RequiredArguments('<title>'),
        available_when_busy=True,
      ),
    )

  def _handle_title_command(
    self, _context: commands.CommandContext, args: str
  ) -> actions.Action:
    title = ' '.join(args.split())
    if not title:
      return actions.ShowText('Usage: /title <session title>', style='ui.warning')
    return actions.RoutedExtensionAction(self.id(), _SetTitleCommand(title))

  @override
  async def on_foreground(self, context: extension.Context) -> None:
    sid = context.get_state().session.conversation_id
    if not sid:
      self._set_terminal_title(f'Mirror · {context.workspace.cwd.name}')
      return
    title = await asyncio.to_thread(_read_title, sid)
    if title:
      self.dispatch(context, _TitleLoaded(sid, title))
    self._set_terminal_title(title or f'Mirror · {context.workspace.cwd.name}')

  @override
  async def on_unload(self, context: None) -> None:
    del context
    tasks = tuple(self._retitle_tasks.values())
    self._retitle_tasks.clear()
    for task in tasks:
      task.cancel()
    if tasks:
      await asyncio.gather(*tasks, return_exceptions=True)
    self._clear_terminal_title()

  @override
  def reduce(
    self,
    global_state: state.State,
    action: actions.Action,
  ) -> tuple[
    TitleState,
    tuple[effects.CoreEffect | extension.PrivateEffect[_Effect], ...],
  ]:
    current = self.require_state(global_state)
    if isinstance(action, actions.RoutedExtensionAction):
      if isinstance(action.action, _TitleLoaded):
        if action.action.session_id == global_state.session.conversation_id:
          return TitleState(action.action.session_id, action.action.title), ()
        return current, ()
      if isinstance(action.action, _SetTitleCommand):
        sid = global_state.session.conversation_id
        if not sid:
          return current, ()
        return current, (self.effect(_SetTitleEffect(sid, action.action.title)),)

    if isinstance(action, actions.ReplayFinished):
      sid = global_state.session.conversation_id
      return current, (self.effect(_Refresh(sid)),) if sid else ()
    if isinstance(action, actions.TurnStarted) and not current.title:
      sid = global_state.session.conversation_id
      return current, (self.effect(_Refresh(sid)),) if sid else ()
    if isinstance(action, actions.TurnFinished) and not global_state.session.replaying:
      sid = global_state.session.conversation_id
      if sid:
        interrupted = global_state.turn.outcome == 'interrupted'
        return current, (self.effect(_Refresh(sid, retitle=not interrupted)),)
    return current, ()

  @override
  async def handle_effect(
    self, context: extension.Context, effect: _Effect
  ) -> None:
    if isinstance(effect, _SetTitleEffect):
      saved = await self._run_retitle('--set-title', effect.title, effect.session_id)
      if saved:
        self.dispatch(context, _TitleLoaded(effect.session_id, saved))
        if context.get_state().lifecycle.active:
          self._set_terminal_title(saved)
        context.dispatch(
          actions.ShowText(f'Session title: {saved}', style='ui.muted')
        )
      else:
        context.dispatch(
          actions.ShowText('Could not update session title.', style='ui.warning')
        )
      return

    title = await asyncio.to_thread(_read_title, effect.session_id)
    if title:
      self.dispatch(context, _TitleLoaded(effect.session_id, title))
    if context.get_state().lifecycle.active:
      self._set_terminal_title(title or f'Mirror · {context.workspace.cwd.name}')
    if effect.retitle and effect.session_id not in self._retitle_tasks:
      task = asyncio.get_running_loop().create_task(
        self._retitle_in_background(context, effect.session_id)
      )
      self._retitle_tasks[effect.session_id] = task
      task.add_done_callback(lambda _: self._retitle_tasks.pop(effect.session_id, None))

  async def _retitle_in_background(
    self, context: extension.Context, session_id: str
  ) -> None:
    new_title = await self._run_retitle('generate', session_id, '--inline')
    if new_title:
      self.dispatch(context, _TitleLoaded(session_id, new_title))
      current = context.get_state()
      if current.lifecycle.active and current.session.conversation_id == session_id:
        self._set_terminal_title(new_title)

  def _set_terminal_title(self, raw: str) -> None:
    value = _clean_terminal_title(raw)
    if not value or value == self._terminal_title:
      return
    app = pt_current.get_app_or_none()
    if app is None:
      return
    output = app.output
    if isinstance(output, vt100.Vt100_Output) and output.term == 'dumb':
      return
    output.set_title(value)
    output.flush()
    self._terminal_title = value

  def _clear_terminal_title(self) -> None:
    if self._terminal_title is None:
      return
    self._terminal_title = None
    app = pt_current.get_app_or_none()
    if app is None:
      return
    output = app.output
    if isinstance(output, vt100.Vt100_Output) and output.term == 'dumb':
      return
    output.clear_title()
    output.flush()

  async def _run_retitle(self, *args: str) -> str:
    if not os.access(self._script, os.X_OK):
      return ''
    try:
      proc = await asyncio.create_subprocess_exec(
        str(self._script),
        *args,
        stdin=asyncio.subprocess.DEVNULL,
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.DEVNULL,
        start_new_session=True,
      )
      try:
        stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=100.0)
      except TimeoutError:
        with contextlib.suppress(ProcessLookupError):
          proc.kill()
        await proc.wait()
        return ''
    except OSError:
      return ''
    if proc.returncode != 0:
      return ''
    return ' '.join(stdout.decode('utf-8', errors='replace').split())

  @override
  def cache_key(
    self, global_state: state.State, extension_state: TitleState
  ) -> object:
    if global_state.session.pending_switch is not None:
      return None
    max_width = min(60, max(20, global_state.layout.columns // 3))
    return (max_width, extension_state.title)

  @override
  def render(
    self,
    global_state: state.State,
    extension_state: TitleState,
  ) -> containers.AnyContainer | None:
    if global_state.session.pending_switch is not None:
      return None
    if global_state.lifecycle.active and extension_state.title:
      self._set_terminal_title(extension_state.title)
    if not extension_state.title:
      return None
    max_width = min(60, max(20, global_state.layout.columns // 3))
    text = _truncate(extension_state.title, max_width)
    return containers.Window(
      controls.FormattedTextControl([('class:footer', text)]),
      style='class:footer',
      dont_extend_height=True,
      dont_extend_width=True,
    )

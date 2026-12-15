"""Vim NORMAL-mode scrolling and Emacs INSERT-mode editing for Mirror.

Pairs with core/vim and close-workspace (which maps C-d to page_down in Vim
NORMAL mode and closes the workspace in INSERT/Emacs mode).
"""

from __future__ import annotations

import dataclasses
from collections.abc import Sequence
from typing import Literal, override

from prompt_toolkit import application, filters
from prompt_toolkit.clipboard import ClipboardData

from mirror.cli import actions, effects, extension, keymap, state


@filters.Condition
def _empty_vi_normal() -> bool:
  if not filters.vi_navigation_mode():
    return False
  app = application.get_app_or_none()
  return app is not None and not app.current_buffer.text


@filters.Condition
def _vi_normal_no_operator() -> bool:
  """True in Vi NORMAL mode when not waiting on an operator target (e.g. diw)."""
  if not filters.vi_navigation_mode():
    return False
  app = application.get_app_or_none()
  return app is not None and app.vi_state.operator_func is None


type _EditOp = Literal[
  'line_start',
  'line_end',
  'kill_to_start',
  'kill_to_end',
  'char_right',
  'word_left',
  'word_right',
  'kill_word_right',
  'kill_word_left',
  'history_up',
  'history_down',
]


@dataclasses.dataclass(frozen=True)
class _Edit(actions.ExtensionAction):
  op: _EditOp


@dataclasses.dataclass(frozen=True)
class _ScrollOrEdit(actions.ExtensionAction):
  scroll: actions.NavigateHistory
  edit: _EditOp


@dataclasses.dataclass(frozen=True)
class _ScrollUpOrRedo(actions.ExtensionAction):
  """Scroll up in Vim NORMAL mode; keep Mirror's default C-y redo otherwise."""


@dataclasses.dataclass(frozen=True)
class _MenuOrEdit(actions.ExtensionAction):
  """Move selection when a menu/completion is open; else run an INSERT edit."""

  delta: int
  edit: _EditOp


type _Effect = _Edit | _MenuOrEdit


def _apply_edit(op: _EditOp) -> None:
  app = application.get_app_or_none()
  if app is None:
    return
  buf = app.current_buffer
  if op == 'line_start':
    buf.cursor_position += buf.document.get_start_of_line_position(
      after_whitespace=False
    )
  elif op == 'line_end':
    buf.cursor_position += buf.document.get_end_of_line_position()
  elif op == 'char_right':
    buf.cursor_right(count=1)
  elif op == 'word_left':
    pos = buf.document.find_previous_word_beginning()
    if pos:
      buf.cursor_position += pos
  elif op == 'word_right':
    pos = buf.document.find_next_word_ending()
    if pos:
      buf.cursor_position += pos
  elif op == 'kill_to_start':
    before = -buf.document.get_start_of_line_position(after_whitespace=False)
    deleted = buf.delete_before_cursor(count=before if before > 0 else 1)
    if deleted:
      app.clipboard.set_data(ClipboardData(deleted))
  elif op == 'kill_to_end':
    after = buf.document.get_end_of_line_position()
    deleted = buf.delete(count=after if after > 0 else 1)
    if deleted:
      app.clipboard.set_data(ClipboardData(deleted))
  elif op == 'kill_word_right':
    after = buf.document.find_next_word_ending() or 0
    if after > 0:
      deleted = buf.delete(count=after)
      if deleted:
        app.clipboard.set_data(ClipboardData(deleted))
  elif op == 'kill_word_left':
    before = -(buf.document.find_previous_word_beginning() or 0)
    if before > 0:
      deleted = buf.delete_before_cursor(count=before)
      if deleted:
        app.clipboard.set_data(ClipboardData(deleted))
  elif op == 'history_up':
    buf.auto_up(count=1)
  elif op == 'history_down':
    buf.auto_down(count=1)


def _menu_active(current: state.State) -> bool:
  return bool(
    current.selector.active
    or current.resume.active
    or current.rewind.active
    or current.completion.commands
    or current.completion.skills
  )


class VimKeysExtension(extension.Extension[None, _Effect, None]):
  """Bind Vim NORMAL-mode scrolling and Emacs INSERT-mode line editing."""

  @classmethod
  @override
  def id(cls) -> str:
    return 'vim-keys'

  @override
  def keybindings(self) -> Sequence[keymap.Binding]:
    return (
      # NORMAL-mode scrolling + INSERT-mode Emacs equivalents.
      keymap.Binding(
        ('c-u',),
        actions.RoutedExtensionAction(
          self.id(),
          _ScrollOrEdit(actions.NavigateHistory('page_up'), 'kill_to_start'),
        ),
        filter=filters.vi_mode,
      ),
      keymap.Binding(
        ('c-e',),
        actions.RoutedExtensionAction(
          self.id(),
          _ScrollOrEdit(actions.NavigateHistory('down', rows=5), 'line_end'),
        ),
        filter=filters.vi_mode,
      ),
      keymap.Binding(
        ('c-y',),
        actions.RoutedExtensionAction(self.id(), _ScrollUpOrRedo()),
      ),
      keymap.Binding(
        ('g', 'g'),
        actions.NavigateHistory('oldest'),
        filter=_empty_vi_normal,
      ),
      keymap.Binding(
        ('G',),
        actions.NavigateHistory('latest'),
        filter=_empty_vi_normal,
      ),
      # Snap viewport back to latest when entering INSERT mode from NORMAL mode.
      *(
        keymap.Binding(
          (key,),
          actions.NavigateHistory('latest'),
          filter=_vi_normal_no_operator,
          replay=True,
        )
        for key in ('i', 'a', 'A', 'I', 'o', 'O')
      ),
      # Emacs line & word editing in Vi INSERT mode.
      keymap.Binding(
        ('c-a',),
        actions.RoutedExtensionAction(self.id(), _Edit('line_start')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('c-f',),
        actions.RoutedExtensionAction(self.id(), _Edit('char_right')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('c-k',),
        actions.RoutedExtensionAction(self.id(), _MenuOrEdit(-1, 'kill_to_end')),
      ),
      keymap.Binding(
        ('c-p',),
        actions.RoutedExtensionAction(self.id(), _MenuOrEdit(-1, 'history_up')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('c-n',),
        actions.RoutedExtensionAction(self.id(), _MenuOrEdit(1, 'history_down')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('escape', 'b'),
        actions.RoutedExtensionAction(self.id(), _Edit('word_left')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('escape', 'f'),
        actions.RoutedExtensionAction(self.id(), _Edit('word_right')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('escape', 'd'),
        actions.RoutedExtensionAction(self.id(), _Edit('kill_word_right')),
        filter=filters.vi_insert_mode,
      ),
      keymap.Binding(
        ('escape', 'backspace'),
        actions.RoutedExtensionAction(self.id(), _Edit('kill_word_left')),
        filter=filters.vi_insert_mode,
      ),
      # Readline shortcut to open the draft prompt in $EDITOR (alongside C-g).
      keymap.Binding(('c-x', 'c-e'), actions.ComposerEditExternally()),
    )

  @override
  def reduce(
    self,
    global_state: state.State,
    action: actions.Action,
  ) -> tuple[
    None,
    tuple[effects.CoreEffect | extension.PrivateEffect[_Effect], ...],
  ]:
    if not isinstance(action, actions.RoutedExtensionAction):
      return None, ()
    inner = action.action
    if isinstance(inner, _ScrollOrEdit):
      if filters.vi_navigation_mode():
        return None, (effects.NavigateHistory(inner.scroll),)
      if filters.vi_insert_mode():
        return None, (self.effect(_Edit(inner.edit)),)
      return None, ()
    if isinstance(inner, _ScrollUpOrRedo):
      if filters.vi_navigation_mode():
        return None, (
          effects.NavigateHistory(actions.NavigateHistory('up', rows=5)),
        )
      return None, (effects.RedoComposer(),)
    if isinstance(inner, _Edit):
      return None, (self.effect(inner),)
    if isinstance(inner, _MenuOrEdit):
      if _menu_active(global_state) or filters.vi_insert_mode():
        return None, (self.effect(inner),)
      return None, ()
    return None, ()

  @override
  async def handle_effect(
    self, context: extension.Context, effect: _Effect
  ) -> None:
    if isinstance(effect, _Edit):
      _apply_edit(effect.op)
      return
    if _menu_active(context.get_state()):
      context.dispatch(actions.MoveSelection(effect.delta))
      return
    if filters.vi_insert_mode():
      _apply_edit(effect.edit)

"""Stash and restore a draft prompt with Ctrl+S, like Claude Code's prompt stash."""

from __future__ import annotations

import dataclasses
from collections.abc import Sequence
from typing import override

from prompt_toolkit import application
from prompt_toolkit.document import Document
from prompt_toolkit.layout import containers, controls

from mirror.cli import actions, effects, extension, keymap, state


def _one_line(text: str, width: int) -> str:
  flat = ' '.join(text.split())
  return flat if len(flat) <= width else flat[: max(1, width - 1)] + '…'


@dataclasses.dataclass(frozen=True)
class StashState:
  """One stashed draft prompt for a workspace."""

  text: str = ''
  cursor: int = 0


@dataclasses.dataclass(frozen=True)
class _ToggleStash(actions.ExtensionAction):
  """Stash the current draft, restore the stash, or swap both."""


@dataclasses.dataclass(frozen=True)
class _SetStash(actions.ExtensionAction):
  text: str = ''
  cursor: int = 0


@dataclasses.dataclass(frozen=True)
class _RunToggle:
  stashed: StashState


class PromptStashExtension(extension.Extension[StashState, _RunToggle, None]):
  """Stash the composer draft with Ctrl+S and restore it manually with Ctrl+S."""

  @classmethod
  @override
  def id(cls) -> str:
    return 'prompt-stash'

  @staticmethod
  @override
  def initial_state() -> StashState:
    return StashState()

  @override
  def render_region(self) -> extension.RenderRegion:
    return extension.RenderRegion.WIDGET_ABOVE_PROMPT

  @override
  def keybindings(self) -> Sequence[keymap.Binding]:
    return (
      keymap.Binding(
        ('c-s',),
        actions.RoutedExtensionAction(self.id(), _ToggleStash()),
      ),
    )

  @override
  def reduce(
    self,
    global_state: state.State,
    action: actions.Action,
  ) -> tuple[
    StashState,
    tuple[effects.CoreEffect | extension.PrivateEffect[_RunToggle], ...],
  ]:
    current = self.require_state(global_state)
    if isinstance(action, actions.RoutedExtensionAction):
      if isinstance(action.action, _SetStash):
        return StashState(action.action.text, action.action.cursor), ()
      if isinstance(action.action, _ToggleStash):
        if global_state.selector.active or global_state.secret.active:
          return current, ()
        return current, (self.effect(_RunToggle(current)),)
    return current, ()

  @override
  async def handle_effect(
    self, context: extension.Context, effect: _RunToggle
  ) -> None:
    app = application.get_app_or_none()
    if app is None:
      return
    buf = app.current_buffer

    draft_text = buf.text
    draft_cursor = buf.cursor_position
    stashed = effect.stashed

    if draft_text and not stashed.text:
      # Stash current draft and clear composer.
      buf.reset()
      self.dispatch(context, _SetStash(draft_text, draft_cursor))
    elif not draft_text and stashed.text:
      # Restore stashed draft into empty composer.
      cursor = min(stashed.cursor, len(stashed.text))
      buf.set_document(Document(stashed.text, cursor), bypass_readonly=False)
      self.dispatch(context, _SetStash())
    elif draft_text and stashed.text:
      # Swap current draft and stashed draft so nothing is lost.
      cursor = min(stashed.cursor, len(stashed.text))
      buf.set_document(Document(stashed.text, cursor), bypass_readonly=False)
      self.dispatch(context, _SetStash(draft_text, draft_cursor))

  @override
  def cache_key(
    self, global_state: state.State, extension_state: StashState
  ) -> object:
    if not extension_state.text:
      return None
    return (global_state.layout.columns, extension_state.text)

  @override
  def render(
    self,
    global_state: state.State,
    extension_state: StashState,
  ) -> containers.AnyContainer | None:
    if not extension_state.text:
      return None
    max_width = max(20, global_state.layout.columns - 24)
    preview = _one_line(extension_state.text, max_width)
    return containers.Window(
      controls.FormattedTextControl([
        ('class:ui.muted', f' ↳ stashed (Ctrl+S): {preview}'),
      ]),
      height=1,
      wrap_lines=False,
      dont_extend_height=True,
    )

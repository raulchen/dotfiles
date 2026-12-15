"""Bind Ctrl-D to close the current workspace (with confirmation), quitting if last."""

from __future__ import annotations

import asyncio
import dataclasses
from collections.abc import Sequence
from typing import override

from prompt_toolkit import filters

from mirror.cli import (
  actions,
  effects,
  extension,
  keymap,
  selection,
  state,
  workspaces,
)

_CONFIRM_SELECTOR_ID = 'close-workspace-confirm'


@dataclasses.dataclass(frozen=True)
class CloseOrQuit(actions.ExtensionAction):
  """Close the active workspace, or close it and quit if none remain."""

  confirmed: bool = False


class CloseWorkspaceExtension(extension.Extension[None, CloseOrQuit, None]):
  """Make Ctrl-D close the active workspace and exit when it is the last one."""

  def __init__(self) -> None:
    self._closing: set[asyncio.Task[None]] = set()

  @classmethod
  @override
  def id(cls) -> str:
    return 'close-workspace'

  @override
  def keybindings(self) -> Sequence[keymap.Binding]:
    return (
      keymap.Binding(
        ('c-d',),
        actions.RoutedExtensionAction(self.id(), CloseOrQuit()),
      ),
    )

  @override
  def reduce(
    self,
    global_state: state.State,
    action: actions.Action,
  ) -> tuple[
    None,
    tuple[effects.CoreEffect | extension.PrivateEffect[CloseOrQuit], ...],
  ]:
    if not (
      isinstance(action, actions.RoutedExtensionAction)
      and isinstance(action.action, CloseOrQuit)
    ):
      return None, ()
    if global_state.session.read_only:
      return None, (effects.CloseInspection(),)
    if not action.action.confirmed:
      if filters.vi_navigation_mode():
        return None, (
          effects.NavigateHistory(actions.NavigateHistory('page_down')),
        )
      if global_state.selector.active:
        return None, ()
    return None, (self.effect(action.action),)

  @override
  async def handle_effect(
    self, context: extension.Context, effect: CloseOrQuit
  ) -> None:
    if self._closing:
      return
    controller = context.workspace_controller
    if not effect.confirmed:
      self._open_confirmation(context, controller)
      return

    if controller is None:
      context.dispatch(actions.QuitRequested())
      return
    if len(controller.visible_workspaces()) > 1:
      context.dispatch(actions.CloseWorkspace())
      return
    selected = controller.selected
    if not isinstance(selected, workspaces.AgentWorkspace):
      context.dispatch(actions.QuitRequested())
      return

    # Run outside this workspace's extension boundary: close_workspace() closes
    # the active agent and its extension host, which would cancel handle_effect
    # before QuitRequested() runs.
    async def _close_last() -> None:
      try:
        await controller.close_workspace(selected.id)
      finally:
        context.dispatch(actions.QuitRequested())

    task = asyncio.get_running_loop().create_task(_close_last())
    self._closing.add(task)
    task.add_done_callback(self._closing.discard)

  def _open_confirmation(
    self,
    context: extension.Context,
    controller: object | None,
  ) -> None:
    if controller is None:
      title = 'Quit Mirror?'
      confirm_label = 'Quit Mirror'
    else:
      visible = controller.visible_workspaces()  # type: ignore[attr-defined]
      selected = controller.selected  # type: ignore[attr-defined]
      label = getattr(selected, 'label', '') or context.workspace.cwd.name
      if len(visible) > 1:
        title = f'Close workspace {label}?'
        confirm_label = 'Close workspace'
      else:
        title = f'Close {label} and quit Mirror?'
        confirm_label = 'Close and quit'

    context.dispatch(
      actions.OpenSelector(
        selection.Selector(
          id=_CONFIRM_SELECTOR_ID,
          title=title,
          choices=(
            selection.Choice('close', confirm_label),
            selection.Choice('cancel', 'Cancel'),
          ),
          footer='1–2 select · Enter confirm · Esc cancel',
          selected='close',
          numbered=True,
          on_select=lambda value: (
            actions.RoutedExtensionAction(
              self.id(), CloseOrQuit(confirmed=True)
            )
            if value == 'close'
            else actions.CloseSelector()
          ),
        )
      )
    )

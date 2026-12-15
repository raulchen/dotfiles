"""Bind Ctrl-D to close the current workspace, quitting when it is the last."""

from __future__ import annotations

import asyncio
import dataclasses
from collections.abc import Sequence
from typing import override

from prompt_toolkit import filters

from mirror.cli import actions, effects, extension, keymap, state, workspaces


@dataclasses.dataclass(frozen=True)
class CloseOrQuit(actions.ExtensionAction):
  """Close the active workspace, or close it and quit if none remain."""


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
    if filters.vi_navigation_mode():
      return None, (effects.NavigateHistory(actions.NavigateHistory('page_down')),)
    return None, (self.effect(action.action),)

  @override
  async def handle_effect(
    self, context: extension.Context, effect: CloseOrQuit
  ) -> None:
    del effect
    if self._closing:
      return
    controller = context.workspace_controller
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

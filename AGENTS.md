# AGENTS.md

This dotfiles repository contains configuration files for various development tools. This guide helps AI agents understand the project structure and conventions.

## Project Structure

- **`nvim/`** - Neovim configuration (Lua-based)
  - `init.lua` - Entry point, sets up lazy.nvim
  - `lua/core/` - Core settings (options, keymaps, autocmds)
  - `lua/plugins/` - Plugin configurations
  - `lua/util/` - Shared Lua utilities
- **`vim/`** - Vim configuration (vim-plug based)
- **`zsh/`** - Zsh configuration (zshrc, aliases, functions, theme)
- **`tmux/`** - Tmux configuration
- **`hammerspoon/`** - macOS automation scripts (macOS only)
- **`macos/`** - macOS-specific system configuration and setup scripts
- **`git/`** - Git configuration
- **`wezterm/`** - WezTerm terminal configuration
- **`ghostty/`** - Ghostty terminal configuration
- **`lsd/`** - lsd (ls alternative) configuration
- **`yazi/`** - Yazi terminal file manager configuration
- **`claude/`** - Claude Code settings and keybindings
- **`codex/`** - Codex configuration and hooks
- **`mirror/`** - Mirror keybindings and extensions
- **`bin/`** - Human-facing commands and utility scripts; added to `PATH`
- **`libexec/`** - Internal executables invoked by configurations and other scripts; not intended for direct use
  - `agents/` - Coding-agent integration: status hooks, tmux indicators, retitling, status line
- **`docs/`** - Cross-tool docs, e.g., `agents.md` for the coding-agent integration
- **`installers/`** - Per-tool installation scripts
- **`setup.sh`** - Main setup script that creates configuration symlinks

## Key Conventions

- **Neovim plugins**: Managed by lazy.nvim and stored in `~/.local/share/nvim/lazy/`. Always check plugin code when configuring or using plugin APIs.

- **Plugin patches**: Mark any code that overrides plugin internals or works around a plugin bug or limitation with a `PLUGIN-PATCH(<plugin>):` comment. Put it at the end of the code's comment, after the description of what the code does and how. In the marker, say what it patches and when it can be dropped, e.g., an upstream issue or PR. List them with `rg 'PLUGIN-PATCH'` to revisit after plugin updates.

- **Symlink setup**: The `setup.sh` script creates symlinks from this repository to standard config locations (e.g., `nvim/` → `~/.config/nvim`).

- **Codex configuration**: Put portable, globally applicable Codex settings in this repository under `codex/`. Keep machine-local Codex settings in `~/.codex/config.toml`.

- **Local overrides**: Some tools support local config files (e.g., `hammerspoon/local.lua`, `*.local` files) which are gitignored.

- **File organization**: Each tool has its own directory with configuration files. Keep related configs together.

- **Temporary files**: Never create `nvim.log` or any other logs, test artifacts, caches, or temporary files anywhere in this repository. Direct all temporary output to `/tmp` instead.
  When running Neovim checks, set `NVIM_LOG_FILE` to a path under `/tmp`
  (e.g., `NVIM_LOG_FILE=/tmp/nvim-restart.log`) before launching Neovim.
  Prevent logs from being created in the repository instead of deleting them afterward.

## Commit Message Convention

### Title Format

Follow this format for commit message titles:

```
[component] description
[component] subcomponent: description
[component1][component2] description
```

- **Component prefix**: Use brackets to indicate the affected tool (e.g., `[nvim]`, `[zsh]`, `[tmux]`). Multiple components can be combined: `[nvim][tmux]`.
- **Sub-component**: Optional, use colon separator (e.g., `[nvim] ai-agents: fix bug`).
- **Description**: Imperative mood, brief and descriptive.

### Commit Body

If the changes are non-trivial, also include a commit body summarizing the changes. Use bullet points to list:
- What was changed
- Why it was changed (if not obvious)
- Key implementation details

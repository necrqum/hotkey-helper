# Hotkey Helper

A fast, lightweight, searchable cheat sheet of **every hotkey on your system** — as a
[Noctalia](https://github.com/noctalia-dev/noctalia) v5 shell plugin. Built for Hyprland
and CachyOS-style Lua configs, themed entirely by Noctalia's wallpaper-derived palette.

## Features

- **Searchable panel** — fuzzy search across descriptions, key combos, and commands
- **Category filter** — dropdown to filter by category (Launch, Windows, Workspaces, Media, …)
- **CachyOS-aware** — parses the CachyOS/Noctaria Lua Hyprland DSL (`hl.bind(...)` in
  `~/.config/hypr/config/binds.lua`) *and* classic `hyprland.conf` (including `source`,
  `$variables`, and globs)
- **Extra sources** — best-effort scans of WezTerm, Neovim, and Awesome configs; more files
  can be added in the plugin settings
- **Click to copy** — click any row to copy its command or key combo to the clipboard
- **Dynamically themed** — every color is a Noctalia palette role, so the panel follows your
  wallpaper and day/night mode automatically
- **Fast** — chunked config scanning stays within Noctalia's per-callback CPU budget; results
  stream in without blocking the panel

## Requirements

- Noctalia v5 (shell) with plugin support
- Hyprland (other compositors work for the panel itself; bind scanning is Hyprland-focused)
- Optional: WezTerm / Neovim / Awesome configs for the extra-source heuristics

## Install

```sh
git clone https://github.com/necrqum/hotkey-helper.git
cd hotkey-helper
sh install.sh
```

Components can be selected:

| Flag | Effect |
|---|---|
| *(none)* | Install everything: panel, widget, remover |
| `--only panel widget remover` | Install only the listed components |
| `--without widget remover` | Install everything except the listed ones |
| `--help` | Show help |

Components:

- **panel** — the searchable hotkey panel (`panel.luau`, `lib/`, `translations/`, manifest)
- **widget** — a small keyboard glyph in the Noctalia bar that toggles the panel
- **remover** — a `hotkey-helper-uninstall` command in `~/.local/bin`

The installer always writes the current version (it is safe to re-run it to update).

## Usage

Add a keybind in your Hyprland config. For the CachyOS Lua DSL
(`~/.config/hypr/config/binds.lua`):

```lua
hl.bind(mainMod .. " + K", hl.dsp.exec_cmd(noctCall .. "panel-toggle necrqum/hotkeys:panel")) -- Toggle this panel
```

A trailing `-- Title` comment on an `hl.bind(...)` line becomes the row's title in the
panel (the category shows as a small chip next to it); without one, the comment line above
the bind or the command itself is used. For `hyprland.conf`, the `bindd` description is the
title.

Or classic `hyprland.conf`:

```ini
bind = $mainMod, K, exec, noctalia msg panel-toggle necrqum/hotkeys:panel
```

In the panel:

- **Type** to fuzzy-search all hotkeys
- **↑ / ↓** move the selection (hold to keep scrolling), **PgUp / PgDn** page,
  **Home / End** jump to the start / end
- **← / →** switch the category filter
- **Click a row** (or press **Return**) to copy its command or key combo
- **Hover** a row to highlight it and see its full command as a tooltip
- **Mouse wheel** scrolls the list
- **Esc** closes the panel

## Updating

```sh
cd hotkey-helper
git pull
sh install.sh
noctalia msg plugins disable necrqum/hotkeys
noctalia msg plugins enable necrqum/hotkeys
```

## Uninstall

```sh
hotkey-helper-uninstall                     # remove everything
hotkey-helper-uninstall --only widget       # remove only the widget
hotkey-helper-uninstall --without remover   # keep the uninstaller itself
```

## How it works

- `lib/hyprland.luau` parses `hyprland.conf`: it follows `source =` directives (with glob
  support), resolves `$variables`, and understands all bind variants (`bind`, `bindd`,
  `binde`, `bindl`, `bindm`, …).
- `lib/luaconf.luau` contains the CachyOS Hyprland Lua DSL scanner (`hl.bind(...)`, a trailing
  `-- Title` on the bind line becomes the row title, loops and helpers are followed) plus
  heuristic scanners for WezTerm, Neovim, and Awesome configs.
- Categories are dynamic: an all-caps `---- SECTION ----` header in `binds.lua` becomes the
  category of every bind below it (e.g. `---- WINDOW MANAGEMENT ----` → "Window Management"),
  shown as the chip in each row and in the filter dropdown. Binds before the first header (or
  in `hyprland.conf`, which has no sections) fall back to dispatcher/command heuristics
  (Launch, Windows, Workspaces, Media, Screenshots, Session, Devices, Noctalia, …).

## License

[MIT](LICENSE)

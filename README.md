# kitty-theme-picker

<p align="center">
  <img src="kitty-theme-picker.png" alt="kitty-theme-picker in action" width="800">
</p>

English | [Español](README.es.md)

Interactive theme picker for the Kitty terminal, with live preview.

## What it does

It's one Bash script. It takes the color schemes you already have on disk, puts them in an `fzf` list, and applies whichever one the cursor is on to the terminal you launched it from, through Kitty's remote control protocol. Move the cursor and the window repaints. No helper window, no daemon left running.

Hit Enter and the choice is written to `current-theme.conf`. Hit Esc and the colors you had before come back.

It also looks after itself: dependencies are checked at startup, the theme collections get downloaded when your local catalog is thin, and nothing needs the network during normal use.

## Features

- Live preview: every cursor move repaints the active terminal from fzf's preview command, so the picker stays responsive while Kitty applies the colors.
- Full theme fidelity: applies the whole palette (`color0`–`color255`) plus tab bar, border, mark, and titlebar colors from the theme file, not just the basic 16.
- Opens with the cursor on the theme you're using right now, found by content checksum instead of by filename.
- Catalog bootstrap: with fewer than 400 local themes it pulls `dexpota/kitty-themes` and the official `kovidgoyal/kitty-themes`. Existing files are never overwritten.
- Startup dependency check with explicit errors: `bash >= 4`, `fzf` (0.28 or newer recommended), `kitty`, `awk`, `sort`, `cksum`.
- On Enter it also updates Kitty's *configured* colors, the ones new windows and tabs inherit, so the theme is already there when you open the next one.
- Safe cancel: it snapshots the current colors over IPC before starting and puts them back on `Esc` or `Ctrl-C`.
- Hot paths kept cheap: the list is built without forks, the active theme is found in a single checksum pass, the IPC socket is cached, the preview applies asynchronously, and the snapshot only covers the keys the picker changes.

## Requirements

- Kitty with `allow_remote_control socket-only` and `listen_on unix:$XDG_RUNTIME_DIR/kitty-theme-sync` in `kitty.conf`. The socket is looked up in the user runtime directory first and `/tmp` second, so the older `unix:/tmp/kitty-theme-sync` keeps working as is.
- `fzf` (0.28+ for the initial cursor position), `awk`, `sort`, `cksum`.
- `curl` or `wget`, only for the automatic catalog download.

## Quick install

One line downloads the script, installs it, fills in the catalog and reports what's missing:

```bash
curl -fsSL https://raw.githubusercontent.com/kastormdz/kitty-theme-picker/main/kitty-theme-picker.sh | bash
```

Run that way, the script notices it came in through `stdin`, downloads itself from GitHub to `~/.local/bin/kitty-theme-picker.sh`, tops up the theme catalog if needed, and prints the state of the dependencies and the Kitty IPC settings.

## Install from the repository

```bash
./kitty-theme-picker.sh install
```

`install` does five things:

- Copies the script to `~/.local/bin` with the executable bit set. If there's already a symlink pointing into this repository, it leaves it alone.
- Checks that `~/.local/bin` is on your `PATH` and warns if it isn't.
- Looks for the dependencies (`fzf`, `kitty`, `awk`, `sort`, `cksum`, `tar`, `curl` or `wget`) and names the ones it can't find.
- Tops up the theme catalog if it's below the threshold, the same as a normal start.
- Checks that `kitty.conf` has the two IPC lines the live preview needs and the `include current-theme.conf` that makes the saved theme survive a restart, and says what to add if either is missing.

It's idempotent. Run it as often as you want; the second run changes nothing.

Manual install still works:

```bash
mkdir -p ~/.local/bin
ln -sf "$(pwd)/kitty-theme-picker.sh" ~/.local/bin/kitty-theme-picker.sh
```

Make sure `~/.local/bin` is on your `PATH`.

## Refreshing the catalog

```bash
kitty-theme-picker.sh refresh
```

Re-downloads both collections and adds only the themes that are new upstream. Existing files, your own included, are never overwritten. It doesn't need a running Kitty instance.

## Usage

Run `kitty-theme-picker` inside any Kitty window. Arrow through the list to preview each theme live. `Enter` applies it and saves the choice to `current-theme.conf`; `Esc` restores the previous colors without saving anything.

## Technical notes

The picker writes to exactly one file: `current-theme.conf` in the Kitty config directory. Anything else that regenerates that file will overwrite your saved choice.

Live application goes through `kitty @ set-colors` on the socket of the current window (`$KITTY_LISTEN_ON`). Only when that one isn't available does it fall back to the most recent socket.

The remote control socket is looked up in `$XDG_RUNTIME_DIR` first and `/tmp` second. With `allow_remote_control socket-only`, anything that can connect to that socket controls Kitty, so where the socket lives matters. `/tmp` is a shared directory, and the only protection there is the umask Kitty creates the socket with: `umask 0022` gives you `srwxr-xr-x`, with no write permission for anyone else, while `umask 0002` would give `srwxrwxr-x` and anyone in your group could connect. The user runtime directory (`/run/user/<uid>`, mode `0700`) takes the umask out of the equation.

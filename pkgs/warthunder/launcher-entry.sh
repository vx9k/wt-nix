#!/usr/bin/env bash
# wt-nix: runs on the host, before the sandbox starts.
#
# On every start Gaijin's launcher writes its own menu entry to
# ~/.local/share/applications/warthunder-launcher.desktop (the path is
# hard-coded, not $XDG_DATA_HOME). That entry is broken (its Exec= line holds
# "StartupWMClass=...", and its Icon= points at the launcher binary), and it
# duplicates the "War Thunder" entry wt-nix installs.
#
# This replaces Gaijin's entry with a hidden stub and prints the path. The
# wrapper then mounts /dev/null over that path inside the sandbox, so the
# launcher's rewrite is discarded. An entry the user wrote themselves is left
# alone, and nothing is printed.
set -euo pipefail

LAUNCHER_ENTRY="${LAUNCHER_ENTRY:-$HOME/.local/share/applications/warthunder-launcher.desktop}"

STUB='[Desktop Entry]
Type=Application
Name=War Thunder
Comment=Hidden by wt-nix: Gaijin'"'"'s launcher writes a broken entry here on every start
Exec=warthunder
NoDisplay=true
X-WtNix-Stub=true'

# is_ours_or_gaijins FILE: the stub above, or the launcher's own entry.
is_ours_or_gaijins() {
  grep -q -e '^X-WtNix-Stub=true$' -e '^Exec=StartupWMClass=' "$1"
}

hide_launcher_entry() {
  if [ -L "$LAUNCHER_ENTRY" ]; then
    return 0
  fi
  if [ -e "$LAUNCHER_ENTRY" ] && ! is_ours_or_gaijins "$LAUNCHER_ENTRY"; then
    return 0
  fi
  # (set -e is off under "|| true" below, so check every step.)
  mkdir -p "${LAUNCHER_ENTRY%/*}" || return 1
  if [ "$(cat "$LAUNCHER_ENTRY" 2>/dev/null)" != "$STUB" ]; then
    printf '%s\n' "$STUB" >"$LAUNCHER_ENTRY" || return 1
  fi
  printf '%s\n' "$LAUNCHER_ENTRY"
}

# Run unless sourced (the test suite sources this file for its functions).
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  # Never keep the game from starting over a menu entry.
  hide_launcher_entry || true
fi

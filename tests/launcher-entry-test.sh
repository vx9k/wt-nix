#!/usr/bin/env bash
# Offline tests for pkgs/warthunder/launcher-entry.sh: hiding the broken menu
# entry Gaijin's launcher writes on every start.
# Run: tests/launcher-entry-test.sh   (part of the `tests` flake check)
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export LAUNCHER_ENTRY="$work/apps/warthunder-launcher.desktop"
# shellcheck source=pkgs/warthunder/launcher-entry.sh
source "$pkg_dir/launcher-entry.sh"
set +e # assertions below inspect exit codes themselves

is_stub() { grep -q '^X-WtNix-Stub=true$' "$LAUNCHER_ENTRY" && grep -q '^NoDisplay=true$' "$LAUNCHER_ENTRY"; }

expect_ok "entry: path printed when missing" test "$(hide_launcher_entry)" = "$LAUNCHER_ENTRY"
expect_ok "entry: stub created when missing" is_stub
expect_ok "entry: stub kept on next start" test "$(hide_launcher_entry)" = "$LAUNCHER_ENTRY"
# The entry Gaijin's launcher 1.0.3.50 writes (format bug: StartupWMClass lands in Exec=).
printf '[Desktop Entry]\nVersion=1.0\nName=War Thunder\nExec=StartupWMClass=War Thunder (Vulkan, 64bit)\n\nIcon=/x/WarThunder/launcher\n' >"$LAUNCHER_ENTRY"
expect_ok "entry: Gaijin's entry replaced" test "$(hide_launcher_entry)" = "$LAUNCHER_ENTRY"
expect_ok "entry: Gaijin's entry is now the stub" is_stub
printf '[Desktop Entry]\nName=My War Thunder\nExec=gamemoderun warthunder\n' >"$LAUNCHER_ENTRY"
expect_ok "entry: user's own entry not bound over" test -z "$(hide_launcher_entry)"
expect_ok "entry: user's own entry kept" grep -q gamemoderun "$LAUNCHER_ENTRY"
rm "$LAUNCHER_ENTRY" && ln -s "$work/elsewhere" "$LAUNCHER_ENTRY"
expect_ok "entry: symlink not followed" test -z "$(hide_launcher_entry)"
expect_ok "entry: symlink target not created" test ! -e "$work/elsewhere"
# The wrapper runs the script as a program; it must never fail the start.
rm "$LAUNCHER_ENTRY" && chmod a-w "${LAUNCHER_ENTRY%/*}" # can't be written
expect_ok "entry: unwritable entry doesn't fail the start" bash "$pkg_dir/launcher-entry.sh"
expect_ok "entry: unwritable entry not bound over" test -z "$(bash "$pkg_dir/launcher-entry.sh" 2>/dev/null)"
chmod u+w "${LAUNCHER_ENTRY%/*}"

finish

#!/usr/bin/env bash
# Offline tests for pkgs/warthunder/xdg-open.sh: links go to the desktop
# portal (browser outside the sandbox), everything else to xdg-utils.
# Run: tests/xdg-open-test.sh   (part of the `tests` flake check)
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
set +e # assertions below inspect exit codes themselves

# Stubs record how they were called; the portal stub fails while
# $work/portal-fails exists (no portal running).
cat >"$work/gdbus" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >"$work/portal-call"
[ ! -e "$work/portal-fails" ]
EOF
cat >"$work/xdg-utils-open" <<EOF
#!/bin/sh
printf '%s\n' "\$*" >"$work/fallback-call"
EOF
chmod +x "$work/gdbus" "$work/xdg-utils-open"

# open ARGS...: run the wrapper with the stubs, from a clean slate.
open() {
  rm -f "$work/portal-call" "$work/fallback-call"
  GDBUS="$work/gdbus" XDG_UTILS_OPEN="$work/xdg-utils-open" \
    bash "$pkg_dir/xdg-open.sh" "$@"
}
via_portal() { [ -e "$work/portal-call" ] && [ ! -e "$work/fallback-call" ]; }
via_fallback() { [ -e "$work/fallback-call" ]; }

open https://login.gaijin.net/x
expect_ok "https link goes to the portal" via_portal
expect_ok "portal gets the URL unchanged" grep -qF 'OpenURI.OpenURI  https://login.gaijin.net/x {}' "$work/portal-call"

open mailto:support@gaijin.net
expect_ok "mailto goes to the portal" via_portal

touch "$work/portal-fails"
open https://warthunder.com
expect_ok "no portal: link goes to xdg-utils" via_fallback
expect_ok "no portal: xdg-utils gets the URL" grep -qx https://warthunder.com "$work/fallback-call"
rm "$work/portal-fails"

open /home/user/file.txt
expect_ok "file path goes to xdg-utils" via_fallback
expect_ok "file path skips the portal" test ! -e "$work/portal-call"

open https://a.example https://b.example
expect_ok "several arguments go to xdg-utils as they are" grep -qx 'https://a.example https://b.example' "$work/fallback-call"

open --version
expect_ok "options go to xdg-utils" grep -qx -- --version "$work/fallback-call"

finish

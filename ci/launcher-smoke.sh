#!/usr/bin/env bash
# Smoke-test the packaged wrapper against Gaijin's live launcher.
#
# Usage: ci/launcher-smoke.sh PATH_TO_BUILT_PACKAGE
#
# 1. Installs the current official launcher through the package (inside the
#    FHS environment), exactly as a user's first start would.
# 2. Checks that the version was detected and that a second check is a no-op.
# 3. Swaps the launcher for a stub that runs ldd on every Gaijin binary inside
#    the FHS environment, and fails if any library is missing.
#
# The launcher itself is never started, so no display is needed.
set -euo pipefail

pkg="${1:?usage: $0 PATH_TO_BUILT_PACKAGE}"
wt="$pkg/bin/warthunder"
WT_DIR="$(mktemp -d)"
export WT_DIR
# Never show the first-run dialog: this script must run unattended.
export WT_NONINTERACTIVE=1
trap 'rm -rf "$WT_DIR"' EXIT

step() { printf '\n==> %s\n' "$*"; }
fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

step "Installing the current official launcher"
"$wt" --update-launcher
[ -x "$WT_DIR/launcher" ] || fail "launcher was not installed"

version="$("$wt" --version)"
[[ $version =~ ^[0-9]+(\.[0-9]+)+$ ]] || fail "unexpected launcher version: '$version'"
echo "Launcher version: $version"

step "Checking that an up-to-date launcher is not downloaded again"
out="$("$wt" --update-launcher 2>&1)"
if grep -q 'Downloading' <<<"$out"; then
  fail "launcher was downloaded again although it is current: $out"
fi

step "Checking shared libraries inside the FHS environment"
mv "$WT_DIR/launcher" "$WT_DIR/launcher.real"
cat >"$WT_DIR/launcher" <<'EOF'
#!/bin/sh
status=0
for f in launcher.real gaijin_selfupdater bpreport libsciter-gtk.so libsteam_api.so; do
  [ -e "$f" ] || { echo "MISSING FILE: $f"; status=1; continue; }
  missing="$(ldd "./$f" 2>/dev/null | grep 'not found')"
  if [ -n "$missing" ]; then
    echo "MISSING LIBS for $f:"; echo "$missing"; status=1
  else
    echo "ok: $f"
  fi
done
# The launcher opens links with /usr/bin/xdg-open; it must be the wrapper that
# hands URLs to the desktop portal (browser outside the sandbox).
if grep -q "portal.OpenURI" /usr/bin/xdg-open; then
  echo "ok: /usr/bin/xdg-open uses the desktop portal"
else
  echo "WRONG: /usr/bin/xdg-open is not the portal wrapper"; status=1
fi
exit "$status"
EOF
chmod +x "$WT_DIR/launcher"
WT_LAUNCHER_AUTO_UPDATE=0 "$wt" || fail "missing libraries in the FHS environment"

step "Launcher $version: all checks passed"

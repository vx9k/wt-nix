#!/usr/bin/env bash
# Offline tests for the security checks in pkgs/warthunder/bootstrap.sh.
# Run: tests/bootstrap-test.sh   (also runs as the `bootstrap-tests` flake check)
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

export WT_DIR="$work/install"
export KNOWN_HASHES_FILE="$work/known.txt"
: >"$KNOWN_HASHES_FILE"
# shellcheck source=pkgs/warthunder/bootstrap.sh # (path from the repo root)
source "$here/../pkgs/warthunder/bootstrap.sh"
set +e # assertions below inspect exit codes themselves

failures=0
pass() { printf 'ok   %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  failures=$((failures + 1))
}
expect_ok() { if "${@:2}" >/dev/null 2>&1; then pass "$1"; else fail "$1"; fi; }
expect_fail() { if "${@:2}" >/dev/null 2>&1; then fail "$1"; else pass "$1"; fi; }
url_ok() { [[ $1 =~ $ARCHIVE_URL_RE ]]; }

# --- archive URL allow-list ---------------------------------------------------
expect_ok "url: Gaijin AWS mirror" url_ok https://aws-yup-distr-03.gaijinent.com/wt_launcher_linux_1.0.3.50.tar.gz
expect_ok "url: Gaijin CDN mirror" url_ok https://cdnnow-distr.gaijinent.com/wt_launcher_linux_1.0.3.50.tar.gz
expect_fail "url: plain http" url_ok http://aws-yup-distr-03.gaijinent.com/wt_launcher_linux_1.0.3.50.tar.gz
expect_fail "url: other domain" url_ok https://evil.example/wt_launcher_linux_1.0.3.50.tar.gz
expect_fail "url: lookalike domain" url_ok https://x.gaijinent.com.evil.example/wt_launcher_linux_1.0.3.50.tar.gz
expect_fail "url: userinfo trick" url_ok https://x.gaijinent.com@evil.example/wt_launcher_linux_1.0.3.50.tar.gz
expect_fail "url: path traversal" url_ok https://x.gaijinent.com/../wt_launcher_linux_1.0.3.50.tar.gz
expect_fail "url: odd version" url_ok 'https://x.gaijinent.com/wt_launcher_linux_1.0;rm.tar.gz'
expect_fail "url: other file" url_ok https://x.gaijinent.com/evil_1.0.tar.gz

# --- archive layout -----------------------------------------------------------
mkdir -p "$work/src-good/WarThunder"
printf '#!/bin/sh\necho launcher\n' >"$work/src-good/WarThunder/launcher"
chmod +x "$work/src-good/WarThunder/launcher"
tar -czf "$work/good.tar.gz" -C "$work/src-good" WarThunder
expect_ok "layout: plain files under WarThunder/" check_archive_layout "$work/good.tar.gz"

mkdir -p "$work/src-symlink/WarThunder"
ln -s /etc/passwd "$work/src-symlink/WarThunder/link"
tar -czf "$work/symlink.tar.gz" -C "$work/src-symlink" WarThunder
expect_fail "layout: symlink refused" check_archive_layout "$work/symlink.tar.gz"

mkdir -p "$work/src-outside/WarThunder" "$work/src-outside/other"
touch "$work/src-outside/other/file"
tar -czf "$work/outside.tar.gz" -C "$work/src-outside" WarThunder other
expect_fail "layout: file outside WarThunder/ refused" check_archive_layout "$work/outside.tar.gz"

mkdir -p "$work/src-dotdot/WarThunder"
touch "$work/src-dotdot/evil"
tar -czf "$work/dotdot.tar.gz" -C "$work/src-dotdot" WarThunder \
  --transform='s|^evil$|WarThunder/../../evil|' evil
expect_fail "layout: '..' path refused" check_archive_layout "$work/dotdot.tar.gz"

tar -czf "$work/absolute.tar.gz" -C "$work/src-good" -P \
  --transform='s|^WarThunder|/WarThunder|' WarThunder
expect_fail "layout: absolute path refused" check_archive_layout "$work/absolute.tar.gz"

# --- hash verification --------------------------------------------------------
good_sha="$(sha256sum "$work/good.tar.gz" | cut -d' ' -f1)"
bad_sha="$(printf '0%.0s' {1..64})"

echo "9.9.9 $good_sha" >"$KNOWN_HASHES_FILE"
expect_ok "hash: matches known list" check_archive_hash 9.9.9 "$work/good.tar.gz"
echo "9.9.9 $bad_sha" >"$KNOWN_HASHES_FILE"
expect_fail "hash: mismatch with known list refused" check_archive_hash 9.9.9 "$work/good.tar.gz"
: >"$KNOWN_HASHES_FILE"
mkdir -p "$WT_DIR"
rm -f "$HASH_FILE"
expect_ok "hash: unknown version accepted and recorded" check_archive_hash 9.9.9 "$work/good.tar.gz"
echo "9.9.9 $good_sha" >"$HASH_FILE"
expect_ok "hash: matches first-install record" check_archive_hash 9.9.9 "$work/good.tar.gz"
echo "9.9.9 $bad_sha" >"$HASH_FILE"
expect_fail "hash: changed bytes for a seen version refused" check_archive_hash 9.9.9 "$work/good.tar.gz"
rm -f "$HASH_FILE"

# --- full install with the download replaced by a local file -------------------
fake_download=""
curl_safe() { # only the download call reaches here in install_launcher
  local out=""
  while [ $# -gt 0 ]; do
    [ "$1" = --output ] && out="$2"
    shift
  done
  cp "$fake_download" "$out"
}
rm -rf "$WT_DIR" && mkdir -p "$WT_DIR"
echo keep >"$WT_DIR/game-data"

fake_download="$work/good.tar.gz"
echo "9.9.9 $good_sha" >"$KNOWN_HASHES_FILE"
expect_ok "install: verified archive installs" install_launcher https://x.gaijinent.com/a 9.9.9
expect_ok "install: game data kept" test "$(cat "$WT_DIR/game-data")" = keep
expect_ok "install: version recorded" test "$(installed_version)" = 9.9.9
expect_ok "install: hash recorded" test "$(cat "$HASH_FILE")" = "9.9.9 $good_sha"

before="$(sha256sum "$WT_DIR/launcher")"
fake_download="$work/symlink.tar.gz"
echo "9.9.10 $(sha256sum "$fake_download" | cut -d' ' -f1)" >"$KNOWN_HASHES_FILE"
expect_fail "install: hostile archive refused" install_launcher https://x.gaijinent.com/a 9.9.10
expect_ok "install: version unchanged after refusal" test "$(installed_version)" = 9.9.9
expect_ok "install: launcher untouched after refusal" test "$(sha256sum "$WT_DIR/launcher")" = "$before"
expect_ok "install: no symlink written" test ! -e "$WT_DIR/link"

# --- menu icon from launcher.ico (icotool replaced by a stub) -------------------
ICON_DIR="$work/icons/hicolor"
: >"$work/icotool-lists" # --list runs in a subshell; count in a file
# Mimics icotool on an .ico like launcher 1.0.3.50's: --list prints every
# image, --extract --index=N writes one, and image 7 (128px) is corrupt.
icotool() {
  local out="" index="" a
  for a in "$@"; do
    case "$a" in
      --list)
        echo >>"$work/icotool-lists"
        printf -- '--icon --index=%s --width=%s --height=%s --bit-depth=%s --palette-size=0\n' \
          1 32 32 4 6 256 256 32 7 128 128 32 9 48 48 32 12 40 40 32 13 64 32 32
        return 0
        ;;
      --output=*) out="${a#--output=}" ;;
      --index=*) index="${a#--index=}" ;;
    esac
  done
  [ "$index" != 7 ] || return 1
  echo "image $index" >"$out/launcher_${index}.png"
}
printf 'ico v1' >"$WT_DIR/launcher.ico"
expect_ok "icon: installs" install_icons
expect_ok "icon: 256px in the theme" test "$(cat "$ICON_DIR/256x256/apps/warthunder.png")" = "image 6"
expect_ok "icon: 48px in the theme" test "$(cat "$ICON_DIR/48x48/apps/warthunder.png")" = "image 9"
expect_ok "icon: corrupt image skipped" test ! -e "$ICON_DIR/128x128"
expect_ok "icon: low colour depth skipped" test ! -e "$ICON_DIR/32x32"
expect_ok "icon: non-standard size skipped" test ! -e "$ICON_DIR/40x40"
expect_ok "icon: non-square skipped" test ! -e "$ICON_DIR/64x64"
install_icons
expect_ok "icon: unchanged launcher.ico not extracted again" test "$(wc -l <"$work/icotool-lists")" = 1
printf 'ico v2' >"$WT_DIR/launcher.ico"
install_icons
expect_ok "icon: new launcher.ico extracted again" test "$(wc -l <"$work/icotool-lists")" = 2
# shellcheck disable=SC2329 # called by install_icons
icotool() { return 1; }
printf 'ico v3' >"$WT_DIR/launcher.ico"
expect_fail "icon: no image extracted is reported" install_icons
expect_ok "icon: failure not recorded as done" test "$(cat "$ICON_STAMP_FILE")" != "$(sha256sum "$WT_DIR/launcher.ico" | cut -d' ' -f1)"
unset -f icotool

# --- hiding the launcher's own menu entry -------------------------------------
# shellcheck source=pkgs/warthunder/launcher-entry.sh # (path from the repo root)
source "$here/../pkgs/warthunder/launcher-entry.sh"
set +e
LAUNCHER_ENTRY="$work/apps/warthunder-launcher.desktop"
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

echo
if [ "$failures" -gt 0 ]; then
  echo "$failures test(s) failed"
  exit 1
fi
echo "all bootstrap tests passed"

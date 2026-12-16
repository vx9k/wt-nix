#!/usr/bin/env bash
# Offline tests for pkgs/warthunder/bootstrap.sh: the download hardening
# (URL allow-list, archive layout, sha256 checks), installing, the start-up
# decisions (update or not, offline, exit codes) and the menu icon.
# Run: tests/bootstrap-test.sh   (part of the `tests` flake check)
set -euo pipefail
# shellcheck source=tests/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"

export WT_DIR="$work/install"
export WT_NONINTERACTIVE=1
export KNOWN_HASHES_FILE="$work/known.txt"
: >"$KNOWN_HASHES_FILE"
# The suite checks that installs leave no temporary files behind.
export TMPDIR="$work/tmp"
# Holds the update lock; never the real one of whoever runs the tests.
export XDG_RUNTIME_DIR="$work/run"
mkdir -p "$TMPDIR" "$XDG_RUNTIME_DIR"
# shellcheck source=pkgs/warthunder/bootstrap.sh
source "$pkg_dir/bootstrap.sh"
set +e # assertions below inspect exit codes themselves

url_ok() { [[ $1 =~ $ARCHIVE_URL_RE ]]; }
tmp_empty() { [ -z "$(ls -A "$TMPDIR")" ]; }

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
expect_ok "url: version read from the file name" \
  test "$(version_from_url https://x.gaijinent.com/wt_launcher_linux_1.0.3.50.tar.gz)" = 1.0.3.50

# --- archive layout -----------------------------------------------------------
mkdir -p "$work/src-good/WarThunder"
printf '#!/bin/sh\necho launcher-v1\n' >"$work/src-good/WarThunder/launcher"
chmod +x "$work/src-good/WarThunder/launcher"
tar -czf "$work/good.tar.gz" -C "$work/src-good" WarThunder
expect_ok "layout: plain files under WarThunder/" check_archive_layout "$work/good.tar.gz"

mkdir -p "$work/src-space/WarThunder"
touch "$work/src-space/WarThunder/read me.txt"
tar -czf "$work/space.tar.gz" -C "$work/src-space" WarThunder
expect_ok "layout: file name with a space accepted" check_archive_layout "$work/space.tar.gz"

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

# A name whose last word looks harmless must still be checked as a whole.
tar -czf "$work/dotdot-space.tar.gz" -C "$work/src-dotdot" WarThunder \
  --transform='s|^evil$|../evil WarThunder/x|' evil
expect_fail "layout: '..' path ending in ' WarThunder/x' refused" check_archive_layout "$work/dotdot-space.tar.gz"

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
expect_ok "install: no temporary files left" tmp_empty

before="$(sha256sum "$WT_DIR/launcher")"
fake_download="$work/symlink.tar.gz"
echo "9.9.10 $(sha256sum "$fake_download" | cut -d' ' -f1)" >"$KNOWN_HASHES_FILE"
expect_fail "install: hostile archive refused" install_launcher https://x.gaijinent.com/a 9.9.10
expect_ok "install: version unchanged after refusal" test "$(installed_version)" = 9.9.9
expect_ok "install: launcher untouched after refusal" test "$(sha256sum "$WT_DIR/launcher")" = "$before"
expect_ok "install: no symlink written" test ! -e "$WT_DIR/link"
expect_ok "install: no temporary files left after refusal" tmp_empty

# The caller's own EXIT trap survives an install (bootstrap.sh used to replace it).
# shellcheck disable=SC2016 # the quoted script runs in the child bash
expect_ok "install: caller's EXIT trap kept" bash -c '
  source "$1"; trap "echo mine" EXIT
  curl_safe() { return 1; } # a failed download, without the network
  install_launcher https://x.gaijinent.com/a 9.9.10 2>/dev/null || true
  [[ $(trap -p EXIT) == *mine* ]]' _ "$pkg_dir/bootstrap.sh"

# A newer launcher replaces the files instead of writing into them, so a
# launcher that is running keeps its own copy intact.
mkdir -p "$work/src-v2/WarThunder"
printf '#!/bin/sh\necho launcher-v2\n' >"$work/src-v2/WarThunder/launcher"
chmod +x "$work/src-v2/WarThunder/launcher"
tar -czf "$work/v2.tar.gz" -C "$work/src-v2" WarThunder
fake_download="$work/v2.tar.gz"
echo "9.9.11 $(sha256sum "$fake_download" | cut -d' ' -f1)" >"$KNOWN_HASHES_FILE"
ln "$WT_DIR/launcher" "$work/running-launcher" # same inode, like an open file
expect_ok "install: update installs" install_launcher https://x.gaijinent.com/a 9.9.11
expect_ok "install: new launcher in place" grep -q launcher-v2 "$WT_DIR/launcher"
expect_ok "install: running launcher's file left intact" grep -q launcher-v1 "$work/running-launcher"

# A copy that fails half-way must not be recorded as installed.
fake_download="$work/good.tar.gz"
echo "9.9.12 $good_sha" >"$KNOWN_HASHES_FILE"
rm "$WT_DIR/launcher" && mkdir "$WT_DIR/launcher" # cp can't replace a directory
expect_fail "install: failed copy reported" install_launcher https://x.gaijinent.com/a 9.9.12
expect_ok "install: failed copy not recorded as installed" test "$(installed_version)" != 9.9.12
expect_ok "install: failed copy forgets the old version (retried next start)" test -z "$(installed_version)"
expect_ok "install: no temporary files left after a failed copy" tmp_empty
rmdir "$WT_DIR/launcher"

# --- start-up decisions (network and install replaced by stubs) ---------------
# Gaijin's current launcher, as the stubbed latest_archive_url reports it;
# empty means Gaijin can't be reached.
gaijin_version=""
latest_archive_url() {
  echo >>"$work/url-checks"
  [ -n "$gaijin_version" ] || return 1
  printf 'https://x.gaijinent.com/wt_launcher_linux_%s.tar.gz\n' "$gaijin_version"
}
install_ok=1
install_launcher() {
  echo "$2" >>"$work/installs"
  [ "$install_ok" = 1 ] || return 1
  mkdir -p "$WT_DIR"
  printf '#!/bin/sh\necho "$@" >"%s"\n' "$work/started" >"$WT_DIR/launcher"
  chmod +x "$WT_DIR/launcher"
  echo "$2" >"$VERSION_FILE"
}
# start [VERSION_INSTALLED] -- MAIN_ARGS...: fresh state, then run main in a
# subshell (it exits or execs the stub launcher).
start() {
  rm -rf "$WT_DIR" "$work/started" "$work/installs" "$work/url-checks"
  : >"$work/installs"
  : >"$work/url-checks"
  if [ "$1" != -- ]; then
    install_ok=1 install_launcher - "$1" >/dev/null
    : >"$work/installs"
    shift
  fi
  shift
  (main "$@") >/dev/null 2>&1
}
launcher_started() { [ -f "$work/started" ]; }
installs() { wc -l <"$work/installs"; }
url_checks() { wc -l <"$work/url-checks"; }

gaijin_version=2.0 install_ok=1
start -- && launcher_started && test "$(installed_version)" = 2.0
expect_ok "start: first run installs and starts the launcher" test $? = 0

gaijin_version=2.0
start 2.0 -- && launcher_started
expect_ok "start: current launcher started" test $? = 0
expect_ok "start: current launcher not downloaded again" test "$(installs)" = 0

gaijin_version=2.1
start 2.0 -- && launcher_started
expect_ok "start: newer launcher starts" test $? = 0
expect_ok "start: newer launcher installed first" test "$(installed_version)" = 2.1

gaijin_version=""
start 2.0 -- && launcher_started
expect_ok "start: offline with a launcher starts it" test $? = 0

gaijin_version=""
start --
expect_ok "start: offline without a launcher fails" test $? != 0
expect_ok "start: offline without a launcher starts nothing" test ! -f "$work/started"

gaijin_version=2.1 install_ok=0
start 2.0 -- && launcher_started
expect_ok "start: refused update still starts the installed launcher" test $? = 0
install_ok=1

gaijin_version=2.1
AUTO_UPDATE=0 start 2.0 --
expect_ok "start: auto-update off makes no request" test "$(url_checks)" = 0

gaijin_version=2.0
start 2.0 -- --reinstall-launcher -- -silent
expect_ok "start: --reinstall-launcher installs again" test "$(installs)" = 1
expect_ok "start: args after '--' reach the launcher" test "$(cat "$work/started")" = -silent

gaijin_version=2.0
start 2.0 -- -- -a b
expect_ok "start: '--' itself is not passed on" test "$(cat "$work/started")" = "-a b"

gaijin_version=2.1
start 2.0 -- --update-launcher
expect_ok "update: succeeds" test $? = 0
expect_ok "update: installs the newer launcher" test "$(installed_version)" = 2.1
expect_ok "update: does not start the launcher" test ! -f "$work/started"

gaijin_version=""
start 2.0 -- --update-launcher
expect_ok "update: offline is reported as a failure" test $? != 0

gaijin_version=2.1 install_ok=0
start 2.0 -- --update-launcher
expect_ok "update: refused download is reported as a failure" test $? != 0
install_ok=1

start -- --version
expect_ok "version: nothing installed is reported as a failure" test $? != 0
start 2.0 -- --print-dir # just sets up an installed 2.0
expect_ok "version: prints the installed version" test "$( (main --version) 2>/dev/null)" = 2.0

# Two starts at once: the second waits for the first to finish updating.
(
  exec 9>"$XDG_RUNTIME_DIR/wt-nix.lock"
  flock 9
  touch "$work/lock-held"
  sleep 0.5
  touch "$work/lock-released"
) &
while [ ! -e "$work/lock-held" ]; do sleep 0.05; done
expect_ok "lock: taken" take_update_lock
expect_ok "lock: waits for the other start" test -e "$work/lock-released"
wait

# --- menu icon from launcher.ico (icotool replaced by a stub) -------------------
mkdir -p "$WT_DIR"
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
expect_ok "icon: no temporary files left" tmp_empty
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

finish

#!/usr/bin/env bash
# wt-nix bootstrap: runs inside the FHS environment.
#
# Nothing from Gaijin is stored in, or redistributed through, the Nix store.
# This script downloads the official launcher straight from Gaijin's own
# servers into a per-user directory, and on every start checks whether Gaijin
# has published a newer launcher. The launcher then installs and updates the
# game itself (including test/dev clients Gaijin offers through it), exactly
# as on any other Linux distribution.
#
# Most functions here also run as conditions (`if f`, `f || ...`), where bash
# ignores `set -e`. So every step that can fail is checked explicitly, and
# functions return a status for the caller instead of exiting.
set -euo pipefail

LAUNCHER_URL='https://yupmaster.gaijinent.com/launcher/current.php?id=WarThunderLauncherLinux'
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
WT_DIR="${WT_DIR:-$DATA_HOME/WarThunder}"
ICON_DIR="${WT_ICON_DIR:-$DATA_HOME/icons/hicolor}"
VERSION_FILE="$WT_DIR/.wt-nix-launcher-version"
HASH_FILE="$WT_DIR/.wt-nix-launcher.sha256"
ICON_STAMP_FILE="$WT_DIR/.wt-nix-icon.sha256"
# Set WT_LAUNCHER_AUTO_UPDATE=0 to skip the check on start.
AUTO_UPDATE="${WT_LAUNCHER_AUTO_UPDATE:-1}"
# Set WT_NONINTERACTIVE=1 (scripts, CI) to print the first-run notice without a dialog.
NONINTERACTIVE="${WT_NONINTERACTIVE:-0}"

# Only archives on Gaijin's own domain, with the expected file name, are
# accepted. This also pins the version string to digits and dots.
ARCHIVE_URL_RE='^https://[a-z0-9-]+\.gaijinent\.com/wt_launcher_linux_([0-9]+(\.[0-9]+){1,3})\.tar\.gz$'
# The launcher archive is ~22 MB; refuse anything absurdly large.
MAX_ARCHIVE_BYTES=$((256 * 1024 * 1024))

log() { printf '[wt-nix] %s\n' "$*" >&2; }

usage() {
  cat <<EOF
Usage: warthunder [OPTION] [--] [LAUNCHER_ARGS...]

  --update-launcher     Check for and install the latest official launcher, then exit
  --reinstall-launcher  Download the latest official launcher again, then start it
  --print-dir           Print the install directory
  --version             Print the installed launcher version
  -h, --help            Show this help

Environment:
  WT_DIR                    Install directory (default: \$XDG_DATA_HOME/WarThunder)
  WT_LAUNCHER_AUTO_UPDATE   1 (default) checks for a newer launcher on every start; 0 skips it
  WT_NONINTERACTIVE         1 shows the first-run notice on stderr only, without a dialog
  WT_ICON_DIR               Icon theme for the menu icon (default: \$XDG_DATA_HOME/icons/hicolor)
EOF
}

# Common curl hardening: HTTPS only (redirects too), modern TLS, bounded
# redirects, fail on HTTP errors.
curl_safe() {
  curl --fail --silent --show-error \
    --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 3 "$@"
}

# Resolve Gaijin's "current launcher" redirect and print the versioned
# archive URL, e.g. https://.../wt_launcher_linux_1.0.3.50.tar.gz
latest_archive_url() {
  local url
  if ! url="$(curl_safe --head --connect-timeout 5 --max-time 15 \
    --write-out '%{redirect_url}' --output /dev/null "$LAUNCHER_URL")"; then
    log "Could not reach Gaijin's launcher server."
    return 1
  fi
  if [[ ! $url =~ $ARCHIVE_URL_RE ]]; then
    log "Refusing unexpected launcher URL: '${url}'"
    return 1
  fi
  printf '%s\n' "$url"
}

# version_from_url URL: the launcher version in an allowed archive URL.
version_from_url() {
  [[ $1 =~ $ARCHIVE_URL_RE ]] || return 1
  printf '%s\n' "${BASH_REMATCH[1]}"
}

installed_version() {
  if [ -f "$VERSION_FILE" ]; then cat "$VERSION_FILE"; fi
}

have_launcher() { [ -x "$WT_DIR/launcher" ]; }

# known_hash VERSION: print the sha256 recorded for VERSION in the hash list
# shipped with the package (kept current by the CI canary), if any.
known_hash() {
  [ -n "${KNOWN_HASHES_FILE:-}" ] && [ -f "$KNOWN_HASHES_FILE" ] || return 0
  awk -v v="$1" '$1 == v { print $2; exit }' "$KNOWN_HASHES_FILE"
}

# check_archive_hash VERSION FILE: compare the download against the known
# hash for that version, or, for a version newer than this package knows,
# against the hash recorded when it was first installed here. Prints the
# "VERSION SHA256" record to store after a successful install.
check_archive_hash() {
  local version="$1" file="$2" actual expected source
  actual="$(sha256sum "$file" | cut -d' ' -f1)" || return 1
  expected="$(known_hash "$version")"
  source="wt-nix's list of known launcher hashes"
  if [ -z "$expected" ] && [ -f "$HASH_FILE" ] \
    && [ "$(cut -d' ' -f1 "$HASH_FILE")" = "$version" ]; then
    expected="$(cut -d' ' -f2 "$HASH_FILE")"
    source="the hash recorded when this version was first installed"
  fi
  if [ -z "$expected" ]; then
    log "sha256 ${actual} (version ${version} is newer than this wt-nix release knows; recorded for future checks)"
  elif [ "$actual" != "$expected" ]; then
    log "SECURITY: launcher ${version} does not match ${source}."
    log "  expected ${expected}"
    log "  got      ${actual}"
    log "Refusing to install it. If Gaijin re-published this version, update wt-nix."
    return 1
  else
    log "sha256 verified against ${source}."
  fi
  printf '%s %s\n' "$version" "$actual"
}

# check_archive_layout FILE: only plain files and directories under
# WarThunder/, no absolute paths, no "..", no links or device files.
# Names and types come from two listings, one line per entry in each (GNU tar
# escapes newlines in names), so names are always checked whole.
check_archive_layout() {
  local file="$1" names types bad
  names="$(tar -tzf "$file")" || return 1
  types="$(tar -tvzf "$file")" || return 1
  bad="$(awk '!/^WarThunder\// || /(^|\/)\.\.(\/|$)/' <<<"$names")"
  bad+="$(awk 'substr($0, 1, 1) != "-" && substr($0, 1, 1) != "d"' <<<"$types")"
  if [ -n "$bad" ]; then
    log "SECURITY: launcher archive contains unexpected entries; refusing it:"
    log "$bad"
    return 1
  fi
}

confirm_eula() {
  local msg
  msg="War Thunder is proprietary software by Gaijin Entertainment.
wt-nix only downloads the official launcher from Gaijin's servers into:
  $WT_DIR
By installing and playing you accept Gaijin's Terms of Service:
  https://legal.gaijin.net/termsofservice"
  log "$msg"
  if [ "$NONINTERACTIVE" != 1 ] && [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] \
    && command -v zenity >/dev/null; then
    if ! zenity --question --title="War Thunder (wt-nix)" --width=480 \
      --ok-label="Download launcher" --cancel-label="Cancel" \
      --text="$msg" 2>/dev/null; then
      log "Cancelled."
      return 1
    fi
  fi
}

# install_launcher URL VERSION
# Downloads into a temporary directory, verifies the archive, then copies the
# launcher files over $WT_DIR. Game data in $WT_DIR is left untouched, and so
# is everything if any check fails.
install_launcher() {
  local tmp status=0
  tmp="$(mktemp -d)" || return 1
  install_launcher_via "$tmp" "$@" || status=1
  rm -rf "$tmp"
  return "$status"
}

# install_launcher_via TMPDIR URL VERSION: install_launcher's steps.
install_launcher_via() {
  local tmp="$1" url="$2" version="$3" record
  log "Downloading official launcher ${version} from Gaijin..."
  curl_safe --location --progress-bar --retry 3 --connect-timeout 10 \
    --max-filesize "$MAX_ARCHIVE_BYTES" \
    --output "$tmp/launcher.tar.gz" "$url" || return 1
  record="$(check_archive_hash "$version" "$tmp/launcher.tar.gz")" || return 1
  check_archive_layout "$tmp/launcher.tar.gz" || return 1
  tar -xzf "$tmp/launcher.tar.gz" -C "$tmp" --no-same-owner || return 1
  if [ ! -x "$tmp/WarThunder/launcher" ]; then
    log "Downloaded archive has an unexpected layout; leaving the current install alone."
    return 1
  fi
  # Forget the installed version first: a copy that stops half-way is then
  # retried on the next start, even when reinstalling the same version.
  # --remove-destination replaces files instead of writing into them, so a
  # launcher that is still running keeps its own copy intact.
  if ! mkdir -p "$WT_DIR" || ! rm -f "$VERSION_FILE" \
    || ! cp -a --remove-destination "$tmp/WarThunder/." "$WT_DIR/"; then
    log "Could not copy the launcher into ${WT_DIR}."
    return 1
  fi
  printf '%s\n' "$record" >"$HASH_FILE" || return 1
  printf '%s\n' "$version" >"$VERSION_FILE" || return 1
  log "Launcher ${version} installed."
}

# update_launcher FORCE: install Gaijin's current launcher unless it is
# installed already (FORCE=1: install it again anyway). Fails if Gaijin
# can't be reached, the user cancels, or the download is refused.
update_launcher() {
  local force="$1" url version current
  url="$(latest_archive_url)" || return 1
  version="$(version_from_url "$url")" || return 1
  current="$(installed_version)"
  if ! have_launcher; then
    confirm_eula || return 1
  elif [ "$force" = 1 ]; then
    log "Reinstalling launcher ${version}."
  elif [ "$version" = "$current" ]; then
    return 0
  else
    log "Gaijin publishes launcher ${version} (installed: ${current:-unknown}); updating."
  fi
  install_launcher "$url" "$version"
}

# take_update_lock: per-user lock, held until the launcher starts, so two
# starts at once don't install over each other: the second waits, then finds
# the launcher current. Without a runtime directory or flock, go on unlocked.
take_update_lock() {
  [ -n "${XDG_RUNTIME_DIR:-}" ] && command -v flock >/dev/null || return 0
  exec 9>"$XDG_RUNTIME_DIR/wt-nix.lock" || return 0
  flock 9 || log "Could not take the update lock; going on without it."
}

# install_icons: put the launcher's own icon (launcher.ico, from the verified
# archive) into the user's icon theme as "warthunder", for the menu entry
# wt-nix installs. Done at runtime, like the launcher itself, so nothing from
# Gaijin ends up in the Nix store. Redone only when launcher.ico changes.
install_icons() {
  local ico="$WT_DIR/launcher.ico" sum tmp status=0
  [ -f "$ico" ] || return 0
  command -v icotool >/dev/null || return 0
  sum="$(sha256sum "$ico" | cut -d' ' -f1)" || return 1
  [ "$(cat "$ICON_STAMP_FILE" 2>/dev/null)" = "$sum" ] && return 0
  tmp="$(mktemp -d)" || return 1
  install_icons_via "$tmp" "$ico" || status=1
  rm -rf "$tmp"
  [ "$status" = 0 ] || return 1
  # Lets icon caches that watch the theme directory notice the new files.
  touch "$ICON_DIR" 2>/dev/null || true
  printf '%s\n' "$sum" >"$ICON_STAMP_FILE"
}

# install_icons_via TMPDIR ICO: extract each square 32-bit image of a
# standard size into the theme. Fails if none could be installed.
install_icons_via() {
  local tmp="$1" ico="$2" line index size pngs installed=0
  # One image at a time: launcher 1.0.3.50's launcher.ico has a corrupt 128px
  # bitmap, and icotool gives up on the whole file when it reaches it.
  while read -r line; do
    [[ $line =~ --index=([0-9]+)\ --width=([0-9]+)\ --height=([0-9]+)\ --bit-depth=32 ]] || continue
    index="${BASH_REMATCH[1]}"
    size="${BASH_REMATCH[2]}"
    [ "$size" = "${BASH_REMATCH[3]}" ] || continue
    case "$size" in 16 | 24 | 32 | 48 | 64 | 128 | 256) ;; *) continue ;; esac
    rm -f "$tmp"/*.png
    icotool --extract --index="$index" --output="$tmp" "$ico" 2>/dev/null || continue
    pngs=("$tmp"/*.png)
    [ -f "${pngs[0]}" ] || continue
    mkdir -p "$ICON_DIR/${size}x${size}/apps" || return 1
    cp "${pngs[0]}" "$ICON_DIR/${size}x${size}/apps/warthunder.png" || return 1
    installed=$((installed + 1))
  done < <(icotool --list "$ico" 2>/dev/null)
  [ "$installed" -gt 0 ]
}

main() {
  local force=0 version
  case "${1:-}" in
    -h | --help)
      usage
      exit 0
      ;;
    --print-dir)
      printf '%s\n' "$WT_DIR"
      exit 0
      ;;
    --version)
      version="$(installed_version)"
      if [ -z "$version" ]; then
        log "No launcher installed yet."
        exit 1
      fi
      printf '%s\n' "$version"
      exit 0
      ;;
    --update-launcher)
      take_update_lock
      update_launcher 0 || exit 1
      exit 0
      ;;
    --reinstall-launcher)
      force=1
      shift
      ;;
  esac
  if [ "${1:-}" = -- ]; then shift; fi

  take_update_lock
  if [ "$force" = 1 ] || [ "$AUTO_UPDATE" != 0 ] || ! have_launcher; then
    if ! update_launcher "$force"; then
      have_launcher || exit 1
      log "Starting the launcher that is already installed."
    fi
  fi
  install_icons || log "Could not install the War Thunder menu icon; starting anyway."

  cd "$WT_DIR"
  # 9>&-: the launcher doesn't keep the update lock.
  exec ./launcher "$@" 9>&-
}

# Run unless sourced (the test suite sources this file for its functions).
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi

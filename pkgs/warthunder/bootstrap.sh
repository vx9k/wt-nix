#!/usr/bin/env bash
# wt-nix bootstrap: runs inside the FHS environment.
#
# Nothing from Gaijin is stored in, or redistributed through, the Nix store.
# This script downloads the official launcher straight from Gaijin's own
# servers into a per-user directory, and on every start checks whether Gaijin
# has published a newer launcher. The launcher then installs and updates the
# game itself (including test/dev clients Gaijin offers through it), exactly
# as on any other Linux distribution.
set -euo pipefail

LAUNCHER_URL="${WT_LAUNCHER_URL:-https://yupmaster.gaijinent.com/launcher/current.php?id=WarThunderLauncherLinux}"
WT_DIR="${WT_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/WarThunder}"
VERSION_FILE="$WT_DIR/.wt-nix-launcher-version"
HASH_FILE="$WT_DIR/.wt-nix-launcher.sha256"
ICON_DIR="${WT_ICON_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/icons/hicolor}"
ICON_STAMP_FILE="$WT_DIR/.wt-nix-icon.sha256"
# Set WT_LAUNCHER_AUTO_UPDATE=0 to skip the check on start.
AUTO_UPDATE="${WT_LAUNCHER_AUTO_UPDATE:-1}"
# Set WT_NONINTERACTIVE=1 (scripts, CI) to print the first-run notice without a dialog.
NONINTERACTIVE="${WT_NONINTERACTIVE:-0}"

log() { printf '[wt-nix] %s\n' "$*" >&2; }

usage() {
  cat <<EOF
Usage: warthunder [OPTION] [-- LAUNCHER_ARGS...]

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

# Only archives on Gaijin's own domain, with the expected file name, are
# accepted. This also pins the version string to digits and dots.
ARCHIVE_URL_RE='^https://[a-z0-9-]+\.gaijinent\.com/wt_launcher_linux_([0-9]+(\.[0-9]+){1,3})\.tar\.gz$'
# The launcher archive is ~22 MB; refuse anything absurdly large.
MAX_ARCHIVE_BYTES=$((256 * 1024 * 1024))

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
  url="$(curl_safe --head --connect-timeout 5 --max-time 15 \
    --write-out '%{redirect_url}' --output /dev/null "$LAUNCHER_URL")" || return 1
  if [[ ! $url =~ $ARCHIVE_URL_RE ]]; then
    log "Refusing unexpected launcher URL: '${url}'"
    return 1
  fi
  printf '%s\n' "$url"
}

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
  actual="$(sha256sum "$file" | cut -d' ' -f1)"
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
check_archive_layout() {
  local file="$1" bad
  bad="$(tar -tvzf "$file" | awk '
    { type = substr($1, 1, 1); name = $NF }
    (type != "-" && type != "d") || name !~ /^WarThunder\// || name ~ /(^|\/)\.\.(\/|$)/ { print }
  ')" || return 1
  if [ -n "$bad" ]; then
    log "SECURITY: launcher archive contains unexpected entries; refusing it:"
    log "$bad"
    return 1
  fi
}

version_from_url() {
  local name="${1##*/}"
  name="${name%.tar.gz}"
  printf '%s\n' "${name##*_}"
}

installed_version() {
  if [ -f "$VERSION_FILE" ]; then cat "$VERSION_FILE"; fi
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
    zenity --question --title="War Thunder (wt-nix)" --width=480 \
      --ok-label="Download launcher" --cancel-label="Cancel" \
      --text="$msg" 2>/dev/null || {
        log "Cancelled."
        exit 1
      }
  fi
}

# install_launcher URL VERSION
# Downloads into a temporary directory, verifies the archive, then copies the
# launcher files over $WT_DIR. Game data in $WT_DIR is left untouched.
install_launcher() {
  local url="$1" version="$2" tmp record
  tmp="$(mktemp -d)"
  # shellcheck disable=SC2064 # expand $tmp now, on purpose
  trap "rm -rf '$tmp'" EXIT
  log "Downloading official launcher ${version} from Gaijin..."
  curl_safe --location --progress-bar --retry 3 --connect-timeout 10 \
    --max-filesize "$MAX_ARCHIVE_BYTES" \
    --output "$tmp/launcher.tar.gz" "$url" || return 1
  record="$(check_archive_hash "$version" "$tmp/launcher.tar.gz")" || return 1
  check_archive_layout "$tmp/launcher.tar.gz" || return 1
  tar -xzf "$tmp/launcher.tar.gz" -C "$tmp" --no-same-owner
  if [ ! -x "$tmp/WarThunder/launcher" ]; then
    log "Downloaded archive has an unexpected layout; leaving the current install alone."
    return 1
  fi
  mkdir -p "$WT_DIR"
  cp -a "$tmp/WarThunder/." "$WT_DIR/"
  printf '%s\n' "$record" >"$HASH_FILE"
  printf '%s\n' "$version" >"$VERSION_FILE"
  rm -rf "$tmp"
  trap - EXIT
  log "Launcher ${version} installed."
}

# ensure_launcher FORCE
# Installs the launcher if missing, or updates it when Gaijin has a newer one.
# Offline with an existing install: keep going with what is there.
ensure_launcher() {
  local force="$1" have_launcher=0 url version current
  [ -x "$WT_DIR/launcher" ] && have_launcher=1

  if [ "$have_launcher" = 1 ] && [ "$force" = 0 ] && [ "$AUTO_UPDATE" = 0 ]; then
    return 0
  fi

  if ! url="$(latest_archive_url)" || [ -z "$url" ]; then
    if [ "$have_launcher" = 1 ]; then
      log "Could not reach Gaijin to check for a newer launcher; starting the installed one."
      return 0
    fi
    log "Could not reach Gaijin's launcher server. Check your connection and try again."
    exit 1
  fi

  version="$(version_from_url "$url")"
  current="$(installed_version)"

  if [ "$have_launcher" = 1 ] && [ "$force" = 0 ] && [ "$version" = "$current" ]; then
    return 0
  fi

  if [ "$have_launcher" = 0 ]; then
    confirm_eula
  else
    log "Gaijin publishes launcher ${version} (installed: ${current:-unknown}); updating."
  fi

  if ! install_launcher "$url" "$version"; then
    [ "$have_launcher" = 1 ] || exit 1
  fi
}

# install_icons: put the launcher's own icon (launcher.ico, from the verified
# archive) into the user's icon theme as "warthunder", for the menu entry
# wt-nix installs. Done at runtime, like the launcher itself, so nothing from
# Gaijin ends up in the Nix store. Redone only when launcher.ico changes.
install_icons() {
  local ico="$WT_DIR/launcher.ico" sum tmp line index size pngs installed=0
  [ -f "$ico" ] || return 0
  command -v icotool >/dev/null || return 0
  sum="$(sha256sum "$ico" | cut -d' ' -f1)"
  [ "$(cat "$ICON_STAMP_FILE" 2>/dev/null)" = "$sum" ] && return 0
  tmp="$(mktemp -d)"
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
    # (set -e is off under "install_icons || ...", so check every step.)
    if ! mkdir -p "$ICON_DIR/${size}x${size}/apps" \
      || ! cp "${pngs[0]}" "$ICON_DIR/${size}x${size}/apps/warthunder.png"; then
      rm -rf "$tmp"
      return 1
    fi
    installed=$((installed + 1))
  done < <(icotool --list "$ico" 2>/dev/null)
  rm -rf "$tmp"
  [ "$installed" -gt 0 ] || return 1
  # Lets icon caches that watch the theme directory notice the new files.
  touch "$ICON_DIR" 2>/dev/null || true
  printf '%s\n' "$sum" >"$ICON_STAMP_FILE"
}

main() {
  local force=0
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
      installed_version
      exit 0
      ;;
    --update-launcher)
      AUTO_UPDATE=1
      ensure_launcher 0
      exit 0
      ;;
    --reinstall-launcher)
      force=1
      shift
      ;;
    --)
      shift
      ;;
  esac

  ensure_launcher "$force"
  install_icons || log "Could not install the War Thunder menu icon; starting anyway."

  cd "$WT_DIR"
  exec ./launcher "$@"
}

# Run unless sourced (the test suite sources this file for its functions).
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
  main "$@"
fi

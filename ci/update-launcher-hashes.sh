#!/usr/bin/env bash
# Record the sha256 of Gaijin's current launcher archive.
#
# Usage: ci/update-launcher-hashes.sh [HASHES_FILE]
#
# - Version not listed yet: appends "VERSION SHA256" (exit 0). CI then opens a
#   pull request, so the next wt-nix build verifies that version for users.
# - Version listed with the same hash: nothing to do (exit 0).
# - Version listed with a DIFFERENT hash: Gaijin's servers are now serving
#   different bytes for a version we already saw. Fails loudly (exit 2) so a
#   human looks before anything changes.
set -euo pipefail

hashes="${1:-pkgs/warthunder/launcher-hashes.txt}"
url_re='^https://[a-z0-9-]+\.gaijinent\.com/wt_launcher_linux_([0-9]+(\.[0-9]+){1,3})\.tar\.gz$'
current='https://yupmaster.gaijinent.com/launcher/current.php?id=WarThunderLauncherLinux'

curl_safe() {
  curl --fail --silent --show-error \
    --proto '=https' --proto-redir '=https' --tlsv1.2 --max-redirs 3 "$@"
}

url="$(curl_safe --head --max-time 30 --write-out '%{redirect_url}' --output /dev/null "$current")"
[[ $url =~ $url_re ]] || {
  echo "Unexpected launcher URL: '$url'" >&2
  exit 1
}
version="${BASH_REMATCH[1]}"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl_safe --location --retry 3 --max-filesize $((256 * 1024 * 1024)) \
  --output "$tmp/launcher.tar.gz" "$url"
actual="$(sha256sum "$tmp/launcher.tar.gz" | cut -d' ' -f1)"

touch "$hashes"
known="$(awk -v v="$version" '$1 == v { print $2; exit }' "$hashes")"

if [ -z "$known" ]; then
  printf '%s %s\n' "$version" "$actual" >>"$hashes"
  echo "Added launcher $version: $actual"
elif [ "$known" = "$actual" ]; then
  echo "Launcher $version already recorded: $actual"
else
  echo "MISMATCH for launcher $version" >&2
  echo "  recorded: $known" >&2
  echo "  served:   $actual (from $url)" >&2
  exit 2
fi

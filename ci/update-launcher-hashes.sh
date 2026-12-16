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
#
# Uses the bootstrap's own URL allow-list, curl hardening and hash lookup, so
# CI and users accept exactly the same downloads.
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
hashes="${1:-$here/../pkgs/warthunder/launcher-hashes.txt}"
# shellcheck source=pkgs/warthunder/bootstrap.sh
source "$here/../pkgs/warthunder/bootstrap.sh"
KNOWN_HASHES_FILE="$hashes"

url="$(latest_archive_url)"
version="$(version_from_url "$url")"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl_safe --location --retry 3 --max-filesize "$MAX_ARCHIVE_BYTES" \
  --output "$tmp/launcher.tar.gz" "$url"
actual="$(sha256sum "$tmp/launcher.tar.gz" | cut -d' ' -f1)"

touch "$hashes"
known="$(known_hash "$version")"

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

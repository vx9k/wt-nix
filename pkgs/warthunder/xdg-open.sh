#!/usr/bin/env bash
# wt-nix: /usr/bin/xdg-open inside the FHS environment.
#
# The launcher and game open links (Web Login, news, store) by running
# /usr/bin/xdg-open. Plain xdg-open would start the browser inside the
# sandbox, which bubblewrap kills when the launcher exits. Hand URLs to the
# desktop portal instead, so the browser runs on the host like for Flatpak
# apps; fall back to xdg-utils when there is no portal, and for anything
# that isn't a URL.
#
# default.nix sets GDBUS and XDG_UTILS_OPEN (absolute paths) above this.
set -uo pipefail

case "${1:-}" in
  *://* | mailto:*)
    if [ "$#" -eq 1 ] && "${GDBUS:?}" call --session \
      --dest org.freedesktop.portal.Desktop \
      --object-path /org/freedesktop/portal/desktop \
      --method org.freedesktop.portal.OpenURI.OpenURI "" "$1" "{}" \
      >/dev/null 2>&1; then
      exit 0
    fi
    ;;
esac
exec "${XDG_UTILS_OPEN:?}" "$@"

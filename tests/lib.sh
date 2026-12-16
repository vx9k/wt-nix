#!/usr/bin/env bash
# Shared helpers for the offline test suites in tests/*-test.sh.
# Source it, write assertions, then call `finish` last.
set -euo pipefail

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck disable=SC2034 # used by the suites that source this file
pkg_dir="$repo/pkgs/warthunder"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

failures=0
pass() { printf 'ok   %s\n' "$1"; }
fail() {
  printf 'FAIL %s\n' "$1"
  failures=$((failures + 1))
}
# expect_ok NAME CMD...: CMD succeeds. expect_fail NAME CMD...: CMD fails.
expect_ok() { if "${@:2}" >/dev/null 2>&1; then pass "$1"; else fail "$1"; fi; }
expect_fail() { if "${@:2}" >/dev/null 2>&1; then fail "$1"; else pass "$1"; fi; }

finish() {
  echo
  if [ "$failures" -gt 0 ]; then
    echo "$failures test(s) failed"
    exit 1
  fi
  echo "all tests passed"
}

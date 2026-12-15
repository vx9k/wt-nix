#!/usr/bin/env bash
# Create or update the repository rulesets from the JSON files next to this
# script. Needs a public repository, or GitHub Pro for a private one.
# Usage: .github/rulesets/apply.sh [OWNER/REPO]
set -euo pipefail
repo="${1:-$(gh repo view --json nameWithOwner --jq .nameWithOwner)}"
dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
for file in "$dir"/*.json; do
  name="$(jq -r .name "$file")"
  id="$(gh api "repos/$repo/rulesets" --jq ".[] | select(.name == \"$name\") | .id")"
  if [ -n "$id" ]; then
    gh api -X PUT "repos/$repo/rulesets/$id" --input "$file" --jq '"updated: \(.name) (#\(.id))"'
  else
    gh api -X POST "repos/$repo/rulesets" --input "$file" --jq '"created: \(.name) (#\(.id))"'
  fi
done

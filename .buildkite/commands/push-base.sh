#!/usr/bin/env bash
set -euo pipefail

# Print the previous push tip only when the webhook describes this checkout.
# API and triggered recovery builds can supply a known-good ancestor instead.
head=$(git rev-parse HEAD)
case "${BUILDKITE_SOURCE:-}" in
  webhook)
    base=$(buildkite-agent meta-data get buildkite:webhook | jq -er --arg head "$head" '
      select(.ref == "refs/heads/trunk" and .after == $head and .forced == false)
      | .before | select(test("^[0-9a-f]{40}$"))
    ')
    message=$(git log -1 --format=%B "$base")
    if grep -qiE '\[(ci[ -]skip|skip[ -]ci)\]' <<< "$message"; then
      exit 1
    fi
    ;;
  api|trigger_job)
    [[ -n ${CI_CHANGED_FILES_BASE:-} ]]
    base=$(git rev-parse --quiet --verify --end-of-options "${CI_CHANGED_FILES_BASE}^{commit}")
    ;;
  *) exit 1 ;;
esac
[[ "$base" != "$head" ]]
git merge-base --is-ancestor "$base" "$head"
echo "$base"

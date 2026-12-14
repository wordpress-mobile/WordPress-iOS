#!/usr/bin/env bash
set -euo pipefail

# Only the default pipeline on trunk can use a push comparison.
[[ ${BUILDKITE_PULL_REQUEST:-} == false && ${BUILDKITE_BRANCH:-} == trunk ]]
[[ ${PIPELINE:-pipeline.yml} == pipeline.yml && -z ${BUILDKITE_TAG:-} ]]
[[ ${WORDPRESS_CI_FULL_BUILD:-} != 1 ]]

# Print the previous push tip only when the webhook describes this checkout.
# API and triggered recovery builds can supply a known-good ancestor instead.
head=$(git rev-parse HEAD)
case "${BUILDKITE_SOURCE:-}" in
  webhook)
    base=$(buildkite-agent meta-data get buildkite:webhook | jq -er --arg head "$head" --arg branch "$BUILDKITE_BRANCH" '
      select(.ref == "refs/heads/\($branch)" and .after == $head and .forced == false)
      | .before | select(test("^[0-9a-f]{40}$"))
    ')
    ;;
  api|trigger_job)
    [[ -n ${CI_CHANGED_FILES_BASE:-} ]]
    base=$(git rev-parse --quiet --verify --end-of-options "${CI_CHANGED_FILES_BASE}^{commit}")
    ;;
  *) exit 1 ;;
esac
[[ "$base" != "$head" ]]
git merge-base --is-ancestor "$base" "$head"

message=$(git log -1 --format=%B "$base")
if grep -qiE '\[(ci[ -]skip|skip[ -]ci)\]' <<< "$message"; then
  exit 1
fi

echo "$base"

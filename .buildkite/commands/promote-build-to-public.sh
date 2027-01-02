#!/bin/bash -eu

# Promotes the build chosen in the preceding block step to public beta. No build — just gems.

# `build_to_promote` must stay in sync with PromotionCandidates::META_DATA_KEY in
# fastlane/lanes/promotion_candidates.rb, which is the key the block-step select field writes.
BUILD_CODE="$(buildkite-agent meta-data get "build_to_promote" --default "")"

if [[ -z "${BUILD_CODE}" ]]; then
  echo "+++ :x: No build was selected to promote."
  exit 1
fi

echo "--- :rubygems: Setting up Gems"
install_gems

echo "--- :rocket: Promoting ${BUILD_CODE} to public beta"
bundle exec fastlane promote_build build_code:"${BUILD_CODE}"

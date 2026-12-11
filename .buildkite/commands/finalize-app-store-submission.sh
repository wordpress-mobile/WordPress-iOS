#!/bin/bash -eu

# Creates the draft GitHub release for the build the preceding step submitted to App Store
# review. The build code is the first argument; the Yes/No confirmation is read from Buildkite
# meta-data. No build, just gems.

BUILD_CODE="${1:-}"

# `app_store_ready_to_submit` must stay in sync with AppStoreSubmission::META_DATA_KEY in
# fastlane/lanes/app_store_submission.rb, which is the key the block-step field writes.
READY="$(buildkite-agent meta-data get "app_store_ready_to_submit" --default "no")"

if [[ "${READY}" != "yes" ]]; then
  echo "--- :no_entry_sign: Submission not confirmed (app_store_ready_to_submit=${READY}); skipping the GitHub release."
  exit 0
fi

if [[ -z "${BUILD_CODE}" ]]; then
  echo "+++ :x: No build code was provided."
  exit 1
fi

echo "--- :rubygems: Setting up Gems"
install_gems

echo "--- :package: Creating the draft GitHub release for ${BUILD_CODE}"
bundle exec fastlane finalize_app_store_submission build_code:"${BUILD_CODE}"

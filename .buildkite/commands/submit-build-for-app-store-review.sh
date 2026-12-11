#!/bin/bash -eu

# Submits the build chosen in the preceding block step to App Store review. Does nothing when
# the person chose not to submit this week. No build, just gems.

# `build_to_submit` and `dont_submit` must stay in sync with AppStoreSubmission::META_DATA_KEY
# and AppStoreSubmission::DECLINE_VALUE in fastlane/lanes/app_store_submission.rb.
BUILD_CODE="$(buildkite-agent meta-data get "build_to_submit" --default "")"

if [[ "${BUILD_CODE}" == "dont_submit" ]]; then
  echo "--- :no_entry_sign: Chose not to submit a build this week; skipping."
  exit 0
fi

if [[ -z "${BUILD_CODE}" ]]; then
  echo "+++ :x: No build was chosen to submit."
  exit 1
fi

echo "--- :rubygems: Setting up Gems"
install_gems

echo "--- :rocket: Submitting ${BUILD_CODE} to App Store review"
bundle exec fastlane submit_build_for_app_store_review build_code:"${BUILD_CODE}"

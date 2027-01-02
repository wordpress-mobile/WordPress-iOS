#!/bin/bash -eu

# Lists the public beta builds for App Store review, opens the block step to choose one, and
# posts the list to Slack. No build, just gems.

echo "--- :rubygems: Setting up Gems"
install_gems

echo "--- :apple: Gathering the builds and opening the block step"
bundle exec fastlane gather_app_store_candidates

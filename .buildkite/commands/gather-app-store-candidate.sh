#!/bin/bash -eu

# Offers the newest public beta build for App Store review, opens the confirmation block step,
# and posts the offer to Slack. No build, just gems.

echo "--- :rubygems: Setting up Gems"
install_gems

echo "--- :apple: Gathering the build and opening the block step"
bundle exec fastlane gather_app_store_candidate

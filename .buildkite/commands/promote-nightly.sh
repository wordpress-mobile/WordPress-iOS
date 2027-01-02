#!/bin/bash -eu

# Submits a build of a new version to Nightly Beta Testers if that version has no
# Beta App Review submission yet. No build — just gems.

echo "--- :rubygems: Setting up Gems"
install_gems

echo "--- :new_moon: Promoting new version build to nightly beta"
# The lane refuses to run anywhere but trunk.
bundle exec fastlane promote_nightly_build

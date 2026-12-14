#!/bin/bash -eu

# Usage: should-skip-job.sh [validation|build|swift-packages] [verified-push-base]
# Prints a skip reason, or false to run. Both exit 0; invalid arguments exit 15.
# Whole jobs use this output at pipeline upload; swift-packages selects part of a job.
# Webhook PRs and verified trunk push ranges can skip. WORDPRESS_CI_FULL_BUILD=1 forces a full run.

run_job() { echo false; exit 0; }

job="${1:-}"
case "$job" in
  validation|build|swift-packages) ;;
  *) echo "Unknown job type: $job" >&2; exit 15 ;;
esac

if [[ ${WORDPRESS_CI_FULL_BUILD:-} == 1 || -n ${BUILDKITE_TAG:-} || ${PIPELINE:-pipeline.yml} != pipeline.yml ]]; then
  run_job
fi
if [[ ${BUILDKITE_SOURCE:-} == webhook && ${BUILDKITE_PULL_REQUEST:-} =~ ^[0-9]+$ ]]; then
  changed_files=(pr_changed_files)
elif [[ -n ${2:-} ]]; then
  changed_files=(check_changed_files --base "$2")
else
  run_job
fi

# Documentation and release metadata are unrelated to all four jobs.
PATTERNS=(
  'README.md' 'CONTRIBUTING.md' 'CODE-OF-CONDUCT.md' 'SECURITY.md' 'AGENTS.md' 'CLAUDE.md'
  'docs/*' '.github/*.md' '.claude/skills/*.md' '.github/dependabot.yml' '.gitignore'
  'CODESTYLE.md' 'MIGRATIONS.md' 'RELEASE-NOTES.txt'
  'WordPress/Resources/AppStoreStrings.po' 'WordPress/Jetpack/Resources/AppStoreStrings.po'
)
# The builds, the unit tests, the string catalog check and the GlotPress lane run Fastlane
# through Bundler. Only its App Store metadata can be ignored.
PATTERNS+=('fastlane/appstoreres/*' 'fastlane/metadata/*' 'fastlane/jetpack_metadata/*' 'fastlane/reader_metadata/*')
if [[ "$job" == swift-packages ]]; then
  # `swift test` doesn't use Fastlane or its gems.
  PATTERNS+=('fastlane/*' 'Gemfile' 'Gemfile.lock')
fi
LOCALIZATION_PATTERNS=('*.strings' '*.stringsdict')
case "$job" in
  validation) PATTERNS+=("${LOCALIZATION_PATTERNS[@]}") ;;
  swift-packages)
    # App-only changes still need string-catalog coverage in the same job.
    PATTERNS+=("${LOCALIZATION_PATTERNS[@]}" 'WordPress/*' 'Tests/*' 'Sources/*')
    ;;
esac

"${changed_files[@]}" --all-match "${PATTERNS[@]}" >&2 || run_job

echo "No relevant files changed"

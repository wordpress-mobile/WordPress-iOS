# frozen_string_literal: true

require_relative 'app_store_submission'

# Finds the commit a submitted trunk build came from and any GitHub release already made for it, and renders the Slack
# messages for the draft GitHub release made after the App Store submission.
#
# Plain Ruby with no dependencies, so it can be unit-tested directly.
module GithubReleaseDraft
  module_function

  class Error < StandardError
  end

  SLACK_TITLE = ':package: *GitHub release*'
  PUBLISH_NOTE = 'Publish it after the app is released on the App Store.'

  # @param buildkite_build [Hash] The Buildkite build whose number is the last part of `build_code`.
  # @return [String] The SHA of the commit the build came from.
  # @raise [Error] Unless the build ran on `branch` and uploaded `build_code`. See AppStoreSubmission.uploaded_build_code?.
  def release_commit(buildkite_build, build_code:, marketing_version:, branch:)
    number = AppStoreSubmission.buildkite_build_number(build_code)
    unless AppStoreSubmission.uploaded_build_code?(buildkite_build, build_code: build_code, branch: branch)
      raise Error, "Buildkite build ##{number} did not upload build #{build_code} from #{branch}, so the commit it came from is unknown. " \
                   "#{by_hand(marketing_version)}"
    end

    commit = buildkite_build['commit'].to_s
    raise Error, "Buildkite build ##{number} has no commit. #{by_hand(marketing_version)}" if commit.empty?

    commit
  end

  def by_hand(marketing_version)
    "Create the GitHub release for #{marketing_version} by hand."
  end

  # @param releases [Array<Hash>] One `{ tag_name:, target_commitish:, html_url:, draft: }` per GitHub release, drafts
  #   included. A draft has no tag yet, so its `target_commitish` is the commit it was created for.
  # @return [Hash, nil] The release for this version, or else for this commit.
  def existing_release(releases, version:, commit:)
    releases.find { |release| release[:tag_name] == version } ||
      releases.find { |release| release[:target_commitish] == commit }
  end

  def created_message(version:, url:)
    "#{SLACK_TITLE}: created <#{url}|a draft release for #{version}>. #{PUBLISH_NOTE}"
  end

  def existing_message(release, version:)
    kind = release[:draft] ? 'A draft release' : 'A release'
    message = "#{SLACK_TITLE}: #{kind} for #{version} already exists: <#{release[:html_url]}|#{release[:tag_name]}>. Nothing was created."
    release[:draft] ? "#{message} #{PUBLISH_NOTE}" : message
  end

  def failure_message(build_code:, error:)
    ":x: *GitHub release* for build `#{build_code}` failed: #{error}"
  end
end

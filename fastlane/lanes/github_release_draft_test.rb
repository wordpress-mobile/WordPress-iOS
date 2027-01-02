# frozen_string_literal: true

# Pure-Ruby unit suite for GithubReleaseDraft. Run directly: `ruby fastlane/lanes/github_release_draft_test.rb`.
require 'minitest/autorun'
require_relative 'github_release_draft'

# Exercises the commit lookup, the re-run check and the messages of the draft GitHub release.
class GithubReleaseDraftTest < Minitest::Test
  G = GithubReleaseDraft

  BUILD_CODE = '27.8.0.33012'
  SHA = 'abc123'

  def buildkite_build(overrides = {})
    { 'number' => 33_012, 'branch' => 'trunk', 'commit' => SHA, 'meta_data' => { 'testflight_build_code_wordpress' => BUILD_CODE } }.merge(overrides)
  end

  def commit_for(build, build_code: BUILD_CODE)
    G.release_commit(build, build_code: build_code, marketing_version: '27.8', branch: 'trunk')
  end

  # release_commit

  def test_takes_the_commit_of_the_build_that_uploaded_the_build_code
    assert_equal SHA, commit_for(buildkite_build)
  end

  def test_refuses_a_build_code_from_the_old_release_branch_flow
    build = buildkite_build('number' => 1, 'meta_data' => {})
    error = assert_raises(G::Error) { commit_for(build, build_code: '27.6.0.1') }
    assert_equal(
      'Buildkite build #1 did not upload build 27.6.0.1 from trunk, so the commit it came from is unknown. ' \
      'Create the GitHub release for 27.8 by hand.',
      error.message
    )
  end

  def test_refuses_a_build_off_trunk
    assert_raises(G::Error) { commit_for(buildkite_build('branch' => 'release/27.8')) }
  end

  def test_refuses_a_build_without_a_commit
    error = assert_raises(G::Error) { commit_for(buildkite_build('commit' => nil)) }
    assert_equal 'Buildkite build #33012 has no commit. Create the GitHub release for 27.8 by hand.', error.message
  end

  # existing_release

  def release(tag_name, target_commitish, draft: false)
    { tag_name: tag_name, target_commitish: target_commitish, html_url: "https://github.com/r/releases/#{tag_name}", draft: draft }
  end

  def test_finds_a_release_for_the_version
    releases = [release('27.7', 'trunk'), release('27.8', 'trunk', draft: true)]
    assert_equal '27.8', G.existing_release(releases, version: '27.8', commit: SHA)[:tag_name]
  end

  def test_finds_a_release_for_the_commit
    releases = [release('27.7', 'trunk'), release('27.8-rc', SHA)]
    assert_equal '27.8-rc', G.existing_release(releases, version: '27.8', commit: SHA)[:tag_name]
  end

  def test_prefers_the_version_match
    releases = [release('other', SHA), release('27.8', 'trunk')]
    assert_equal '27.8', G.existing_release(releases, version: '27.8', commit: SHA)[:tag_name]
  end

  def test_no_existing_release
    assert_nil G.existing_release([release('27.7', 'trunk')], version: '27.8', commit: SHA)
    assert_nil G.existing_release([], version: '27.8', commit: SHA)
  end

  # Messages

  def test_created_message
    assert_equal(
      ':package: *GitHub release*: created <https://github.com/r/releases/tag/untagged-1|a draft release for 27.8>. ' \
      'Publish it after the app is released on the App Store.',
      G.created_message(version: '27.8', url: 'https://github.com/r/releases/tag/untagged-1')
    )
  end

  def test_existing_draft_message
    assert_equal(
      ':package: *GitHub release*: A draft release for 27.8 already exists: <https://github.com/r/releases/27.8|27.8>. ' \
      'Nothing was created. Publish it after the app is released on the App Store.',
      G.existing_message(release('27.8', SHA, draft: true), version: '27.8')
    )
  end

  def test_existing_published_message
    assert_equal(
      ':package: *GitHub release*: A release for 27.8 already exists: <https://github.com/r/releases/27.8|27.8>. Nothing was created.',
      G.existing_message(release('27.8', SHA), version: '27.8')
    )
  end

  def test_failure_message
    assert_equal ':x: *GitHub release* for build `27.8.0.33012` failed: Boom', G.failure_message(build_code: BUILD_CODE, error: 'Boom')
  end
end

# frozen_string_literal: true

# Pure-Ruby unit suite for PromotionCandidates. Run directly: `ruby fastlane/lanes/promotion_candidates_test.rb`.
require 'minitest/autorun'
require 'yaml'
require_relative 'promotion_candidates'

# Exercises how the weekly public beta candidates are chosen and rendered.
class PromotionCandidatesTest < Minitest::Test # rubocop:disable Metrics/ClassLength -- one suite for the whole module
  P = PromotionCandidates

  PreReleaseVersion = Struct.new(:version)
  Build = Struct.new(:version, :uploaded_date, :pre_release_version)

  NOW = Time.utc(2026, 12, 11, 12, 0, 0)

  def build(code, marketing_version, uploaded_date)
    Build.new(code, uploaded_date, marketing_version && PreReleaseVersion.new(marketing_version))
  end

  def hours_ago(hours)
    (NOW - (hours * 3600)).iso8601
  end

  # candidate_builds

  def test_keeps_only_the_highest_marketing_version
    builds = [
      build('27.7.0.300', '27.7', hours_ago(1)),
      build('27.6.0.200', '27.6', hours_ago(2)),
      build('27.7.0.100', '27.7', hours_ago(3))
    ]
    assert_equal ['27.7.0.300', '27.7.0.100'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_compares_marketing_versions_numerically
    builds = [build('27.9.0.1', '27.9', hours_ago(1)), build('27.10.0.2', '27.10', hours_ago(2))]
    assert_equal ['27.10.0.2'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_treats_a_trailing_zero_as_the_same_version
    builds = [build('27.0.0.2', '27.0.0', hours_ago(1)), build('27.0.0.1', '27.0', hours_ago(2))]
    assert_equal ['27.0.0.2', '27.0.0.1'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_sorts_newest_first
    builds = [
      build('27.7.0.1', '27.7', hours_ago(5)),
      build('27.7.0.3', '27.7', hours_ago(1)),
      build('27.7.0.2', '27.7', hours_ago(3))
    ]
    assert_equal ['27.7.0.3', '27.7.0.2', '27.7.0.1'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_keeps_old_builds
    builds = [build('27.7.0.1', '27.7', hours_ago(24 * 60))]
    assert_equal ['27.7.0.1'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_puts_builds_without_a_readable_date_last
    builds = [build('27.7.0.1', '27.7', nil), build('27.7.0.2', '27.7', hours_ago(1))]
    assert_equal ['27.7.0.2', '27.7.0.1'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_applies_the_limit
    builds = (1..20).map { |number| build("27.7.0.#{number}", '27.7', hours_ago(number)) }
    chosen = P.candidate_builds(builds, limit: 12)
    assert_equal 12, chosen.count
    assert_equal '27.7.0.1', chosen.first.version
    assert_equal '27.7.0.12', chosen.last.version
  end

  def test_leaves_out_builds_without_a_marketing_version
    builds = [build('27.7.0.1', nil, hours_ago(1)), build('27.7.0.2', ' ', hours_ago(1)), build('27.6.0.3', '27.6', hours_ago(2))]
    assert_equal ['27.6.0.3'], P.candidate_builds(builds, limit: 12).map(&:version)
  end

  def test_no_builds_gives_no_candidates
    assert_empty P.candidate_builds([], limit: 12)
    assert_empty P.candidate_builds([build('27.7.0.1', nil, hours_ago(1))], limit: 12)
  end

  def test_non_numeric_marketing_version_raises
    assert_raises(ArgumentError) { P.candidate_builds([build('27.7.0.1', 'beta', hours_ago(1))], limit: 12) }
  end

  # candidate

  def test_candidate_adds_commit_pr_and_ci_state_from_the_matching_buildkite_build
    index = { '33012' => { 'number' => 33_012, 'state' => 'failed', 'message' => "Fix a crash (#26500)\n\nDetails" } }
    candidate = P.candidate(build('27.7.0.33012', '27.7', hours_ago(3)), buildkite_builds_by_number: index, now: NOW)

    assert_equal(
      { build_code: '27.7.0.33012', subject: 'Fix a crash (#26500)', pr: '26500', age: '3h ago', ci_state: 'failed' },
      candidate
    )
  end

  def test_candidate_without_a_matching_buildkite_build
    index = { '33012' => { 'state' => 'passed', 'message' => 'Other' } }
    candidate = P.candidate(build('27.6.0.1', '27.6', hours_ago(50)), buildkite_builds_by_number: index, now: NOW)

    assert_equal({ build_code: '27.6.0.1', subject: '', pr: nil, age: '2d ago', ci_state: nil }, candidate)
  end

  # CI result

  def test_ci_result_text
    assert_equal 'CI passed', P.ci_result_text('passed')
    assert_equal 'CI failed', P.ci_result_text('failed')
    assert_equal 'CI running', P.ci_result_text('running')
    assert_equal 'CI canceled', P.ci_result_text('canceled')
    assert_equal 'CI not_run', P.ci_result_text('not_run')
    assert_equal 'CI result unknown', P.ci_result_text(nil)
    assert_equal 'CI result unknown', P.ci_result_text('')
  end

  def test_ci_result_emoji
    assert_equal ':white_check_mark:', P.ci_result_emoji('passed')
    assert_equal ':x:', P.ci_result_emoji('failed')
    assert_equal ':hourglass_flowing_sand:', P.ci_result_emoji('running')
    assert_equal ':no_entry_sign:', P.ci_result_emoji('canceled')
    assert_equal ':grey_question:', P.ci_result_emoji('not_run')
    assert_equal ':grey_question:', P.ci_result_emoji(nil)
  end

  # Rendering

  def passed_candidate
    { build_code: '27.7.0.33012', subject: 'Fix a crash', pr: '26500', age: '3h ago', ci_state: 'passed' }
  end

  def unknown_candidate
    { build_code: '27.7.0.33010', subject: '', pr: nil, age: '1d ago', ci_state: nil }
  end

  def test_candidate_label
    assert_equal '27.7.0.33012 · CI passed · 3h ago · Fix a crash (#26500)', P.candidate_label(passed_candidate)
    assert_equal '27.7.0.33010 · CI result unknown · 1d ago', P.candidate_label(unknown_candidate)
  end

  def test_candidate_label_truncates_the_subject
    label = P.candidate_label(passed_candidate.merge(subject: 'a' * 80, pr: nil, ci_state: 'failed'))
    assert_equal "27.7.0.33012 · CI failed · 3h ago · #{'a' * 60}…", label
  end

  def test_slack_candidate_line
    assert_equal(
      '• :white_check_mark: `27.7.0.33012` · CI passed · _3h ago_ · Fix a crash (<https://github.com/org/repo/pull/26500|#26500>)',
      P.slack_candidate_line(passed_candidate, github_repo: 'org/repo')
    )
    assert_equal(
      '• :grey_question: `27.7.0.33010` · CI result unknown · _1d ago_',
      P.slack_candidate_line(unknown_candidate, github_repo: 'org/repo')
    )
  end

  def test_slack_candidate_line_escapes_the_subject
    line = P.slack_candidate_line(passed_candidate.merge(subject: 'A <b> & c', pr: nil, ci_state: 'failed'), github_repo: 'org/repo')
    assert_equal '• :x: `27.7.0.33012` · CI failed · _3h ago_ · A &lt;b&gt; &amp; c', line
  end

  # Block step

  def promotion_steps_from_yaml(candidates)
    YAML.safe_load(P.promotion_steps_yaml(candidates)).fetch('steps')
  end

  def test_promotion_steps_yaml_block_step
    block, = promotion_steps_from_yaml([passed_candidate, unknown_candidate.merge(ci_state: 'failed')])
    assert_equal ':testflight: Promote to public beta', block['block']
    assert_equal 'promote_to_public_beta_block', block['key']
    assert_equal 'running', block['blocked_state']
  end

  def test_promotion_steps_yaml_select_field
    block, = promotion_steps_from_yaml([passed_candidate, unknown_candidate.merge(ci_state: 'failed')])
    field = block.fetch('fields').first
    assert_equal 'build_to_promote', field['key']
    assert field['required']
    refute field.key?('default')
    assert_equal(
      [
        { 'label' => '27.7.0.33012 · CI passed · 3h ago · Fix a crash (#26500)', 'value' => '27.7.0.33012' },
        { 'label' => '27.7.0.33010 · CI failed · 1d ago', 'value' => '27.7.0.33010' }
      ],
      field['options']
    )
  end

  def test_promotion_steps_yaml_promote_step
    steps = promotion_steps_from_yaml([passed_candidate])
    assert_equal 2, steps.count

    promote = steps.last
    assert_equal ':rocket: Promote selected build to public beta', promote['label']
    assert_equal '.buildkite/commands/promote-build-to-public.sh', promote['command']
    assert_equal ['$CI_TOOLKIT_PLUGIN'], promote['plugins']
    assert_equal({ 'queue' => 'mac' }, promote['agents'])
  end

  def test_promotion_steps_yaml_keeps_each_label_on_one_line
    yaml = P.promotion_steps_yaml([passed_candidate.merge(subject: 'word ' * 20)])
    assert(yaml.lines.any? { |line| line.include?('label: 27.7.0.33012 · CI passed') && line.include?('…') })
  end

  # Helpers

  def test_pull_request_number_uses_the_last_reference_on_the_subject_line
    assert_equal '200', P.pull_request_number_from_message(%(Revert "Fix (#100)" (#200)\n\nBody (#300)))
    assert_nil P.pull_request_number_from_message('No PR here')
  end

  def test_sanitize_subject_neutralizes_dollar_and_backtick
    assert_equal "Don't use HOME code", P.sanitize_subject("Don't  use $HOME `code`")
  end

  def test_relative_age
    assert_equal 'just now', P.relative_age(hours_ago(0), now: NOW)
    assert_equal '5m ago', P.relative_age((NOW - 300).iso8601, now: NOW)
    assert_equal '47h ago', P.relative_age(hours_ago(47), now: NOW)
    assert_equal '2d ago', P.relative_age(hours_ago(48), now: NOW)
    assert_nil P.relative_age(nil, now: NOW)
  end
end

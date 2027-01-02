# frozen_string_literal: true

# Pure-Ruby unit suite for PromotionCandidates. Run directly: `ruby fastlane/lanes/promotion_candidates_test.rb`.
require 'minitest/autorun'
require 'yaml'
require_relative 'promotion_candidates'

# Exercises how the weekly public beta candidates are chosen and rendered.
class PromotionCandidatesTest < Minitest::Test # rubocop:disable Metrics/ClassLength -- one suite for the whole module
  P = PromotionCandidates

  PreReleaseVersion = Struct.new(:version)
  BetaAppReviewSubmission = Struct.new(:beta_review_state)
  Build = Struct.new(:version, :uploaded_date, :pre_release_version, :beta_app_review_submission)

  NOW = Time.utc(2026, 12, 11, 12, 0, 0)

  def build(code, marketing_version, uploaded_date, beta_review_state: nil)
    Build.new(
      code,
      uploaded_date,
      marketing_version && PreReleaseVersion.new(marketing_version),
      beta_review_state && BetaAppReviewSubmission.new(beta_review_state)
    )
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
    candidate = P.candidate(build('27.7.0.33012', '27.7', hours_ago(3)), buildkite_builds_by_number: index)

    assert_equal(
      { build_code: '27.7.0.33012', subject: 'Fix a crash (#26500)', ci_state: 'failed' },
      candidate
    )
  end

  def test_candidate_without_a_matching_buildkite_build
    index = { '33012' => { 'state' => 'passed', 'message' => 'Other' } }
    candidate = P.candidate(build('27.6.0.1', '27.6', hours_ago(50)), buildkite_builds_by_number: index)

    assert_equal({ build_code: '27.6.0.1', subject: '', ci_state: nil }, candidate)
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
    { build_code: '27.7.0.33012', subject: 'Fix a crash (#26500)', ci_state: 'passed' }
  end

  def unknown_candidate
    { build_code: '27.7.0.33010', subject: '', ci_state: nil }
  end

  def test_candidate_label
    assert_equal '27.7.0.33012 · CI passed · Fix a crash (#26500)', P.candidate_label(passed_candidate)
    assert_equal '27.7.0.33010 · CI result unknown', P.candidate_label(unknown_candidate)
  end

  def test_candidate_label_truncates_the_subject
    label = P.candidate_label(passed_candidate.merge(subject: 'a' * 120, ci_state: 'failed'))
    assert_equal "27.7.0.33012 · CI failed · #{'a' * 100}…", label
  end

  def test_slack_candidate_line
    assert_equal(
      '• :white_check_mark: `27.7.0.33012` · CI passed · Fix a crash (#26500)',
      P.slack_candidate_line(passed_candidate)
    )
    assert_equal(
      '• :grey_question: `27.7.0.33010` · CI result unknown',
      P.slack_candidate_line(unknown_candidate)
    )
  end

  def test_slack_candidate_line_escapes_the_subject
    line = P.slack_candidate_line(passed_candidate.merge(subject: 'A <b> & c', ci_state: 'failed'))
    assert_equal '• :x: `27.7.0.33012` · CI failed · A &lt;b&gt; &amp; c', line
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
        { 'label' => '27.7.0.33012 · CI passed · Fix a crash (#26500)', 'value' => '27.7.0.33012' },
        { 'label' => '27.7.0.33010 · CI failed', 'value' => '27.7.0.33010' }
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
    yaml = P.promotion_steps_yaml([passed_candidate.merge(subject: 'word ' * 30)])
    assert(yaml.lines.any? { |line| line.include?('label: 27.7.0.33012 · CI passed') && line.include?('…') })
  end

  # Public beta pick

  def block_job(unblocked_at:, name: 'Jane Doe')
    {
      'type' => 'manual',
      'step_key' => 'promote_to_public_beta_block',
      'state' => unblocked_at ? 'unblocked' : 'blocked',
      'unblocked_at' => unblocked_at,
      'unblocked_by' => name && { 'name' => name, 'email' => 'jane@example.com' }
    }
  end

  def promote_job(state)
    { 'type' => 'script', 'name' => ':rocket: Promote selected build to public beta', 'step_key' => nil, 'state' => state }
  end

  def wednesday_build(number, build_code:, unblocked_at:, name: 'Jane Doe', promote_state: 'passed')
    jobs = [{ 'type' => 'script', 'name' => ':testflight: Gather builds to promote', 'state' => 'passed' }, block_job(unblocked_at: unblocked_at, name: name)]
    jobs << promote_job(promote_state) if promote_state
    {
      'number' => number,
      'web_url' => "https://buildkite.com/org/pipeline/builds/#{number}",
      'created_at' => '2026-12-07T00:00:00.000Z',
      'meta_data' => { 'build_to_promote' => build_code },
      'jobs' => jobs
    }
  end

  def test_public_beta_pick
    builds = [wednesday_build(40_001, build_code: '27.8.0.33012', unblocked_at: '2026-12-09T01:41:12.788Z')]
    assert_equal(
      {
        name: 'Jane Doe',
        picked_at: Time.utc(2026, 12, 9, 1, 41, 12.788r),
        url: 'https://buildkite.com/org/pipeline/builds/40001',
        promotion_state: 'passed'
      },
      P.public_beta_pick(builds, build_code: '27.8.0.33012')
    )
  end

  def test_public_beta_pick_takes_the_latest_unblock
    builds = [
      wednesday_build(40_001, build_code: '27.8.0.33012', unblocked_at: '2026-12-02T10:00:00Z', name: 'Early'),
      wednesday_build(40_003, build_code: '27.8.0.33012', unblocked_at: '2026-12-09T10:00:00Z', name: 'Late', promote_state: 'failed'),
      wednesday_build(40_002, build_code: '27.8.0.33012', unblocked_at: '2026-12-05T10:00:00Z', name: 'Middle')
    ]
    pick = P.public_beta_pick(builds, build_code: '27.8.0.33012')
    assert_equal 'Late', pick[:name]
    assert_equal 'failed', pick[:promotion_state]
  end

  def test_public_beta_pick_needs_the_same_build_code
    builds = [wednesday_build(40_001, build_code: '27.8.0.33013', unblocked_at: '2026-12-09T10:00:00Z')]
    assert_nil P.public_beta_pick(builds, build_code: '27.8.0.33012')
  end

  def test_public_beta_pick_needs_an_unblocked_block_step
    waiting = wednesday_build(40_001, build_code: '27.8.0.33012', unblocked_at: nil, promote_state: nil)
    no_jobs = wednesday_build(40_002, build_code: '27.8.0.33012', unblocked_at: '2026-12-09T10:00:00Z').merge('jobs' => nil)
    assert_nil P.public_beta_pick([waiting, no_jobs], build_code: '27.8.0.33012')
    assert_nil P.public_beta_pick([], build_code: '27.8.0.33012')
  end

  def test_public_beta_pick_without_a_name_or_a_promote_step
    builds = [wednesday_build(40_001, build_code: '27.8.0.33012', unblocked_at: '2026-12-09T10:00:00Z', name: nil, promote_state: nil)]
    pick = P.public_beta_pick(builds, build_code: '27.8.0.33012')
    assert_nil pick[:name]
    assert_nil pick[:promotion_state]
    assert_equal Time.utc(2026, 12, 9, 10), pick[:picked_at]
  end

  # Helpers

  def test_sanitize_subject_neutralizes_dollar_and_backtick
    assert_equal "Don't use HOME code", P.sanitize_subject("Don't  use $HOME `code`")
  end

  # Nightly warm-up

  def test_nightly_warmup_build_prefers_newest_passed_build_of_highest_version
    builds = [
      build('27.7.0.303', '27.7', hours_ago(1)),
      build('27.7.0.302', '27.7', hours_ago(2)),
      build('27.7.0.301', '27.7', hours_ago(3)),
      build('27.6.0.400', '27.6', hours_ago(0.5))
    ]
    index = {
      '303' => { 'state' => 'failed' },
      '302' => { 'state' => 'passed' },
      '301' => { 'state' => 'passed' },
      '400' => { 'state' => 'passed' }
    }

    assert_equal '27.7.0.302', P.nightly_warmup_build(builds, buildkite_builds_by_number: index).version
  end

  def test_nightly_warmup_build_falls_back_to_newest_when_none_passed
    builds = [
      build('27.7.0.302', '27.7', hours_ago(1)),
      build('27.7.0.301', '27.7', hours_ago(2))
    ]
    index = { '302' => { 'state' => 'failed' }, '301' => { 'state' => 'running' } }

    assert_equal '27.7.0.302', P.nightly_warmup_build(builds, buildkite_builds_by_number: index).version
    assert_equal '27.7.0.302', P.nightly_warmup_build(builds).version
  end

  def test_nightly_warmup_build_returns_nil_when_no_versioned_builds
    assert_nil P.nightly_warmup_build([])
    assert_nil P.nightly_warmup_build([build('27.7.0.1', nil, hours_ago(1))])
  end

  # Beta review checks

  def test_beta_review_covered_detects_in_review_and_approved_builds
    assert P.beta_review_covered?([build('27.7.0.1', '27.7', hours_ago(1), beta_review_state: 'WAITING_FOR_REVIEW')])
    assert P.beta_review_covered?([build('27.7.0.1', '27.7', hours_ago(1), beta_review_state: 'IN_REVIEW')])
    assert P.beta_review_covered?([build('27.7.0.1', '27.7', hours_ago(1), beta_review_state: 'APPROVED')])
  end

  def test_beta_review_covered_is_false_when_empty_unsubmitted_or_rejected
    refute P.beta_review_covered?([])
    refute P.beta_review_covered?([build('27.7.0.1', '27.7', hours_ago(1))])
    refute P.beta_review_covered?([build('27.7.0.1', '27.7', hours_ago(1), beta_review_state: 'REJECTED')])
  end

  def test_competing_in_review_builds_excludes_the_target_build_and_non_active_states
    builds = [
      build('27.7.0.300', '27.7', hours_ago(4), beta_review_state: 'WAITING_FOR_REVIEW'),
      build('27.7.0.301', '27.7', hours_ago(3), beta_review_state: 'IN_REVIEW'),
      build('27.7.0.302', '27.7', hours_ago(2), beta_review_state: 'WAITING_FOR_REVIEW'),
      build('27.7.0.299', '27.7', hours_ago(5), beta_review_state: 'APPROVED'),
      build('27.7.0.298', '27.7', hours_ago(6), beta_review_state: 'REJECTED'),
      build('27.7.0.297', '27.7', hours_ago(7))
    ]

    competing = P.competing_in_review_builds(builds, build_code: '27.7.0.302')
    assert_equal %w[27.7.0.300 27.7.0.301], competing.map(&:version)
  end
end

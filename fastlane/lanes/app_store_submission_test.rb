# frozen_string_literal: true

# Pure-Ruby unit suite for AppStoreSubmission. Run directly: `ruby fastlane/lanes/app_store_submission_test.rb`.
require 'minitest/autorun'
require 'yaml'
require_relative 'app_store_submission'

# Exercises the weekly App Store submission's decisions, messages and steps.
class AppStoreSubmissionTest < Minitest::Test # rubocop:disable Metrics/ClassLength -- one suite for the whole module
  S = AppStoreSubmission

  BUILD_CODE = '27.8.0.33012'

  def version(name, state, build_code = nil)
    { version: name, state: state, build_code: build_code }
  end

  def live_release
    version('27.7', 'READY_FOR_DISTRIBUTION', '27.7.0.32000')
  end

  PICK = {
    name: 'Jane Doe',
    picked_at: Time.utc(2026, 12, 9, 1, 41, 12),
    url: 'https://buildkite.com/org/pipeline/builds/40001',
    promotion_state: 'passed'
  }.freeze

  def candidate(overrides = {})
    {
      build_code: BUILD_CODE,
      marketing_version: '27.8',
      subject: 'Fix a crash (#26500)',
      ci_state: 'passed',
      beta_states: { 'WordPress' => 'BETA_APPROVED', 'Jetpack' => 'IN_BETA_REVIEW' },
      pick: PICK
    }.merge(overrides)
  end

  def app(name, versions)
    { name: name, versions: versions }
  end

  def editable_apps
    [app('WordPress', [live_release]), app('Jetpack', [live_release])]
  end

  def nothing(candidates, apps)
    S.nothing_to_release(candidates: candidates, apps: apps, beta_groups: ['Public Beta Testers'])
  end

  def reason(candidates, apps)
    nothing(candidates, apps)&.fetch(:reason)
  end

  # Build codes and Buildkite builds

  def test_valid_build_code
    assert S.valid_build_code?(BUILD_CODE)
    refute S.valid_build_code?('27.8.0')
    refute S.valid_build_code?('27.8.0.1; rm -rf /')
    refute S.valid_build_code?(nil)
  end

  def test_buildkite_build_number_is_the_last_part
    assert_equal '33012', S.buildkite_build_number(BUILD_CODE)
  end

  def test_uploaded_build_code_needs_the_branch_and_the_meta_data
    build = { 'branch' => 'trunk', 'meta_data' => { 'testflight_build_code_jetpack' => BUILD_CODE } }
    assert S.uploaded_build_code?(build, build_code: BUILD_CODE, branch: 'trunk')
    refute S.uploaded_build_code?(build.merge('branch' => 'release/27.8'), build_code: BUILD_CODE, branch: 'trunk')
    refute S.uploaded_build_code?(build, build_code: '27.8.0.1', branch: 'trunk')
    refute S.uploaded_build_code?(build.merge('meta_data' => nil), build_code: BUILD_CODE, branch: 'trunk')
    refute S.uploaded_build_code?(nil, build_code: BUILD_CODE, branch: 'trunk')
  end

  # Versions

  def test_live_and_current_versions
    versions = [live_release, version('27.8', 'PREPARE_FOR_SUBMISSION'), version('27.9', 'PREPARE_FOR_SUBMISSION')]
    assert_equal '27.7', S.live_version(versions)
    assert_equal '27.9', S.current_version(versions)[:version]
  end

  def test_no_live_or_current_version
    assert_nil S.live_version([])
    assert_nil S.current_version([live_release])
  end

  def test_unknown_versions
    assert_equal S::UNKNOWN, S.live_version(S::UNKNOWN)
    assert_equal S::UNKNOWN, S.current_version(S::UNKNOWN)
  end

  def test_versions_compare_numerically
    versions = [version('27.9', 'READY_FOR_DISTRIBUTION'), version('27.10', 'PROCESSING_FOR_DISTRIBUTION')]
    assert_equal '27.10', S.live_version(versions)
    assert_equal '27.0', S.version_named([version('27.0', 'PREPARE_FOR_SUBMISSION')], '27.0.0')[:version]
  end

  def test_submitted_states
    assert S.submitted?(version('27.8', 'WAITING_FOR_REVIEW'))
    assert S.submitted?(version('27.8', 'PENDING_DEVELOPER_RELEASE'))
    assert S.submitted?(version('27.8', 'READY_FOR_DISTRIBUTION'))
  end

  def test_unsent_editable_and_rejected_states_are_not_submitted
    refute S.submitted?(version('27.8', 'READY_FOR_REVIEW'))
    refute S.submitted?(version('27.8', 'PREPARE_FOR_SUBMISSION'))
    refute S.submitted?(version('27.8', 'REJECTED'))
  end

  def test_an_unknown_state_is_not_submitted
    refute S.submitted?(version('27.8', 'SOME_NEW_STATE'))
    assert_equal({ action: :submit }, plan([live_release, version('27.8', 'SOME_NEW_STATE', BUILD_CODE)]))
  end

  # Candidate builds

  PreReleaseVersion = Struct.new(:version)
  Build = Struct.new(:version, :uploaded_date, :pre_release_version)

  def build(code, marketing_version, uploaded_date)
    Build.new(code, uploaded_date, marketing_version && PreReleaseVersion.new(marketing_version))
  end

  def codes(builds, live_version:, limit: 12)
    S.candidate_builds(builds, live_version: live_version, limit: limit).map(&:version)
  end

  def test_candidate_builds_are_newer_than_the_live_version_newest_first
    builds = [
      build('27.8.0.2', '27.8', '2026-12-09T10:00:00Z'),
      build('27.7.0.1', '27.7', '2026-12-10T10:00:00Z'),
      build('27.10.0.4', '27.10', '2026-12-08T10:00:00Z'),
      build('27.8.0.3', '27.8', '2026-12-11T10:00:00Z')
    ]
    assert_equal ['27.8.0.3', '27.8.0.2', '27.10.0.4'], codes(builds, live_version: '27.7')
    assert_equal ['27.10.0.4'], codes(builds, live_version: '27.9')
  end

  def test_candidate_builds_keep_every_version_when_the_live_version_is_not_known
    builds = [build('27.7.0.1', '27.7', '2026-12-10T10:00:00Z'), build('27.6.0.1', '27.6', '2026-12-11T10:00:00Z')]
    assert_equal ['27.6.0.1', '27.7.0.1'], codes(builds, live_version: S::UNKNOWN)
    assert_equal ['27.6.0.1', '27.7.0.1'], codes(builds, live_version: nil)
  end

  def test_candidate_builds_leave_out_builds_without_a_marketing_version_and_apply_the_limit
    builds = [build('27.8.0.1', nil, '2026-12-10T10:00:00Z')] + (1..3).map { |day| build("27.8.0.#{day + 1}", '27.8', "2026-12-0#{day}T10:00:00Z") }
    assert_equal ['27.8.0.4', '27.8.0.3'], codes(builds, live_version: '27.7', limit: 2)
  end

  def test_reference_live_version_is_the_wordpress_one
    apps = [app('Jetpack', [version('27.9', 'READY_FOR_DISTRIBUTION')]), app('WordPress', [live_release])]
    assert_equal '27.7', S.reference_live_version(apps)
    assert_equal S::UNKNOWN, S.reference_live_version([app('WordPress', S::UNKNOWN)])
    assert_equal S::UNKNOWN, S.reference_live_version([])
  end

  # Nothing to release

  def test_no_candidates
    assert_equal(
      { reason: 'No processed build in the WordPress public beta group (Public Beta Testers) is newer than WordPress 27.7, the version live on the App Store.', needs_person: false },
      nothing([], editable_apps)
    )
    assert_equal(
      { reason: 'No processed build is in the WordPress public beta group (Public Beta Testers).', needs_person: false },
      nothing([], [app('WordPress', S::UNKNOWN)])
    )
  end

  def test_a_build_already_submitted_by_every_app
    other = candidate(build_code: '27.8.0.33020')
    apps = [
      app('WordPress', [live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)]),
      app('Jetpack', [live_release, version('27.8', 'PENDING_DEVELOPER_RELEASE', BUILD_CODE)])
    ]
    assert_equal(
      {
        reason: 'Public beta build `27.8.0.33012` (27.8) is already submitted: ' \
                'WordPress 27.8 is waiting for review, Jetpack 27.8 is pending developer release.',
        needs_person: false
      },
      nothing([other, candidate], apps)
    )
  end

  def test_no_build_to_submit_needs_a_person
    apps = [
      app('WordPress', [live_release, version('27.8', 'WAITING_FOR_REVIEW', '27.8.0.100')]),
      app('Jetpack', [live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)])
    ]
    candidates = [candidate(build_code: '27.8.0.33020'), candidate(build_code: '27.8.0.33015'), candidate]
    assert_equal(
      {
        reason: "No listed build can be submitted, and a person needs to act in App Store Connect.\n" \
                '• `27.8.0.33020`, `27.8.0.33015`: ' \
                'WordPress: App Store version 27.8 is waiting for review with build `27.8.0.100`, so this build cannot be attached to it. ' \
                "Jetpack: App Store version 27.8 is waiting for review with build `27.8.0.33012`, so this build cannot be attached to it.\n" \
                '• `27.8.0.33012`: ' \
                'WordPress: App Store version 27.8 is waiting for review with build `27.8.0.100`, so this build cannot be attached to it. ' \
                'Jetpack: already submitted: App Store version 27.8 is waiting for review with this build.',
        needs_person: true
      },
      nothing(candidates, apps)
    )
  end

  def test_unsent_version_with_this_build_is_not_reported_as_submitted
    unsent = [live_release, version('27.8', 'READY_FOR_REVIEW', BUILD_CODE)]
    result = nothing([candidate], [app('WordPress', unsent), app('Jetpack', unsent)])
    assert result[:needs_person]
    refute_includes result[:reason], 'is already submitted'
    assert_includes result[:reason], 'WordPress: App Store version 27.8 is ready for review'
  end

  def test_one_app_submittable_and_one_failing_is_offered
    apps = [
      app('WordPress', [live_release, version('27.8', 'REJECTED', '27.8.0.1')]),
      app('Jetpack', [live_release, version('27.8', 'PREPARE_FOR_SUBMISSION')])
    ]
    assert_nil nothing([candidate], apps)
  end

  def test_one_app_submitted_is_still_offered
    apps = [
      app('WordPress', [live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)]),
      app('Jetpack', [live_release, version('27.8', 'PREPARE_FOR_SUBMISSION', BUILD_CODE)])
    ]
    assert_nil reason([candidate], apps)
  end

  def test_one_submittable_build_offers_the_list
    apps = [app('WordPress', [live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)]), app('Jetpack', [live_release])]
    assert_nil reason([candidate(build_code: '27.8.0.33020'), candidate], apps)
  end

  def test_unknown_facts_never_withhold_the_list
    assert_nil reason([candidate], [app('WordPress', S::UNKNOWN), app('Jetpack', S::UNKNOWN)])
    assert_nil reason([candidate], [app('WordPress', [version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)]), app('Jetpack', S::UNKNOWN)])
  end

  # Submission plan

  def plan(versions)
    S.submission_plan(versions, build_code: BUILD_CODE, marketing_version: '27.8')
  end

  def test_plan_submits_into_an_editable_version
    assert_equal({ action: :submit }, plan([live_release]))
    assert_equal({ action: :submit }, plan([live_release, version('27.8', 'PREPARE_FOR_SUBMISSION', '27.8.0.1')]))
    assert_equal({ action: :submit }, plan([live_release, version('27.8', 'DEVELOPER_REJECTED', BUILD_CODE)]))
    assert_equal({ action: :submit }, plan([live_release, version('27.7.1', 'PREPARE_FOR_SUBMISSION')]))
  end

  def test_plan_skips_a_build_already_submitted
    assert_equal(
      { action: :skip, reason: 'already submitted: App Store version 27.8 is waiting for review with this build' },
      plan([live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)])
    )
    assert_equal :skip, plan([version('27.8', 'READY_FOR_DISTRIBUTION', BUILD_CODE)])[:action]
  end

  def test_plan_fails_when_the_version_was_submitted_with_another_build
    assert_equal(
      {
        action: :fail,
        reason: 'App Store version 27.8 is in review with build `27.8.0.1`, so this build cannot be attached to it'
      },
      plan([live_release, version('27.8', 'IN_REVIEW', '27.8.0.1')])
    )
  end

  def test_plan_fails_for_an_unsent_version_even_with_this_build
    expected = {
      action: :fail,
      reason: 'App Store version 27.8 is ready for review: it was added to a review submission that was not sent. ' \
              'Submit it or remove it from the submission in App Store Connect, then run this step again'
    }
    assert_equal expected, plan([live_release, version('27.8', 'READY_FOR_REVIEW', BUILD_CODE)])
    assert_equal expected, plan([live_release, version('27.8', 'READY_FOR_REVIEW', '27.8.0.1')])
  end

  def test_plan_fails_for_a_rejected_version
    assert_equal(
      {
        action: :fail,
        reason: 'App Store version 27.8 was rejected by Apple (metadata rejected). Resolve the rejection in App Store Connect, then run this step again'
      },
      plan([live_release, version('27.8', 'METADATA_REJECTED', BUILD_CODE)])
    )
    assert_equal :fail, plan([live_release, version('27.7.1', 'REJECTED')])[:action]
  end

  def test_plan_fails_when_another_version_is_in_review
    assert_equal(
      {
        action: :fail,
        reason: 'App Store version 27.7 is waiting for review. Wait for the review to finish, ' \
                'or remove it from review in App Store Connect, then run this step again'
      },
      plan([version('27.6', 'READY_FOR_DISTRIBUTION'), version('27.7', 'WAITING_FOR_REVIEW', '27.7.0.1')])
    )
  end

  # Steps

  def steps_from_yaml(candidates = [candidate, candidate(build_code: '27.8.0.33010', ci_state: 'failed', subject: '', pick: nil)])
    YAML.safe_load(S.steps_yaml(candidates: candidates, apps: editable_apps)).fetch('steps')
  end

  def test_steps_block_step
    block, = steps_from_yaml
    assert_equal ':apple: Submit to App Store review', block['block']
    assert_equal 'submit_to_app_store_block', block['key']
    assert_equal 'running', block['blocked_state']
    assert_equal 'Choose the build to submit to App Store review. This submits the matching WordPress and Jetpack builds.', block['prompt']
  end

  def test_steps_select_field
    block, = steps_from_yaml
    field = block.fetch('fields').first
    assert_equal 'build_to_submit', field['key']
    assert field['required']
    refute field.key?('default')
    assert_equal(
      [
        {
          'label' => '27.8.0.33012 · CI passed · WordPress beta approved · Jetpack in beta review · picked by Jane Doe on Dec 9 · Fix a crash (#26500)',
          'value' => '27.8.0.33012'
        },
        { 'label' => '27.8.0.33010 · CI failed · WordPress beta approved · Jetpack in beta review · pick not found', 'value' => '27.8.0.33010' },
        { 'label' => "Don't submit this week", 'value' => 'dont_submit' }
      ],
      field['options']
    )
  end

  def test_steps_decline_option_is_never_a_build_code
    refute S.valid_build_code?(S::DECLINE_VALUE)
    assert_equal({ 'label' => "Don't submit this week", 'value' => 'dont_submit' }, steps_from_yaml([]).first.dig('fields', 0, 'options').last)
  end

  def test_steps_order
    steps = steps_from_yaml
    assert_equal 4, steps.count
    assert_equal 'submit_to_app_store_block', steps[0]['key']
    assert_equal 'wait', steps[2]
  end

  def test_steps_submit_step
    submit = steps_from_yaml[1]
    assert_equal ':rocket: Submit build to App Store review', submit['label']
    assert_equal '.buildkite/commands/submit-build-for-app-store-review.sh', submit['command']
    assert_equal ['$CI_TOOLKIT_PLUGIN'], submit['plugins']
    assert_equal({ 'queue' => 'mac' }, submit['agents'])
  end

  def test_steps_commands_carry_no_build_code
    steps_from_yaml.select { |step| step.is_a?(Hash) && step.key?('command') }.each do |step|
      refute_match(/\d+\.\d+\.\d+\.\d+/, step['command'])
    end
  end

  def test_plan_result
    assert_equal({ ok: true, skipped: true, reason: 'r' }, S.plan_result({ action: :skip, reason: 'r' }))
    assert_equal({ ok: false, error: 'r' }, S.plan_result({ action: :fail, reason: 'r' }))
    assert_raises(ArgumentError) { S.plan_result({ action: :submit }) }
  end

  def test_steps_finalize_step
    finalize = steps_from_yaml.last
    assert_equal ':package: Draft the GitHub release', finalize['label']
    assert_equal '.buildkite/commands/finalize-app-store-submission.sh 27.8.0.33012', finalize['command']
    assert_equal ['$CI_TOOLKIT_PLUGIN'], finalize['plugins']
    assert_equal({ 'queue' => 'mac' }, finalize['agents'])
  end

  def test_steps_refuse_an_invalid_build_code
    assert_raises(ArgumentError) { S.steps(candidates: [candidate(build_code: '27.8.0.1 && echo')], apps: editable_apps) }
    assert_raises(ArgumentError) { S.steps(candidates: [candidate(build_code: S::DECLINE_VALUE)], apps: editable_apps) }
  end

  # Build facts

  def label(overrides = {}, apps = editable_apps)
    S.candidate_label(candidate(overrides), apps)
  end

  def line(overrides = {}, apps = editable_apps)
    S.slack_candidate_line(candidate(overrides), apps)
  end

  def test_picked_build
    assert_equal '27.8.0.33012 · CI passed · WordPress beta approved · Jetpack in beta review · picked by Jane Doe on Dec 9 · Fix a crash (#26500)', label
    assert_equal(
      '• :white_check_mark: `27.8.0.33012` · CI passed · WordPress beta approved · Jetpack in beta review · ' \
      '<https://buildkite.com/org/pipeline/builds/40001|picked by Jane Doe on Dec 9> · Fix a crash (#26500)',
      line
    )
  end

  def test_build_without_a_pick_and_not_in_jetpack_public_beta
    overrides = { pick: nil, beta_states: { 'WordPress' => 'BETA_APPROVED', 'Jetpack' => nil } }
    assert_equal '27.8.0.33012 · CI passed · WordPress beta approved · not in Jetpack public beta · pick not found · Fix a crash (#26500)', label(overrides)
    assert_equal(
      '• :white_check_mark: `27.8.0.33012` · CI passed · WordPress beta approved · not in Jetpack public beta · pick not found · Fix a crash (#26500)',
      line(overrides)
    )
  end

  def test_already_submitted_build
    apps = [
      app('WordPress', [live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)]),
      app('Jetpack', [live_release, version('27.8', 'WAITING_FOR_REVIEW', BUILD_CODE)])
    ]
    assert_equal(
      '27.8.0.33012 · CI passed · already submitted · WordPress beta approved · Jetpack in beta review · picked by Jane Doe on Dec 9 · Fix a crash (#26500)',
      label({}, apps)
    )
    assert_includes line({}, apps), '`27.8.0.33012` · CI passed · already submitted · WordPress beta approved'
  end

  def test_submission_notes
    submit = { action: :submit }
    skip = { action: :skip, reason: 'r' }
    fail = { action: :fail, reason: 'r' }
    assert_empty S.submission_notes({ 'WordPress' => submit, 'Jetpack' => submit })
    assert_equal ['already submitted'], S.submission_notes({ 'WordPress' => skip, 'Jetpack' => skip })
    assert_equal ['cannot be submitted'], S.submission_notes({ 'WordPress' => fail, 'Jetpack' => fail })
    assert_equal ['already submitted for WordPress'], S.submission_notes({ 'WordPress' => skip, 'Jetpack' => submit })
    assert_equal ['already submitted for Jetpack', 'cannot be submitted for WordPress'], S.submission_notes({ 'WordPress' => fail, 'Jetpack' => skip })
    assert_empty S.submission_notes({})
  end

  def test_unknown_facts
    overrides = { pick: S::UNKNOWN, ci_state: nil, subject: '', beta_states: { 'WordPress' => S::UNKNOWN, 'Jetpack' => S::UNKNOWN } }
    assert_equal(
      '27.8.0.33012 · CI result unknown · WordPress beta review state unknown · Jetpack beta review state unknown · pick unknown',
      label(overrides, [app('WordPress', S::UNKNOWN), app('Jetpack', S::UNKNOWN)])
    )
  end

  def test_pick_whose_promotion_did_not_pass
    pick = PICK.merge(name: nil, url: nil, promotion_state: 'timed_out')
    assert_includes label(pick: pick), ' · picked on Dec 9 · promotion step timed out · '
    assert_includes line(pick: pick), ' · picked on Dec 9 · promotion step timed out · '
    assert_includes label(pick: PICK.merge(promotion_state: nil)), ' · picked by Jane Doe on Dec 9 · promotion step result unknown · '
  end

  def test_pick_date_is_in_utc
    pick = PICK.merge(picked_at: Time.new(2026, 12, 9, 20, 0, 0, '-08:00'))
    assert_includes label(pick: pick), 'picked by Jane Doe on Dec 10'
  end

  def test_slack_line_escapes_the_pick_name
    assert_includes line(pick: PICK.merge(name: 'A <b>')), '|picked by A &lt;b&gt; on Dec 9>'
  end

  # Messages

  def test_nothing_to_release_message
    assert_equal ':apple: *Weekly App Store submission*: nothing to release. Because.', S.nothing_to_release_message('Because.')
  end

  def test_candidates_message
    apps = [
      app('WordPress', [live_release, version('27.8', 'PREPARE_FOR_SUBMISSION', '27.8.0.32999')]),
      app('Jetpack', S::UNKNOWN)
    ]
    candidates = [candidate, candidate(build_code: '27.8.0.33010', ci_state: 'failed', subject: '', pick: nil)]
    message = S.candidates_message(candidates: candidates, apps: apps, pick_url: 'https://example.com/unblock', build_url: nil)

    assert_equal <<~MSG, message
      :apple: *Weekly App Store submission*: choose a build to submit to App Store review for WordPress and Jetpack, or choose not to submit this week.

      *Public beta builds, newest first:*
      • :white_check_mark: `27.8.0.33012` · CI passed · WordPress beta approved · Jetpack in beta review · <https://buildkite.com/org/pipeline/builds/40001|picked by Jane Doe on Dec 9> · Fix a crash (#26500)
      • :x: `27.8.0.33010` · CI failed · WordPress beta approved · Jetpack in beta review · pick not found

      *WordPress*
      • Live on the App Store: 27.7
      • Next App Store version: 27.8, prepare for submission, build `27.8.0.32999`

      *Jetpack*
      • Live on the App Store: unknown
      • Next App Store version: unknown

      :point_right: <https://example.com/unblock|Choose a build to submit>
    MSG
  end

  def test_candidates_message_without_the_picker_link
    message = S.candidates_message(candidates: [candidate], apps: [app('WordPress', [])], pick_url: nil, build_url: 'https://example.com/build')

    assert message.end_with?(":warning: Couldn't link to the picker. Open <https://example.com/build|the build> and unblock the submission step to choose a build.\n")
    assert_includes message, "• Live on the App Store: none\n• Next App Store version: none"
  end

  def test_result_message_all_submitted
    results = { 'WordPress' => { ok: true }, 'Jetpack' => { ok: true } }
    assert_equal <<~MSG.chomp, S.result_message(build_code: BUILD_CODE, marketing_version: '27.8', results: results)
      :rocket: *Submitted to App Store review*: build `27.8.0.33012` (version 27.8)

      • WordPress: :white_check_mark: submitted for review
      • Jetpack: :white_check_mark: submitted for review

      Each submitted version uses a phased release. Once Apple approves it, release it by hand in App Store Connect.
    MSG
    refute S.result_needs_attention?(results)
  end

  def test_result_message_with_a_skip_and_a_failure
    results = {
      'WordPress' => { ok: true, skipped: true, reason: 'already submitted: App Store version 27.8 is waiting for review with this build' },
      'Jetpack' => { ok: false, error: 'Something broke' }
    }
    assert_equal <<~MSG.chomp, S.result_message(build_code: BUILD_CODE, marketing_version: '27.8', results: results)
      :warning: *App Store submission finished with errors*: build `27.8.0.33012` (version 27.8)

      • WordPress: :fast_forward: skipped, already submitted: App Store version 27.8 is waiting for review with this build
      • Jetpack: :x: Something broke
    MSG
    assert S.result_needs_attention?(results)
  end

  def test_result_message_all_skipped
    results = { 'WordPress' => { ok: true, skipped: true, reason: 'x' }, 'Jetpack' => { ok: true, skipped: true, reason: 'y' } }
    assert S.result_message(build_code: BUILD_CODE, marketing_version: '27.8', results: results)
            .start_with?(':fast_forward: *App Store submission: nothing new to submit*')
    assert S.result_needs_attention?(results)
  end
end

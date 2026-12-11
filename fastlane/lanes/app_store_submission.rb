# frozen_string_literal: true

require 'yaml'
require_relative 'promotion_candidates'

# Decides whether the weekly App Store submission has a build to offer, and renders its Slack messages and Buildkite
# steps.
#
# The offer states what is known about the build and each app and leaves the decision to a person. It is withheld only
# when a fact makes the submission impossible or a no-op: there is no build, its version is not newer than the live
# one, or no app can be submitted (each one already submitted the build, or has a version that needs a person in App
# Store Connect).
#
# An App Store version is a hash: `{ version: '27.8', state: 'PREPARE_FOR_SUBMISSION', build_code: '27.8.0.33012' }`.
# `state` is the App Store Connect `appVersionState`, and `build_code` is nil when no build is attached. A fact that
# could not be fetched is UNKNOWN.
#
# Plain Ruby with no dependencies, so it can be unit-tested directly.
module AppStoreSubmission # rubocop:disable Metrics/ModuleLength -- decision and rendering helpers for one flow, kept together so they can be tested
  module_function

  UNKNOWN = :unknown

  # The block step writes Yes/No here; the submit step reads it back.
  # NOTE: `.buildkite/commands/submit-build-for-app-store-review.sh` reads this same key as a string literal, so keep
  # the two in sync.
  META_DATA_KEY = 'app_store_ready_to_submit'
  # Matched via the Buildkite API to find the block step's job and build its unblock URL.
  BLOCK_LABEL = ':apple: Submit to App Store review'
  BLOCK_STEP_KEY = 'submit_to_app_store_block'

  SLACK_TITLE = ':apple: *Weekly App Store submission*'
  RELEASE_BY_HAND_NOTE = 'Each submitted version uses a phased release. Once Apple approves it, release it by hand in App Store Connect.'

  # WordPress and Jetpack share build codes and marketing versions, so WordPress's state decides for both.
  REFERENCE_APP = 'WordPress'

  # Versions in these states can be edited and submitted.
  EDITABLE_STATES = %w[PREPARE_FOR_SUBMISSION DEVELOPER_REJECTED INVALID_BINARY].freeze
  LIVE_STATES = %w[READY_FOR_DISTRIBUTION PROCESSING_FOR_DISTRIBUTION].freeze
  # `deliver` treats a version waiting for review as the editable one and would rename it to the new version, and App
  # Store Connect allows one review at a time, so a version in these states blocks a submission of another version.
  IN_REVIEW_STATES = %w[WAITING_FOR_REVIEW IN_REVIEW].freeze
  # Versions in these states were sent to Apple. A state not listed here, including one App Store Connect adds later,
  # is not treated as submitted.
  SUBMITTED_STATES = (
    IN_REVIEW_STATES + %w[WAITING_FOR_EXPORT_COMPLIANCE ACCEPTED PENDING_APPLE_RELEASE PENDING_DEVELOPER_RELEASE] + LIVE_STATES
  ).freeze
  # `deliver` moves a version to this state when it adds it to a review submission, just before sending it. A version
  # left here was never sent, so it is not submitted, and deliver can't submit it again.
  UNSENT_STATE = 'READY_FOR_REVIEW'
  # A rejected version's review submission stays open, so deliver would change the version and then fail to submit it.
  # Resolving a rejection is left to a person.
  REJECTED_STATES = %w[REJECTED METADATA_REJECTED].freeze
  # Every state except REPLACED_WITH_NEW_VERSION, which only old versions have.
  CURRENT_STATES = (EDITABLE_STATES + REJECTED_STATES + [UNSENT_STATE] + SUBMITTED_STATES).freeze

  # @return [Boolean] True for a four-part numeric build code such as `27.8.0.33012`. Build codes go into shell
  #   commands, so anything else is refused.
  def valid_build_code?(build_code)
    build_code.to_s.match?(/\A\d+(\.\d+){3}\z/)
  end

  # The last part of a trunk build code is the number of the Buildkite build that uploaded it.
  def buildkite_build_number(build_code)
    build_code.to_s.split('.').last
  end

  # True when the Buildkite build ran on `branch` and uploaded `build_code`. Build codes from the old release-branch
  # flow, such as `27.6.0.1`, don't end in a Buildkite build number, so the number alone would find the wrong build.
  #
  # @param buildkite_build [Hash, nil] A Buildkite API build object.
  def uploaded_build_code?(buildkite_build, build_code:, branch:)
    return false unless buildkite_build.is_a?(Hash) && buildkite_build['branch'] == branch

    meta_data = buildkite_build['meta_data'] || {}
    %w[testflight_build_code_wordpress testflight_build_code_jetpack].any? { |key| meta_data[key] == build_code }
  end

  # @return [String, nil, UNKNOWN] The live version string.
  def live_version(versions)
    return UNKNOWN if versions == UNKNOWN

    newest(versions.select { |version| LIVE_STATES.include?(version[:state]) })&.fetch(:version)
  end

  # @return [Hash, nil, UNKNOWN] The newest version that is not live.
  def current_version(versions)
    return UNKNOWN if versions == UNKNOWN

    newest(versions.reject { |version| LIVE_STATES.include?(version[:state]) })
  end

  # @return [Hash, nil] The version named `marketing_version`. App Store Connect has at most one.
  def version_named(versions, marketing_version)
    versions.find { |version| same_version?(version[:version], marketing_version) }
  end

  def submitted?(version)
    SUBMITTED_STATES.include?(version[:state])
  end

  # Why there is nothing to offer, or nil when the build should be offered.
  #
  # @param candidate [Hash, nil] The newest public beta build: a PromotionCandidates candidate plus `marketing_version`.
  # @param apps [Array<Hash>] One `{ name:, versions: }` per app. `versions` may be UNKNOWN, which counts as an app that
  #   can be submitted, so unknown facts never withhold the offer.
  # @param beta_groups [Array<String>] The WordPress public beta group names, for the message.
  # @return [Hash, nil] `{ reason:, needs_person: }`. `needs_person` is true when an app has a version that a person has
  #   to deal with in App Store Connect.
  def nothing_to_release(candidate:, apps:, beta_groups:)
    return { reason: "No processed build is in the #{REFERENCE_APP} public beta group (#{beta_groups.join(', ')}).", needs_person: false } if candidate.nil?

    live_reason = not_newer_than_live_reason(candidate, apps)
    return { reason: live_reason, needs_person: false } if live_reason

    no_app_to_submit(candidate, apps)
  end

  def not_newer_than_live_reason(candidate, apps)
    reference = apps.find { |app| app[:name] == REFERENCE_APP }
    live = reference ? live_version(reference[:versions]) : UNKNOWN
    return nil if live == UNKNOWN || live.nil? || newer_version?(candidate[:marketing_version], live)

    "The newest public beta build, `#{candidate[:build_code]}`, is version #{candidate[:marketing_version]}, " \
      "and #{REFERENCE_APP} #{live} is already live on the App Store."
  end

  def no_app_to_submit(candidate, apps)
    plans = app_plans(candidate, apps)
    return nil if plans.values.any? { |plan| plan[:action] == :submit }
    return { reason: already_submitted_reason(candidate, apps), needs_person: false } if plans.values.all? { |plan| plan[:action] == :skip }

    details = plans.map { |name, plan| "#{name}: #{plan[:reason]}." }
    {
      reason: "No app can be submitted with the newest public beta build, `#{candidate[:build_code]}` (#{candidate[:marketing_version]}), " \
              "and a person needs to act in App Store Connect. #{details.join(' ')}",
      needs_person: true
    }
  end

  # Each app's submission plan, by app name. An app whose versions are UNKNOWN counts as one that can be submitted.
  def app_plans(candidate, apps)
    build_code, marketing_version = candidate.values_at(:build_code, :marketing_version)
    apps.to_h do |app|
      next [app[:name], { action: :submit }] if app[:versions] == UNKNOWN

      [app[:name], submission_plan(app[:versions], build_code: build_code, marketing_version: marketing_version)]
    end
  end

  def already_submitted_reason(candidate, apps)
    marketing_version = candidate[:marketing_version]
    states = apps.map do |app|
      "#{app[:name]} #{marketing_version} is #{humanize_state(version_named(app[:versions], marketing_version)[:state])}"
    end
    "The newest public beta build, `#{candidate[:build_code]}` (#{marketing_version}), is already submitted: #{states.join(', ')}."
  end

  # What the submit lane should do for one app.
  #
  # @return [Hash] `{ action: :submit }`, `{ action: :skip, reason: }` when the build is already submitted, or
  #   `{ action: :fail, reason: }` when a version makes the submission impossible or needs a person first. Fails are
  #   decided before deliver changes anything.
  def submission_plan(versions, build_code:, marketing_version:)
    needs_person = needs_person_reason(versions)
    return { action: :fail, reason: needs_person } if needs_person

    target = version_named(versions, marketing_version)
    return submitted_target_plan(target, build_code: build_code) if target && submitted?(target)

    blocking = versions.find { |version| IN_REVIEW_STATES.include?(version[:state]) }
    if blocking
      return {
        action: :fail,
        reason: "App Store version #{blocking[:version]} is #{humanize_state(blocking[:state])}. " \
                'Wait for the review to finish, or remove it from review in App Store Connect, then run this step again'
      }
    end

    { action: :submit }
  end

  # The plan when the build's App Store version was already submitted: a skip with this build, a failure with another.
  def submitted_target_plan(target, build_code:)
    state = humanize_state(target[:state])
    return { action: :skip, reason: "already submitted: App Store version #{target[:version]} is #{state} with this build" } if target[:build_code] == build_code

    {
      action: :fail,
      reason: "App Store version #{target[:version]} is #{state} with #{build_text(target[:build_code])}, so this build cannot be attached to it"
    }
  end

  # Why a version needs a person in App Store Connect before anything can be submitted, or nil.
  def needs_person_reason(versions)
    unsent = versions.find { |version| version[:state] == UNSENT_STATE }
    if unsent
      return "App Store version #{unsent[:version]} is #{humanize_state(unsent[:state])}: it was added to a review submission " \
             'that was not sent. Submit it or remove it from the submission in App Store Connect, then run this step again'
    end

    rejected = versions.find { |version| REJECTED_STATES.include?(version[:state]) }
    return nil if rejected.nil?

    "App Store version #{rejected[:version]} was rejected by Apple (#{humanize_state(rejected[:state])}). " \
      'Resolve the rejection in App Store Connect, then run this step again'
  end

  # The per-app result for a plan that is not `:submit`, in the shape result_message takes.
  def plan_result(plan)
    case plan[:action]
    when :skip then { ok: true, skipped: true, reason: plan[:reason] }
    when :fail then { ok: false, error: plan[:reason] }
    else raise ArgumentError, "No result for a plan to #{plan[:action]}"
    end
  end

  # The Buildkite steps the gather lane uploads: a Yes/No block step, then the step that submits the build.
  #
  # @raise [ArgumentError] If `build_code` is not a valid build code.
  def steps(build_code:, marketing_version:)
    raise ArgumentError, "Invalid build code: #{build_code.inspect}" unless valid_build_code?(build_code)

    {
      'steps' => [
        confirm_block_step(build_code: build_code, marketing_version: marketing_version),
        submit_step(build_code: build_code)
      ]
    }
  end

  def steps_yaml(build_code:, marketing_version:)
    # `line_width: -1` keeps each value on one line (no YAML folding).
    steps(build_code: build_code, marketing_version: marketing_version).to_yaml(line_width: -1)
  end

  def confirm_block_step(build_code:, marketing_version:)
    {
      'block' => BLOCK_LABEL,
      'key' => BLOCK_STEP_KEY,
      'prompt' => "Submit build #{build_code} (version #{marketing_version}) to App Store review? " \
                  'This submits the matching WordPress and Jetpack builds.',
      # Keep the build "running" (not green) while it waits for a person.
      'blocked_state' => 'running',
      'fields' => [
        {
          'select' => 'Submit to App Store review?',
          'key' => META_DATA_KEY,
          # Required, no default: unblocking without a choice must not submit the build.
          'required' => true,
          'options' => [
            { 'label' => 'Yes', 'value' => 'yes' },
            { 'label' => 'No', 'value' => 'no' }
          ]
        }
      ]
    }
  end

  # The build code rides along as an argument; the Yes/No comes from meta-data.
  def submit_step(build_code:)
    {
      'label' => ':rocket: Submit build to App Store review',
      'command' => ".buildkite/commands/submit-build-for-app-store-review.sh #{build_code}",
      'plugins' => [PromotionCandidates::CI_TOOLKIT_PLUGIN_REF],
      'agents' => { 'queue' => 'mac' }
    }
  end

  def nothing_to_release_message(reason)
    "#{SLACK_TITLE}: nothing to release. #{reason}"
  end

  # The offer to submit the build, with the facts about the build and each app.
  #
  # @param apps [Array<Hash>] One `{ name:, versions:, beta_state: }` per app. `beta_state` is the build's external
  #   TestFlight state, nil when the app has no build with this code, or UNKNOWN.
  # @param confirm_url [String, nil] The block step's unblock dialog.
  # @param build_url [String, nil] The Buildkite build, linked when `confirm_url` is nil.
  def offer_message(candidate:, apps:, confirm_url:, build_url:, github_repo:)
    app_sections = apps.map { |app| app_section(app) }

    <<~MSG
      #{SLACK_TITLE}: confirm submitting build `#{candidate[:build_code]}` (version #{candidate[:marketing_version]}) to App Store review for WordPress and Jetpack.#{confirm_line(confirm_url, build_url)}

      *Build*
      #{PromotionCandidates.slack_candidate_line(candidate, github_repo: github_repo)}

      #{app_sections.join("\n\n")}
    MSG
  end

  def app_section(app)
    versions = app[:versions]
    beta_state = app[:beta_state]
    beta_text = beta_state.nil? ? 'no build with this code' : fact(beta_state) { |state| humanize_state(state) }

    [
      "*#{app[:name]}*",
      "• Live on the App Store: #{fact(live_version(versions)) { |version| version }}",
      "• Beta review: #{beta_text}",
      "• Next App Store version: #{fact(current_version(versions)) { |version| version_text(version) }}"
    ].join("\n")
  end

  def confirm_line(confirm_url, build_url)
    if confirm_url
      "\n\n:point_right: <#{confirm_url}|Confirm the App Store submission>"
    elsif build_url
      "\n\n:warning: Couldn't link to the confirmation. Open <#{build_url}|the build> and unblock the submission step."
    else
      ''
    end
  end

  # @param results [Hash{String=>Hash}] Per app: `{ ok: true }`, `{ ok: true, skipped: true, reason: }`, or
  #   `{ ok: false, error: }`.
  def result_message(build_code:, marketing_version:, results:)
    lines = results.map { |app, result| result_line(app, result) }
    note = results.values.any? { |result| result_state(result) == :submitted } ? "\n\n#{RELEASE_BY_HAND_NOTE}" : ''

    "#{result_header(results)}: build `#{build_code}` (version #{marketing_version})\n\n#{lines.join("\n")}#{note}"
  end

  # A skipped app is not retried automatically, so it needs a person as much as a failure does.
  def result_needs_attention?(results)
    results.values.any? { |result| result_state(result) != :submitted }
  end

  def result_state(result)
    return :failed unless result[:ok]
    return :skipped if result[:skipped]

    :submitted
  end

  def result_line(app, result)
    case result_state(result)
    when :failed then "• #{app}: :x: #{result[:error]}"
    when :skipped then "• #{app}: :fast_forward: skipped, #{result[:reason]}"
    else "• #{app}: :white_check_mark: submitted for review"
    end
  end

  def result_header(results)
    states = results.values.map { |result| result_state(result) }

    if states.include?(:failed)
      ':warning: *App Store submission finished with errors*'
    elsif states.all?(:skipped)
      ':fast_forward: *App Store submission: nothing new to submit*'
    else
      ':rocket: *Submitted to App Store review*'
    end
  end

  # `27.8, prepare for submission, build 27.8.0.33012`.
  def version_text(version)
    "#{version[:version]}, #{humanize_state(version[:state])}, #{build_text(version[:build_code])}"
  end

  def build_text(build_code)
    build_code.nil? ? 'no build' : "build `#{build_code}`"
  end

  # `WAITING_FOR_REVIEW` → `waiting for review`.
  def humanize_state(state)
    state.to_s.downcase.tr('_', ' ')
  end

  # Renders a fact: `unknown` when it could not be fetched, `none` when it doesn't exist.
  def fact(value)
    return 'unknown' if value == UNKNOWN
    return 'none' if value.nil?

    yield value
  end

  def newest(versions)
    versions.max_by { |version| Gem::Version.new(version[:version]) }
  end

  # Compare as versions, not strings: `27.10` is newer than `27.9`, and `27.0` is the same as `27.0.0`.
  def newer_version?(version, other)
    Gem::Version.new(version) > Gem::Version.new(other)
  end

  def same_version?(version, other)
    Gem::Version.new(version) == Gem::Version.new(other)
  end
end

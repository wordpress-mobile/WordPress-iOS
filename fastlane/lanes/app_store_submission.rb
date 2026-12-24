# frozen_string_literal: true

require 'yaml'
require_relative 'promotion_candidates'

# Chooses the builds listed for the weekly App Store submission, decides whether there is anything to release, and
# renders its Slack messages and Buildkite steps.
#
# The list states what is known about each build and each app and leaves the choice to a person. Nothing here filters,
# reorders or preselects a build based on that information. The list is withheld only when no listed build can be
# submitted: there is no build newer than the live version, or every app already submitted a listed build or has a
# version that needs a person in App Store Connect.
#
# A candidate is a PromotionCandidates candidate plus:
# - `marketing_version`
# - `beta_states`: per app name, the build's external TestFlight state, nil when the build is not in that app's public
#   beta group, or UNKNOWN.
# - `pick`: who picked the build for public beta (see PromotionCandidates.public_beta_pick), nil when no pick is found,
#   or UNKNOWN.
#
# An App Store version is a hash: `{ version: '27.8', state: 'PREPARE_FOR_SUBMISSION', build_code: '27.8.0.33012' }`.
# `state` is the App Store Connect `appVersionState`, and `build_code` is nil when no build is attached. A fact that
# could not be fetched is UNKNOWN.
#
# Plain Ruby with no dependencies, so it can be unit-tested directly.
module AppStoreSubmission # rubocop:disable Metrics/ModuleLength -- decision and rendering helpers for one flow, kept together so they can be tested
  module_function

  UNKNOWN = :unknown

  # The block step writes the chosen build code, or DECLINE_VALUE, here; the steps after it read it back.
  # NOTE: `.buildkite/commands/submit-build-for-app-store-review.sh` and
  # `.buildkite/commands/finalize-app-store-submission.sh` read this key and DECLINE_VALUE as string literals, so keep
  # them in sync.
  META_DATA_KEY = 'build_to_submit'
  # Not a valid build code (see valid_build_code?), so it can't be mistaken for one.
  DECLINE_VALUE = 'dont_submit'
  DECLINE_LABEL = "Don't submit this week"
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

  # The newest builds whose marketing version is newer than the live version, newest first. When the live version is
  # unknown or there is none, every build is kept.
  #
  # @param builds [Array<#version, #uploaded_date, #pre_release_version>] App Store Connect builds. A build without a
  #   marketing version is left out, because it cannot be compared or submitted.
  # @param live_version [String, nil, UNKNOWN] See reference_live_version.
  def candidate_builds(builds, live_version:, limit:)
    versioned = builds.select { |build| PromotionCandidates.marketing_version(build) }
    if live_version.is_a?(String)
      live = Gem::Version.new(live_version)
      versioned = versioned.select { |build| PromotionCandidates.marketing_version(build) > live }
    end
    PromotionCandidates.newest_first(versioned).first(limit)
  end

  # @param apps [Array<Hash>] One `{ name:, versions: }` per app.
  # @return [String, nil, UNKNOWN] The live version of REFERENCE_APP.
  def reference_live_version(apps)
    reference = apps.find { |app| app[:name] == REFERENCE_APP }
    reference ? live_version(reference[:versions]) : UNKNOWN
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

  # Why there is nothing to release, or nil when the list should be offered.
  #
  # @param candidates [Array<Hash>] The listed builds.
  # @param apps [Array<Hash>] One `{ name:, versions: }` per app. `versions` may be UNKNOWN, which counts as an app that
  #   can be submitted, so unknown facts never withhold the list.
  # @param beta_groups [Array<String>] The WordPress public beta group names, for the message.
  # @return [Hash, nil] `{ reason:, needs_person: }`. `needs_person` is true when an app has a version that a person has
  #   to deal with in App Store Connect.
  def nothing_to_release(candidates:, apps:, beta_groups:)
    return { reason: no_candidates_reason(apps, beta_groups), needs_person: false } if candidates.empty?

    plans_by_build = candidates.to_h { |candidate| [candidate[:build_code], app_plans(candidate, apps)] }
    return nil if plans_by_build.values.any? { |plans| apps_with_action(plans, :submit).any? }

    # Once every app has a listed build submitted, the other builds can't be submitted as a consequence, and nobody
    # needs to act.
    submitted = candidates.find { |candidate| every_app?(plans_by_build[candidate[:build_code]], :skip) }
    return { reason: already_submitted_reason(submitted, apps), needs_person: false } if submitted

    { reason: no_build_to_submit_reason(plans_by_build), needs_person: true }
  end

  def no_candidates_reason(apps, beta_groups)
    group = "the #{REFERENCE_APP} public beta group (#{beta_groups.join(', ')})"
    live = reference_live_version(apps)
    return "No processed build is in #{group}." unless live.is_a?(String)

    "No processed build in #{group} is newer than #{REFERENCE_APP} #{live}, the version live on the App Store."
  end

  # Builds with the same reasons share a line.
  def no_build_to_submit_reason(plans_by_build)
    by_details = plans_by_build.group_by { |_, plans| plans.map { |name, plan| "#{name}: #{plan[:reason]}." }.join(' ') }
    lines = by_details.map { |details, builds| "• #{builds.map { |build_code, _| "`#{build_code}`" }.join(', ')}: #{details}" }

    "No listed build can be submitted, and a person needs to act in App Store Connect.\n#{lines.join("\n")}"
  end

  # @param plans [Hash{String=>Hash}] Each app's submission plan, by app name.
  # @return [Array<String>] The names of the apps whose plan is `action`.
  def apps_with_action(plans, action)
    plans.select { |_, plan| plan[:action] == action }.keys
  end

  def every_app?(plans, action)
    !plans.empty? && apps_with_action(plans, action).size == plans.size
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
    "Public beta build `#{candidate[:build_code]}` (#{marketing_version}) is already submitted: #{states.join(', ')}."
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

  # The Buildkite steps the gather lane uploads: a block step to choose a build, the step that submits it, and the step
  # that drafts the GitHub release.
  #
  # @raise [ArgumentError] If a build code is not valid, which also keeps every option apart from DECLINE_VALUE.
  def steps(candidates:, apps:)
    invalid = candidates.map { |candidate| candidate[:build_code] }.reject { |build_code| valid_build_code?(build_code) }
    raise ArgumentError, "Invalid build code(s): #{invalid.inspect}" unless invalid.empty?

    # The draft release waits for the submission to succeed. When the person chooses not to submit, both steps do nothing.
    { 'steps' => [pick_block_step(candidates, apps), submit_step, 'wait', finalize_step] }
  end

  def steps_yaml(candidates:, apps:)
    # `line_width: -1` keeps each value on one line (no YAML folding).
    steps(candidates: candidates, apps: apps).to_yaml(line_width: -1)
  end

  def pick_block_step(candidates, apps)
    options = candidates.map { |candidate| { 'label' => candidate_label(candidate, apps), 'value' => candidate[:build_code] } }
    options << { 'label' => DECLINE_LABEL, 'value' => DECLINE_VALUE }

    {
      'block' => BLOCK_LABEL,
      'key' => BLOCK_STEP_KEY,
      'prompt' => 'Choose the build to submit to App Store review. This submits the matching WordPress and Jetpack builds.',
      # Keep the build "running" (not green) while it waits for a person.
      'blocked_state' => 'running',
      'fields' => [
        {
          'select' => 'Build to submit',
          'key' => META_DATA_KEY,
          # Required, no default: unblocking without a choice must not submit a build.
          'required' => true,
          'options' => options
        }
      ]
    }
  end

  # The chosen build code is read from meta-data, so the command is the same for every choice.
  def submit_step
    {
      'label' => ':rocket: Submit build to App Store review',
      'command' => '.buildkite/commands/submit-build-for-app-store-review.sh',
      'plugins' => [PromotionCandidates::CI_TOOLKIT_PLUGIN_REF],
      'agents' => { 'queue' => 'mac' }
    }
  end

  # Its script reads the chosen build code from meta-data, like submit_step's.
  def finalize_step
    {
      'label' => ':package: Draft the GitHub release',
      'command' => '.buildkite/commands/finalize-app-store-submission.sh',
      'plugins' => [PromotionCandidates::CI_TOOLKIT_PLUGIN_REF],
      'agents' => { 'queue' => 'mac' }
    }
  end

  # The option label in the Buildkite select, in the plain style of PromotionCandidates.candidate_label: the build
  # code and CI result, the facts about the build, then the commit subject.
  def candidate_label(candidate, apps)
    parts = [candidate[:build_code], PromotionCandidates.ci_result_text(candidate[:ci_state])]
    parts += build_notes(candidate, apps) + pick_notes(candidate[:pick])
    subject = PromotionCandidates.truncate_label(candidate[:subject])
    parts << subject unless subject.empty?
    parts.join(' · ')
  end

  # One Slack bullet per build, with the same parts as candidate_label plus a CI emoji and a link to the pick.
  def slack_candidate_line(candidate, apps)
    parts = ["`#{candidate[:build_code]}`", PromotionCandidates.ci_result_text(candidate[:ci_state])]
    parts += build_notes(candidate, apps) + slack_pick_notes(candidate[:pick])
    subject = PromotionCandidates.slack_escape(candidate[:subject])
    parts << subject unless subject.empty?
    "• #{PromotionCandidates.ci_result_emoji(candidate[:ci_state])} #{parts.join(' · ')}"
  end

  def build_notes(candidate, apps)
    submission_notes(app_plans(candidate, apps)) + beta_state_notes(candidate[:beta_states])
  end

  # @param plans [Hash{String=>Hash}] Each app's submission plan, by app name.
  def submission_notes(plans)
    [submission_note('already submitted', plans, :skip), submission_note('cannot be submitted', plans, :fail)].compact
  end

  # `text` alone when every app's plan is `action`, `text` naming the apps when some are, or nil.
  def submission_note(text, plans, action)
    return text if every_app?(plans, action)

    app_names = apps_with_action(plans, action)
    app_names.empty? ? nil : "#{text} for #{app_names.join(' and ')}"
  end

  def beta_state_notes(beta_states)
    beta_states.map do |app, state|
      if state == UNKNOWN
        "#{app} beta review state unknown"
      elsif state.nil?
        "not in #{app} public beta"
      else
        "#{app} #{humanize_state(state)}"
      end
    end
  end

  # @param pick [Hash, nil, UNKNOWN] See PromotionCandidates.public_beta_pick.
  def pick_notes(pick)
    return ['pick unknown'] if pick == UNKNOWN
    return ['pick not found'] if pick.nil?

    [pick_text(pick), promotion_note(pick)].compact
  end

  def slack_pick_notes(pick)
    notes = pick_notes(pick).map { |note| PromotionCandidates.slack_escape(note) }
    notes[0] = "<#{pick[:url]}|#{notes[0]}>" if pick.is_a?(Hash) && pick[:url]
    notes
  end

  # `picked by Jane Doe on Dec 9`. An absolute UTC date, because the list stays open for days.
  def pick_text(pick)
    name = PromotionCandidates.sanitize_subject(pick[:name])
    date = pick[:picked_at].utc.strftime('%b %-d')
    name.empty? ? "picked on #{date}" : "picked by #{name} on #{date}"
  end

  # Nil when the promotion after the pick passed.
  def promotion_note(pick)
    state = pick[:promotion_state]
    return nil if state == 'passed'

    state.to_s.empty? ? 'promotion step result unknown' : "promotion step #{humanize_state(state)}"
  end

  def nothing_to_release_message(reason)
    "#{SLACK_TITLE}: nothing to release. #{reason}"
  end

  # The list of builds to choose from, with the facts about each build and each app.
  #
  # @param apps [Array<Hash>] One `{ name:, versions: }` per app.
  # @param pick_url [String, nil] The block step's unblock dialog.
  # @param build_url [String, nil] The Buildkite build, linked when `pick_url` is nil.
  def candidates_message(candidates:, apps:, pick_url:, build_url:)
    lines = candidates.map { |candidate| slack_candidate_line(candidate, apps) }
    app_sections = apps.map { |app| app_section(app) }

    <<~MSG
      #{SLACK_TITLE}: choose a build to submit to App Store review for WordPress and Jetpack, or choose not to submit this week.

      *Public beta builds, newest first:*
      #{lines.join("\n")}

      #{app_sections.join("\n\n")}#{pick_line(pick_url, build_url)}
    MSG
  end

  def app_section(app)
    versions = app[:versions]

    [
      "*#{app[:name]}*",
      "• Live on the App Store: #{fact(live_version(versions)) { |version| version }}",
      "• Next App Store version: #{fact(current_version(versions)) { |version| version_text(version) }}"
    ].join("\n")
  end

  def pick_line(pick_url, build_url)
    if pick_url
      "\n\n:point_right: <#{pick_url}|Choose a build to submit>"
    elsif build_url
      "\n\n:warning: Couldn't link to the picker. Open <#{build_url}|the build> and unblock the submission step to choose a build."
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

  # Compare as versions, not strings: `27.0` is the same as `27.0.0`.
  def same_version?(version, other)
    Gem::Version.new(version) == Gem::Version.new(other)
  end
end

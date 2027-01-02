# frozen_string_literal: true

require 'time'
require 'yaml'

# Chooses the builds offered for the weekly public beta and renders them for the Buildkite picker and Slack.
#
# The list shows what is known about each build (commit, CI result) and leaves the choice to a person. Nothing
# here filters, reorders or preselects a build based on that information: a build whose CI failed is listed like any
# other.
#
# Plain Ruby with no dependencies, so it can be unit-tested directly.
module PromotionCandidates # rubocop:disable Metrics/ModuleLength -- selection and rendering helpers for one list, kept together so they can be tested
  module_function

  # The block step writes the chosen build code here; the promote step reads it back.
  # NOTE: `.buildkite/commands/promote-build-to-public.sh` reads this same key as a string literal, so keep the two
  # in sync. The weekly Buildkite schedule also depends on it.
  META_DATA_KEY = 'build_to_promote'
  # Matched via the Buildkite API to find the block step's job and build its unblock URL.
  BLOCK_LABEL = ':testflight: Promote to public beta'
  BLOCK_STEP_KEY = 'promote_to_public_beta_block'
  # Matched via the Buildkite API to tell whether the promotion that followed a pick passed. Builds that already ran
  # have no step key on this step, so the label is the match.
  PROMOTE_STEP_LABEL = ':rocket: Promote selected build to public beta'
  # Written verbatim into the generated steps so `buildkite-agent pipeline upload` interpolates it.
  CI_TOOLKIT_PLUGIN_REF = '$CI_TOOLKIT_PLUGIN'

  # BetaAppReviewSubmission states that are actively blocking other submissions in the same version.
  BETA_REVIEW_IN_PROGRESS_STATES = %w[WAITING_FOR_REVIEW IN_REVIEW].freeze
  # BetaAppReviewSubmission states meaning this version already has an active or completed Beta App Review.
  BETA_REVIEW_COVERED_STATES = (BETA_REVIEW_IN_PROGRESS_STATES + ['APPROVED']).freeze

  UNKNOWN_CI_RESULT = 'CI result unknown'
  UNKNOWN_CI_EMOJI = ':grey_question:'
  CI_STATE_EMOJI = {
    'passed' => ':white_check_mark:',
    'failed' => ':x:',
    'failing' => ':x:',
    'creating' => ':hourglass_flowing_sand:',
    'scheduled' => ':hourglass_flowing_sand:',
    'running' => ':hourglass_flowing_sand:',
    'canceling' => ':no_entry_sign:',
    'canceled' => ':no_entry_sign:'
  }.freeze

  # The newest builds of the highest marketing version, newest first.
  #
  # Only the marketing version narrows the list, so that builds from an older release line don't crowd out the
  # current one. Age is shown to the person picking, not used to drop builds.
  #
  # @param builds [Array<#version, #uploaded_date, #pre_release_version>] App Store Connect builds. A build without a
  #   marketing version is left out, because it cannot be compared.
  # @param limit [Integer] How many builds to return at most.
  # @raise [ArgumentError] If a marketing version is not numeric. App Store Connect only accepts numeric versions,
  #   so this means the data is not what this code expects.
  def candidate_builds(builds, limit:)
    versioned = builds.filter_map do |build|
      version = marketing_version(build)
      [build, version] if version
    end
    return [] if versioned.empty?

    # Compare as versions, not strings: `27.10` is newer than `27.9`, and `27.0` is the same line as `27.0.0`.
    highest = versioned.map(&:last).max
    latest_line = versioned.select { |_, version| version == highest }.map(&:first)
    newest_first(latest_line).first(limit)
  end

  # @return [Gem::Version, nil] nil when the build has no marketing version.
  def marketing_version(build)
    version = build.pre_release_version&.version.to_s.strip
    version.empty? ? nil : Gem::Version.new(version)
  end

  # Sorts by upload date, newest first. Builds without a readable date go last, in their original order.
  def newest_first(builds)
    builds.each_with_index.sort_by do |build, index|
      uploaded = parse_time(build.uploaded_date)
      [uploaded ? 0 : 1, uploaded ? -uploaded.to_f : 0, index]
    end.map(&:first)
  end

  # Maps an App Store Connect build to a candidate hash, with the commit subject and CI result of the Buildkite build
  # that made it.
  #
  # The match uses the last part of the build code, which is the Buildkite build number, looked up among the recent
  # trunk builds that were fetched. Looking a number up on its own would be wrong for build codes that don't end in a
  # Buildkite build number: an old release build such as `27.6.0.1` would match Buildkite build #1.
  #
  # @param buildkite_builds_by_number [Hash{String=>Hash}] Buildkite API build objects, by build number.
  def candidate(build, buildkite_builds_by_number:)
    build_code = build.version
    buildkite_build = matching_buildkite_build(build, buildkite_builds_by_number)

    {
      build_code: build_code,
      # Cleaned but NOT truncated: the Buildkite select label truncates (see candidate_label);
      # the Slack list wants the full subject.
      subject: sanitize_subject(buildkite_build&.dig('message').to_s.lines.first&.strip),
      # nil when no Buildkite trunk build matched.
      ci_state: buildkite_build&.dig('state')
    }
  end

  # Picks one build of the highest marketing version to warm up Apple's first-of-version Beta App Review.
  # Prefers the newest build whose trunk CI passed; falls back to the newest build when none passed or Buildkite
  # state is unavailable.
  #
  # @param builds [Array<#version, #uploaded_date, #pre_release_version>] App Store Connect builds.
  # @param buildkite_builds_by_number [Hash{String=>Hash}] Buildkite API build objects, by build number.
  def nightly_warmup_build(builds, buildkite_builds_by_number: {})
    latest_line = candidate_builds(builds, limit: builds.length)
    return nil if latest_line.empty?

    latest_line.find { |build| matching_buildkite_build(build, buildkite_builds_by_number)&.dig('state') == 'passed' } ||
      latest_line.first
  end

  # True when at least one build already has an active or approved Beta App Review submission.
  #
  # @param builds [Array<#beta_app_review_submission>] Non-expired builds in the target marketing version.
  def beta_review_covered?(builds)
    builds.any? { |build| BETA_REVIEW_COVERED_STATES.include?(build.beta_app_review_submission&.beta_review_state) }
  end

  # In-review builds in the same marketing version other than `build_code`.
  #
  # Pilot's own `reject_build_waiting_for_review` expires the first in-review build without checking whether it is the
  # build being promoted (it assumes a freshly uploaded IPA). With `distribute_only: true`, expiring `build_code` itself
  # would break re-runs after a partial failure and picks of a build nightly already submitted.
  #
  # @param builds [Array<#version, #beta_app_review_submission>] Non-expired builds in the target marketing version.
  # @param build_code [String] The build code being promoted, which must never be expired.
  def competing_in_review_builds(builds, build_code:)
    builds.select do |build|
      next false if build.version == build_code

      BETA_REVIEW_IN_PROGRESS_STATES.include?(build.beta_app_review_submission&.beta_review_state)
    end
  end

  def matching_buildkite_build(build, buildkite_builds_by_number)
    buildkite_builds_by_number[build.version.to_s.split('.').last]
  end

  # @param state [String, nil] A Buildkite build state, such as `passed`.
  # @return [String] Plain text for the state. A state without its own wording prints as it is.
  def ci_result_text(state)
    state.to_s.empty? ? UNKNOWN_CI_RESULT : "CI #{state}"
  end

  def ci_result_emoji(state)
    CI_STATE_EMOJI.fetch(state.to_s, UNKNOWN_CI_EMOJI)
  end

  # The option label in the Buildkite select, e.g. `27.7.0.33012 · CI passed · Fix a crash (#26500)`.
  # The fixed-width parts come first so they line up down the list.
  def candidate_label(candidate)
    parts = [candidate[:build_code], ci_result_text(candidate[:ci_state])]
    subject = truncate_label(candidate[:subject])
    parts << subject unless subject.empty?
    parts.join(' · ')
  end

  # One Slack bullet per candidate, with the same parts as candidate_label plus a CI emoji.
  def slack_candidate_line(candidate)
    parts = ["`#{candidate[:build_code]}`", ci_result_text(candidate[:ci_state])]
    subject = slack_escape(candidate[:subject])
    parts << subject unless subject.empty?
    "• #{ci_result_emoji(candidate[:ci_state])} #{parts.join(' · ')}"
  end

  # The Buildkite steps the gather lane uploads: a block step to choose a build, then the step that promotes it.
  def promotion_steps(candidates)
    options = candidates.map { |candidate| { 'label' => candidate_label(candidate), 'value' => candidate[:build_code] } }

    {
      'steps' => [
        {
          'block' => BLOCK_LABEL,
          'key' => BLOCK_STEP_KEY,
          'prompt' => 'Choose the build to release to public beta testers. This promotes the matching WordPress and Jetpack builds.',
          # Keep the build "running" (not green) while it waits for a human.
          'blocked_state' => 'running',
          'fields' => [
            {
              'select' => 'Build to promote',
              'key' => META_DATA_KEY,
              # No default, and required: an un-actioned unblock must not silently
              # promote whatever sorted newest. Force an explicit human choice.
              'required' => true,
              'options' => options
            }
          ]
        },
        {
          'label' => PROMOTE_STEP_LABEL,
          'command' => '.buildkite/commands/promote-build-to-public.sh',
          'plugins' => [CI_TOOLKIT_PLUGIN_REF],
          'agents' => { 'queue' => 'mac' }
        }
      ]
    }
  end

  def promotion_steps_yaml(candidates)
    # `line_width: -1` keeps each label on one line (no YAML folding).
    promotion_steps(candidates).to_yaml(line_width: -1)
  end

  # Who picked `build_code` for public beta, and when, from the Buildkite builds whose block step chose it.
  #
  # A build counts only when its meta-data names `build_code` and its block step has an unblock time, so a build that
  # merely mentions the code, or whose block step is still waiting, is never reported as a pick. With several picks of
  # the same build, the latest wins.
  #
  # @param buildkite_builds [Array<Hash>] Buildkite API build objects, with `meta_data` and `jobs`.
  # @return [Hash, nil] `{ name:, picked_at:, url:, promotion_state: }`, or nil when no pick is found. `name` is nil when
  #   Buildkite doesn't say who unblocked the step. `promotion_state` is the Buildkite job state of the promote step,
  #   nil when the build has no such job.
  def public_beta_pick(buildkite_builds, build_code:)
    buildkite_builds.filter_map { |build| pick_in_build(build, build_code: build_code) }.max_by { |pick| pick[:picked_at] }
  end

  # The pick recorded in one Buildkite build, or nil. See public_beta_pick.
  def pick_in_build(build, build_code:)
    return nil unless build.is_a?(Hash) && build.dig('meta_data', META_DATA_KEY) == build_code

    jobs = Array(build['jobs'])
    block = jobs.find { |job| job['step_key'] == BLOCK_STEP_KEY }
    picked_at = parse_time(block&.dig('unblocked_at'))
    return nil if picked_at.nil?

    { name: block.dig('unblocked_by', 'name'), picked_at: picked_at, url: build['web_url'], promotion_state: promote_job_state(jobs) }
  end

  def promote_job_state(jobs)
    jobs.find { |job| job['type'] == 'script' && job['name'] == PROMOTE_STEP_LABEL }&.dig('state')
  end

  # Neutralizes only the characters that actually misbehave downstream — `$` (Buildkite
  # interpolates it at pipeline upload) and the backtick (a Slack code-span delimiter) —
  # then collapses whitespace. Apostrophes and quotes are left intact (YAML and Slack handle
  # them) so a subject like `Don't ship` isn't mangled into `Don t ship`. Does NOT truncate:
  # truncation is the Buildkite label's concern (see truncate_label), and the Slack list wants
  # the full subject.
  def sanitize_subject(text)
    text.to_s.gsub(/[`$]/, ' ').gsub(/\s+/, ' ').strip
  end

  # Truncates to a one-line length with an ellipsis, for the Buildkite select label. The limit leaves room for the
  # PR number that a squash merge puts at the end of the subject. Not applied to the Slack list, which has no width
  # constraint.
  def truncate_label(text, limit: 100)
    text = text.to_s
    text.length > limit ? "#{text[0...limit].strip}…" : text
  end

  # Escapes the three characters Slack treats specially in message text, so a commit
  # subject containing `<`, `>`, or `&` renders literally instead of mangling mrkdwn.
  def slack_escape(text)
    text.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
  end

  # Parses an ISO-8601 timestamp, returning nil instead of raising.
  def parse_time(value)
    Time.parse(value.to_s)
  rescue StandardError
    nil
  end
end

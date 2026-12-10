# frozen_string_literal: true

require 'time'
require 'yaml'

# Chooses the builds offered for the weekly public beta and renders them for the Buildkite picker and Slack.
#
# The list shows what is known about each build (age, commit, CI result) and leaves the choice to a person. Nothing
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
  # Written verbatim into the generated steps so `buildkite-agent pipeline upload` interpolates it.
  CI_TOOLKIT_PLUGIN_REF = '$CI_TOOLKIT_PLUGIN'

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

  # Maps an App Store Connect build to a candidate hash, with the commit, PR and CI result of the Buildkite build that
  # made it.
  #
  # The match uses the last part of the build code, which is the Buildkite build number, looked up among the recent
  # trunk builds that were fetched. Looking a number up on its own would be wrong for build codes that don't end in a
  # Buildkite build number: an old release build such as `27.6.0.1` would match Buildkite build #1.
  #
  # @param buildkite_builds_by_number [Hash{String=>Hash}] Buildkite API build objects, by build number.
  def candidate(build, buildkite_builds_by_number:, now: Time.now)
    build_code = build.version
    buildkite_build = buildkite_builds_by_number[build_code.to_s.split('.').last]

    {
      build_code: build_code,
      # Cleaned but NOT truncated: the Buildkite select label truncates (see candidate_label);
      # the Slack list wants the full subject.
      subject: sanitize_subject(buildkite_build&.dig('message').to_s.lines.first&.strip),
      pr: buildkite_build && pull_request_number_from_message(buildkite_build['message']),
      age: relative_age(build.uploaded_date, now: now),
      # nil when no Buildkite trunk build matched.
      ci_state: buildkite_build&.dig('state')
    }
  end

  # @param state [String, nil] A Buildkite build state, such as `passed`.
  # @return [String] Plain text for the state. A state without its own wording prints as it is.
  def ci_result_text(state)
    state.to_s.empty? ? UNKNOWN_CI_RESULT : "CI #{state}"
  end

  def ci_result_emoji(state)
    CI_STATE_EMOJI.fetch(state.to_s, UNKNOWN_CI_EMOJI)
  end

  # The option label in the Buildkite select, e.g. `27.7.0.33012 · CI passed · 3h ago · Fix a crash (#26500)`.
  # The fixed-width parts come first so they line up down the list.
  def candidate_label(candidate)
    parts = [candidate[:build_code], ci_result_text(candidate[:ci_state])]
    parts << candidate[:age] unless candidate[:age].nil?
    commit = label_commit(candidate)
    parts << commit unless commit.empty?
    parts.join(' · ')
  end

  # One Slack bullet per candidate, with the same parts as candidate_label plus a CI emoji and a PR link.
  def slack_candidate_line(candidate, github_repo:)
    parts = ["`#{candidate[:build_code]}`", ci_result_text(candidate[:ci_state])]
    parts << "_#{candidate[:age]}_" unless candidate[:age].nil?
    commit = slack_commit(candidate, github_repo: github_repo)
    parts << commit unless commit.empty?
    "• #{ci_result_emoji(candidate[:ci_state])} #{parts.join(' · ')}"
  end

  # The truncated commit subject and PR number, or an empty string when neither is known.
  def label_commit(candidate)
    subject = truncate_label(candidate[:subject])
    candidate[:pr].nil? ? subject : "#{subject} (##{candidate[:pr]})".strip
  end

  # The escaped commit subject and PR link, or an empty string when neither is known.
  def slack_commit(candidate, github_repo:)
    subject = slack_escape(candidate[:subject])
    pr = candidate[:pr]
    pr.nil? ? subject : "#{subject} (<https://github.com/#{github_repo}/pull/#{pr}|##{pr}>)".strip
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
          'label' => ':rocket: Promote selected build to public beta',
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

  # Extracts the squash-merge PR number, e.g. `25704` from `Fix thing (#25704)`. Uses the
  # LAST `(#nnn)` on the subject line: GitHub appends the merge PR there, so an earlier match
  # would be a quoted/reverted PR (`Revert "Fix (#100)" (#200)` → 200, not 100).
  def pull_request_number_from_message(message)
    message.to_s.lines.first.to_s.scan(/\(#(\d+)\)/).last&.first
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

  # Truncates to a one-line length with an ellipsis — for the Buildkite select label, which
  # should stay short. Not applied to the Slack list, which has no width constraint.
  def truncate_label(text, limit: 60)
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

  # A coarse relative age like `3h ago` / `2d ago`, or nil if unparseable.
  def relative_age(iso_timestamp, now: Time.now)
    parsed = parse_time(iso_timestamp)
    return nil if parsed.nil?

    seconds = now - parsed
    return 'just now' if seconds < 60

    minutes = (seconds / 60).floor
    return "#{minutes}m ago" if minutes < 60

    hours = (minutes / 60).floor
    return "#{hours}h ago" if hours < 48

    "#{(hours / 24).floor}d ago"
  rescue StandardError
    nil
  end
end

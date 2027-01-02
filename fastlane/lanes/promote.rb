# frozen_string_literal: true

require 'json'
require 'net/http'
require 'spaceship'

# Promotes an already-uploaded TestFlight build without rebuilding. Each promotion is a
# metadata-only App Store Connect call:
#
#   per-commit  → internal TestFlight (see build.rb)
#   daily 00:00 → `promote_nightly_build`: once per new version → nightly group (warms up Beta App Review)
#   weekly      → `promote_build`: a person picks a trunk build → public beta groups
#
# WordPress and Jetpack share a build code — same CI run (build number) and a marketing
# version resolved jointly across both apps (see `shared_testflight_marketing_version` in
# build.rb) — so one build promotes both and they never drift apart.

PROMOTION_CANDIDATE_LIMIT = 12

# Caps pilot's wait for App Store Connect build processing. We promote builds that
# are already uploaded and processed, so this resolves in seconds (CI #32892 saw
# ~1.3s/app); the cap exists only so a build that never resolves — a wrong/typo'd
# code, a deleted build, a marketing-version mismatch — fails the lane instead of
# hanging BuildWatcher, which polls forever when no timeout is set.
PROMOTION_PROCESSING_TIMEOUT_SECONDS = 15 * 60

# External beta groups, by tier. The public groups differ per app; both apps share a
# single nightly group.
WORDPRESS_PUBLIC_BETA_GROUPS = ['Public Beta Testers'].freeze
JETPACK_PUBLIC_BETA_GROUPS = ['Beta Testers'].freeze
NIGHTLY_BETA_GROUP_NAME = 'Nightly Beta Testers'
NIGHTLY_BETA_GROUPS = [NIGHTLY_BETA_GROUP_NAME].freeze

# Slack mentions cc'd on messages that need someone to act: the build to pick, and any failure.
# A list so the roster can grow. Use the `<@member ID>` form: the webhook posts `@name` as plain text, which
# notifies nobody. Find a member ID in the person's Slack profile, under "Copy member ID".
RELEASE_MANAGERS = ['<@U0391H05X1R>'].freeze # tonyli

# Where the gather lanes write the generated block step and the steps after it (gitignored `build/`).
PROMOTION_STEPS_FILE = File.join(PROJECT_ROOT_FOLDER, 'build', 'promote-steps.yml')

platform :ios do
  # Lists the newest trunk builds in Slack, with their CI results, and opens a block
  # step for a person to pick one. Uploads the steps here (not from the CI script) so
  # it can read back the block step's job id for the Slack unblock-dialog link.
  #
  # @called_by CI (`.buildkite/commands/gather-testflight-candidates.sh`)
  desc 'Gather candidate internal TestFlight builds and open the promotion block step'
  lane :gather_testflight_candidates do
    # Same guard as the promote lanes: a stray off-trunk run shouldn't read App Store
    # Connect, open a block step, or post a candidate list. The rescue below surfaces the
    # refusal to Slack so it isn't a silent red job.
    ensure_promotion_on_trunk!

    candidates = fetch_promotion_candidates

    if candidates.empty?
      # Every trunk commit uploads a build, so an empty list means something upstream needs a look.
      notify_slack(
        ':testflight: *Weekly public beta promotion*: App Store Connect has no processed builds to choose from. Nothing to promote this week.',
        cc_release_managers: true
      )
      UI.important('No promotion candidates found; skipping block step generation.')
      next
    end

    write_promotion_steps_file(PromotionCandidates.promotion_steps_yaml(candidates))
    upload_promotion_steps
    pick_url = promotion_unblock_dialog_url(block_step_key: PromotionCandidates::BLOCK_STEP_KEY, block_label: PromotionCandidates::BLOCK_LABEL)
    post_candidates_to_slack(candidates: candidates, pick_url: pick_url)

    UI.success("Prepared #{candidates.count} promotion candidate(s) and opened the block step.")
  rescue StandardError => e
    # A real failure here should be as visible as the benign "nothing to promote" case;
    # otherwise the weekly run just shows a red job and the channel hears nothing.
    notify_slack(":x: *Weekly public beta promotion* failed before the picker could open: #{e.message}", cc_release_managers: true)
    raise
  end

  # Distributes the chosen build to the public beta group for both apps.
  #
  # @param [String] build_code The four-part build code to promote, e.g. `27.0.0.4571`.
  # @called_by CI (`.buildkite/commands/promote-build-to-public.sh`)
  desc 'Promote an existing internal TestFlight build to public beta (WordPress + Jetpack)'
  lane :promote_build do |build_code: nil|
    # Set once the per-app result has been posted, so the rescue doesn't double-report a
    # failure the result post already covered.
    result_posted = false
    ensure_promotion_on_trunk!

    build_code = build_code.to_s.strip
    UI.user_error!('`build_code` is required, e.g. `build_code:27.0.0.4571`') if build_code.empty?

    app_version = marketing_version_for_build_code(build_code)
    UI.important("Promoting build #{build_code} (version #{app_version}) to public beta for WordPress and Jetpack")

    results = distribute_build_to_apps(
      build_code: build_code,
      app_version: app_version,
      app_groups: public_beta_app_groups,
      expire_other_in_review_builds: true
    )

    post_promotion_result_to_slack(build_code: build_code, app_version: app_version, results: results, tier: 'public beta')
    result_posted = true

    failed = results.reject { |_, result| result[:ok] }.keys
    UI.user_error!("Promotion failed for: #{failed.join(', ')}") unless failed.empty?

    UI.success(promotion_outcome_summary(results, tier: 'public beta', build_code: build_code))
  rescue StandardError => e
    # A failure before the result post (bad build code, App Store Connect outage, off-trunk)
    # would otherwise be a silent red job — surface it to Slack the way gather does. Skip
    # when the result post already reported per-app status, to avoid a duplicate message.
    notify_slack(":x: *Public beta promotion* failed: #{e.message}", cc_release_managers: true) unless result_posted
    raise
  end

  # Submits one build of the newest marketing version to the nightly group for each app
  # that does not yet have an active or approved Beta App Review submission for that version.
  # Runs daily so Apple's first-of-version Beta App Review clears ahead of the weekly pick;
  # stays silent once every app is covered.
  #
  # @called_by CI (`.buildkite/commands/promote-nightly.sh`)
  desc 'Warm up Beta App Review by promoting a build of a new version to nightly beta'
  lane :promote_nightly_build do
    # Set once the per-app result has been posted, so the rescue doesn't double-report a
    # failure the result post already covered.
    result_posted = false
    ensure_promotion_on_trunk!

    builds = app_store_connect_valid_builds
    latest_line = PromotionCandidates.candidate_builds(builds, limit: builds.length)
    if latest_line.empty?
      UI.important('No processed builds in App Store Connect; nothing to promote to nightly.')
      next
    end

    app_version = latest_line.first.pre_release_version&.version
    apps_needing_warmup = nightly_beta_apps.reject do |app|
      app_has_beta_review_submission?(app_identifier: app[:identifier], app_version: app_version)
    end
    if apps_needing_warmup.empty?
      UI.important("Version #{app_version} already has a Beta App Review submission for every app; nothing to promote to nightly.")
      next
    end

    buildkite_index = buildkite_builds_by_number(context: 'Nightly promotion')
    build = PromotionCandidates.nightly_warmup_build(latest_line, buildkite_builds_by_number: buildkite_index)
    build_code = build.version
    UI.important("Promoting #{build_code} (version #{app_version}) to nightly beta for #{apps_needing_warmup.map { |app| app[:name] }.join(', ')}")

    app_groups = apps_needing_warmup.map { |app| app.merge(changelog: "Nightly build #{build_code}.") }
    results = distribute_build_to_apps(
      build_code: build_code,
      app_version: app_version,
      app_groups: app_groups,
      expire_other_in_review_builds: false
    )

    post_promotion_result_to_slack(
      build_code: build_code,
      app_version: app_version,
      results: results,
      tier: 'nightly',
      cc_on_skip: false
    )
    result_posted = true

    failed = results.reject { |_, result| result[:ok] }.keys
    UI.user_error!("Nightly promotion failed for: #{failed.join(', ')}") unless failed.empty?

    UI.success(promotion_outcome_summary(results, tier: 'nightly', build_code: build_code))
  rescue StandardError => e
    # The nightly job runs unattended, so a failure before the result post (App Store
    # Connect outage, off-trunk) must not be a silent red job — surface it to Slack. Skip
    # when the result post already reported per-app status, to avoid a duplicate message.
    notify_slack(":x: *Nightly promotion* failed: #{e.message}", cc_release_managers: true) unless result_posted
    raise
  end
end

#################################################
# Helper Functions
#################################################

# Distributes a build to each app's groups, returning a per-app result: `{ ok: true }` on
# success, `{ ok: true, skipped: true, reason: }` when there's nothing new to submit (another
# build in the train is already in review), or `{ ok: false, error: }` on a real failure. A
# failure for one app doesn't stop the other.
#
# @param app_groups [Array<Hash>] One `{ name:, identifier:, groups:, changelog: }` per app, where `changelog` is the
#   app's "What to Test" text.
# @param expire_other_in_review_builds [Boolean] When true, expire any other in-review build in the same marketing
#   version before submitting so a human-chosen build takes priority over an unattended warm-up build.
def distribute_build_to_apps(build_code:, app_version:, app_groups:, expire_other_in_review_builds: false)
  app_groups.to_h do |app|
    result =
      begin
        promote_existing_build_to_groups(
          app: app,
          app_version: app_version,
          build_code: build_code,
          expire_other_in_review_builds: expire_other_in_review_builds
        )
        { ok: true }
      rescue StandardError => e
        if beta_review_in_progress_error?(e)
          # Apple allows only one build per train (marketing version) in beta review at a
          # time. When `expire_other_in_review_builds` is false (the unattended nightly lane)
          # or another build entered review concurrently, record a non-fatal skip rather than
          # turning the job red.
          UI.important("Skipping #{app[:name]} (#{build_code}): #{e.message}")
          { ok: true, skipped: true, reason: e.message }
        else
          UI.error("Failed to promote #{app[:name]} (#{build_code}): #{e.message}")
          { ok: false, error: e.message }
        end
      end
    [app[:name], result]
  end
end

# True when App Store Connect refused the beta-review submission because another build in the
# same train (marketing version) is already waiting for or in review. Apple permits only one
# build per train in review at a time; since the promotion lanes don't expire the in-flight
# submission, this is an expected, transient condition — not a promotion failure. Matched on
# the App Store Connect error text surfaced through Spaceship ("Another build is in review. -
# Another build in the same train is already in beta review. …"); a wording change would only
# revert to the previous behavior (a red job), never cause a wrong promotion.
def beta_review_in_progress_error?(error)
  message = error.message.to_s
  message.match?(/already in beta review/i) || message.match?(/another build is in review/i)
end

# Reads each app's "What to Test" text up front, so a missing release note file fails the lane before either app is
# promoted.
def public_beta_app_groups
  [
    {
      name: 'WordPress',
      identifier: WORDPRESS_BUNDLE_IDENTIFIER,
      groups: WORDPRESS_PUBLIC_BETA_GROUPS,
      changelog: StaticReleaseNotes.default_text('wordpress')
    },
    {
      name: 'Jetpack',
      identifier: JETPACK_BUNDLE_IDENTIFIER,
      groups: JETPACK_PUBLIC_BETA_GROUPS,
      changelog: StaticReleaseNotes.default_text('jetpack')
    }
  ]
end

def nightly_beta_apps
  [
    { name: 'WordPress', identifier: WORDPRESS_BUNDLE_IDENTIFIER, groups: NIGHTLY_BETA_GROUPS },
    { name: 'Jetpack', identifier: JETPACK_BUNDLE_IDENTIFIER, groups: NIGHTLY_BETA_GROUPS }
  ]
end

# `distribute_only: true` locates the existing build (by marketing version + build
# code) and adds it to the named external groups for beta review — no new binary.
def promote_existing_build_to_groups(app:, app_version:, build_code:, expire_other_in_review_builds: false)
  # Verify groups first: pilot silently skips any group name it can't match (reporting
  # success while distributing to zero testers), so we fail loudly before expiring or submitting.
  verify_beta_groups_exist!(app_identifier: app[:identifier], group_names: app[:groups])

  expire_competing_in_review_builds(app: app, app_version: app_version, build_code: build_code) if expire_other_in_review_builds

  upload_to_testflight(
    api_key: app_store_connect_api_key,
    app_identifier: app[:identifier],
    app_platform: 'ios',
    app_version: app_version,
    build_number: build_code,
    distribute_only: true,
    distribute_external: true,
    notify_external_testers: true,
    submit_beta_review: true,
    groups: app[:groups],
    changelog: app.fetch(:changelog),
    # Fail (rather than hang forever) if the build never resolves — see PROMOTION_PROCESSING_TIMEOUT_SECONDS.
    wait_processing_timeout_duration: PROMOTION_PROCESSING_TIMEOUT_SECONDS,
    # Always false: pilot's own flag expires the first in-review build without excluding `build_code` itself,
    # which would expire the build being promoted on a retry or same-build pick. Competing builds are expired
    # above when `expire_other_in_review_builds` is true.
    reject_build_waiting_for_review: false
  )
end

# True when `app_version` already has a non-expired build in or past Beta App Review for `app_identifier`.
def app_has_beta_review_submission?(app_identifier:, app_version:)
  builds = app_store_connect_beta_review_builds(
    app_identifier: app_identifier,
    app_version: app_version,
    states: PromotionCandidates::BETA_REVIEW_COVERED_STATES
  )
  PromotionCandidates.beta_review_covered?(builds)
end

# Expires any other in-review build of `app_version` so the hand-picked `build_code` can enter Beta App Review.
def expire_competing_in_review_builds(app:, app_version:, build_code:)
  builds = app_store_connect_beta_review_builds(
    app_identifier: app[:identifier],
    app_version: app_version,
    states: PromotionCandidates::BETA_REVIEW_IN_PROGRESS_STATES
  )
  PromotionCandidates.competing_in_review_builds(builds, build_code: build_code).each do |competing|
    UI.important("Expiring competing in-review #{app[:name]} build #{competing.version} (version #{app_version}) before promoting #{build_code}")
    competing.expire!
  end
end

# Non-expired builds of `app_version` whose Beta App Review submission is in one of `states`.
def app_store_connect_beta_review_builds(app_identifier:, app_version:, states:)
  Spaceship::ConnectAPI.get_builds(
    filter: {
      app: app_store_connect_app(app_identifier).id,
      'preReleaseVersion.version' => app_version,
      'expired' => false,
      'betaAppReviewSubmission.betaReviewState' => states.join(',')
    },
    includes: 'betaAppReviewSubmission',
    limit: 50
  ).to_models
rescue StandardError => e
  UI.user_error!("Unable to check Beta App Review builds for #{app_identifier} (#{app_version}): #{e.message}")
end

# Confirms every named group exists for the app before we hand it to pilot, which
# would otherwise drop unknown group names without error (reporting success while
# distributing to no one). Raises so the per-app result is recorded as a failure.
def verify_beta_groups_exist!(app_identifier:, group_names:)
  existing = app_store_connect_app(app_identifier).get_beta_groups.map(&:name)
  missing = group_names - existing
  return if missing.empty?

  UI.user_error!("Beta group(s) #{missing.join(', ')} not found for #{app_identifier} in App Store Connect (found: #{existing.join(', ')})")
end

# Resolves a build's authoritative marketing version (CFBundleShortVersionString) from
# App Store Connect by its build code. distribute_only matches on this value exactly, so we
# look it up rather than guessing from the build code's parts — guessing breaks for any
# version that isn't two-part (e.g. hotfixes like `27.0.1`). Doubles as an existence check:
# an unknown build code fails here, fast, instead of hanging the distribute step.
def marketing_version_for_build_code(build_code)
  build =
    begin
      Spaceship::ConnectAPI::Build.all(
        app_id: app_store_connect_app.id,
        build_number: build_code,
        includes: 'preReleaseVersion',
        limit: 1
      ).first
    rescue StandardError => e
      UI.user_error!("Unable to look up build #{build_code} in App Store Connect: #{e.message}")
    end

  version = build&.pre_release_version&.version
  UI.user_error!("No build #{build_code} found in App Store Connect (or it has no marketing version).") if version.to_s.empty?
  version
end

# The promote lanes distribute to real external testers and can be run by hand, so they must
# only ever promote from the scheduled `trunk` jobs. Any other branch — or a local run — is a
# mistake: fail loudly before touching App Store Connect.
def ensure_promotion_on_trunk!
  branch = ENV.fetch('BUILDKITE_BRANCH', '')
  return if branch == DEFAULT_BRANCH

  UI.user_error!("Promotion only runs on `#{DEFAULT_BRANCH}` (current branch: #{branch.empty? ? 'none' : "`#{branch}`"}). Refusing to proceed.")
end

def fetch_promotion_candidates
  builds = PromotionCandidates.candidate_builds(app_store_connect_valid_builds, limit: PROMOTION_CANDIDATE_LIMIT)
  return [] if builds.empty?

  buildkite_index = buildkite_builds_by_number
  builds.map { |build| PromotionCandidates.candidate(build, buildkite_builds_by_number: buildkite_index) }
end

# Resolves a Spaceship app by bundle id (defaults to WordPress). WordPress and
# Jetpack share a build code, so the default is enough to enumerate candidates;
# the per-app beta-group check passes each identifier explicitly.
def app_store_connect_app(bundle_identifier = WORDPRESS_BUNDLE_IDENTIFIER)
  unless @app_store_connect_token_set
    Spaceship::ConnectAPI.token = Spaceship::ConnectAPI::Token.create(**app_store_connect_api_key)
    @app_store_connect_token_set = true
  end

  (@app_store_connect_apps ||= {})[bundle_identifier] ||= begin
    app = Spaceship::ConnectAPI::App.find(bundle_identifier)
    UI.user_error!("Could not find app #{bundle_identifier} in App Store Connect") if app.nil?
    app
  end
end

# Newest processed builds, the pool for the public beta candidates. Fetches a
# single newest-first page: Build.all / app.get_builds internally `.all_pages` through the
# *entire* matching history (the `limit:` only sizes each page), but we only need the most
# recent few, so we call the client directly and take one page.
def app_store_connect_valid_builds
  Spaceship::ConnectAPI.get_builds(
    filter: { app: app_store_connect_app.id, processingState: 'VALID' },
    includes: 'preReleaseVersion',
    sort: '-uploadedDate',
    limit: 50
  ).to_models
rescue StandardError => e
  UI.user_error!("Unable to list builds from App Store Connect: #{e.message}")
end

# Recent trunk builds keyed by build number, for adding the commit subject and CI result to candidates. Best-effort.
def buildkite_builds_by_number(context: 'Weekly public beta promotion')
  buildkite_recent_trunk_builds.each_with_object({}) do |build, index|
    number = build['number']
    index[number.to_s] = build unless number.nil?
  end
rescue StandardError => e
  message = "Could not fetch Buildkite builds (#{e.message}). Continuing without commit or CI details."
  UI.important(message)
  notify_slack(":warning: *#{context}*: #{message}")
  {}
end

def buildkite_recent_trunk_builds
  org = ENV.fetch('BUILDKITE_ORGANIZATION_SLUG', BUILDKITE_ORGANIZATION)
  pipeline = ENV.fetch('BUILDKITE_PIPELINE_SLUG', BUILDKITE_PIPELINE)

  uri = URI("https://api.buildkite.com/v2/organizations/#{org}/pipelines/#{pipeline}/builds")
  # Builds in every state, so each candidate can show its CI result. 100 is the API's maximum page size.
  uri.query = URI.encode_www_form(branch: DEFAULT_BRANCH, per_page: 100)

  response = buildkite_api_get(uri)
  UI.user_error!("Buildkite API request failed (#{response.code}): #{response.body}") unless response.is_a?(Net::HTTPSuccess)

  JSON.parse(response.body)
rescue StandardError => e
  UI.user_error!("Unable to fetch recent builds from Buildkite: #{e.message}")
end

def buildkite_api_get(uri)
  request = Net::HTTP::Get.new(uri)
  request['Authorization'] = "Bearer #{buildkite_api_token}"
  Net::HTTP.start(uri.hostname, uri.port, use_ssl: true) { |http| http.request(request) }
end

# A Buildkite API token with `read_builds` scope — `BUILDKITE_API_TOKEN` on CI,
# `BUILDKITE_TOKEN` locally (see fastlane/env/user.env-example). Deliberately does
# NOT borrow the Claude-analysis token: that secret is scoped to a different
# integration/queue and reusing it couples this flow to unrelated infrastructure.
def buildkite_api_token
  token = ENV.fetch('BUILDKITE_API_TOKEN', nil) || ENV.fetch('BUILDKITE_TOKEN', nil)
  UI.user_error!('No Buildkite API token found. Set `BUILDKITE_API_TOKEN` (or `BUILDKITE_TOKEN`).') if token.to_s.empty?
  token
end

# Posts to Slack without letting a webhook hiccup abort the caller. Promotion outcomes
# (and the live block step) shouldn't hinge on the notification succeeding — and a failed
# result post must not swallow the explicit UI.user_error! the caller raises afterward.
# Pass `cc_release_managers: true` for a message someone has to act on.
def notify_slack(message, cc_release_managers: false)
  message = "#{message.rstrip}\n\n#{release_managers_footer}" if cc_release_managers
  send_slack_message(message: message)
rescue StandardError => e
  UI.important("Slack notification failed (#{e.message}); continuing without it.")
end

def release_managers_footer
  "cc Release Managers: #{RELEASE_MANAGERS.join(', ')}"
end

def write_promotion_steps_file(steps_yaml)
  FileUtils.mkdir_p(File.dirname(PROMOTION_STEPS_FILE))
  File.write(PROMOTION_STEPS_FILE, steps_yaml)
  UI.message("Wrote the promotion steps to #{PROMOTION_STEPS_FILE}")
end

# Source `shared-pipeline-vars` first so `$CI_TOOLKIT_PLUGIN` is interpolated.
def upload_promotion_steps
  sh('bash', '-c', "cd '#{PROJECT_ROOT_FOLDER}' && source .buildkite/shared-pipeline-vars && buildkite-agent pipeline upload build/promote-steps.yml")
end

# The block step's unblock-dialog URL, or nil (callers fall back to the build URL).
#
# @param block_step_key [String] The `key` of the uploaded block step.
# @param block_label [String] The block step's label, matched only when the API doesn't return the step key.
def promotion_unblock_dialog_url(block_step_key:, block_label:)
  org = ENV.fetch('BUILDKITE_ORGANIZATION_SLUG', BUILDKITE_ORGANIZATION)
  pipeline = ENV.fetch('BUILDKITE_PIPELINE_SLUG', BUILDKITE_PIPELINE)
  build_number = ENV.fetch('BUILDKITE_BUILD_NUMBER', nil)
  return nil if build_number.nil?

  job_id = block_step_job_id(org: org, pipeline: pipeline, build_number: build_number, block_step_key: block_step_key, block_label: block_label)
  return nil if job_id.nil?

  # Deliberately the `…/jobs/<id>/unblock_dialog` deep link, NOT the job's canonical
  # `web_url`: a blocked manual job is auto-hidden on the build page, so its `web_url`
  # doesn't actually surface the step. This dialog URL opens the picker directly.
  #
  # The `buildkite.com/organizations/<org>/pipelines/<pipeline>/…` path is correct and
  # intentional: it's the Buildkite *web* route for the unblock dialog (verified working).
  # It deliberately mirrors the REST API path shape (`api.buildkite.com/v2/organizations/…`)
  # but is a distinct, valid web-app URL — don't "simplify" it to the bare
  # `buildkite.com/<org>/<pipeline>/builds/<n>` build-page form, which can't surface the step.
  "https://buildkite.com/organizations/#{org}/pipelines/#{pipeline}/builds/#{build_number}/jobs/#{job_id}/unblock_dialog"
end

# Polls the build for the just-uploaded block step's job id (it takes a moment to register).
def block_step_job_id(org:, pipeline:, build_number:, block_step_key:, block_label:)
  uri = URI("https://api.buildkite.com/v2/organizations/#{org}/pipelines/#{pipeline}/builds/#{build_number}")

  5.times do |attempt|
    job = find_promotion_block_job(uri, block_step_key: block_step_key, block_label: block_label)
    return job['id'] if job

    sleep(2) unless attempt == 4
  end

  UI.important('Could not resolve the promotion block step job id; Slack will link to the build instead.')
  nil
rescue StandardError => e
  UI.important("Error resolving the block step job id (#{e.message}); Slack will link to the build instead.")
  nil
end

def find_promotion_block_job(uri, block_step_key:, block_label:)
  response = buildkite_api_get(uri)
  return nil unless response.is_a?(Net::HTTPSuccess)

  manual_jobs = JSON.parse(response.body).fetch('jobs', []).select { |job| job['type'] == 'manual' }

  # Match on the stable step key the block was generated with; fall back to the emoji-prefixed
  # label only if the API didn't surface a step key, so a second manual step whose label merely
  # contains ours can't shadow the match.
  manual_jobs.find { |job| job['step_key'] == block_step_key } ||
    manual_jobs.find { |job| job['label'].to_s.include?(block_label) }
end

# Posts the candidate list. Links straight to the unblock dialog when we resolved the block
# step's job id; otherwise says so explicitly and points at the build, so a degraded link
# (job id didn't register in time — see block_step_job_id) isn't mistaken for the picker.
def post_candidates_to_slack(candidates:, pick_url: nil)
  build_url = ENV.fetch('BUILDKITE_BUILD_URL', nil)

  candidate_lines = candidates.map { |candidate| PromotionCandidates.slack_candidate_line(candidate) }

  choose_line =
    if pick_url
      "\n\n:point_right: <#{pick_url}|Choose a build to promote>"
    elsif build_url
      "\n\n:warning: Couldn't deep-link to the picker — open <#{build_url}|the build> and unblock the promotion step to choose a build."
    else
      ''
    end

  notify_slack(
    <<~MSG,
      :testflight: *Weekly public beta promotion*: choose a build to release to public beta testers (WordPress + Jetpack).#{choose_line}

      *Candidates, newest first:*
      #{candidate_lines.join("\n")}
    MSG
    cc_release_managers: true
  )
end

# Classifies one app's promotion result: :failed on a real error, :skipped when there was
# nothing new to submit (a build in the train is already in review), or :promoted on success.
# The single source of truth for what a result means, shared by every render site below.
def promotion_state(result)
  return :failed unless result[:ok]
  return :skipped if result[:skipped]

  :promoted
end

# The app names whose promotion ended in the given state (see promotion_state).
def promotion_apps_in_state(results, state)
  results.select { |_, result| promotion_state(result) == state }.keys
end

# A concise end-of-lane success log reflecting what actually happened per app: which apps
# were promoted, and which were skipped because a build in the train is already in review.
# Only reached once real failures have been ruled out, so every result is one or the other.
#
# @param tier [String] The audience the build went to, as it reads in a sentence, e.g. `public beta`.
def promotion_outcome_summary(results, tier:, build_code:)
  promoted = promotion_apps_in_state(results, :promoted)
  skipped = promotion_apps_in_state(results, :skipped)

  parts = []
  parts << "promoted to #{tier}: #{promoted.join(', ')}" unless promoted.empty?
  parts << "skipped (already in review): #{skipped.join(', ')}" unless skipped.empty?
  "#{build_code} — #{parts.join('; ')}"
end

# Posts the per-app outcome of a promotion — submitted, skipped (nothing new to submit), or failed.
#
# @param tier [String] See promotion_outcome_summary, e.g. `public beta` or `nightly`.
# @param cc_on_skip [Boolean] Whether a skipped app should mention release managers.
def post_promotion_result_to_slack(build_code:, app_version:, results:, tier: 'public beta', cc_on_skip: true)
  status_lines = results.map { |app, result| promotion_status_line(app: app, result: result, tier: tier) }
  needs_attention = results.values.any? do |result|
    state = promotion_state(result)
    state == :failed || (cc_on_skip && state == :skipped)
  end

  notify_slack(
    <<~MSG,
      #{promotion_result_header(results: results, tier: tier)} — `#{build_code}` (#{app_version})

      #{status_lines.join("\n")}
    MSG
    cc_release_managers: needs_attention
  )
end

# One Slack bullet for a single app's promotion outcome.
def promotion_status_line(app:, result:, tier:)
  case promotion_state(result)
  when :failed then "• #{app}: :x: #{result[:error]}"
  when :skipped then "• #{app}: :fast_forward: skipped — #{result[:reason]}"
  else "• #{app}: :white_check_mark: submitted to #{tier}"
  end
end

# The header for the result post: an error if any app failed; a success that names any apps
# skipped (a build in the train is already in review) when some promoted and some didn't — so a
# partial result isn't dressed as a clean success on the human-picked weekly lane, which has no
# auto-retry; a plain success when every app promoted; or a "nothing new" note when every app
# was skipped.
def promotion_result_header(results:, tier:)
  states = results.values.map { |result| promotion_state(result) }

  if states.include?(:failed)
    ":warning: *#{tier.capitalize} promotion finished with errors*"
  elsif states.include?(:promoted) && states.include?(:skipped)
    skipped = promotion_apps_in_state(results, :skipped).join(', ')
    ":rocket: *Promoted to #{tier} — skipped #{skipped} (already in review)*"
  elsif states.include?(:promoted)
    ":rocket: *Promoted to #{tier}*"
  else
    ":fast_forward: *#{tier.capitalize} promotion — nothing new to submit*"
  end
end

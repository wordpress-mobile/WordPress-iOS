# frozen_string_literal: true

require 'json'
require 'net/http'
require 'spaceship'

# Submits a public beta build to App Store review without rebuilding:
#
#   Wednesday → `promote_build` (promote.rb): a person picks a trunk build → public beta
#   Monday    → `gather_app_store_candidate`: offers the newest public beta build, a person confirms
#               → `submit_build_for_app_store_review`
#
# Reuses the Slack, Buildkite and App Store Connect helpers in promote.rb.

# The App Store submission per app. `app` is the StaticReleaseNotes folder name.
APP_STORE_SUBMISSION_APPS = [
  { name: 'WordPress', identifier: WORDPRESS_BUNDLE_IDENTIFIER, app: 'wordpress' },
  { name: 'Jetpack', identifier: JETPACK_BUNDLE_IDENTIFIER, app: 'jetpack' }
].freeze

platform :ios do
  # Offers the newest WordPress public beta build for App Store review in Slack and opens a Yes/No block step, unless
  # there is nothing to release. Uploads the steps here (not from the CI script) so it can read back the block step's
  # job id for the Slack link.
  #
  # @called_by CI (`.buildkite/commands/gather-app-store-candidate.sh`)
  desc 'Offer the newest public beta build for App Store review and open the confirmation block step'
  lane :gather_app_store_candidate do
    ensure_promotion_on_trunk!

    build = newest_public_beta_build
    candidate = build && app_store_candidate(build)
    apps = candidate ? app_store_facts(build_code: candidate[:build_code]) : []

    nothing = AppStoreSubmission.nothing_to_release(candidate: candidate, apps: apps, beta_groups: WORDPRESS_PUBLIC_BETA_GROUPS)
    if nothing
      notify_slack(AppStoreSubmission.nothing_to_release_message(nothing[:reason]), cc_release_managers: nothing[:needs_person])
      UI.important("Nothing to release: #{nothing[:reason]}")
      next
    end

    write_promotion_steps_file(AppStoreSubmission.steps_yaml(build_code: candidate[:build_code], marketing_version: candidate[:marketing_version]))
    upload_promotion_steps
    confirm_url = promotion_unblock_dialog_url(block_step_key: AppStoreSubmission::BLOCK_STEP_KEY, block_label: AppStoreSubmission::BLOCK_LABEL)
    notify_slack(
      AppStoreSubmission.offer_message(
        candidate: candidate,
        apps: apps,
        confirm_url: confirm_url,
        build_url: ENV.fetch('BUILDKITE_BUILD_URL', nil),
        github_repo: GITHUB_REPO
      ),
      cc_release_managers: true
    )

    UI.success("Offered #{candidate[:build_code]} for App Store review and opened the block step.")
  rescue StandardError => e
    notify_slack(":x: *Weekly App Store submission* failed before the confirmation could open: #{e.message}", cc_release_managers: true)
    raise
  end

  # Submits the build to App Store review for WordPress and Jetpack, each on its own: one app's failure doesn't stop
  # the other, and an app whose build is already submitted is skipped, so the step can be re-run.
  #
  # @param [String] build_code The four-part build code to submit, e.g. `27.8.0.33012`.
  # @called_by CI (`.buildkite/commands/submit-build-for-app-store-review.sh`)
  desc 'Submit an existing build to App Store review (WordPress + Jetpack)'
  lane :submit_build_for_app_store_review do |build_code: nil|
    # Set once the per-app result has been posted, so the rescue doesn't report a failure twice.
    result_posted = false
    ensure_promotion_on_trunk!

    build_code = build_code.to_s.strip
    unless AppStoreSubmission.valid_build_code?(build_code)
      UI.user_error!("`build_code` must be a four-part build code, e.g. `build_code:27.8.0.33012` (got #{build_code.inspect})")
    end

    marketing_version = marketing_version_for_build_code(build_code)
    UI.important("Submitting build #{build_code} (version #{marketing_version}) to App Store review for WordPress and Jetpack")

    results = APP_STORE_SUBMISSION_APPS.to_h do |app|
      [app[:name], submit_app_for_app_store_review(app: app, build_code: build_code, marketing_version: marketing_version)]
    end

    notify_slack(
      AppStoreSubmission.result_message(build_code: build_code, marketing_version: marketing_version, results: results),
      cc_release_managers: AppStoreSubmission.result_needs_attention?(results)
    )
    result_posted = true

    failed = results.reject { |_, result| result[:ok] }.keys
    UI.user_error!("App Store submission failed for: #{failed.join(', ')}") unless failed.empty?

    UI.success("Finished the App Store submission of #{build_code}.")
  rescue StandardError => e
    notify_slack(":x: *App Store submission* failed: #{e.message}", cc_release_managers: true) unless result_posted
    raise
  end
end

#################################################
# Helper Functions
#################################################

# The newest processed build in the WordPress public beta groups, or nil.
def newest_public_beta_build
  app = app_store_connect_app
  group_ids = app.get_beta_groups.select { |group| WORDPRESS_PUBLIC_BETA_GROUPS.include?(group.name) }.map(&:id)
  UI.user_error!("Beta group(s) #{WORDPRESS_PUBLIC_BETA_GROUPS.join(', ')} not found for #{WORDPRESS_BUNDLE_IDENTIFIER} in App Store Connect") if group_ids.empty?

  # One page: the newest build is all we need (see app_store_connect_valid_builds).
  Spaceship::ConnectAPI.get_builds(
    filter: { app: app.id, betaGroups: group_ids.join(','), processingState: 'VALID' },
    includes: 'preReleaseVersion',
    sort: '-uploadedDate',
    limit: 1
  ).to_models.first
end

# The build as a PromotionCandidates candidate, with its marketing version, and its commit, PR and CI result when the
# Buildkite build that uploaded it can be found.
def app_store_candidate(build)
  buildkite_build = trunk_buildkite_build_or_nil(build.version)
  index = buildkite_build ? { AppStoreSubmission.buildkite_build_number(build.version) => buildkite_build } : {}
  PromotionCandidates.candidate(build, buildkite_builds_by_number: index).merge(marketing_version: build.pre_release_version&.version.to_s)
end

# The trunk Buildkite build that uploaded `build_code`, or nil when it can't be found. Best-effort: the offer then
# shows the commit and CI result as unknown.
def trunk_buildkite_build_or_nil(build_code)
  buildkite_build = fetch_buildkite_build(AppStoreSubmission.buildkite_build_number(build_code))
  return buildkite_build if AppStoreSubmission.uploaded_build_code?(buildkite_build, build_code: build_code, branch: DEFAULT_BRANCH)

  UI.important("No trunk Buildkite build uploaded #{build_code}; its commit and CI result are unknown.")
  nil
rescue StandardError => e
  UI.important("Could not fetch the Buildkite build for #{build_code} (#{e.message}); its commit and CI result are unknown.")
  nil
end

def fetch_buildkite_build(number)
  org = ENV.fetch('BUILDKITE_ORGANIZATION_SLUG', BUILDKITE_ORGANIZATION)
  pipeline = ENV.fetch('BUILDKITE_PIPELINE_SLUG', BUILDKITE_PIPELINE)
  uri = URI("https://api.buildkite.com/v2/organizations/#{org}/pipelines/#{pipeline}/builds/#{number}")

  response = buildkite_api_get(uri)
  UI.user_error!("Buildkite API request for build ##{number} failed (#{response.code})") unless response.is_a?(Net::HTTPSuccess)

  JSON.parse(response.body)
end

# The facts shown in the offer, per app. Each fact that can't be fetched is AppStoreSubmission::UNKNOWN.
def app_store_facts(build_code:)
  APP_STORE_SUBMISSION_APPS.map do |app|
    {
      name: app[:name],
      versions: fact_or_unknown("#{app[:name]} App Store versions") { app_store_versions(app[:identifier]) },
      beta_state: fact_or_unknown("#{app[:name]} beta review state") { external_beta_state(app[:identifier], build_code) }
    }
  end
end

def fact_or_unknown(description)
  yield
rescue StandardError => e
  UI.important("Could not fetch the #{description} (#{e.message}); showing it as unknown.")
  AppStoreSubmission::UNKNOWN
end

# The app's current App Store versions (every state except replaced) as AppStoreSubmission version hashes.
def app_store_versions(bundle_identifier)
  app_store_connect_app(bundle_identifier).get_app_store_versions(
    filter: { appVersionState: AppStoreSubmission::CURRENT_STATES.join(','), platform: Spaceship::ConnectAPI::Platform::IOS },
    includes: 'build'
  ).map do |version|
    { version: version.version_string, state: version.app_version_state, build_code: version.build&.version }
  end
end

# The build's external TestFlight state, such as `BETA_APPROVED`, or nil when the app has no build with this code.
def external_beta_state(bundle_identifier, build_code)
  build = Spaceship::ConnectAPI.get_builds(
    filter: { app: app_store_connect_app(bundle_identifier).id, version: build_code },
    includes: 'buildBetaDetail',
    limit: 1
  ).to_models.first
  return nil if build.nil?

  build.build_beta_detail&.external_build_state || AppStoreSubmission::UNKNOWN
end

# Submits one app's build, returning a per-app result like distribute_build_to_apps does.
def submit_app_for_app_store_review(app:, build_code:, marketing_version:)
  versions = app_store_versions(app[:identifier])
  plan = AppStoreSubmission.submission_plan(versions, build_code: build_code, marketing_version: marketing_version)
  unless plan[:action] == :submit
    UI.important("Not submitting #{app[:name]}: #{plan[:reason]}")
    return AppStoreSubmission.plan_result(plan)
  end

  upload_release_notes_and_submit(app: app, build_code: build_code, marketing_version: marketing_version)
  { ok: true }
rescue StandardError => e
  UI.error("Failed to submit #{app[:name]} (#{build_code}): #{e.message}")
  { ok: false, error: e.message }
end

# Creates or renames the editable App Store version to `marketing_version`, sets only its "What's New", attaches the
# build and submits it. `metadata_path` holds only release notes, so no other listing field is sent.
def upload_release_notes_and_submit(app:, build_code:, marketing_version:)
  upload_to_app_store(
    api_key: app_store_connect_api_key,
    app_identifier: app[:identifier],
    app_version: marketing_version,
    build_number: build_code,
    metadata_path: StaticReleaseNotes.directory(app[:app]),
    skip_screenshots: true,
    skip_binary_upload: true,
    submit_for_review: true,
    # A person releases the approved version.
    automatic_release: false,
    phased_release: true,
    # Skips the HTML preview, which waits for a person to confirm.
    force: true,
    # Precheck can't check in-app purchases with an API key and fails if asked to.
    precheck_include_in_app_purchases: false
  )
end

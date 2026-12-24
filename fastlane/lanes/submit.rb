# frozen_string_literal: true

require 'json'
require 'net/http'
require 'spaceship'

# Submits a public beta build to App Store review without rebuilding:
#
#   Wednesday → `promote_build` (promote.rb): a person picks a trunk build → public beta
#   Monday    → `gather_app_store_candidates`: lists the public beta builds, a person chooses one or none
#               → `submit_build_for_app_store_review` → `finalize_app_store_submission`
#
# Reuses the Slack, Buildkite and App Store Connect helpers in promote.rb.

# The App Store submission per app. `app` is the StaticReleaseNotes folder name.
APP_STORE_SUBMISSION_APPS = [
  { name: 'WordPress', identifier: WORDPRESS_BUNDLE_IDENTIFIER, app: 'wordpress' },
  { name: 'Jetpack', identifier: JETPACK_BUNDLE_IDENTIFIER, app: 'jetpack' }
].freeze

platform :ios do
  # Lists the WordPress public beta builds newer than the live version in Slack, with what is known about each, and
  # opens a block step for a person to choose one or none, unless there is nothing to release. Uploads the steps here
  # (not from the CI script) so it can read back the block step's job id for the Slack link.
  #
  # @called_by CI (`.buildkite/commands/gather-app-store-candidates.sh`)
  desc 'List the public beta builds for App Store review and open the block step to choose one'
  lane :gather_app_store_candidates do
    ensure_promotion_on_trunk!

    apps = app_store_facts
    builds = AppStoreSubmission.candidate_builds(
      wordpress_public_beta_builds,
      live_version: AppStoreSubmission.reference_live_version(apps),
      limit: PROMOTION_CANDIDATE_LIMIT
    )
    candidates = app_store_candidates(builds)

    nothing = AppStoreSubmission.nothing_to_release(candidates: candidates, apps: apps, beta_groups: WORDPRESS_PUBLIC_BETA_GROUPS)
    if nothing
      notify_slack(AppStoreSubmission.nothing_to_release_message(nothing[:reason]), cc_release_managers: nothing[:needs_person])
      UI.important("Nothing to release: #{nothing[:reason]}")
      next
    end

    write_promotion_steps_file(AppStoreSubmission.steps_yaml(candidates: candidates, apps: apps))
    upload_promotion_steps
    pick_url = promotion_unblock_dialog_url(block_step_key: AppStoreSubmission::BLOCK_STEP_KEY, block_label: AppStoreSubmission::BLOCK_LABEL)
    notify_slack(
      AppStoreSubmission.candidates_message(
        candidates: candidates,
        apps: apps,
        pick_url: pick_url,
        build_url: ENV.fetch('BUILDKITE_BUILD_URL', nil)
      ),
      cc_release_managers: true
    )

    UI.success("Listed #{candidates.count} build(s) for App Store review and opened the block step.")
  rescue StandardError => e
    notify_slack(":x: *Weekly App Store submission* failed before the picker could open: #{e.message}", cc_release_managers: true)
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

  # Creates a draft GitHub release for the submitted version, targeting the commit the build came from. There is no
  # version bump: trunk builds read their marketing version from App Store Connect. Safe to re-run: an existing
  # release for the version or the commit is reported instead of creating another.
  #
  # @param [String] build_code The four-part build code that was submitted, e.g. `27.8.0.33012`.
  # @called_by CI (`.buildkite/commands/finalize-app-store-submission.sh`)
  desc 'Create a draft GitHub release for a build submitted to App Store review'
  lane :finalize_app_store_submission do |build_code: nil|
    ensure_promotion_on_trunk!

    build_code = build_code.to_s.strip
    unless AppStoreSubmission.valid_build_code?(build_code)
      UI.user_error!("`build_code` must be a four-part build code, e.g. `build_code:27.8.0.33012` (got #{build_code.inspect})")
    end

    marketing_version = marketing_version_for_build_code(build_code)
    commit = release_commit_for_build_code(build_code: build_code, marketing_version: marketing_version)

    existing = GithubReleaseDraft.existing_release(github_releases, version: marketing_version, commit: commit)
    if existing
      UI.important("A GitHub release for #{marketing_version} or #{commit} already exists: #{existing[:html_url]}")
      notify_slack(GithubReleaseDraft.existing_message(existing, version: marketing_version))
      next
    end

    url = create_github_release(
      repository: GITHUB_REPO,
      version: marketing_version,
      target: commit,
      release_assets: [],
      prerelease: false,
      is_draft: true
    )
    notify_slack(GithubReleaseDraft.created_message(version: marketing_version, url: url))
  rescue StandardError => e
    notify_slack(GithubReleaseDraft.failure_message(build_code: build_code, error: e.message), cc_release_managers: true)
    raise
  end
end

#################################################
# Helper Functions
#################################################

# The newest processed builds in the WordPress public beta groups, newest first. One page, as in
# app_store_connect_valid_builds: only the newest builds can be newer than the live version.
def wordpress_public_beta_builds
  Spaceship::ConnectAPI.get_builds(
    filter: {
      app: app_store_connect_app.id,
      betaGroups: public_beta_group_ids(WORDPRESS_BUNDLE_IDENTIFIER, WORDPRESS_PUBLIC_BETA_GROUPS).join(','),
      processingState: 'VALID'
    },
    includes: 'preReleaseVersion,buildBetaDetail',
    sort: '-uploadedDate',
    limit: 50
  ).to_models
end

def public_beta_group_ids(bundle_identifier, group_names)
  group_ids = app_store_connect_app(bundle_identifier).get_beta_groups.select { |group| group_names.include?(group.name) }.map(&:id)
  UI.user_error!("Beta group(s) #{group_names.join(', ')} not found for #{bundle_identifier} in App Store Connect") if group_ids.empty?

  group_ids
end

# The builds as AppStoreSubmission candidates. Each fact is best-effort: one that can't be fetched is shown as unknown.
def app_store_candidates(builds)
  jetpack_group_ids = fact_or_unknown('Jetpack public beta groups') { public_beta_group_ids(JETPACK_BUNDLE_IDENTIFIER, JETPACK_PUBLIC_BETA_GROUPS) }
  builds.map { |build| app_store_candidate(build, jetpack_group_ids: jetpack_group_ids) }
end

# The build as a PromotionCandidates candidate, plus its marketing version, its beta review state in each app, and who
# picked it for public beta. The commit subject and CI result come from the Buildkite build that uploaded it.
def app_store_candidate(build, jetpack_group_ids:)
  build_code = build.version
  buildkite_build = trunk_buildkite_build_or_nil(build_code)
  index = buildkite_build ? { AppStoreSubmission.buildkite_build_number(build_code) => buildkite_build } : {}

  PromotionCandidates.candidate(build, buildkite_builds_by_number: index).merge(
    marketing_version: build.pre_release_version&.version.to_s,
    beta_states: {
      # The build came from the WordPress public beta groups, so only Jetpack's membership needs a lookup.
      'WordPress' => build.build_beta_detail&.external_build_state || AppStoreSubmission::UNKNOWN,
      'Jetpack' => jetpack_public_beta_state(build_code, jetpack_group_ids)
    },
    pick: public_beta_pick_or_unknown(build_code)
  )
end

# The trunk Buildkite build that uploaded `build_code`, or nil when it can't be found. Best-effort: the list then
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

# Who picked `build_code` for public beta (see PromotionCandidates.public_beta_pick), nil when no pick is found, or
# UNKNOWN when the Buildkite builds can't be fetched.
def public_beta_pick_or_unknown(build_code)
  fact_or_unknown("public beta pick of #{build_code}") do
    PromotionCandidates.public_beta_pick(buildkite_builds_that_picked(build_code), build_code: build_code)
  end
end

# The Buildkite builds whose block step stored `build_code` as the public beta pick. Buildkite filters on the meta-data;
# PromotionCandidates.public_beta_pick checks it again.
def buildkite_builds_that_picked(build_code)
  org = ENV.fetch('BUILDKITE_ORGANIZATION_SLUG', BUILDKITE_ORGANIZATION)
  pipeline = ENV.fetch('BUILDKITE_PIPELINE_SLUG', BUILDKITE_PIPELINE)
  uri = URI("https://api.buildkite.com/v2/organizations/#{org}/pipelines/#{pipeline}/builds")
  uri.query = URI.encode_www_form("meta_data[#{PromotionCandidates::META_DATA_KEY}]" => build_code)

  response = buildkite_api_get(uri)
  UI.user_error!("Buildkite API request for the builds that picked #{build_code} failed (#{response.code})") unless response.is_a?(Net::HTTPSuccess)

  JSON.parse(response.body)
end

# The App Store facts in the list, per app. Each fact that can't be fetched is AppStoreSubmission::UNKNOWN.
def app_store_facts
  APP_STORE_SUBMISSION_APPS.map do |app|
    { name: app[:name], versions: fact_or_unknown("#{app[:name]} App Store versions") { app_store_versions(app[:identifier]) } }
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

# The build's external TestFlight state in Jetpack, such as `BETA_APPROVED`; nil when Jetpack's public beta groups don't
# have a build with this code; or UNKNOWN.
def jetpack_public_beta_state(build_code, group_ids)
  return AppStoreSubmission::UNKNOWN if group_ids == AppStoreSubmission::UNKNOWN

  fact_or_unknown("Jetpack beta review state of #{build_code}") do
    build = Spaceship::ConnectAPI.get_builds(
      filter: { app: app_store_connect_app(JETPACK_BUNDLE_IDENTIFIER).id, version: build_code, betaGroups: group_ids.join(',') },
      includes: 'buildBetaDetail',
      limit: 1
    ).to_models.first
    build && (build.build_beta_detail&.external_build_state || AppStoreSubmission::UNKNOWN)
  end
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

# The commit the trunk build came from. Fails, telling the person to create the release by hand, unless the Buildkite
# build named by the build code uploaded it from trunk.
def release_commit_for_build_code(build_code:, marketing_version:)
  number = AppStoreSubmission.buildkite_build_number(build_code)
  buildkite_build =
    begin
      fetch_buildkite_build(number)
    rescue StandardError => e
      UI.user_error!("Could not fetch Buildkite build ##{number} (#{e.message}). Run this step again. #{GithubReleaseDraft.by_hand(marketing_version)}")
    end

  GithubReleaseDraft.release_commit(buildkite_build, build_code: build_code, marketing_version: marketing_version, branch: DEFAULT_BRANCH)
rescue GithubReleaseDraft::Error => e
  UI.user_error!(e.message)
end

# Every GitHub release of the repository, drafts included, as GithubReleaseDraft release hashes.
def github_releases
  github = Fastlane::Helper::GithubHelper.new(github_token: get_required_env('GITHUB_TOKEN'))
  github.client.releases(GITHUB_REPO).map do |release|
    { tag_name: release.tag_name, target_commitish: release.target_commitish, html_url: release.html_url, draft: release.draft }
  end
end

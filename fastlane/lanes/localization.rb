# frozen_string_literal: true

#################################################
# Constants
#################################################

# See WordPress/Makefile
GUTENBERG_TAG = 'v1.121.0'

# URL of the GlotPress project containing the app's strings
GLOTPRESS_APP_STRINGS_PROJECT_URL = 'https://translate.wordpress.org/projects/apps/ios/dev/'

# URL of the GlotPress projects containing App Store metadata (title, keywords, release notes, …)
GLOTPRESS_WORDPRESS_APP_STORE_METADATA_PROJECT_URL = 'https://translate.wordpress.org/projects/apps/ios/release-notes/'
GLOTPRESS_JETPACK_APP_STORE_METADATA_PROJECT_URL = 'https://translate.wordpress.com/projects/jetpack/apps/ios/release-notes/'

# List of locales used for the app strings (GlotPress code => `*.lproj` folder name`)
#
# TODO: Replace with `LocaleHelper` once provided by release toolkit (https://github.com/wordpress-mobile/release-toolkit/pull/296)
GLOTPRESS_TO_LPROJ_APP_LOCALE_CODES = {
  'ar' => 'ar',         # Arabic
  'bg' => 'bg',         # Bulgarian
  'cs' => 'cs',         # Czech
  'cy' => 'cy',         # Welsh
  'da' => 'da',         # Danish
  'de' => 'de',         # German
  'en-au' => 'en-AU',   # English (Australia)
  'en-ca' => 'en-CA',   # English (Canada)
  'en-gb' => 'en-GB',   # English (UK)
  'es' => 'es',         # Spanish
  'fr' => 'fr',         # French
  'he' => 'he',         # Hebrew
  'hr' => 'hr',         # Croatian
  'hu' => 'hu',         # Hungarian
  'id' => 'id',         # Indonesian
  'is' => 'is',         # Icelandic
  'it' => 'it',         # Italian
  'ja' => 'ja',         # Japanese
  'ko' => 'ko',         # Korean
  'nb' => 'nb',         # Norwegian (Bokmål)
  'nl' => 'nl',         # Dutch
  'pl' => 'pl',         # Polish
  'pt' => 'pt',         # Portuguese
  'pt-br' => 'pt-BR',   # Portuguese (Brazil)
  'ro' => 'ro',         # Romainian
  'ru' => 'ru',         # Russian
  'sk' => 'sk',         # Slovak
  'sq' => 'sq',         # Albanian
  'sv' => 'sv',         # Swedish
  'th' => 'th',         # Thai
  'tr' => 'tr',         # Turkish
  'zh-cn' => 'zh-Hans', # Chinese (China)
  'zh-tw' => 'zh-Hant'  # Chinese (Taiwan)
}.freeze

# Mapping of all locales which can be used for AppStore metadata (Glotpress code => AppStore Connect code)
#
# TODO: Replace with `LocaleHelper` once provided by release toolkit (https://github.com/wordpress-mobile/release-toolkit/pull/296)
GLOTPRESS_TO_ASC_METADATA_LOCALE_CODES = {
  'ar' => 'ar-SA',
  'da' => 'da',
  'de' => 'de-DE',
  'en-au' => 'en-AU',
  'en-ca' => 'en-CA',
  'en-gb' => 'en-GB',
  'es' => 'es-ES',
  'es-mx' => 'es-MX',
  'fr' => 'fr-FR',
  'he' => 'he',
  'id' => 'id',
  'it' => 'it',
  'ja' => 'ja',
  'ko' => 'ko',
  'nl' => 'nl-NL',
  'nb' => 'no',
  'pt-br' => 'pt-BR',
  'pt' => 'pt-PT',
  'ru' => 'ru',
  'sv' => 'sv',
  'th' => 'th',
  'tr' => 'tr',
  'zh-cn' => 'zh-Hans',
  'zh-tw' => 'zh-Hant'
}.freeze

# Locales used in AppStore for WordPress metadata
WORDPRESS_METADATA_GLOTPRESS_LOCALE_CODES = GLOTPRESS_TO_ASC_METADATA_LOCALE_CODES.keys.freeze # all of them
# Locales used in AppStore for Jetpack metadata
JETPACK_METADATA_GLOTPRESS_LOCALE_CODES = %w[ar de es fr he id it ja ko nl pt-br ru sv tr zh-cn zh-tw].freeze

# List of `.strings` files manually maintained by developers (as opposed to being automatically extracted from code and generated)
# which we will merge into the main `Localizable.strings` file imported by GlotPress, then extract back once we download the translations.
# Each `.strings` file to be merged/extracted is associated with a prefix to add to the keys, used to avoid conflicts and differentiate the source of the copies.
# See calls to `ios_merge_strings_files` and `ios_extract_keys_from_strings_files` for usage.
#
MANUALLY_MAINTAINED_STRINGS_FILES = {
  File.join('WordPress', 'Resources', 'en.lproj', 'InfoPlist.strings') => 'infoplist.', # For now WordPress and Jetpack share the same InfoPlist.strings
  File.join('WordPress', 'WordPressDraftActionExtension', 'en.lproj', 'InfoPlist.strings') => 'ios-sharesheet.', # CFBundleDisplayName for the "Save as Draft" share action
  File.join('WordPress', 'JetpackDraftActionExtension', 'en.lproj', 'InfoPlist.strings') => 'ios-jetpack-sharesheet.', # CFBundleDisplayName for the "Save to Jetpack" share action
  File.join('WordPress', 'JetpackStatsWidgets', 'en.lproj', 'Localizable.strings') => 'ios-widget.' # Strings for the App Intents UI used when configuring the iOS Widget; resolved at runtime via the prefixed keys in the app's Localizable.strings
}.freeze

# Remote Swift Packages whose localizable strings we want to extract (they're checked out under Derived Data
# during resolvePackageDependencies), mapped to the folder holding their sources.
REMOTE_SWIFT_PACKAGES_TO_LOCALIZE = {
  'GutenbergKit' => File.join('ios', 'Sources')
}.freeze

def upload_to_app_store_common_params
  {
    app_version: release_version_current,
    skip_binary_upload: true,
    overwrite_screenshots: true,
    phased_release: true,
    precheck_include_in_app_purchases: false,
    api_key: app_store_connect_api_key,
    # [AINFRA-933] Disabling the use of `app_rating_config_path` after seeing the ASC API error:
    # > The provided entity includes an unknown attribute - 'seventeenPlus' is not an attribute on the
    # > resource 'ageRatingDeclarations'
    # app_rating_config_path: File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'metadata', 'ratings_config.json'),
    copyright: "© #{Time.now.year} Automattic, Inc."
  }
end

WORDPRESS_EN_LPROJ = File.join('WordPress', 'Resources', 'en.lproj')

# Applies temporary, exact-value patches for known GlotPress translations that fail placeholder linting.
# TODO: Remove this function after the corresponding GlotPress translations are corrected.
def apply_glotpress_translation_patch(parent_dir:)
  patches = {
    'ko' => [
      ['editor.textCounter.wordCount|==|plural.few', '%1$l개 단어', '%1$d개 단어'],
      ['editor.textCounter.wordCount|==|plural.many', '%1$l개 단어', '%1$d개 단어'],
      ['editor.textCounter.wordCount|==|plural.one', '%1$l개 단어', '%1$d개 단어'],
      ['editor.textCounter.wordCount|==|plural.other', '%1$l개 단어', '%1$d개 단어'],
      ['editor.textCounter.wordCount|==|plural.two', '%1$l개 단어', '%1$d개 단어'],
      ['editor.textCounter.wordCount|==|plural.zero', '%1$l개 단어', '%1$d개 단어']
    ],
    'ro' => [
      ['blogging.reminders.weeklyCount|==|plural.one', 'O dată pe săptămână', '%1$d dată pe săptămână'],
      ['blogging.reminders.weeklyCount|==|plural.zero', 'Nicio dată pe săptămână', 'De %1$d ori pe săptămână'],
      ['editor.textCounter.wordCount|==|plural.one', 'Un cuvânt', '%1$d cuvânt'],
      ['editor.textCounter.wordCount|==|plural.zero', 'Niciun cuvânt', '%1$d cuvinte'],
      ['mediaLibrary.upload.banner.failedOnly.single', 'A eșuat o încărcare', 'A eșuat %1$d încărcare'],
      ['mediaLibrary.upload.banner.uploadingOnly.single', 'Încarc un element', 'Încarc %1$d element'],
      ['stats.insights.totalLikes.guideText.latestPost.singular', 'Ultimul articol %1$@ a avut o apreciere.', 'Ultimul articol %1$@ a avut %2$@ apreciere.']
    ],
    'zh-Hans' => [
      ['editor.textCounter.wordCount|==|plural.few', '%1$l 个字', '%1$d 个字'],
      ['editor.textCounter.wordCount|==|plural.many', '%1$l 个字', '%1$d 个字'],
      ['editor.textCounter.wordCount|==|plural.one', '%1$l 个字', '%1$d 个字'],
      ['editor.textCounter.wordCount|==|plural.other', '%1$l 个字', '%1$d 个字'],
      ['editor.textCounter.wordCount|==|plural.two', '%1$l 个字', '%1$d 个字'],
      ['editor.textCounter.wordCount|==|plural.zero', '%1$l 个字', '%1$d 个字']
    ],
    'zh-Hant' => [
      ['editor.textCounter.wordCount|==|plural.few', '%1$l 字', '%1$d 字'],
      ['editor.textCounter.wordCount|==|plural.many', '%1$l 字', '%1$d 字'],
      ['editor.textCounter.wordCount|==|plural.one', '%1$l 字', '%1$d 字'],
      ['editor.textCounter.wordCount|==|plural.other', '%1$l 字', '%1$d 字'],
      ['editor.textCounter.wordCount|==|plural.two', '%1$l 字', '%1$d 字'],
      ['editor.textCounter.wordCount|==|plural.zero', '%1$l 字', '%1$d 字']
    ]
  }

  patches.each do |locale, replacements|
    path = File.join(parent_dir, "#{locale}.lproj", 'Localizable.strings')
    content = File.read(path)
    patched = replacements.reduce(content) do |result, (key, current, replacement)|
      result.sub(%("#{key}" = "#{current}";), %("#{key}" = "#{replacement}";))
    end
    next if patched == content

    File.write(path, patched)
    UI.message("Applied temporary GlotPress translation patch for #{locale}.")
  end
end

#################################################
# Lanes
#################################################

# Lanes related to Localization and GlotPress
#
platform :ios do
  # Generates the `.strings` file to be imported by GlotPress, by parsing source code (using `genstrings` under the hood).
  #
  # @called_by complete_code_freeze
  #
  lane :generate_strings_file_for_glotpress do |skip_commit: false, derived_data_path: DERIVED_DATA_PATH, gutenberg_absolute_path: nil|
    # Lanes run from `fastlane/` but actions from the project root, so a relative path would point
    # `resolve_packages` and genstrings at different folders.
    derived_data_path = File.expand_path(derived_data_path, PROJECT_ROOT_FOLDER)

    # Fetch fresh packages to read the latest localizations from them.
    #
    # Notice we currently need to do this in CI as well as locally.
    # That's because we haven't yet implemented a method to share the derived data folder explicitly between the CI SPM caching logic and this lane.
    #
    # See also:
    # - https://github.com/wordpress-mobile/WordPress-iOS/pull/23506/files/f694d2c3f433d616deeb15a61a3e9a01f55bc07e#r1725934262
    # - https://github.com/wordpress-mobile/WordPress-iOS/pull/23506#discussion_r1727419190
    resolve_packages(derived_data_path: derived_data_path)

    if gutenberg_absolute_path
      # It's simpler to ask the caller to give an absolute path than to make it absolute ourselves
      # Given this is a debug option, it seems like an okay tradeoff.
      unless File.absolute_path?(gutenberg_absolute_path)
        UI.user_error!("Please provide gutenberg_absolute_path as an absolute path. Current value: #{gutenberg_absolute_path}")
      end

      UI.user_error!("Could not find Gutenberg project at given path #{gutenberg_absolute_path}") unless Dir.exist?(gutenberg_absolute_path)

      UI.message("Using Gutenberg from #{gutenberg_absolute_path} instead of cloning it...")
      generate_strings_file(gutenberg_path: gutenberg_absolute_path, derived_data_path: derived_data_path)
    else
      # On top of fetching the latest dependencies, we also need to fetch the source for the Gutenberg code.
      # To get it, we need to manually clone the repo, since Gutenberg is distributed via XCFramework.
      # XCFrameworks are binary targets and cannot extract strings via genstrings from there.

      # Create a temporary directory to clone Gutenberg into.
      Dir.mktmpdir do |tempdir|
        gutenberg_clone_name = 'Gutenberg-Strings-Clone'
        gutenberg_path = File.join(tempdir, gutenberg_clone_name)
        repo_url = 'https://github.com/wordpress-mobile/gutenberg-mobile'
        UI.message("Cloning Gutenberg from #{repo_url} into #{gutenberg_clone_name}. This might take a few minutes…")
        sh('git', 'clone', '--depth', '1', repo_url, gutenberg_path)

        Dir.chdir(gutenberg_path) do
          sh('git', 'fetch', 'origin', "refs/tags/#{GUTENBERG_TAG}:refs/tags/#{GUTENBERG_TAG}")
          sh('git', 'checkout', "refs/tags/#{GUTENBERG_TAG}")
        end

        generate_strings_file(gutenberg_path: gutenberg_path, derived_data_path: derived_data_path)
      end
    end

    # Merge various manually-maintained `.strings` files into the previously generated `Localizable.strings` so their extra keys are also imported in GlotPress.
    # Note: We will re-extract the translations back during `download_localized_strings_and_metadata` (via a call to `ios_extract_keys_from_strings_files`)
    # The flat plural originals ride the main app GlotPress project alongside everything else. They're transient
    # — the forward lane returns them as a string we write to a temp file the merge reads, never to the worktree.
    Dir.mktmpdir do |plurals_tmp|
      paths_to_merge = MANUALLY_MAINTAINED_STRINGS_FILES.dup
      run_plural_step('forward') do
        plural_originals = File.join(plurals_tmp, 'Plurals.strings')
        File.write(plural_originals, generate_plural_strings_for_glotpress)
        paths_to_merge[plural_originals] = '' # flat keys are self-qualified; no prefix
      end

      ios_merge_strings_files(
        paths_to_merge: paths_to_merge,
        destination: File.join(WORDPRESS_EN_LPROJ, 'Localizable.strings')
      )
    end

    git_commit(path: [WORDPRESS_EN_LPROJ], message: 'Update strings for localization', allow_nothing_to_commit: true) unless skip_commit
  end

  # Runs a plural-pipeline step, never fatally — a failure is logged so the parallel plural run (whose result
  # isn't consumed at runtime until cutover) can't break a release.
  def run_plural_step(label)
    yield
  rescue StandardError => e
    UI.error("Plural pipeline (#{label}) failed; continuing: #{e.message}")
  end

  def generate_strings_file(gutenberg_path:, derived_data_path:)
    remote_package_paths = REMOTE_SWIFT_PACKAGES_TO_LOCALIZE.map do |name, sources|
      path = File.join(derived_data_path, 'SourcePackages', 'checkouts', name, sources)
      # Without this check, a moved folder would silently drop the package's strings from GlotPress.
      UI.user_error!("Could not find the sources of #{name} at #{path}") unless Dir.exist?(path)
      path
    end

    ios_generate_strings_file_from_code(
      paths: [
        'WordPress/',
        'Modules/Sources/',
        'Sources/',
        gutenberg_path,
        *remote_package_paths
      ],
      exclude: ['*Vendor*', 'WordPress/WordPressTest/**', '**/AppLocalizedString.swift'],
      routines: ['AppLocalizedString'],
      output_dir: WORDPRESS_EN_LPROJ
    )
  end

  # Updates the `AppStoreStrings.po` files (WP+JP) with the latest content from the `release_notes.txt` files and the other text sources.
  #
  # @param [String] version The current `x.y` version of the app. Used to derive the `release_notes_xxy` key to use in the `.po` file.
  # @param [Boolean] skip_confirm If true, avoids any interactive prompt.
  #
  lane :update_appstore_strings do |version: release_version_current, skip_confirm: false|
    ensure_git_status_clean

    unless Fastlane::Helper::GitHelper.checkout_and_pull(editorial_branch_name(version: version))
      UI.user_error!("Editorialization branch for version #{version} doesn't exist.")
    end

    update_wordpress_appstore_strings(version: version)
    update_jetpack_appstore_strings(version: version)

    unless skip_confirm || UI.confirm('Ready to push changes to remote and continue with the editorialization process?')
      UI.message("Aborting as requested. Don't forget to push the changes and create the integration PR manually.")
      next
    end

    push_to_git_remote(tags: false)

    pr_url = create_backmerge_pr(source_branch: git_branch, target_branch: release_branch_name(version: version))

    message = <<~MESSAGE
      Release notes and metadata localization sources successfully generated. Next, review and merge the [integration PR](#{pr_url}).
    MESSAGE
    buildkite_annotate(context: 'editorialization-completed', style: 'success', message: message) if is_ci
  end

  # Updates the `AppStoreStrings.po` file for WordPress, with the latest content from the `release_notes.txt` file and the other text sources.
  #
  # @param [String] version The current `x.y` version of the app. Used to derive the `release_notes_xxy` key to use in the `.po` file.
  # @param [Boolean] skip_commit If true, skips committing changes to git.
  #
  lane :update_wordpress_appstore_strings do |version: release_version_current, skip_commit: false|
    source_metadata_folder = File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'metadata', 'default')
    custom_metadata_folder = File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'appstoreres', 'metadata', 'source')

    # Translator comments for App Store metadata
    screenshot_comment = <<~COMMENT.chomp
      translators: This is a promo text that will be drawn on the promotional screenshots we use in the App Store.
      No specified characters limit here, but try to keep as short as the source one.
    COMMENT

    standard_whats_new_comment = "translators: This is a standard chunk of text used to tell a user what's new with a release when nothing major has changed."

    files = {
      whats_new: WORDPRESS_RELEASE_NOTES_PATH,
      app_store_name: {
        path: File.join(source_metadata_folder, 'name.txt'),
        comment: "translators: The application name in the Apple App Store. Please keep the brand name ('WordPress') verbatim. Limit to 30 characters including spaces and punctuation!"
      },
      app_store_subtitle: {
        path: File.join(source_metadata_folder, 'subtitle.txt'),
        comment: 'translators: Subtitle to be displayed below the application name in the Apple App Store. Limit to 30 characters including spaces and commas!'
      },
      app_store_desc: {
        path: File.join(source_metadata_folder, 'description.txt'),
        comment: 'translators: Multi-paragraph text used to display in the Apple App Store.'
      },
      app_store_keywords: {
        path: File.join(source_metadata_folder, 'keywords.txt'),
        comment: <<~COMMENT.chomp
          translators: Keywords used in the App Store search engine to find the app.
          Delimit with a comma between each keyword. Limit to 100 characters including spaces and commas.
        COMMENT
      },
      **(1..3).to_h do |i|
        [
          "standard-whats-new-#{i}",
          { path: File.join(custom_metadata_folder, "standard_whats_new_#{i}.txt"), comment: standard_whats_new_comment }
        ]
      end,
      'standard-whats-new-4' => {
        path: File.join(custom_metadata_folder, 'standard_whats_new_4.txt'),
        comment: <<~COMMENT.chomp
          translators: This is a standard chunk of text used to tell a user what's new with a release when nothing major has changed.
          It's in a haiku format and may be more difficult to translate; maybe come up with something equally awesome in haiku.
        COMMENT
      },
      **(1..7).to_h do |i|
        [
          "app_store_screenshot-#{i}",
          { path: File.join(custom_metadata_folder, "promo_screenshot_#{i}.txt"), comment: screenshot_comment }
        ]
      end
    }

    gp_update_metadata_source(
      po_file_path: File.join(PROJECT_ROOT_FOLDER, 'WordPress', 'Resources', 'AppStoreStrings.po'),
      source_files: files,
      release_version: version,
      commit_changes: !skip_commit
    )
  end

  # Updates the `AppStoreStrings.po` file for Jetpack, with the latest content from the `release_notes.txt` file and the other text sources.
  #
  # @param [String] version The current `x.y` version of the app. Used to derive the `release_notes_xxy` key to use in the `.po` file.
  # @param [Boolean] skip_commit If true, skips committing changes to git.
  #
  lane :update_jetpack_appstore_strings do |version: release_version_current, skip_commit: false|
    source_metadata_folder = File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'jetpack_metadata', 'default')
    custom_metadata_folder = File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'appstoreres', 'jetpack_metadata', 'source')

    screenshot_comment = <<~COMMENT.chomp
      translators: This is a promo text that will be drawn on the promotional screenshots we use in the App Store.
      No specified characters limit here, but try to keep as short as the source one.
    COMMENT

    standard_whats_new_comment = "translators: This is a standard chunk of text used to tell a user what's new with a release when nothing major has changed."

    files = {
      whats_new: JETPACK_RELEASE_NOTES_PATH,
      app_store_name: {
        path: File.join(source_metadata_folder, 'name.txt'),
        comment: "translators: The application name in the Apple App Store. Please keep the brand names ('Jetpack' and 'WordPress') verbatim. Limit to 30 characters including spaces and punctuation!"
      },
      app_store_subtitle: {
        path: File.join(source_metadata_folder, 'subtitle.txt'),
        comment: 'translators: Subtitle to be displayed below the application name in the Apple App Store. Limit to 30 characters including spaces and commas!'
      },
      app_store_desc: {
        path: File.join(source_metadata_folder, 'description.txt'),
        comment: 'translators: Multi-paragraph text used to display in the Apple App Store.'
      },
      app_store_keywords: {
        path: File.join(source_metadata_folder, 'keywords.txt'),
        comment: <<~COMMENT.chomp
          translators: Keywords used in the App Store search engine to find the app.
          Delimit with a comma between each keyword. Limit to 100 characters including spaces and commas.
        COMMENT
      },
      'standard-whats-new-1' => {
        path: File.join(custom_metadata_folder, 'standard_whats_new_1.txt'),
        comment: standard_whats_new_comment
      },
      **(1..6).to_h do |i|
        [
          "screenshot-text-#{i}",
          { path: File.join(custom_metadata_folder, "promo_screenshot_#{i}.txt"), comment: screenshot_comment }
        ]
      end
    }

    gp_update_metadata_source(
      po_file_path: File.join(PROJECT_ROOT_FOLDER, 'WordPress', 'Jetpack', 'Resources', 'AppStoreStrings.po'),
      source_files: files,
      release_version: version,
      commit_changes: !skip_commit
    )
  end

  # Downloads the localized app strings and App Store Connect metadata from GlotPress.
  #
  desc 'Downloads localized strings and metadata for App Store Connect from GlotPress'
  lane :download_localized_strings_and_metadata do
    download_localized_strings
    download_wordpress_localized_app_store_metadata
    download_jetpack_localized_app_store_metadata
  end

  # Notice that there is one lane for both apps because the strings are (mostly) shared.
  #
  desc 'Downloads localized strings (`.strings`) from GlotPress and commits them'
  lane :download_localized_strings do
    # Download `Localizable.strings` translations used within the app
    parent_dir_for_lprojs = File.join(PROJECT_ROOT_FOLDER, 'WordPress', 'Resources')
    ios_download_strings_files_from_glotpress(
      project_url: GLOTPRESS_APP_STRINGS_PROJECT_URL,
      locales: GLOTPRESS_TO_LPROJ_APP_LOCALE_CODES,
      download_dir: parent_dir_for_lprojs
    )
    apply_glotpress_translation_patch(parent_dir: parent_dir_for_lprojs)
    git_commit(
      path: File.join(parent_dir_for_lprojs, '*.lproj', 'Localizable.strings'),
      message: 'Update app translations – `Localizable.strings`',
      allow_nothing_to_commit: true
    )

    # Redispatch the appropriate subset of translations back to the manually-maintained `.strings`
    # files that we previously merged via `ios_merge_strings_files` during `complete_code_freeze`
    modified_files = ios_extract_keys_from_strings_files(
      source_parent_dir: parent_dir_for_lprojs,
      target_original_files: MANUALLY_MAINTAINED_STRINGS_FILES
    )
    # Manually add files in case there are entirely new localization files.
    # Fastlane's `git_commit` can only commit changes to existing files.
    git_add(path: modified_files, shell_escape: false)
    git_commit(
      path: modified_files,
      message: 'Update app translations – Other `.strings`',
      allow_nothing_to_commit: true
    )

    # Fold plural translations from the downloaded Localizable.strings into Plurals.xcstrings.
    run_plural_step('reverse') { download_localized_plurals }
  end

  # Downloads the localized metadata (for App Store Connect) from GlotPress for the WordPress app.
  #
  desc 'Downloads the localized metadata (for App Store Connect) from GlotPress for the WordPress app'
  lane :download_wordpress_localized_app_store_metadata do
    metadata_directory = File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'metadata')

    # FIXME: We should make the `fastlane/metadata/default/release_notes.txt` path be the source of truth for the original copies in the future.
    # (will require changes in the `update_appstore_strings` lane, the Release Scenario, the MC tool to generate the announcement post…)
    #
    # In the meantime, just copy the file to the right place for `deliver` to find, for the `default` pseudo-locale which is used as fallback
    release_notes_source = WORDPRESS_RELEASE_NOTES_PATH
    FileUtils.cp(release_notes_source, File.join(metadata_directory, 'default', 'release_notes.txt'))

    # Download metadata translations from GlotPress
    download_localized_app_store_metadata(
      glotpress_project_url: GLOTPRESS_WORDPRESS_APP_STORE_METADATA_PROJECT_URL,
      metadata_directory: metadata_directory,
      locales: WORDPRESS_METADATA_GLOTPRESS_LOCALE_CODES,
      commit_message: 'Update WordPress metadata translations'
    )
  end

  # Downloads the localized metadata (for App Store Connect) from GlotPress for the Jetpack app
  #
  desc 'Downloads the localized metadata (for App Store Connect) from GlotPress for the Jetpack app'
  lane :download_jetpack_localized_app_store_metadata do
    metadata_directory = File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'jetpack_metadata')

    # FIXME: We should make the `fastlane/jetpack_metadata/default/release_notes.txt` path be the source of truth for the original copies in the future.
    # (will require changes in the `update_appstore_strings` lane, the Release Scenario, the MC tool to generate the announcement post…)
    #
    # In the meantime, just copy the file to the right place for `deliver` to find, for the `default` pseudo-locale which is used as fallback
    release_notes_source = JETPACK_RELEASE_NOTES_PATH
    FileUtils.cp(release_notes_source, File.join(metadata_directory, 'default', 'release_notes.txt'))

    # Download metadata translations from GlotPress
    download_localized_app_store_metadata(
      glotpress_project_url: GLOTPRESS_JETPACK_APP_STORE_METADATA_PROJECT_URL,
      locales: JETPACK_METADATA_GLOTPRESS_LOCALE_CODES,
      metadata_directory: metadata_directory,
      commit_message: 'Update Jetpack metadata translations'
    )
  end

  # Downloads translations of the fixed "What's New" text used by every release into `fastlane/static_release_notes/`,
  # and commits them. The daily translation sync runs it, so new translations reach `trunk` through that job's PR.
  #
  # @param [Boolean] skip_commit If true, leaves the changes uncommitted.
  # @called_by CI, daily (`sync_translations`)
  #
  desc 'Downloads translations of the static release notes from GlotPress and commits them'
  lane :download_static_release_notes do |skip_commit: false|
    download_static_release_notes_for_app(
      app: 'wordpress',
      source_path: File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'appstoreres', 'metadata', 'source', 'standard_whats_new_1.txt'),
      glotpress_project_url: GLOTPRESS_WORDPRESS_APP_STORE_METADATA_PROJECT_URL,
      locales: WORDPRESS_METADATA_GLOTPRESS_LOCALE_CODES,
      metadata_directory: File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'metadata')
    )
    download_static_release_notes_for_app(
      app: 'jetpack',
      source_path: File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'appstoreres', 'jetpack_metadata', 'source', 'standard_whats_new_1.txt'),
      glotpress_project_url: GLOTPRESS_JETPACK_APP_STORE_METADATA_PROJECT_URL,
      locales: JETPACK_METADATA_GLOTPRESS_LOCALE_CODES,
      metadata_directory: File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'jetpack_metadata')
    )

    next if skip_commit

    # `git_add` first: `git_commit` can only commit files that git already tracks.
    git_add(path: StaticReleaseNotes::DEFAULT_ROOT)
    git_commit(path: StaticReleaseNotes::DEFAULT_ROOT, message: 'Update static release notes translations', allow_nothing_to_commit: true)
  end

  def download_static_release_notes_for_app(app:, source_path:, glotpress_project_url:, locales:, metadata_directory:)
    directory = StaticReleaseNotes.directory(app)
    default_folder = File.join(directory, StaticReleaseNotes::DEFAULT_LOCALE)
    FileUtils.mkdir_p(default_folder)
    FileUtils.cp(source_path, File.join(default_folder, StaticReleaseNotes::FILE_NAME))

    gp_downloadmetadata(
      project_url: glotpress_project_url,
      target_files: { 'standard-whats-new-1': { desc: StaticReleaseNotes::FILE_NAME, max_size: StaticReleaseNotes::MAX_LENGTH } },
      locales: GLOTPRESS_TO_ASC_METADATA_LOCALE_CODES.slice(*locales),
      download_path: directory,
      # Without this, a failed download keeps the locale's previous file and the lane still succeeds.
      fail_on_error: true
    )

    # `deliver` needs a folder for every locale the App Store listing uses, so it can fill the untranslated ones from `default/`.
    StaticReleaseNotes.normalize_locale_folders(app, locales: StaticReleaseNotes.locale_folders(metadata_directory))
  end

  # rubocop:disable Metrics/AbcSize
  #
  # Reference: http://wiki.c2.com/?AbcMetric
  def download_localized_app_store_metadata(glotpress_project_url:, locales:, metadata_directory:, commit_message:)
    # FIXME: Replace this with a call to the future replacement of `gp_downloadmetadata` once it's implemented in the release-toolkit (see paaHJt-31O-p2).

    locales_map = GLOTPRESS_TO_ASC_METADATA_LOCALE_CODES.slice(*locales)
    target_files = {
      "v#{release_version_current}-whats-new": { desc: 'release_notes.txt', max_size: 4000 },
      app_store_name: { desc: 'name.txt', max_size: 30 },
      app_store_subtitle: { desc: 'subtitle.txt', max_size: 30 },
      app_store_desc: { desc: 'description.txt', max_size: 4000 },
      app_store_keywords: { desc: 'keywords.txt', max_size: 100 }
    }

    gp_downloadmetadata(
      project_url: glotpress_project_url,
      target_files: target_files,
      locales: locales_map,
      download_path: metadata_directory
    )
    files_to_commit = [File.join(metadata_directory, '**', '*.txt')]

    # Ensure that none of the `.txt` files in `en-US` would accidentally override our originals in `default`
    target_files.values.map { |h| h[:desc] }.each do |file|
      en_file_path = File.join(metadata_directory, 'en-US', file)
      if File.exist?(en_file_path)
        UI.user_error!("File `#{en_file_path}` would override the same one in `#{metadata_directory}/default`, but `default/` is the source of truth. " \
          + "Delete the `#{en_file_path}` file, ensure the `default/` one has the expected original copy, and try again.")
      end
    end

    # Ensure even empty locale folders have an empty `.gitkeep` file (in case we don't have any translation at all ready for some locales)
    locales_map.each_value do |locale|
      gitkeep = File.join(metadata_directory, locale, '.gitkeep')
      next if File.exist?(gitkeep)

      FileUtils.mkdir_p(File.dirname(gitkeep))
      FileUtils.touch(gitkeep)
      files_to_commit.append(gitkeep)
    end

    # Commit
    git_add(path: files_to_commit, shell_escape: false)
    git_commit(
      path: files_to_commit,
      message: commit_message,
      allow_nothing_to_commit: true
    )
  end
  # rubocop:enable Metrics/AbcSize

  # Uploads the localized metadata for WordPress and Jetpack (from `fastlane/{metadata,jetpack_metadata}/`) to App Store Connect
  #
  # @option [Boolean] with_screenshots (default: false) If true, will also upload the latest screenshot files to ASC
  #
  desc 'Updates the App Store Connect localized metadata'
  lane :update_metadata_on_app_store_connect do |with_screenshots: false|
    update_wordpress_metadata_on_app_store_connect(with_screenshots: with_screenshots)
    update_jetpack_metadata_on_app_store_connect(with_screenshots: with_screenshots)
  end

  # Uploads the localized metadata for WordPress (from `fastlane/metadata/`) to App Store Connect
  #
  # @option [Boolean] with_screenshots (default: false) If true, will also upload the latest screenshot files to ASC
  #
  desc 'Uploads the WordPress metadata to App Store Connect, localized, and optionally including screenshots.'
  lane :update_wordpress_metadata_on_app_store_connect do |with_screenshots: false|
    # Skip screenshots by default. The naming is "with" to make it clear that
    # callers need to opt-in to adding screenshots. The naming of the deliver
    # parameter, on the other hand, uses the skip verb.
    skip_screenshots = with_screenshots == false

    upload_to_app_store(
      **upload_to_app_store_common_params,
      app_identifier: WORDPRESS_BUNDLE_IDENTIFIER,
      screenshots_path: WORDPRESS_PROMO_SCREENSHOTS_PATH,
      skip_screenshots: skip_screenshots
    )
  end

  # Uploads the localized metadata for Jetpack (from `fastlane/jetpack_metadata/`) to App Store Connect
  #
  # @option [Boolean] with_screenshots (default: false) If true, will also upload the latest screenshot files to ASC
  #
  desc 'Uploads the Jetpack metadata to App Store Connect, localized, and optionally including screenshots.'
  lane :update_jetpack_metadata_on_app_store_connect do |with_screenshots: false|
    # Skip screenshots by default. The naming is "with" to make it clear that
    # callers need to opt-in to adding screenshots. The naming of the deliver
    # parameter, on the other hand, uses the skip verb.
    skip_screenshots = with_screenshots == false

    upload_to_app_store(
      **upload_to_app_store_common_params,
      app_identifier: JETPACK_BUNDLE_IDENTIFIER,
      metadata_path: File.join(PROJECT_ROOT_FOLDER, 'fastlane', 'jetpack_metadata'),
      screenshots_path: JETPACK_PROMO_SCREENSHOTS_PATH,
      skip_screenshots: skip_screenshots
    )
  end


  # Checks the translation progress (%) of all Mag16 for all the projects (app strings and metadata) in GlotPress.
  #
  # @option [Boolean] interactive (default: false) If true, will pause and ask confirmation to continue if it found any locale translated below the threshold
  #
  desc 'Check translation progress for all GlotPress projects'
  lane :check_all_translations do |options|
    abort_on_violations = false
    skip_confirm = options.fetch(:interactive, false) == false

    UI.message('Checking app strings translation status...')
    check_translation_progress(
      glotpress_url: GLOTPRESS_APP_STRINGS_PROJECT_URL,
      abort_on_violations: abort_on_violations,
      skip_confirm: skip_confirm
    )

    UI.message('Checking WordPress release notes strings translation status...')
    check_translation_progress(
      glotpress_url: GLOTPRESS_WORDPRESS_APP_STORE_METADATA_PROJECT_URL,
      abort_on_violations: abort_on_violations,
      skip_confirm: skip_confirm
    )

    UI.message('Checking Jetpack release notes strings translation status...')
    check_translation_progress(
      glotpress_url: GLOTPRESS_JETPACK_APP_STORE_METADATA_PROJECT_URL,
      abort_on_violations: abort_on_violations,
      skip_confirm: skip_confirm
    )
  end
end

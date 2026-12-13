# frozen_string_literal: true

require 'fileutils'

# Reads and tidies the fixed "What's New" text that every release uses, stored per app in `deliver` metadata layout:
# `fastlane/static_release_notes/<app>/<locale>/release_notes.txt`, where `<locale>` is an App Store Connect locale
# folder name and `default/` holds the English source.
#
# Each app's directory holds only release notes, so `deliver` can upload it as `metadata_path` without touching any
# other metadata. `deliver` treats an empty locale folder as a required language and fills it from `default/`, which
# is why locales without a translation keep an empty folder (with a `.gitkeep`) instead of no folder.
#
# Plain Ruby with no dependencies, so it can be unit-tested directly.
module StaticReleaseNotes
  module_function

  class Error < StandardError
  end

  APPS = %w[wordpress jetpack].freeze
  DEFAULT_ROOT = File.expand_path(File.join(__dir__, '..', 'static_release_notes'))
  DEFAULT_LOCALE = 'default'
  FILE_NAME = 'release_notes.txt'
  GITKEEP = '.gitkeep'
  # App Store Connect's limit for "What's New".
  MAX_LENGTH = 4000

  # @param app [String] `'wordpress'` or `'jetpack'`.
  # @param root [String] The directory holding one folder per app. Overridable for tests.
  # @return [String] The absolute path of the app's directory.
  # @raise [ArgumentError] If `app` is not a known app.
  def directory(app, root: DEFAULT_ROOT)
    raise ArgumentError, "Unknown app '#{app}'. Expected one of: #{APPS.join(', ')}" unless APPS.include?(app)

    File.join(File.expand_path(root), app)
  end

  # @return [String] The English text, stripped.
  # @raise [Error] If `default/release_notes.txt` is missing or blank.
  def default_text(app, root: DEFAULT_ROOT)
    path = File.join(directory(app, root: root), DEFAULT_LOCALE, FILE_NAME)
    raise Error, "Missing #{path}" unless File.file?(path)

    text = File.read(path).strip
    raise Error, "#{path} is empty" if text.empty?

    text
  end

  # @return [Hash{String=>String}] The stripped text of every locale folder with a non-blank `release_notes.txt`,
  #   by locale folder name. `default` is excluded.
  def localized_texts(app, root: DEFAULT_ROOT)
    Dir.glob(File.join(directory(app, root: root), '*', FILE_NAME)).each_with_object({}) do |path, texts|
      locale = File.basename(File.dirname(path))
      next if locale == DEFAULT_LOCALE

      text = File.read(path).strip
      texts[locale] = text unless text.empty?
    end
  end

  # Makes sure every locale in `locales` has a folder with a `.gitkeep`, as `download_localized_app_store_metadata`
  # does for the per-release metadata, and that no locale folder holds a blank `release_notes.txt`.
  #
  # A blank `release_notes.txt` is deleted: `deliver` would read it as that locale's text and skip the `default/`
  # fallback, leaving the locale without a "What's New", which App Store Connect rejects.
  #
  # @param locales [Array<String>] The App Store Connect locale folder names the app's App Store listing uses.
  def normalize_locale_folders(app, locales:, root: DEFAULT_ROOT)
    app_directory = directory(app, root: root)
    (locales | locale_folders(app_directory)).each do |locale|
      normalize_locale_folder(File.join(app_directory, locale))
    end
  end

  # @return [Array<String>] The names of the folders directly inside `path`, sorted.
  def locale_folders(path)
    Dir.glob(File.join(path, '*')).select { |child| File.directory?(child) }.map { |child| File.basename(child) }
  end

  def normalize_locale_folder(folder)
    FileUtils.mkdir_p(folder)

    notes = File.join(folder, FILE_NAME)
    FileUtils.rm_f(notes) if File.file?(notes) && File.read(notes).strip.empty?

    # `default/` holds the source text and never needs one, as in `fastlane/metadata/default`.
    FileUtils.touch(File.join(folder, GITKEEP)) unless File.basename(folder) == DEFAULT_LOCALE
  end
end

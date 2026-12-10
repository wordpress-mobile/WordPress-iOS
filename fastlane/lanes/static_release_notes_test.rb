# frozen_string_literal: true

# Pure-Ruby unit suite for StaticReleaseNotes. Run directly: `ruby fastlane/lanes/static_release_notes_test.rb`.
require 'minitest/autorun'
require 'tmpdir'
require_relative 'static_release_notes'

# Exercises the reader and folder normalization against a temp directory, then checks the committed files.
class StaticReleaseNotesTest < Minitest::Test
  S = StaticReleaseNotes
  FASTLANE_DIR = File.expand_path('..', __dir__)
  METADATA_DIRECTORIES = {
    'wordpress' => File.join(FASTLANE_DIR, 'metadata'),
    'jetpack' => File.join(FASTLANE_DIR, 'jetpack_metadata')
  }.freeze

  def setup
    @root = Dir.mktmpdir
  end

  def teardown
    FileUtils.remove_entry(@root)
  end

  def write(app, locale, content, file: S::FILE_NAME)
    path = File.join(@root, app, locale, file)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  def test_directory_is_absolute_and_per_app
    assert_equal File.join(File.expand_path(@root), 'jetpack'), S.directory('jetpack', root: @root)
    assert_equal File.join(S::DEFAULT_ROOT, 'wordpress'), S.directory('wordpress')
  end

  def test_directory_rejects_unknown_app
    assert_raises(ArgumentError) { S.directory('reader') }
    assert_raises(ArgumentError) { S.directory(:wordpress) }
  end

  def test_default_text_is_stripped
    write('wordpress', 'default', "  Faster and more stable.\n\n")
    assert_equal 'Faster and more stable.', S.default_text('wordpress', root: @root)
  end

  def test_default_text_raises_when_missing
    assert_raises(S::Error) { S.default_text('wordpress', root: @root) }
  end

  def test_default_text_raises_when_blank
    write('wordpress', 'default', " \n")
    assert_raises(S::Error) { S.default_text('wordpress', root: @root) }
  end

  def test_localized_texts_skips_default_blank_and_empty_folders
    write('jetpack', 'default', 'English')
    write('jetpack', 'fr-FR', "Français\n")
    write('jetpack', 'ja', '日本語')
    write('jetpack', 'de-DE', "\n")
    write('jetpack', 'he', '', file: S::GITKEEP)
    write('wordpress', 'es-ES', 'Español')

    assert_equal({ 'fr-FR' => 'Français', 'ja' => '日本語' }, S.localized_texts('jetpack', root: @root))
  end

  def test_localized_texts_is_empty_without_directory
    assert_empty S.localized_texts('jetpack', root: @root)
  end

  def test_normalize_creates_missing_folders_with_gitkeep
    write('wordpress', 'default', 'English')
    S.normalize_locale_folders('wordpress', locales: %w[default fr-FR], root: @root)

    assert_path_exists File.join(@root, 'wordpress', 'fr-FR', S::GITKEEP)
    refute_path_exists File.join(@root, 'wordpress', 'default', S::GITKEEP)
  end

  def test_normalize_removes_gitkeep_next_to_release_notes
    write('wordpress', 'fr-FR', '', file: S::GITKEEP)
    write('wordpress', 'fr-FR', 'Français')
    S.normalize_locale_folders('wordpress', locales: %w[fr-FR], root: @root)

    assert_equal %w[release_notes.txt], Dir.children(File.join(@root, 'wordpress', 'fr-FR'))
  end

  def test_normalize_replaces_blank_release_notes_with_gitkeep
    write('wordpress', 'ja', "\n")
    S.normalize_locale_folders('wordpress', locales: [], root: @root)

    assert_equal [S::GITKEEP], Dir.children(File.join(@root, 'wordpress', 'ja'))
  end

  def test_locale_folders_lists_only_folders
    write('wordpress', 'fr-FR', 'Français')
    File.write(File.join(@root, 'wordpress', 'primary_category.txt'), 'SOCIAL')
    assert_equal %w[fr-FR], S.locale_folders(File.join(@root, 'wordpress'))
  end

  # The checks below read the committed files, so a bad download or hand edit fails CI instead of an App Store submission.
  S::APPS.each do |app|
    define_method("test_#{app}_has_default_text_within_limit") do
      assert_operator S.default_text(app).length, :<=, S::MAX_LENGTH
    end

    define_method("test_#{app}_has_every_metadata_locale_folder") do
      metadata_locales = S.locale_folders(METADATA_DIRECTORIES.fetch(app))
      refute_empty metadata_locales
      assert_empty metadata_locales - S.locale_folders(S.directory(app)), 'Locale folders missing from the static release notes'
    end

    define_method("test_#{app}_has_no_en_us_release_notes") do
      # `default/` is the English source; an `en-US` copy would override it in `deliver`.
      refute_path_exists File.join(S.directory(app), 'en-US', S::FILE_NAME)
    end

    define_method("test_#{app}_release_notes_are_within_limit") do
      Dir.glob(File.join(S.directory(app), '*', S::FILE_NAME)).each do |path|
        assert_operator File.read(path).strip.length, :<=, S::MAX_LENGTH, path
      end
    end
  end
end

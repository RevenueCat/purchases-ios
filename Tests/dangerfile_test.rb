require 'minitest/autorun'

class DangerfileTest < Minitest::Test
  class Harness
    def self.danger = self
    def self.import_dangerfile(path:) = nil
    def sdk_folder_prefix = 'ios/'

    class_eval(File.read(File.expand_path('../Dangerfile', __dir__)).split('# Collect all issues').first)

    Diff = Struct.new(:patch)
    def initialize(patches)
      @patches = patches
    end

    def git = self
    def added_files = @patches.keys.take(1)
    def modified_files = @patches.keys.drop(1)
    def diff_for_file(file) = Diff.new(@patches.fetch(file))
  end

  def test_legacy_project_skips_new_ui_tests_but_checks_shared_sources_and_stale_references
    harness = Harness.new({})
    def harness.added_files
      %w[
        ios/Tests/RevenueCatUITests/RevenueCatUIResourceTests.swift
        ios/Tests/RevenueCatUITests/Cache/NewCacheTests.swift
        ios/RevenueCatUI/NewView.swift
      ]
    end
    def harness.deleted_files = ['ios/Tests/RevenueCatUITests/DeletedTests.swift']
    def harness.project_swift_file_paths(_) = Set['Tests/RevenueCatUITests/DeletedTests.swift']

    failures, = harness.xcodeproj_messages
    message = failures.join
    refute_includes message, 'RevenueCatUIResourceTests.swift'
    assert_includes message, 'NewCacheTests.swift'
    assert_includes message, 'NewView.swift'
    assert_includes message, 'DeletedTests.swift'
  end

  def test_warns_once_per_file_for_direct_calls_that_ignore_the_new_value
    warnings = Harness.new(
      'ios/RevenueCatUI/Inputs.swift' => <<~DIFF,
        +    .onChangeOf(self.availability) { _ in self.action() }
        +    .onChangeOf(self.loading) { _ in self.action() }
      DIFF
      'ios/RevenueCatUI/Page.swift' => <<~DIFF
        +    .onChangeOf(self.size) { _ in
        +        self.reconcileSelection()
        +    }
      DIFF
    ).on_change_warnings

    assert_equal 2, warnings.size
    assert_includes warnings.first, 'Inputs.swift'
    assert_includes warnings.first, '.onChangeOf(self.size) { size in self.update(size) }'
    assert_includes warnings.first, 'https://github.com/RevenueCat/purchases/pull/775'
    assert_includes warnings.last, 'Page.swift'
  end

  def test_warns_when_an_argument_reads_a_property_instead_of_the_new_value
    warnings = Harness.new(
      'ios/RevenueCatUI/Page.swift' => '+.onChangeOf(self.size) { _ in self.update(self.size) }',
      'ios/RevenueCatUI/Card.swift' => '+.onChangeOf(self.size) { _ in self.update(true, size: self.size) }'
    ).on_change_warnings

    assert_equal 2, warnings.size
  end

  def test_warns_when_a_property_read_follows_a_nested_call
    warnings = Harness.new(
      'ios/RevenueCatUI/Page.swift' => '+.onChangeOf(self.size) { _ in self.update(isReady(), size: self.size) }'
    ).on_change_warnings

    assert_equal 1, warnings.size
  end

  def test_ignores_safe_callbacks_and_nonproduction_changes
    callback = '.onChangeOf(self.availability) { _ in self.action() }'
    warnings = Harness.new(
      'ios/Tests/Example.swift' => "+#{callback}",
      'android/RevenueCatUI/Example.swift' => "+#{callback}",
      'ios/RevenueCatUI/Page.swift' => <<~DIFF
         #{callback}
        -#{callback}
        +.onChangeOf(self.availability) { _ in self.latestAction.perform() }
        +.onChangeOf(self.size) { size in self.update(size) }
        +.onChangeOf(self.size) { _ in self.update(42) }
        +.onChangeOf(self.size) { _ in self.update(isReady(), size: 42) }.frame(width: self.width)
        +.onChangeOf(self.size) { _ in self.height = nil }
      DIFF
    ).on_change_warnings

    assert_empty warnings
  end

  def test_still_warns_when_the_first_line_reads_a_property
    warnings = Harness.new(
      'ios/RevenueCatUI/Page.swift' => <<~DIFF
        +.onChangeOf(self.size) { _ in self.update(self.size,
        +                                          animated: true) }
      DIFF
    ).on_change_warnings

    assert_equal 1, warnings.size
  end
end

require 'fastlane'
require 'json'
require 'yaml'
require 'minitest/autorun'

Fastlane.load_actions
Fastlane.plugin_manager.load_plugins
FASTFILE = Fastlane::FastFile.new(File.expand_path('Fastfile', __dir__))
def FASTFILE.scan(**options) = options

class CoreTestsTest < Minitest::Test
  def test_core_plans_select_the_expected_bundles
    {
      'CoreTests' => %w[UnitTests StoreKitUnitTests],
      'UnitTests' => %w[UnitTests]
    }.each do |name, expected|
      path = File.expand_path("../Tests/TestPlans/#{name}.xctestplan", __dir__)
      assert File.exist?(path), "Missing #{name} test plan"
      plan = JSON.parse(File.read(path))
      refute plan.fetch('defaultOptions').key?('testRepetitionMode')
      targets = plan.fetch('testTargets').select { |entry| entry.fetch('enabled', true) }
      assert_equal expected, targets.map { |entry| entry.dig('target', 'name') }
    end
  end
end

class CoreTestOptionsTest < Minitest::Test
  def test_normal_runs
    { ios: 'CoreTests', tvos: 'CoreTests', watchos: 'UnitTests', macos: 'UnitTests' }.each do |platform, plan|
      FASTFILE.with_core_test_plan(platform, snapshots: false) do |testplan, args|
        assert_equal plan, testplan
        assert_empty args
      end
    end
    FASTFILE.with_core_test_plan(:ios, snapshots: false, skip_storekit: true) { |plan, _| assert_equal 'UnitTests', plan }
  end

  def test_snapshot_runs
    key = 'TEST_RUNNER_CIRCLECI_TESTS_GENERATE_SNAPSHOTS'
    previous = ENV[key]
    %i[ios tvos watchos macos].each do |platform|
      FASTFILE.with_core_test_plan(platform, snapshots: true) do |plan, args|
        assert_equal '1', ENV[key]
        assert_equal platform == :ios ? 'CoreTests' : 'UnitTests', plan
        refute_includes args, '-skip-testing:'
        assert_includes args, '-enableCodeCoverage NO'
        refute_includes args, '-retry-tests-on-failure'
        assert_includes args, '-maximum-test-execution-time-allowance 180'
      end
      assert ENV[key] == previous
    end
    FASTFILE.with_core_test_plan(:ios, snapshots: true, skip_storekit: true) { |plan, _| assert_equal 'UnitTests', plan }
  end
end

class ReceiptParserLaneTest < Minitest::Test
  def test_parser_uses_the_job_diagnostics_policy_and_keeps_test_timeouts
    previous_device = ENV['SCAN_DEVICE']
    previous_args = ENV['SCAN_XCARGS']
    ENV['SCAN_DEVICE'] = 'test device'
    lane = FASTFILE.runner.lanes.fetch(:ios).fetch(:test_receipt_parser)
    jobs = YAML.load_file(File.expand_path('../.circleci/default_config.yml', __dir__), aliases: true).fetch('jobs')

    %w[run-test-ios-27 run-test-ios-latest-beta run-test-tvos-and-macos run-test-ios-26].each do |job|
      ENV['SCAN_XCARGS'] = jobs.fetch(job).dig('environment', 'SCAN_XCARGS')
      args = lane.call({}).fetch(:xcargs)
      assert_includes args, '-test-timeouts-enabled YES -maximum-test-execution-time-allowance 180'
      assert_equal job != 'run-test-ios-26', args.include?('-collect-test-diagnostics never'), job
    end
  ensure
    ENV['SCAN_DEVICE'] = previous_device
    ENV['SCAN_XCARGS'] = previous_args
  end
end

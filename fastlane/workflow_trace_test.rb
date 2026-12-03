require 'minitest/autorun'
require 'minitest/mock'
require 'tmpdir'
require 'fastlane'
require_relative 'workflow_trace'

Fastlane.load_actions
Fastlane.plugin_manager.load_plugins

class WorkflowTraceLaneTest < Minitest::Test
  FASTFILE = Fastlane::FastFile.new(File.expand_path('Fastfile', __dir__))

  def test_lane_builds_the_requested_revision_then_measures_both_apps
    commands = []
    shell = lambda do |*args, **_options|
      commands << args
      next 'base-sha' if args.include?('main^{commit}')
      next 'head-sha' if args.last == 'HEAD'
      ''
    end
    Dir.mktmpdir('workflow trace ') do |dir|
      result = File.join(dir, 'new result')
      runner = Object.new
      runner.define_singleton_method(:run) { |**args| commands << args }
      factory = lambda do |device:, output:|
        assert_equal 'simulator-id', device
        assert_equal result, output
        runner
      end
      WorkflowTrace.stub(:new, factory) do
        FASTFILE.stub(:sh, shell) do
          lane = FASTFILE.runner.lanes.fetch(:ios).fetch(:workflow_trace)
          options = {device: 'simulator-id', base: 'main', output: result}
          WorkflowTrace.stub(:base_has_timer?, true) { lane.call(options) }
          assert_raises(FastlaneCore::Interface::FastlaneError) { lane.call(options) }
        end
      end
      args = commands.pop
      assert_equal({build_dir: commands.last.last, base: 'base-sha', candidate: 'head-sha'}, args)
      assert_equal ['bash', 'fastlane/build_cpu_measurement.sh', 'base-sha', 'simulator-id'], commands.last[0..3]
    end
  end

  def test_lane_records_a_skip_before_selecting_a_device_for_a_base_without_the_timer
    shell = lambda do |*args, **_options|
      next 'base-sha' if args.include?('main^{commit}')
      next 'candidate-sha' if args.last == 'HEAD'
      flunk "Unexpected command for an unsupported base: #{args.inspect}"
    end
    Dir.mktmpdir do |dir|
      output = File.join(dir, 'result')
      FASTFILE.stub(:sh, shell) do
        WorkflowTrace.stub(:base_has_timer?, false) do
          FASTFILE.runner.lanes.fetch(:ios).fetch(:workflow_trace).call(base: 'main', output: output)
        end
      end
      summary = JSON.parse(File.read(File.join(output, 'summary.json')))
      assert_equal 'skipped', summary.fetch('status')
      assert_equal 'base-sha', summary.fetch('base')
      assert_equal 'candidate-sha', summary.fetch('candidate')
      assert_match(/timer/, summary.fetch('reason'))
      refute File.exist?(File.join(output, 'samples.json'))
    end
  end
end

class WorkflowTraceTest < Minitest::Test
  def setup
    @directory = Dir.mktmpdir('workflow results ')
    @runner = WorkflowTrace.new(device: 'device', output: @directory)
  end

  def teardown
    FileUtils.remove_entry(@directory)
  end

  def test_repeats_consistent_increases_and_keeps_each_pair_in_order
    [0, 10].each do |increase|
      measure = lambda do |variant, name|
        ms = 100 + (variant == 'candidate' && name.start_with?('batch-1') ? increase : 0)
        {'Continue 1/3' => ms, 'Continue 2/3' => 100}
      end
      batches = @runner.stub(:measure, measure) { @runner.compare_builds }
      assert_equal(increase.positive? ? 2 : 1, batches.length)
      assert_equal(increase.positive? ? ['Continue 1/3'] : [], WorkflowMetrics.consistent_increases(batches.first))
      assert_empty WorkflowMetrics.consistent_increases(batches.last)
      samples = JSON.parse(File.read(File.join(@directory, 'samples.json')))
      samples.group_by { |sample| sample.fetch('batch') }.each_value do |batch|
        pairs = batch.group_by { |sample| sample.fetch('pair') }
        assert_equal 6, pairs.size
        assert_equal({%w[base candidate] => 3, %w[candidate base] => 3},
                     pairs.values.map { |pair| pair.map { |sample| sample.fetch('variant') } }.tally)
      end
    end
  end

  def test_ci_selects_navigation_changes_in_standalone_and_nested_sdk_checkouts
    root = File.join(@directory, 'repo')
    FileUtils.mkdir_p(root)
    git = ->(*args) { system('git', '-C', root, *args, out: File::NULL, exception: true) }
    git.call('init', '-q')
    git.call('config', 'user.name', 'Test')
    git.call('config', 'user.email', 'test@example.invalid')
    git.call('commit', '--allow-empty', '-qm', 'Initial')
    generator = '.circleci/generate-continuation-parameters.js'
    ['', 'ios'].each do |prefix|
      sdk = File.join(root, prefix)
      script = File.join(sdk, generator)
      FileUtils.mkdir_p(File.dirname(script))
      FileUtils.cp(File.join(WorkflowTrace::ROOT, generator), script)
      {'fastlane/Fastfile' => true, 'fastlane/build_cpu_measurement.sh' => true,
       'RevenueCatUI/Modifiers/EnvironmentValues+Workflow.swift' => true,
       'RevenueCatUI/Templates/V2/WorkflowPaywallView.swift' => true, 'Projects/AutomatedSDKTestsApp/Project.swift' => true, 'Contributing/TESTING.md' => false}.each do |path, expected|
        file = File.join(sdk, path)
        FileUtils.mkdir_p(File.dirname(file))
        File.write(file, 'change')
        git.call('add', '.')
        git.call('commit', '-qm', path)
        output = File.join(@directory, 'parameters.json')
        system('node', script, output, chdir: root, out: File::NULL, exception: true)
        assert_equal expected, JSON.parse(File.read(output)).fetch('workflow_navigation_changed'), file
      end
    end
  end

  def test_build_keeps_candidate_work_out_of_the_base_and_the_developers_workspace
    sdk = File.join(@directory, 'repo', 'ios')
    view = 'RevenueCatUI/Templates/V2/WorkflowPaywallView.swift'
    FileUtils.mkdir_p(File.join(sdk, File.dirname(view)))
    repo = File.dirname(sdk)
    git = ->(*args) { system('git', '-C', repo, *args, out: File::NULL, exception: true) }
    git.call('init', '-q')
    git.call('config', 'user.name', 'Test')
    git.call('config', 'user.email', 'test@example.invalid')
    source = "func transition() {\n    updatePage()\n    #if RC_CPU_MEASUREMENT\n    endTimer()\n    #endif\n}\n"
    File.write(File.join(sdk, view), source)
    File.write(File.join(sdk, '.gitignore'), "Local.xcconfig\n")
    git.call('add', '.')
    git.call('commit', '-qm', 'Base timer')
    candidate = source.sub('    #if', "    extraWork()\n    #if").sub('endTimer()', 'endTimer(stepID)')
    File.write(File.join(sdk, view), candidate)
    File.write(File.join(sdk, 'New View.swift'), 'local source')
    File.write(File.join(sdk, 'Local.xcconfig'), 'fixture')
    bin = File.join(@directory, 'bin')
    Dir.mkdir(bin)
    File.write(File.join(bin, 'tuist'), "#!/bin/sh\ntouch generated-workspace\n")
    File.write(File.join(bin, 'xcodebuild'), <<~SH)
      #!/bin/sh
      set -eu
      variant=$(basename "$(dirname "$PWD")")
      cp "#{view}" "$ARTIFACTS/$variant.swift"
      if [ "$variant" = candidate ]; then test -f 'New View.swift'; else test ! -f 'New View.swift'; fi
      test "$TUIST_RC_REMOTE" = false
    SH
    FileUtils.chmod(0o755, [File.join(bin, 'tuist'), File.join(bin, 'xcodebuild')])
    env = {'PATH' => "#{bin}:#{ENV.fetch('PATH')}", 'ARTIFACTS' => @directory, 'TUIST_RC_REMOTE' => 'true'}
    script = File.join(WorkflowTrace::ROOT, 'fastlane/build_cpu_measurement.sh')
    system(env, 'bash', script, 'HEAD', 'device', File.join(@directory, 'build'), chdir: sdk, exception: true)
    assert_equal source, File.read(File.join(@directory, 'base.swift'))
    assert_equal candidate, File.read(File.join(@directory, 'candidate.swift'))
    refute File.exist?(File.join(sdk, 'generated-workspace'))
  end

  def test_command_timeout_terminates_the_child_and_preserves_its_log
    log = File.join(@directory, 'command.log')
    error = assert_raises(RuntimeError) do
      @runner.run_logged([RbConfig.ruby, '-e', '$stdout.sync = true; puts Process.pid; sleep 10'], log, timeout: 0.2)
    end
    assert_includes error.message, 'Timed out'
    pid = Integer(File.read(log).strip)
    assert_raises(Errno::ESRCH) { Process.kill(0, pid) }
  end

end

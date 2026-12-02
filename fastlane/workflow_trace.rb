require 'digest'
require 'fileutils'
require 'json'
require 'open3'
require 'timeout'
require_relative 'workflow_metrics'

class WorkflowTrace
  ROOT = File.expand_path('..', __dir__)
  BUNDLE = 'com.revenuecat.maestro.ios'
  FLOW = File.join(ROOT, 'Projects/AutomatedSDKTestsApp/maestro/performance/default_workflows.yaml')
  WORKFLOW_REVISION = 'SyT2pFYLTaiQu2S-53iju0KGu91B4x93'

  def self.base_has_timer?(base)
    _, status = Open3.capture2('git', 'grep', '-qF', '#if RC_CPU_MEASUREMENT', base, '--',
                               'RevenueCatUI/Templates/V2/WorkflowPaywallView.swift', chdir: ROOT)
    return false if status.exitstatus == 1
    raise "Cannot check the navigation timer at #{base}." unless status.success?
    true
  end

  def initialize(device:, output:)
    @device, @output = device, File.expand_path(output)
  end

  def run(build_dir:, base:, candidate:)
    devices = JSON.parse(output('xcrun', 'simctl', 'list', 'devices', 'available', '-j')).fetch('devices')
    runtime, entries = devices.find { |_, sims| sims.any? { |sim| sim['udid'] == @device } }
    raise "Simulator #{@device} is unavailable." unless entries
    simulator = entries.find { |sim| sim['udid'] == @device }
    @simulator_data = simulator.fetch('dataPath')
    output('xcrun', 'simctl', 'bootstatus', @device, '-b')
    @apps = %w[base candidate].to_h do |variant|
      [variant, File.join(build_dir, "#{variant}-derived/Build/Products/Release-iphonesimulator/AutomatedSDKTestsApp.app")]
    end
    @hashes = @apps.transform_values do |app|
      info = JSON.parse(output('plutil', '-convert', 'json', '-o', '-', File.join(app, 'Info.plist')))
      build = info.fetch('WorkflowProfileBuild')
      unless info.fetch('CFBundleIdentifier') == BUNDLE && info.fetch('REVENUECAT_API_KEY').start_with?('test_') &&
             build.start_with?('Release:-O:') && build.split.include?('RC_CPU_MEASUREMENT')
        raise "Expected the optimized AutomatedSDK Test Store app with the navigation timer."
      end
      sdk_digest(app)
    end
    @apps.each_key { |variant| measure(variant, "warmup-#{variant}") }
    batches = compare_builds
    repeated = if batches.size == 2
                 WorkflowMetrics.consistent_increases(batches.first) & WorkflowMetrics.consistent_increases(batches.last)
               else
                 []
               end
    write_json('summary.json', {base: base, candidate: candidate, sdk_sha256: @hashes, workload: @workload,
                               model: simulator.fetch('deviceTypeIdentifier'), runtime: runtime,
                               xcode: output('xcodebuild', '-version'), batches: batches, repeated_increases: repeated})
    batches.each_with_index do |batch, index|
      batch.each do |step, result|
        puts format('Batch %d, %s: base %.1f ms, candidate %.1f ms, median paired change %+.1f ms',
                    index + 1, step, result[:base_ms], result[:candidate_ms], result[:median_change_ms])
      end
    end
    puts "Repeated CPU increases: #{repeated.empty? ? 'none observed' : repeated.join(', ')}"
  end

  def compare_builds
    samples = []
    random = Random.new
    batches = []
    2.times do |batch|
      pairs = WorkflowMetrics.orders(random).each_with_index.map do |order, index|
        order.to_h do |variant|
          name = "batch-#{batch + 1}-pair-#{index + 1}-#{variant}"
          reading = measure(variant, name)
          samples << {batch: batch + 1, pair: index + 1, variant: variant, ms: reading}
          write_json('samples.json', samples)
          [variant, reading]
        end
      end
      batches << WorkflowMetrics.compare(pairs)
      break if WorkflowMetrics.consistent_increases(batches.last).empty?
    end
    batches
  end

  def sdk_digest(app)
    Digest::SHA256.file(File.join(app, 'Frameworks/RevenueCatUI.framework/RevenueCatUI')).hexdigest
  end

  def measure(variant, name)
    output('xcrun', 'simctl', 'install', @device, @apps.fetch(variant))
    installed = output('xcrun', 'simctl', 'get_app_container', @device, BUNDLE, 'app')
    raise "Wrong SDK installed for #{name}." unless sdk_digest(installed) == @hashes.fetch(variant)
    data = output('xcrun', 'simctl', 'get_app_container', @device, BUNDLE, 'data')
    workload = launch(@output, File.join(data, 'Library/Caches/workflow-profile.json'), name)
    @workload ||= workload
    unless workload == @workload && workload.fetch('blob_ref') == WORKFLOW_REVISION
      raise "Workflow revision or display settings changed for #{name}."
    end
    journey(@output, name)
    stdout = File.join(@output, "#{name}-app.stdout.log")
    paths = [stdout, File.join(@simulator_data, stdout)]
    log = nil
    self.class.wait_for("CPU readings for #{name}", timeout: 8) do
      path = paths.find { |file| File.file?(file) }
      log = File.read(path) if path
      log && log.lines.count { |line| line.start_with?('WORKFLOW_CPU_NS ') } >= WorkflowMetrics::STEPS.size
    end
    WorkflowMetrics.readings(log).tap { |reading| puts "#{name}: #{reading}" }
  end

  def write_json(name, data)
    File.write(File.join(@output, name), JSON.pretty_generate(data) + "\n")
  end

  def self.wait_for(description, timeout: 60)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    loop do
      return if yield
      raise "Timed out: #{description}" if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
      sleep 0.2
    end
  end

  def output(*command)
    text, status = Open3.capture2(*command, chdir: ROOT)
    raise "#{command.first} failed with exit code #{status.exitstatus}." unless status.success?
    text.strip
  end

  def run_logged(command, path, timeout: 180)
    File.open(path, 'w') do |log|
      pid = Process.spawn(*command, chdir: ROOT, out: log, err: log)
      process = Process.detach(pid)
      begin
        status = Timeout.timeout(timeout) { process.value }
        raise "#{command.first} failed with exit code #{status.exitstatus}. See #{path}." unless status.success?
      rescue Timeout::Error
        Process.kill('KILL', pid) if process.alive?
        process.join
        raise "Timed out: #{command.first}. See #{path}."
      end
    end
  end

  def launch(directory, identity, name)
    FileUtils.rm_f(identity)
    output('xcrun', 'simctl', 'launch', '--terminate-running-process',
           "--stdout=#{File.join(directory, "#{name}-app.stdout.log")}",
           "--stderr=#{File.join(directory, "#{name}-app.stderr.log")}", @device, BUNDLE,
           '-e2e_test_flow', 'open_workflow', '-workflow_offering_identifier', 'default_workflows',
           '-workflow_profile', 'YES', '-app_user_id', 'workflow-instruments',
           '-AppleLanguages', '(en)', '-AppleLocale', 'en_US')
    self.class.wait_for('workflow configuration', timeout: 90) { File.exist?(identity) }
    workload = JSON.parse(File.read(identity))
    raise 'Disable Reduce Motion on the simulator before this run.' if workload['reduce_motion']
    workload
  end

  def journey(directory, name)
    logs = File.join(directory, 'maestro')
    FileUtils.mkdir_p(logs)
    run_logged(['maestro', '--device', @device, 'test', '--format', 'JUNIT',
                '--output', File.join(logs, "#{name}.xml"), '--debug-output', File.join(logs, name), FLOW],
               File.join(logs, "#{name}.log"))
  end
end

require 'minitest/autorun'
require_relative 'workflow_metrics'

class WorkflowMetricsTest < Minitest::Test
  def test_reads_only_the_two_completed_forward_steps
    first = "WORKFLOW_CPU_NS 9gpLztf 1500000\n"
    second = "WORKFLOW_CPU_NS Ft8jBdN 2000000\n"
    assert_equal({'Continue 1/3' => 1.5, 'Continue 2/3' => 2.0},
                 WorkflowMetrics.readings("Presented paywall\n" + first + second))
    [first, second + first, first + second + second, first.sub('1500000', '0') + second].each do |log|
      assert_raises(RuntimeError) { WorkflowMetrics.readings(log) }
    end
  end

  def test_compares_each_tap_with_the_base_in_the_same_pair
    # Differences between pairs are larger than the change to either tap.
    pairs = [1, 200, 300, 10, 90, 50].map do |value|
      {'base' => {'Continue 1/3' => value, 'Continue 2/3' => value + 100},
       'candidate' => {'Continue 1/3' => value + 10, 'Continue 2/3' => value + 90}}
    end
    pairs.last['candidate']['Continue 1/3'] -= 20
    report = WorkflowMetrics.compare(pairs)
    assert_equal [10, 10, 10, 10, 10, -10], report.fetch('Continue 1/3').fetch(:paired_deltas_ms)
    assert_equal 10, report.fetch('Continue 1/3').fetch(:median_change_ms)
    assert_equal(-10, report.fetch('Continue 2/3').fetch(:median_change_ms))
  end

  def test_each_build_goes_first_in_half_the_pairs
    orders = WorkflowMetrics.orders(Random.new(12))
    assert_equal({%w[base candidate] => 3, %w[candidate base] => 3}, orders.tally)
  end
end

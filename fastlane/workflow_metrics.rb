module WorkflowMetrics
  STEPS = {'9gpLztf' => 'Continue 1/3', 'Ft8jBdN' => 'Continue 2/3'}.freeze
  PAIRS = 6

  def self.readings(stdout)
    markers = stdout.lines.grep(/^WORKFLOW_CPU_NS /).map(&:split)
    unless markers.map { |marker| marker[1] } == STEPS.keys
      raise 'Missing, duplicate or out-of-order forward transition.'
    end
    markers.to_h do |_, step, ns|
      raise 'Invalid main-thread CPU time.' unless ns&.match?(/\A[1-9]\d*\z/)
      [STEPS.fetch(step), Integer(ns) / 1e6]
    end
  end

  def self.orders(random)
    ([%w[base candidate], %w[candidate base]] * (PAIRS / 2)).shuffle(random: random)
  end

  def self.compare(pairs)
    STEPS.values.to_h do |step|
      base = pairs.map { |pair| pair.fetch('base').fetch(step) }
      candidate = pairs.map { |pair| pair.fetch('candidate').fetch(step) }
      deltas = candidate.zip(base).map { |after, before| after - before }
      [step, {base_ms: median(base), candidate_ms: median(candidate),
              paired_deltas_ms: deltas, median_change_ms: median(deltas)}]
    end
  end

  def self.consistent_increases(report)
    report.keys.select { |step| report.fetch(step).fetch(:paired_deltas_ms).all?(&:positive?) }
  end

  def self.median(values)
    sorted = values.sort
    (sorted.fetch((sorted.size - 1) / 2) + sorted.fetch(sorted.size / 2)) / 2.0
  end
end

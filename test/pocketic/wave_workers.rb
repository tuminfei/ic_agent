# frozen_string_literal: true

# Test-only worker reuse across waves. Every wave owns a new QueryBatch and
# a new Flights table. Never retain an agent or response on the worker.
class WaveWorkers
  def initialize(width)
    @jobs = Queue.new
    @workers = Array.new(width) do
      Thread.new do
        while (task = @jobs.pop)
          batch, done = task
          begin
            batch.send(:consume)
            done << nil
          rescue StandardError => e
            done << e
          ensure
            batch = done = task = nil
          end
        end
      end
    end
  end

  def run(batch)
    done = Queue.new
    @workers.size.times { @jobs << [batch, done] }
    error = Array.new(@workers.size) { done.pop }.compact.first
    raise error if error

    batch.instance_variable_get(:@results)
  end

  def close
    @jobs.close
    @workers.each(&:value)
  end
end

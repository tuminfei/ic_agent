# frozen_string_literal: true

require 'json'

module UploadProfile
  def self.run(agent, id)
    legacy = agent.clone(freeze: false)
    legacy.define_singleton_method(:submit_update) { |*a| super(*a) }
    services = [legacy, agent].map { |a| IcAgent::Standards::Management.new(a) }
    [65_536, 1_048_576].each do |size|
      data = 'x'.b * size
      digest = Digest::SHA256.digest(data).bytes
      durations = [[], []]
      21.times do |round|
        [0, 1].rotate(round % 2).each do |index|
          start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
          result = services[index].upload_chunk(id, data).wait
          elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
          abort 'Incorrect upload' unless result.dig(0, 'value', 'hash') == digest

          durations[index] << elapsed unless round.zero?
        end
      end
      puts JSON.generate(size: size, hex: durations.first, binary: durations.last)
    end
  end
end

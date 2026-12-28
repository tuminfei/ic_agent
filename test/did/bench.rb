# frozen_string_literal: true

require_relative '../../spec/support/offline'
require 'ic_agent'

def elapsed
  start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  yield
  Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
end

large = File.read('spec/ic_agent/canister_spec.rb').split("<<~DIDL_DOC\n", 2).last.split(/^ +DIDL_DOC$/, 2).first.gsub(/^      /, '')
inputs = {
  small: "service : {\n  f : (text) -> (text) query;\n}",
  governance: large,
  shared: "type T = text;\nservice : {\n" + (1..25).map { |i| "  f#{i} : (T) -> (T) query;\n" }.join + '}',
  deep: "service : {\n  f : (#{'opt ' * 16}nat) -> ();\n}"
}
inputs.each do |name, source|
  build = -> { IcAgent::Actor.new(Object.new, 'offline', source) }
  cold = elapsed(&build)
  GC.start
  allocated = GC.stat(:total_allocated_objects)
  times = Array.new(5) { elapsed(&build) }
  objects = (GC.stat(:total_allocated_objects) - allocated) / times.size
  puts format('%s cold=%.3fms median=%.3fms objects=%d', name, cold * 1000, times.sort[2] * 1000, objects)
end
Offline.verify!

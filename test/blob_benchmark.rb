# frozen_string_literal: true

require_relative '../spec/support/offline'
Offline.verify!
require 'ic_agent'
require 'json'

types = IcAgent::Candid::BaseTypes
[65_536, 1_048_576].each do |size|
  formats = { array: [types.vec(types.nat8), Array.new(size, 123)] }
  formats[:binary] = [types.blob, '{'.b * size] if types.respond_to?(:blob)
  formats.each do |format, (type, value)|
    [false, true].each do |nested|
      field = nested ? types.record('data' => type) : type
      expected = nested ? { 'data' => value } : value
      args = [{ type: field, value: expected }]
      bytes = IcAgent::Candid.encode_bytes(args)
      %i[encode decode].each do |operation|
        info = { version: IcAgent::VERSION, size: size, format: format, nested: nested, operation: operation }
        begin
          rows = Array.new(6) do
            GC.start
            before = GC.stat(:total_allocated_objects)
            start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
            output = if operation == :encode
                       IcAgent::Candid.encode_bytes(args)
                     else
                       IcAgent::Candid.decode_bytes(bytes, [field]).first.fetch('value')
                     end
            elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - start
            allocated = GC.stat(:total_allocated_objects) - before
            abort 'Mismatch' unless output == (operation == :encode ? bytes : expected)
            [(elapsed * 1000).round(3), allocated]
          end.drop(1)
          puts JSON.generate(info.merge(samples: rows, median: rows.transpose.map { |r| r.sort[2] }))
        rescue IcAgent::ValueError => e
          raise unless format == :array && size > 1_000_000 && operation == :decode && e.message == 'Candid collection limit'

          puts JSON.generate(info.merge(error: e.message))
        end
      end
    end
  end
end

# frozen_string_literal: true

require 'json'
require 'open3'
require 'zlib'

# Run the complete local comparison. Use a new path to retain failed runs.
output = ARGV.fetch(0)
abort 'Set IC_NATIVE_LIB and POCKET_IC_BIN' unless %w[IC_NATIVE_LIB POCKET_IC_BIN].all? { |key| File.file?(ENV.fetch(key)) }
abort 'Run from the checkout root' unless File.file?('test/pocketic/run.cjs')
mac = RUBY_PLATFORM.include?('darwin')
abort 'Expected macOS or Linux' unless mac || RUBY_PLATFORM.include?('linux')

File.open(output, 'wbx') do |file|
  Zlib::GzipWriter.wrap(file) do |stream|
    (1..3).each do |round|
      %w[default pool].each do |transport|
        independent = round == 2 ? %w[0 1 1 0] : %w[1 0 0 1]
        (independent + %w[paired paired]).each do |mode|
          warn "round=#{round} transport=#{transport} path=#{mode}"
          env = { 'BUNDLE_GEMFILE' => File.expand_path('native/Gemfile'),
                  'IC_TYPED_PROFILE' => transport, 'IC_TYPED_HEX' => mode,
                  'IC_TYPED_PHASES' => nil, 'IC_PEAK_RSS' => mac ? '1' : '0' }
          out, err, status = Open3.capture3(env, 'node', 'test/pocketic/run.cjs')
          abort "PocketIC comparison failed (exit #{status.exitstatus})" unless status.success?

          rows = out.lines.grep(/^\{/).map { |line| JSON.parse(line) }
          abort 'Expected two independent instances' unless rows.length == 2
          peaks = err.scan(/(\d+)\s+maximum resident set size/).flatten if mac
          rows.each_with_index do |row, i|
            abort 'Unexpected transport' unless row.fetch('transport') == transport
            row['peak_rss_bytes'] = Integer(peaks.fetch(i)) if mac
            abort 'Missing peak RSS' unless row.fetch('peak_rss_bytes').positive?

            stream.puts JSON.generate(row.merge('round' => round))
          end
        end
      end
    end
  end
end

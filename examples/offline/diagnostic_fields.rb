# frozen_string_literal: true

require_relative '../public_fixture'

error = IcAgent::ProtocolError.new('Read failed', phase: :read, http_status: 503)
raise unless error.phase == :read && error.http_status == 503
# Report bounded metadata, never the original envelope.
puts "PASS phase=#{error.phase} status=#{error.http_status}"

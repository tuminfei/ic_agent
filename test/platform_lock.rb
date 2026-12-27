# frozen_string_literal: true

require 'digest'
require 'rubygems'

# The historical lock contains only platform-neutral gem records. Adapt its
# platform stanza inside the throwaway Linux build, never in the checkout.
module BaselineLock
  SHA = '66d11110ea50407a5ba399e78ad9add424d3fdc0dd0ba3cab5fb8eb20268d769'
  ORIGINAL = "PLATFORMS\n  arm64-darwin-22\n"

  def self.linux(lock, platform)
    raise 'Unreviewed baseline lock' unless Digest::SHA256.hexdigest(lock) == SHA
    raise 'Unsupported replay platform' unless %w[x86_64-linux aarch64-linux].include?(platform)

    lock.sub(ORIGINAL, "PLATFORMS\n  #{platform}\n")
  end
end

if $PROGRAM_NAME == __FILE__
  abort 'Only run during a disposable baseline image build' unless Dir.pwd == '/baseline'
  abort 'Unexpected runtime' unless RUBY_ENGINE == 'ruby' && RUBY_VERSION == '2.7.7'
  platform = Gem::Platform.local.to_s
  File.binwrite('Gemfile.lock', BaselineLock.linux(File.binread('Gemfile.lock'), platform))
  puts "Original lock SHA256 #{BaselineLock::SHA}, replay platform #{platform}"
end

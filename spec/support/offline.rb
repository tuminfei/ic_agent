# frozen_string_literal: true

require 'socket'
require 'net/http'

# Load before ic_agent. No local or remote connections in the default suite.
module Offline
  class Blocked < StandardError; end

  @attempts = []
  def self.block!(operation)
    @attempts << operation
    raise Blocked, "Offline suite blocked #{operation}"
  end

  def self.verify!
    raise Blocked, "Unexpected network: #{@attempts.join(', ')}" unless @attempts.empty?
  end

  def self.guard(target, *methods)
    target.prepend(Module.new do
      methods.each do |name|
        define_method(name) { |*| Offline.block!("#{target}##{name}") }
      end
    end)
  end

  guard Net::HTTP, :connect
  guard TCPSocket, :initialize
  guard Socket.singleton_class, :tcp
  guard Socket, :connect, :connect_nonblock, :send, :sendmsg, :sendmsg_nonblock
  guard UDPSocket, :connect, :send, :sendmsg, :sendmsg_nonblock
end

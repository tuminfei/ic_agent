# frozen_string_literal: true

module IcAgent
  class DelegateIdentity
    attr_reader :identity, :delegations, :der_pubkey

    def initialize(identity, delegation, clock: -> { Process.clock_gettime(Process::CLOCK_REALTIME, :nanosecond) })
      @identity = identity
      @clock = clock
      @der_pubkey = blob(delegation.fetch('publicKey'))
      links = delegation.fetch('delegations')
      invalid! unless links.is_a?(Array) && links.length.between?(1, 20)

      keys = [@der_pubkey]
      @delegations = links.map do |link|
        d = normalize(link.fetch('delegation'))
        signature = blob(link.fetch('signature'))
        payload = "\x1Aic-request-auth-delegation".b + Utils.to_request_id(d)
        invalid! if keys.include?(d['pubkey']) || !verify_link(keys.last, payload, signature)

        keys << d['pubkey']
        { 'delegation' => d, 'signature' => signature }.freeze
      end.freeze
      invalid! unless keys.last == identity.der_pubkey
      freeze
    rescue StandardError
      invalid!
    end

    def sign(msg, target: nil, request_type: nil)
      now = @clock.call
      @delegations.each do |link|
        d = link['delegation']
        invalid! unless d['expiration'] > now
        invalid! if d['targets'] && !d['targets'].include?(target)
        invalid! if d['permissions'] == 'queries' && !%w[query read_state].include?(request_type)
      end
      @identity.sign(msg)
    end

    # Informational only. Signing still verifies every delegation and target.
    def remaining_ns
      expiry = @delegations.map { |link| link.fetch('delegation').fetch('expiration') }.min
      [expiry - @clock.call, 0].max
    end

    def sender
      Principal.self_authenticating(@der_pubkey)
    end

    def self.from_json(ic_identity, ic_delegation)
      key = JSON.parse(ic_identity).fetch(1)
      raise ArgumentError unless key.is_a?(String) && [64, 128].include?(key.length)

      new(Identity.new(key[0, 64]), JSON.parse(ic_delegation))
    rescue StandardError
      raise VerificationError, 'Invalid delegated identity', cause: nil
    end

    def to_s
      '#<IcAgent::DelegateIdentity>'
    end
    alias inspect to_s

    private

    def verify_link(key, message, signature)
      Signing.verify(key, message, signature)
    end

    def invalid!
      raise VerificationError, 'Invalid, expired or unauthorized delegation', cause: nil
    end

    def blob(value)
      invalid! unless value.is_a?(String)
      return value.b.freeze if value.encoding == Encoding::BINARY

      invalid! unless value.match?(/\A(?:[a-fA-F0-9]{2})*\z/)
      [value].pack('H*').freeze
    end

    def normalize(raw)
      invalid! unless (raw.keys - %w[pubkey expiration targets permissions]).empty?
      expiration = raw.fetch('expiration')
      expiration = Integer(expiration, 16) if expiration.is_a?(String) && expiration.match?(/\A[0-9a-fA-F]+\z/)
      invalid! unless expiration.is_a?(Integer) && expiration.between?(1, 2**64 - 1)
      data = { 'pubkey' => blob(raw.fetch('pubkey')), 'expiration' => expiration }
      if raw.key?('targets')
        targets = raw['targets']
        invalid! unless targets.is_a?(Array) && targets.size <= 1000

        data['targets'] = targets.map { |t| blob(t) }.freeze
        invalid! if data['targets'].any? { |t| t.bytesize > 29 }
      end
      if raw.key?('permissions')
        invalid! unless %w[all queries].include?(raw['permissions'])

        data['permissions'] = raw['permissions'].encode('UTF-8').freeze
      end
      data.freeze
    end
  end
end

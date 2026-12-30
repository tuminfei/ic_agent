# frozen_string_literal: true

module IcAgent
  class PublicCanisters
    class Bridge
      # Syntax/network checks only. No ownership or minter acceptance guarantee.
      def valid_recipient?(address)
        return false unless address.is_a?(String) && address.bytesize.between?(1, 90) && address.ascii_only?

        chain = asset.details.fetch('bridge')
        return ethereum_address?(address) if chain == 'ethereum'
        return witness_address?(address) if chain == 'bitcoin' && address.downcase.start_with?('bc1')

        raw = base58(address)
        return false unless raw
        return raw.bytesize == 32 if chain == 'solana'

        versions = { 'bitcoin' => [0, 5], 'dogecoin' => [30, 22] }.fetch(chain)
        return false unless raw.bytesize == 25 && versions.include?(raw.getbyte(0))

        checksum = Digest::SHA256.digest(Digest::SHA256.digest(raw.byteslice(0, 21)))
        raw.byteslice(21, 4) == checksum.byteslice(0, 4)
      end

      private

      def ethereum_address?(text)
        return false unless text.match?(/\A0x[0-9a-fA-F]{40}\z/)

        body = text[2..]
        return true if body == body.downcase || body == body.upcase

        # Mixed case requires EIP-55. SHA3-256 uses different padding.
        hash = OpenSSL::Digest.new('KECCAK-256').hexdigest(body.downcase)
        body.each_char.with_index.all? do |char, i|
          char == (hash[i].to_i(16) >= 8 ? char.upcase : char.downcase)
        end
      rescue OpenSSL::Digest::DigestError, RuntimeError
        false
      end

      def base58(text)
        n = 0
        text.each_char do |char|
          digit = '123456789ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz'.index(char)
          return nil unless digit

          n = n * 58 + digit
        end
        bytes = []
        while n.positive?
          n, byte = n.divmod(256)
          bytes << byte
        end
        ("\0".b * text[/\A1*/].size) + bytes.reverse.pack('C*')
      end

      # BIP-173 / BIP-350. Only mainnet v0 and v1 Taproot forms.
      def witness_address?(text)
        return false unless text == text.downcase || text == text.upcase

        data = text.downcase[3..].chars.map { |c| 'qpzry9x8gf2tvdw0s3jn54khce6mua7l'.index(c) }
        return false if data.include?(nil) || ![0, 1].include?(data.first)

        words = data[1...-6]
        return false unless words.size == 52 || (data.first.zero? && words.size == 32)
        return false if words.size == 52 && (words.last & 15).positive?

        generators = [0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3]
        checksum = ([3, 3, 0, 2, 3] + data).reduce(1) do |acc, word|
          result = ((acc & 0x1ffffff) << 5) ^ word
          generators.each_with_index { |mask, i| result ^= mask if acc[25 + i] == 1 }
          result
        end
        checksum == (data.first.zero? ? 1 : 0x2bc830a3)
      end
    end
  end
end

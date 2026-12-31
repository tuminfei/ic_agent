require 'digest/sha2'
require 'leb128'

module IcAgent
  module Utils
    # Encodes a list of items into a binary string.
    #
    # Parameters:
    # - l: The list of items to encode.
    #
    # Returns: The binary string representation of the encoded list.
    def self.encode_list(l)
      ret = ''
      l.each do |item|
        v = item
        if item.is_a?(Array)
          v = encode_list(item)
        end
        if item.is_a?(Integer)
          v = LEB128.encode_unsigned(v).string
        end
        if item.is_a?(String)
          v = item
        end
        ret += Digest::SHA256.digest(v)
      end
      ret
    end

    # Computes a hash value for sorting records by key.
    #
    # Parameters:
    # - s: The key to hash.
    #
    # Returns: The computed hash value.
    def self.label_hash(s)
      if s =~ /(^_\d+_$)|(^_0x[0-9a-fA-F]+_$)/
        num = s[1..-2]
        begin
          if num.start_with?("0x")
            num = num.to_i(16)
          else
            num = num.to_i
          end
        rescue
          # fallback
        end
        if num.is_a?(Integer) && num >= 0 && num < 2**32
          return num
        end
      end
      idl_hash(s)
    end

    # Computes a hash value for an IDL string.
    #
    # Parameters:
    # - s: The IDL string to hash.
    #
    # Returns: The computed hash value.
    def self.idl_hash(s)
      h = 0
      s.each_byte do |c|
        h = (h * 223 + c) & 0xffff_ffff
      end
      h
    end

    # Converts a data structure into a request ID.
    #
    # Parameters:
    # - d: The data structure to convert.
    #
    # Returns: The request ID as a binary string.
    def self.to_request_id(d)
      return nil unless d.is_a?(Hash)

      representation_hash(d)
    end

    def self.representation_hash(value)
      bytes = case value
              when Hash
                value.map { |k, v| representation_hash(k.to_s) + representation_hash(v) }.sort.join
              when Array then value.map { |v| representation_hash(v) }.join
              when Integer
                raise ValueError, 'Negative request integer' if value.negative?

                LEB128.encode_unsigned(value).string
              when String then value
              else raise ValueError, 'Unsupported request field'
              end
      Digest::SHA256.digest(bytes)
    end

    # Decodes a binary blob into a string.
    #
    # Parameters:
    # - blob_bytes: The binary blob to decode.
    #
    # Returns: The decoded string.
    def self.decode_blob(blob_bytes)
      blob_bytes.pack('C*')
    end
  end
end

require 'ipaddr'
require_relative 'principal'
require_relative 'certificate'
require 'leb128'
require_relative 'cbor'

module IcAgent
  class SyetemState
    def self.canister_creation_timestamp(agent, canister_id)
      certified_timestamp(agent, canister_id, 'canister_creation_timestamp')
    end

    def self.last_install_timestamp(agent, canister_id)
      certified_timestamp(agent, canister_id, 'last_install_timestamp')
    end

    def self.certified_timestamp(agent, target, field)
      bytes = certified_leaf(agent, target, ['canister', Principal.from_str(target).bytes, field])
      return nil unless bytes

      if bytes.bytesize.between?(1, 10) && bytes.getbyte(-1) < 128
        value = LEB128.decode_unsigned(StringIO.new(bytes))
        return value if value < 2**64 && LEB128.encode_unsigned(value).string.b == bytes
      end
      raise DecodeError, 'Invalid certified timestamp'
    end
    private_class_method :certified_timestamp

    def self.canister_metadata(agent, canister_id, name)
      path = ['canister', Principal.from_str(canister_id).bytes, 'metadata', name]
      certified_leaf(agent, canister_id, path)
    end

    def self.did_metadata(agent, allow_legacy: false)
      lambda do |id|
        bytes = canister_metadata(agent, id, 'candid:service')
        next bytes.force_encoding(Encoding::UTF_8) if bytes
        raise VerificationError, 'No certified DID' unless allow_legacy == true

        nil
      end
    end

    SubnetInfo = Data.define(:id, :public_key, :timestamp_ns, :ranges, :range_source)

    def self.subnet_for_canister(agent, canister_id)
      target = Principal.from_str(canister_id)
      reader = agent.clone(freeze: false)
      cert = reader.read_state_raw(target.to_str, [['subnet']])
      id = Certificate.delegation(cert)&.fetch('subnet_id') || root_id(reader)
      info = subnet_details(reader, cert, id, true)
      unless info.ranges.any? { |lo, hi| target.bytes.between?(lo.bytes, hi.bytes) }
        raise VerificationError, 'Canister outside current subnet ranges'
      end

      info
    end

    def self.root_id(agent)
      OpenSSL::Digest::SHA224.digest(agent.root_key) + "\x02".b
    end
    private_class_method :root_id

    # A directory must come from the root itself, never a delegated subnet.
    def self.subnets(agent)
      directory(agent).keys.map { |id| Principal.new(bytes: id).to_str.freeze }.freeze
    end

    def self.subnet_type(agent, subnet_id)
      id = Subnet.new(subnet_id).bytes.b.freeze
      raise ArgumentError, 'Invalid subnet ID' unless id.bytesize.between?(1, MAX_LENGTH_IN_BYTES)

      fields = directory(agent)[id]
      return nil unless fields

      status, value = Certificate.lookup_result(['type'], CBOR::Tagged.new(55_799, { 'tree' => fields }))
      return nil if status == :absent
      raise VerificationError, 'Incomplete subnet type' unless status == :found
      unless %w[application system verified_application cloud_engine].include?(value)
        raise VerificationError, 'Unknown subnet type'
      end

      value.dup.freeze
    end

    def self.directory(agent)
      root = root_id(agent)
      target = Subnet.new(Principal.new(bytes: root))
      # Bound both CBOR layers before hashing and validating the directory.
      cert = agent.read_state_raw(target, [['subnet']], max_bytes: 4 << 20, max_items: 131_072, root_only: true)
      raise VerificationError, 'Delegated directory' if Certificate.delegation(cert)

      tree = Certificate.subtree(['subnet'], Certificate.tree(cert))
      raise VerificationError, 'Missing subnet proof' unless tree

      entries = children(tree)
      unless entries.size.between?(1, 4096) && entries.all? { |id, _| id.bytesize.between?(1, MAX_LENGTH_IN_BYTES) }
        raise VerificationError, 'Invalid subnet directory'
      end
      entries.to_h.tap do |result|
        raise VerificationError, 'Missing root subnet' unless result.key?(root)
      end
    end
    private_class_method :directory

    def self.subnet_info(agent, subnet_id)
      reader = agent.clone(freeze: false)
      id = Subnet.new(subnet_id).bytes.b.freeze
      raise ArgumentError, 'Invalid subnet ID' unless id.bytesize.between?(1, MAX_LENGTH_IN_BYTES)

      target = Subnet.new(Principal.new(bytes: id))
      cert = reader.read_state_raw(target, [['canister_ranges', id], ['subnet', id]])
      subnet_details(reader, cert, id, false)
    end

    # Agent has already verified the certificate and its delegation. Only
    # root-signed ranges can establish a canister's subnet membership.
    def self.subnet_details(reader, cert, id, by_canister)
      unless id.is_a?(String) && id.bytesize.between?(1, MAX_LENGTH_IN_BYTES)
        raise VerificationError, 'Invalid subnet ID'
      end

      delegation = Certificate.delegation(cert)
      if delegation
        raise VerificationError, 'Wrong subnet' unless delegation.fetch('subnet_id') == id

        parent = Certification.decode(delegation.fetch('certificate'))
        key = Certificate.lookup(['subnet', id, 'public_key'], parent)
      else
        raise VerificationError, 'Wrong root subnet' unless root_id(reader) == id

        key = reader.root_key
      end
      raise VerificationError, 'Missing subnet key' unless key.is_a?(String)

      proof = by_canister && parent ? parent : cert
      ranges = proven_ranges(proof, ['canister_ranges', id], ['subnet', id, 'canister_ranges'])
      # A fresh subnet reply may carry an older root-signed delegation.
      time = Certificate.lookup(['time'], proof)
      raise VerificationError, 'Missing subnet time' unless time.is_a?(String)

      source = delegation && !by_canister ? :subnet : :root
      SubnetInfo.new(Principal.new(bytes: id).to_str.freeze, key.b.freeze, LEB128.decode_unsigned(StringIO.new(time)), ranges, source)
    end
    private_class_method :subnet_details

    def self.proven_ranges(cert, path, legacy)
      root = Certificate.subtree(path, Certificate.tree(cert))
      if root
        blocks = children(root).map do |label, leaf|
          raise VerificationError, 'Incomplete range shard' unless leaf[0] == NodeId::LEAF

          [label, leaf[1]]
        end
      else
        state, bytes = Certificate.lookup_result(legacy, cert)
        raise VerificationError, 'Incomplete range proof' if state == :unknown || (state == :absent && Certificate.lookup_result(path, cert).first == :unknown)
        raise VerificationError, 'No certified ranges' if state == :absent

        blocks = [[nil, bytes]]
      end
      pairs = blocks.flat_map do |label, block|
        raise VerificationError, 'Invalid range bytes' unless block.is_a?(String) && block.encoding == Encoding::BINARY

        value = CBOR.decode(block)
        value = value.value if value.is_a?(CBOR::Tagged) && value.tag == 55_799
        raise VerificationError, 'Invalid range list' unless value.is_a?(Array)
        if label && !(value.first.is_a?(Array) && value.first.first == label)
          raise VerificationError, 'Invalid range shard start'
        end

        value
      end
      previous = nil
      pairs.map do |pair|
        unless pair.is_a?(Array) && pair.size == 2 &&
               pair.all? { |v| v.is_a?(String) && v.encoding == Encoding::BINARY && v.bytesize <= MAX_LENGTH_IN_BYTES } &&
               pair.first <= pair.last && (!previous || previous < pair.first)
          raise VerificationError, 'Invalid certified range'
        end
        previous = pair.last
        pair.map { |v| Principal.new(bytes: v.freeze).freeze }.freeze
      end.freeze
    rescue CBOR::MalformedFormatError
      raise VerificationError, 'Invalid certified ranges', cause: nil
    end
    private_class_method :proven_ranges

    def self.subnet_metrics(agent, subnet_id)
      target = Subnet.new(subnet_id)
      raw = certified_leaf(agent, target, ['subnet', target.bytes, 'metrics'])
      raise VerificationError, 'Missing subnet metrics' unless raw

      data = CBOR.decode(raw)
      data = data.value if data.is_a?(CBOR::Tagged) && data.tag == 55_799
      keys = %w[num_canisters canister_state_bytes consumed_cycles_total update_transactions_total]
      raise DecodeError, 'Invalid subnet metrics' unless data.is_a?(Hash)

      packed = data.key?(0)
      raise DecodeError, 'Ambiguous metrics' if packed && keys.any? { |k| data.key?(k) }

      result = keys.each_with_index.to_h do |name, i|
        value = data.fetch(packed ? i : name)
        if i == 2
          raise DecodeError, 'Invalid cycles' unless value.is_a?(Hash)

          high = value[1]
          value = (uint64(high.nil? ? 0 : high) << 64) + uint64(value.fetch(0))
        else
          value = uint64(value)
        end
        [name, value]
      end
      result
    rescue CBOR::MalformedFormatError, KeyError
      raise DecodeError, 'Invalid subnet metrics', cause: nil
    end

    def self.api_boundary_nodes(agent, target)
      path = ['api_boundary_nodes']
      cert = agent.read_state_raw(target, [path])
      root = Certificate.subtree(path, Certificate.tree(cert))
      raise VerificationError, 'Missing boundary nodes' unless root

      children(root).map do |id, subtree|
        raise VerificationError, 'Invalid node ID' unless id.bytesize.between?(1, MAX_LENGTH_IN_BYTES)

        fields = children(subtree).to_h do |key, leaf|
          raise VerificationError, 'Invalid node field' unless leaf[0] == NodeId::LEAF && leaf[1].is_a?(String)

          [key, leaf[1].b]
        end
        domain = fields.fetch('domain')
        labels = domain.split('.', -1)
        unless domain.bytesize <= 253 && labels.size > 1 && labels.last.match?(/[a-z]/i) &&
               labels.all? { |label| label.match?(/\A[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\z/i) }
          raise VerificationError, 'Invalid boundary domain'
        end
        check_address(fields.fetch('ipv6_address'), :ipv6?)
        check_address(fields['ipv4_address'], :ipv4?) if fields.key?('ipv4_address')
        fields.slice('domain', 'ipv6_address', 'ipv4_address').merge('node_id' => Principal.new(bytes: id).to_str)
      end
    rescue KeyError, IPAddr::InvalidAddressError
      raise VerificationError, 'Invalid boundary node', cause: nil
    end

    def self.check_address(value, kind)
      raise VerificationError, 'Invalid node address' if value.match?(/[\/%]/) || !IPAddr.new(value).public_send(kind)
    end

    def self.children(root)
      nodes = Certificate.flatten_forks(root)
      unless nodes.all? { |node| node[0] == NodeId::LABELED } && nodes.each_cons(2).all? { |a, b| a[1] < b[1] }
        raise VerificationError, 'Incomplete or unordered node proof'
      end

      nodes.map { |node| node.drop(1) }
    end

    def self.uint64(value)
      raise DecodeError, 'Invalid metric' unless value.is_a?(Integer) && value.between?(0, 2**64 - 1)

      value
    end

    def self.certified_leaf(agent, target, path)
      status, bytes = Certificate.lookup_result(path, agent.read_state_raw(target, [path]))
      return nil if status == :absent
      raise VerificationError, 'Incomplete certified path' unless status == :found && bytes.is_a?(String)

      bytes.b
    end
    private_class_method :certified_leaf, :uint64, :children, :check_address

    # Retrieves the system time from a canister's state.
    #
    # Parameters:
    # - agent: The IcAgent::Client instance.
    # - canister_id: The ID of the canister.
    #
    # Returns: The system time as a timestamp.
    def self.time(agent, canister_id)
      cert = agent.read_state_raw(canister_id, [['time']])
      timestamp = Certificate.lookup(['time'], cert)
      str_io = StringIO.new(timestamp)
      LEB128.decode_unsigned(str_io)
    end

    # Retrieves the public key of a subnet from a canister's state.
    #
    # Parameters:
    # - agent: The IcAgent::Client instance.
    # - canister_id: The ID of the canister.
    # - subnet_id: The ID of the subnet.
    #
    # Returns: The public key of the subnet in hexadecimal format.
    def self.subnet_public_key(agent, canister_id, subnet_id)
      path = ['subnet', Principal.from_str(subnet_id).bytes, 'public_key']
      cert = agent.read_state_raw(canister_id, [path])
      pubkey = Certificate.lookup(path, cert)
      pubkey.unpack1('H*')
    end

    # Retrieves the canister ranges of a subnet from a canister's state.
    #
    # Parameters:
    # - agent: The IcAgent::Client instance.
    # - canister_id: The ID of the canister.
    # - subnet_id: The ID of the subnet.
    #
    # Returns: An array of canister ranges, where each range is represented as an array of Principal instances.
    def self.subnet_canister_ranges(agent, canister_id, subnet_id)
      path = ['subnet', Principal.from_str(subnet_id).bytes, 'canister_ranges']
      cert = agent.read_state_raw(canister_id, [path])
      ranges = Certificate.lookup(path, cert)
      return decode_ranges(ranges) if ranges

      path = ['canister_ranges', Principal.from_str(subnet_id).bytes]
      shards = agent.read_state_raw(Subnet.new(subnet_id), [path])
      root = Certificate.subtree(path, Certificate.tree(shards))
      raise VerificationError, 'Missing range shards' unless root

      Certificate.flatten_forks(root).flat_map do |item|
        raise VerificationError, 'Incomplete range shard' unless item[0] == NodeId::LABELED

        decode_ranges(Certificate.lookup(path + [item[1]], shards))
      end
    end

    def self.decode_ranges(bytes)
      ranges = CBOR.decode(bytes)
      ranges = ranges.value if ranges.is_a?(CBOR::Tagged)
      ranges.map { |range| range.map { |item| Principal.new(bytes: item) } }
    end

    # Retrieves the module hash of a canister from a canister's state.
    #
    # Parameters:
    # - agent: The IcAgent::Client instance.
    # - canister_id: The ID of the canister.
    #
    # Returns: The hexadecimal module hash, or nil for certified absence.
    def self.canister_module_hash(agent, canister_id)
      path = ['canister', Principal.from_str(canister_id).bytes, 'module_hash']
      module_hash = certified_leaf(agent, canister_id, path)
      raise VerificationError, 'Invalid module hash' if module_hash && module_hash.bytesize != 32

      module_hash&.unpack1('H*')
    end

    # Retrieves the controllers of a canister from a canister's state.
    #
    # Parameters:
    # - agent: The IcAgent::Client instance.
    # - canister_id: The ID of the canister.
    #
    # Returns: An array of Principal instances representing the controllers of the canister.
    def self.canister_controllers(agent, canister_id)
      path = ['canister', Principal.from_str(canister_id).bytes, 'controllers']
      cert = agent.read_state_raw(canister_id, [path])
      controllers = Certificate.lookup(path, cert)
      CBOR.decode(controllers).value.map { |item| Principal.new(bytes: item) }
    end
  end
  SystemState = SyetemState
end

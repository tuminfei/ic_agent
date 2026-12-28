require 'rubytree'

module IcAgent
  class Canister
    # Constructor for the Canister class.
    #
    # Parameters:
    # - agent: An instance of the agent.
    # - canister_id: ID of the canister.
    # - candid: (Optional) The Candid description of the canister. If not provided, it will be queried.
    attr_reader :did_source, :did_sha256

    def initialize(agent, canister_id, candid = nil, version: nil, cache: {}, metadata: nil)
      @agent = agent
      @canister_id = canister_id
      @did_source, @candid = resolve_did(candid, version, cache, metadata)
      raise ValueError, "Invalid DID from #{@did_source}" unless @candid.is_a?(String) && !@candid.strip.empty?

      @did_sha256 = Digest::SHA256.hexdigest(@candid)
      @service = {}
      # Parse the Candid description to extract information about service methods.
      parser = IcAgent::Ast::Parser.new
      parser.parse(@candid)

      raise ValueError, 'Missing DID service' unless parser.ic_service && parser.ic_service_methods

      ic_service_methods = parser.ic_service_methods.elements
      ic_service_methods.each do |item|
        service_method = item.to_obj
        method_name = service_method['ic_service_method_name']
        raise ValueError, 'Missing DID method name' if method_name.to_s.strip.empty?

        anno = service_method['ic_service_method_query']
        unless anno.nil? || anno.empty? || %w[query composite_query oneway].include?(anno)
          raise ValueError, 'Unknown DID method mode'
        end
        args = service_method['ic_service_method_params']
        rets = service_method['ic_service_method_return']

        args_arr = args.nil? ? [] : args.split(',').map(&:strip)
        args_type_arrs = []
        args_arr.each do |arg|
          args_type_arrs << get_param_to_ic_type(parser, arg)
        end

        rets_arr = rets.nil? ? [] : rets.split(',').map(&:strip)
        raise ValueError, 'Oneway method has results' if anno == 'oneway' && !rets_arr.empty?

        rets_type_arr = []
        rets_arr.each do |ret|
          rets_type_arr << get_param_to_ic_type(parser, ret)
        end

        raise ValueError, 'Duplicate service method' if @service.key?(method_name)

        @service[method_name] = [args_type_arrs.freeze, rets_type_arr.freeze, anno].freeze
        next if respond_to?(method_name, true)

        define_singleton_method(method_name) { |*values| invoke(method_name, *values) }
      end
      @service.freeze
    end

    def invoke(name, *values)
      types, returns, mode = @service.fetch(name.to_s)
      raise ArgumentError, 'Arguments length not match' unless values.size == types.size

      args = types.zip(values).map { |type, value| { type: type, value: value } }
      route = @canister_id
      if route == 'aaaaa-aa' && values.first.is_a?(Hash)
        route = values.first['canister_id'] || values.first[:canister_id] || route
      end
      operation = %w[query composite_query].include?(mode) ? :query_raw : :update_raw
      result = @agent.public_send(operation, @canister_id, name.to_s, Candid.encode(args), returns, route)
      result.is_a?(Array) ? result.map { |item| item.fetch('value') } : result
    end

    private

    def resolve_did(explicit, version, cache, metadata)
      return [:explicit, explicit] unless explicit.nil?

      key = [@canister_id, version]
      return [:cache, cache.fetch(key)] if version && cache.key?(key)

      public_did = metadata&.call(@canister_id)
      return [:metadata, public_did] unless public_did.nil?

      result = @agent.query_raw(@canister_id, '__get_candid_interface_tmp_hack', Candid.encode([]))
      [:legacy, result&.first&.fetch('value', nil)]
    end

    def service_param_child(parser, args_name, now_args = [], child_args = [], done_args = [])
      arg_opt = args_name.include?(' ') ? args_name.split(' ')[0] : args_name
      arg_child_item = []
      if IcAgent::Candid::ALL_TYPES.include?(arg_opt)
        arg_child_item = args_name.split(' ')[1..] if args_name.include?(' ')
      else
        input_body = parser.ic_type_by_name(arg_opt)
        raise ValueError, 'Undefined DID type' unless input_body

        input_body_obj = input_body.to_obj
        arg_child_item = input_body_obj['type_child_item_values']
        done_args << arg_opt
      end

      child_args = child_args + arg_child_item.flatten - done_args - IcAgent::Candid::ALL_TYPES
      child_args = child_args.uniq

      add_childs = child_args - now_args
      now_args += add_childs

      if child_args.length > 0
        next_args_name = child_args.pop
        return service_param_child(parser, next_args_name, now_args, child_args, done_args)
      end
      now_args
    end

    def build_param_tree(parser, type_name, current_node = nil, tree_root_node = nil)
      if current_node.nil?
        root_type = parser.ic_type_by_name(type_name)
        raise ValueError, 'Undefined DID type' unless root_type

        refer_nodes = root_type.type_refer_items.nil? ? [] : root_type.type_refer_items
        root_node = Tree::TreeNode.new(type_name,
                                       { 'total_child': refer_nodes.size,
                                         'all_child': refer_nodes,
                                         'child_refer': refer_nodes,
                                         'self_refer': false,
                                         'refer_path': [type_name],
                                         'ic_type': nil,
                                         'prototype': root_type.type_param_content,
                                         'content': root_type.type_param_content })
        tree_root_node = root_node
      else
        root_node = current_node
        refer_nodes = current_node.content[:child_refer]
      end

      if tree_root_node && current_node && tree_root_node.name != current_node.name && current_node.content[:child_refer].size == 0
        parent_node = current_node.parent
        parent_node.content[:child_refer].delete(current_node.name)
        # update parent ic types
        child_key_types = {}
        current_node.children.each do |child_node|
          child_key_types[child_node.content.fetch(:reference_name, child_node.name)] = child_node.content[:ic_type]
        end
        ic_type = IcAgent::Ast::Assembler.build_type(current_node.content[:prototype], child_key_types)
        current_node.content[:ic_type] = ic_type


        # replace parent content
        new_content = replace_root_child_code(parent_node.content[:content], current_node.name, current_node.content[:content])
        parent_node.content[:content] = new_content

        # clear refer_path
        refer_index = tree_root_node.content[:refer_path].index(current_node.name)
        tree_root_node.content[:refer_path] = tree_root_node.content[:refer_path].slice(0, refer_index) if refer_index
        build_param_tree(parser, parent_node.name, parent_node, tree_root_node)
      end

      if tree_root_node.nil? || tree_root_node.content[:child_refer].size > 0
        if refer_nodes.size > 0
          refer_node = refer_nodes[0]
          # self refer
          if tree_root_node && tree_root_node.content[:refer_path].include?(refer_node)
            # RubyTree compares ancestors by name. A reference is a leaf,
            # not the ancestor itself. Keep the DID name for the assembler.
            child_node = Tree::TreeNode.new("ref:#{refer_node}", {
              total_child: 0, child_refer: [], self_refer: true,
              reference_name: refer_node, content: nil
            })
            root_node << child_node
            root_node.content[:child_refer].delete(refer_node)
            build_param_tree(parser, root_node.name, root_node, tree_root_node)
          else
            # non self refer
            child_type = parser.ic_type_by_name(refer_node)
            raise ValueError, 'Undefined DID type' unless child_type

            child_refer_nodes = child_type.type_refer_items
            if child_refer_nodes.size == 0
              # set ic type
              ic_type = IcAgent::Ast::Assembler.build_type(child_type.type_param_content)
              child_node = Tree::TreeNode.new(refer_node, { 'total_child': 0,
                                                            'child_refer': [],
                                                            'self_refer': false,
                                                            'ic_type': ic_type,
                                                            'prototype': child_type.type_param_content,
                                                            'content': child_type.type_param_content })
              root_node << child_node
              root_node.content[:child_refer].delete(refer_node)

              # replace parent content
              new_content = replace_root_child_code(root_node.content[:content], refer_node, child_type.type_param_content)
              root_node.content[:content] = new_content
              build_param_tree(parser, root_node.name, root_node, tree_root_node)
            else
              child_node = Tree::TreeNode.new(refer_node, { 'total_child': child_refer_nodes.size,
                                                            'child_refer': child_refer_nodes,
                                                            'self_refer': false,
                                                            'prototype': child_type.type_param_content,
                                                            'content': child_type.type_param_content })
              root_node << child_node
              tree_root_node.content[:all_child] = (tree_root_node.content[:all_child] + child_refer_nodes).uniq

              # add refer_path
              tree_root_node.content[:refer_path] << refer_node
              build_param_tree(parser, refer_node, child_node, tree_root_node)
            end
          end
        end
      end

      # update root_node ic types
      if root_node.content[:ic_type].nil?
        child_key_types = {}
        root_node.children.each do |child_node|
          child_key_types[child_node.content.fetch(:reference_name, child_node.name)] = child_node.content[:ic_type]
        end
        ic_type = IcAgent::Ast::Assembler.build_type(root_node.content[:prototype], child_key_types)
        root_node.content[:ic_type] = ic_type
      end

      root_node
    end

    # params array recursively call, traverse, and replace
    def service_params_replace(arr, search_value, replace_value)
      arr.map! do |element|
        if element.is_a?(Array)
          service_params_replace(element, search_value, replace_value)
        else
          element == search_value ? replace_value : element
        end
      end
    end

    def refer_type(param)
      param_arr = param.strip.split(' ')
      refer_type = param_arr - IcAgent::Candid::ALL_TYPES
      refer_type.empty? ? nil : refer_type[0]
    end

    def get_param_to_ic_type(parser, param)
      return Candid::BaseTypes.public_send(param) if Candid::SINGLE_TYPES.include?(param)
      return Candid::BaseTypes.vec(Candid::BaseTypes.nat8) if param == 'blob'

      ic_refer_types = {}
      refer_types = IcAgent::Ast::Assembler.get_params_refer_values(param)
      # param self is refer_values
      refer_types << param unless param.index(' ') || IcAgent::Candid::ALL_TYPES.any?(param)
      refer_types.each do |refer_code|
        ic_refer_types[refer_code] = build_param_tree(parser, refer_code, nil, nil).content[:ic_type]
      end

      ic_type = nil
      if param.index(' ') || refer_types.size > 1
        ic_type = IcAgent::Ast::Assembler.build_type(param, ic_refer_types)
      elsif ic_refer_types.keys.size == 1
        ic_type = ic_refer_types.values[0]
      end
      ic_type
    end

    def decode_type_arg(parser, arg)
      base_arg = arg.strip
      decode_arg = base_arg
      unless base_arg.include?(' ') || IcAgent::Candid::ALL_TYPES.any? { |str| base_arg.include?(str) }
        arg_type = parser.ic_type_by_name(base_arg)
        raise ValueError, 'Undefined DID type' unless arg_type

        decode_arg = arg_type.type_param_content
      end
      decode_arg
    end

    def replace_root_child_code(root_text, find_text, replace_text)
      new_root_text = root_text
      parts = new_root_text.split(";")

      if parts.size > 0
        parts.map do |part|
          last_index = part.rindex(find_text)
          e_last_index = part.rindex("#{find_text}}")
          b_last_index = part.rindex("#{find_text} ")
          part[last_index..(last_index + find_text.size - 1)] = replace_text if last_index && (e_last_index || b_last_index || (last_index + find_text.size) == part.size)
        end
        new_root_text = parts.join(";")
      else
        last_index = new_root_text.rindex(find_text)
        e_last_index = new_root_text.rindex("#{find_text}}")
        b_last_index = new_root_text.rindex("#{find_text} ")
        new_root_text[last_index..(last_index + find_text.size - 1)] = replace_text if last_index && (e_last_index || b_last_index || (last_index + find_text.size) == part.size)
      end
      new_root_text
    end
  end

  class Actor < Canister
  end
end

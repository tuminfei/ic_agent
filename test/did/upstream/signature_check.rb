# frozen_string_literal: true

# Match the two graphs by edge, not by the allocation order of their nodes.
class DidSignatureCheck
  include IcAgent

  def initialize(graph)
    @nodes = graph.fetch('nodes')
    @methods = graph.fetch('methods')
    @seen = {}
  end

  def check(table)
    @seen.clear
    match(@methods.map(&:first).sort, table.keys.sort)
    @methods.each do |name, id|
      args, results, mode = table.fetch(name)
      function(@nodes.fetch(id), args, results, Array(mode))
    end
    @methods.size
  end

  private

  def match(expected, actual)
    raise "expected #{expected.inspect}, got #{actual.inspect}" unless expected == actual
  end

  def sequence(ids, types)
    match(ids.size, types.size)
    ids.zip(types).each { |id, type| visit(id, type) }
  end

  def function(node, args, results, modes)
    match('func', node.first)
    match(node.fetch(1), modes)
    sequence(node.fetch(2), args)
    sequence(node.fetch(3), results)
  end

  def visit(id, type)
    type = type.get_type if type.is_a?(Candid::RecClass)
    pair = [id, type]
    return if @seen[pair]

    @seen[pair] = true
    node = @nodes.fetch(id)
    kind, edges = node
    case type
    when Candid::FuncClass
      function(node, type.arg_types, type.ret_types, type.annotations)
    when Candid::ServiceClass
      match('service', kind)
      match(edges.map(&:first).sort, type.fields.keys.sort)
      edges.each { |name, target| visit(target, type.fields.fetch(name)) }
    when Candid::VecClass, Candid::OptClass
      match(type.is_a?(Candid::VecClass) ? 'vec' : 'opt', kind)
      visit(edges, type.element_type)
    when Candid::RecordClass, Candid::VariantClass
      match(type.is_a?(Candid::RecordClass) ? 'record' : 'variant', kind)
      match(edges.map(&:first), type.fields.keys.map { |key| type.field_id(key) })
      sequence(edges.map(&:last), type.fields.values)
    else
      match([type.name], node)
    end
  end
end

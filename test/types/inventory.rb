# frozen_string_literal: true

require 'ic_agent'
# Check the packaged consumer surface. AST nodes and nested codec internals
# are implementation details. Dynamic Actor methods depend on the input DID.
def members(mod)
  instance = mod.public_instance_methods(false).map { |name| "#{mod.name}##{name}" }
  singleton = mod.singleton_methods(false).map { |name| "#{mod.name}.#{name}" }
  instance + singleton
end

modules = [IcAgent, IcAgent::Common, IcAgent::Standards].flat_map do |namespace|
  namespace.constants(false).map { |key| namespace.const_get(key) }.grep(Module)
end
modules << IcAgent::Common::Governance::LegacyQueries
constants = ([IcAgent] + modules).uniq.flat_map do |mod|
  mod.constants(false).filter_map do |name|
    "#{mod.name}::#{name}" unless mod.const_get(name).is_a?(Module)
  end
end
methods = modules.uniq.flat_map { |mod| members(mod) }
methods.concat(members(IcAgent::Candid::BaseTypes)).delete('IcAgent::Candid::BaseTypes.method_missing')
methods.concat(IcAgent::Candid::SINGLE_TYPES.map { |name| "IcAgent::Candid::BaseTypes.#{name}" })
scope = []
declared = []
File.foreach('sig/ic_agent.rbs') do |line|
  case line.strip
  when /\A(?:class|module|interface) (\w+)(?: < .+)?\z/ then scope << Regexp.last_match(1)
  when 'end' then scope.pop
  when /\A([A-Z][A-Z0-9_]*):/
    declared << "#{scope.join('::')}::#{Regexp.last_match(1)}"
  when /\Adef (self\.)?([^:]+):/
    declared << "#{scope.join('::')}#{Regexp.last_match(1) ? '.' : '#'}#{Regexp.last_match(2)}"
  when /\Aattr_(reader|accessor) (\w+):/
    name = "#{scope.join('::')}##{Regexp.last_match(2)}"
    declared << name
    declared << "#{name}=" if Regexp.last_match(1) == 'accessor'
  end
end
# Check both directions for the legacy adapter and the standards API.
[IcAgent::Common::Management, IcAgent::Standards::Management].each do |klass|
  prefix = "#{klass.name}#"
  absent = declared.grep(/\A#{Regexp.escape(prefix)}/).reject do |entry|
    name = entry.delete_prefix(prefix)
    name == 'initialize' || klass.public_method_defined?(name)
  end
  abort "Missing implementations #{absent.join(', ')}" unless absent.empty?
end
missing = (methods + constants) - declared
abort "Missing signatures #{missing.sort.join(', ')}" unless missing.empty?
puts (methods + constants).sort if ARGV.include?('--list')
puts "PASS #{methods.size} consumer methods and #{constants.size} constants have RBS declarations"

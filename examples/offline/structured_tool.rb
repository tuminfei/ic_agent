# frozen_string_literal: true

# Synthetic v1_chat response. The application proxy must enforce its own cycle cap.
def weather_result(message, limits)
  cost = limits.fetch(:cost)
  remaining = limits.fetch(:remaining)
  deadline = limits.fetch(:deadline)
  now = limits.fetch(:now)
  return :timeout if now >= deadline
  return :budget unless cost.is_a?(Integer) && cost.between?(0, remaining)

  calls = message['tool_calls']
  return :invalid unless calls.is_a?(Array) && calls.size == 1

  call = calls.first
  return :invalid unless call.is_a?(Hash) && call['id'].is_a?(String) && !call['id'].empty?

  fn = call['function']
  return :invalid unless fn.is_a?(Hash) && fn['name'] == 'weather'
  return :invalid unless fn['arguments'] == [{ 'name' => 'city', 'value' => 'Tokyo' }]

  { 'tool' => { 'tool_call_id' => call['id'], 'content' => 'sunny' } }
end

# @type var fn: Hash[String, untyped]
fn = { 'name' => 'weather', 'arguments' => [{ 'name' => 'city', 'value' => 'Tokyo' }] }
message = { 'tool_calls' => [{ 'id' => 'demo', 'function' => fn }] }
budget = { remaining: 100, cost: 90, now: 1, deadline: 2 }
result = weather_result(message, budget)
raise unless result.is_a?(Hash) && result.dig('tool', 'tool_call_id') == 'demo'
raise unless weather_result({ 'content' => 'no tools' }, budget) == :invalid
raise unless weather_result(message, budget.merge(cost: 101)) == :budget
raise unless weather_result(message, budget.merge(now: 2)) == :timeout
fn['arguments'][0]['value'] = 1
raise unless weather_result(message, budget) == :invalid
fn.replace('name' => 'transfer', 'arguments' => [])
raise unless weather_result(message, budget) == :invalid

puts 'PASS structured AI tool allowlist, cycle budget and deadline'

# frozen_string_literal: true

require_relative '../pocketic/local'

app = LocalExample.mock
reply, = app.invoke('tools', 'request' => nil)
tool = reply.fetch('tool')
# Treat model output as data. Never dispatch arbitrary names or run commands.
abort 'Unknown tool' unless tool.fetch('name') == 'weather'

result = { 'id' => tool.fetch('id'), 'value' => 'sunny' }
answer, = app.invoke('tools', 'result' => result)
raise 'Unconfirmed result' unless answer == { 'done' => 'ok' }

puts 'PASS mock tool result'

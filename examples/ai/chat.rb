# frozen_string_literal: true

require_relative '../pocketic/local'

app = LocalExample.mock
history = [{ 'user' => '你好' }]
first, = app.invoke('chat', history)
raise 'Unexpected first turn' unless first == '你好！'

history << { 'assistant' => first } << { 'user' => '再见' }
last, = app.invoke('chat', history)
raise 'Unexpected final turn' unless last == '再见！'

puts 'PASS mock chat (two turns)'

# frozen_string_literal: true

require 'ic_agent'

# Legacy test harness using synthetic decoded responses.
ChainReplay = IcAgent::Standards::Ledger.const_get(:ChainReplay)

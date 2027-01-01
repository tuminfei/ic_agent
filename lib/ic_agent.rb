# frozen_string_literal: true

require_relative 'ic_agent/version'
require_relative 'ic_agent/errors'
require_relative 'ic_agent/principal'
require_relative 'ic_agent/identity'
require_relative 'ic_agent/client'
require_relative 'ic_agent/utils'
require_relative 'ic_agent/candid'
require_relative 'ic_agent/agent'
require_relative 'ic_agent/async_query'
require_relative 'ic_agent/signed_query'
require_relative 'ic_agent/signed_status'
require_relative 'ic_agent/signed_update'
require_relative 'ic_agent/certificate'
require_relative 'ic_agent/system_state'
require_relative 'ic_agent/canister'
require_relative 'ic_agent/typed_operations'
IcAgent.autoload :Codegen, File.expand_path('ic_agent/codegen', __dir__)

require_relative 'ic_agent/ast/parser'
require_relative 'ic_agent/ast/writer'

require_relative 'ic_agent/common/ledger'
require_relative 'ic_agent/common/cycles_wallet'
require_relative 'ic_agent/common/governance'
require_relative "ic_agent/standards"
require_relative 'ic_agent/management_writes'
require_relative 'ic_agent/snapshot_import'
require_relative 'ic_agent/deployment'
require_relative 'ic_agent/common/management'

module IcAgent
  IC_REQUEST_DOMAIN_SEPARATOR = "\x0Aic-request"
  # DER mainnet root pinned to ic-agent 0.51.0.
  IC_ROOT_KEY = ["308182301d060d2b0601040182dc7c0503010201060c2b0601040182dc7c05030201036100814c0e6ec71fab583b08bd81373c255c3c371b2e84863c98a4f1e08b74235d14fb5d9c0cd546d9685f913a0c0b2cc5341583bf4b4392e467db96d65b9bb4cb717112f8472e0d5a4d14505ffd7484b01291091c5f87b98883463f98091a0baaae"].pack('H*').freeze
  IC_PUBKEY_ED_DER_HEAD = '302a300506032b6570032100'
  IC_PUBKEY_SECP_DER_HERD = '3056301006072a8648ce3d020106052b8104000a034200'
  DEFAULT_POLL_TIMEOUT_SECS = 60
  IC_STATE_ROOT_DOMAIN_SEPARATOR = "\ric-state-root".unpack1('H*')
  BLS_KEY_LENGTH = 96
  BLS_DER_PREFIX = '308182301d060d2b0601040182dc7c0503010201060c2b0601040182dc7c05030201036100'
end
require_relative 'ic_agent/public_canisters'
require_relative 'ic_agent/certified_blocks'
require_relative 'ic_agent/http_certification'
IcAgent.autoload :AI, File.expand_path('ic_agent/ai', __dir__)
require_relative 'ic_agent/certified_identity'
IcAgent.autoload :HttpGateway, File.expand_path('ic_agent/http_gateway', __dir__)
IcAgent.autoload :CertifiedAssets, File.expand_path('ic_agent/certified_assets', __dir__)
IcAgent.autoload :SignerCall, File.expand_path('ic_agent/signer_call', __dir__)
IcAgent.autoload :Portfolio, File.expand_path('ic_agent/portfolio', __dir__)
require_relative 'ic_agent/agent_config'

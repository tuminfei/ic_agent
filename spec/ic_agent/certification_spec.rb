# frozen_string_literal: true

require 'spec_helper'

RSpec.describe IcAgent::Certification do
  let(:now) { 1_800_000_000_000_000_000 }
  let(:secret) { SecureRandom.random_number(2**240) + 1 }
  let(:key) { public_der(secret) }
  let(:verifier) { described_class.new(key, clock: -> { now }) }
  let(:target) { IcAgent::Principal.new(bytes: "\x03".b) }

  def public_der(sk)
    [IcAgent::BLS_DER_PREFIX + BLS.get_public_key(sk, key_type: :g2).to_hex(compressed: true)].pack('H*')
  end

  def tree(value)
    return [3, value.b] if value.is_a?(String)

    value.sort.map { |label, item| [2, label.b, tree(item)] }.reduce { |a, b| [1, a, b] }
  end

  def signed(sk, fields = {}, delegation = nil, time: now)
    t = tree(fields.merge('time' => LEB128.encode_unsigned(time).string))
    msg = IcAgent::IC_STATE_ROOT_DOMAIN_SEPARATOR + IcAgent::Certificate.reconstruct(t).unpack1('H*')
    signature = [BLS.sign(msg, sk, sig_type: :g1).to_hex(compressed: true)].pack('H*')
    IcAgent::CBOR::Tagged.new(55_799, { 'tree' => t, 'signature' => signature, 'delegation' => delegation }.compact)
  end

  it 'accepts only a timely, correctly signed DID through the public Actor' do
    client = instance_double(IcAgent::Client)
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, nil, 300, key)
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(now)
    fields = { 'canister' => { target.bytes => { 'metadata' => { 'candid:service' => 'service : {}' } } } }
    responses = [signed(secret, fields), signed(secret, fields, time: now - 301 * 10**9), signed(secret + 1, fields)].map do |item|
      IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'certificate' => IcAgent::CBOR.encode(item) }))
    end
    expect(client).to receive(:read_state).exactly(3).times.and_return(*responses)
    expect(client).not_to receive(:query)
    callback = IcAgent::SystemState.did_metadata(agent, allow_legacy: true)
    create = -> { IcAgent::Actor.new(agent, target.to_str, metadata: callback) }
    expect(create.call.did_source).to eq(:metadata)
    2.times { expect { create.call }.to raise_error(IcAgent::VerificationError) }
  end

  it 'rejects ambiguous query signatures and malformed certificate shapes' do
    cert = signed(secret)
    [[], [{}, {}]].each do |signatures|
      expect { verifier.verify_query!({ 'signatures' => signatures }, 'id', cert, target) }
        .to raise_error(IcAgent::VerificationError, /one node signature/)
    end
    expect { verifier.verify_query!({}, 'id', cert, target) }.to raise_error(IcAgent::VerificationError)
    expect { described_class.decode(IcAgent::CBOR.encode([])) }.to raise_error(IcAgent::VerificationError)
  end

  it 'separates absent and pruned from proven leaves' do
    cert = IcAgent::CBOR::Tagged.new(55_799, { 'tree' => [4, 'x'.b * 32] })
    expect(IcAgent::Certificate.lookup_result(['time'], cert)).to eq([:unknown, nil])
    cert.value['tree'] = tree('time' => 'proof')
    expect(IcAgent::Certificate.lookup_result(['other'], cert)).to eq([:absent, nil])
    expect(IcAgent::Certificate.lookup_result(['time'], cert)).to eq([:found, 'proof'])
  end

  it 'rejects a wrong root, stale time and a future timestamp' do
    expect { described_class.new(IcAgent::IC_ROOT_KEY).verify!(signed(secret), target) }.to raise_error(IcAgent::VerificationError)
    [-301, 61].each do |seconds|
      cert = signed(secret, time: now + seconds * 10**9)
      expect { verifier.verify!(cert, target) }.to raise_error(IcAgent::VerificationError, /time window/)
    end
  end

  it 'rejects signed parent certificates missing delegated ranges or the subnet key' do
    subnet = 's'.b
    child = secret + 1
    ranges = IcAgent::CBOR.encode([["\x02".b, "\x04".b]])
    [{ 'public_key' => public_der(child) }, { 'canister_ranges' => ranges }].each do |incomplete|
      parent = signed(secret, { 'subnet' => { subnet => incomplete } })
      cert = signed(child, {}, { 'subnet_id' => subnet, 'certificate' => IcAgent::CBOR.encode(parent) })
      expect { verifier.verify!(cert, target) }.to raise_error(IcAgent::VerificationError, /Missing certified path/)
    end
  end

  %i[legacy shard].each do |format|
    it "checks #{format} ranges and binds the leaf to its subnet" do
      subnet = 's'.b
      child = secret + 1
      ranges = IcAgent::CBOR.encode([["\x02".b, "\x04".b]])
      fields = { 'subnet' => { subnet => { 'public_key' => public_der(child) } } }
      if format == :legacy
        fields['subnet'][subnet]['canister_ranges'] = ranges
      else
        fields['canister_ranges'] = { subnet => { "\x02".b => ranges } }
      end
      delegation = { 'subnet_id' => subnet, 'certificate' => IcAgent::CBOR.encode(signed(secret, fields)) }
      cert = signed(child, {}, delegation)
      [2, 4].each { |n| expect(verifier.verify!(cert, IcAgent::Principal.new(bytes: n.chr.b))).to be(true) }
      expect { verifier.verify!(cert, IcAgent::Principal.new(bytes: "\x05".b)) }.to raise_error(IcAgent::VerificationError)
    end
  end

  it 'reports the range proof time and rejects an expired delegation even with a fresh subnet reply' do
    client = instance_double(IcAgent::Client)
    agent = IcAgent::Agent.new(IcAgent::Identity.anonymous, client, nil, 300, key)
    allow(Process).to receive(:clock_gettime).and_call_original
    allow(Process).to receive(:clock_gettime).with(Process::CLOCK_REALTIME, :nanosecond).and_return(now)
    subnet = 's'.b
    ranges = IcAgent::CBOR.encode([[target.bytes, target.bytes]])
    fields = { 'subnet' => { subnet => { 'public_key' => public_der(secret + 1) } },
               'canister_ranges' => { subnet => { target.bytes => ranges } } }
    yesterday = now - 86_400 * 10**9
    responses = [yesterday, now - described_class::DELEGATION_AGE - 1].map do |time|
      parent = signed(secret, fields, time: time)
      delegation = { 'subnet_id' => subnet, 'certificate' => IcAgent::CBOR.encode(parent) }
      cert = signed(secret + 1, fields, delegation)
      IcAgent::CBOR.encode(IcAgent::CBOR::Tagged.new(55_799, { 'certificate' => IcAgent::CBOR.encode(cert) }))
    end
    expect(client).to receive(:read_state).exactly(3).times.and_return(responses.first, *responses)
    lookup = -> { IcAgent::SystemState.subnet_for_canister(agent, target.to_str) }
    info = lookup.call
    expect([info.timestamp_ns, info.range_source]).to eq([yesterday, :root])
    local = IcAgent::SystemState.subnet_info(agent, info.id)
    expect([local.timestamp_ns, local.range_source]).to eq([now, :subnet])
    expect { lookup.call }.to raise_error(IcAgent::VerificationError)
  end

  it 'distinguishes query node signatures from certified data' do
    node = IcAgent::Identity.new
    subnet = OpenSSL::Digest::SHA224.digest(key) + "\x02".b
    cert = signed(secret, { 'subnet' => { subnet => { 'node' => { 'n' => { 'public_key' => node.der_pubkey } } } },
                            'canister' => { target.bytes => { 'certified_data' => 'data' } } })
    rid = 'i'.b * 32
    response = { 'status' => 'replied', 'reply' => { 'arg' => 'result'.b } }
    msg = "\x0Bic-response".b + IcAgent::Utils.to_request_id(response.merge('request_id' => rid, 'timestamp' => now))
    response['signatures'] = [{ 'timestamp' => now, 'identity' => 'n'.b, 'signature' => node.sign(msg).last }]
    expect(verifier.verify_query!(response, rid, cert, target)).to be(true)
    response['reply']['arg'] = 'bad'.b
    expect { verifier.verify_query!(response, rid, cert, target) }.to raise_error(IcAgent::VerificationError)
    expect(verifier.certified_data!(cert, target, 'data')).to be(true)
    expect { verifier.certified_data!(cert, target, 'other') }.to raise_error(IcAgent::VerificationError)
  end
end

RSpec.describe IcAgent::Certificate do
  it 'limits uncertainty to the ordered interval containing pruned nodes' do
    a = [2, 'b'.b, [3, 'B'.b]]
    b = [2, 'd'.b, [3, 'D'.b]]
    hidden = [4, 'x'.b * 32]
    cert = IcAgent::CBOR::Tagged.new(55_799, { 'tree' => [1, a, [1, hidden, b]] })
    expect(%w[a b c d e].map { |label| described_class.lookup_result([label], cert).first })
      .to eq(%i[absent found unknown found absent])
  end
end

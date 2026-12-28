# frozen_string_literal: true

RSpec.describe IcAgent::Candid do
  let(:types) { described_class::BaseTypes }

  def roundtrip(type, value)
    hex = described_class.encode([{ type: type, value: value }])
    described_class.decode(hex, type).first.fetch('value')
  end

  it 'maps every primitive and constructor to its wire opcode' do
    primitives = described_class::SINGLE_TYPES.map { |name| types.public_send(name) }
    func = types.func([types.text], [], ['oneway'])
    constructors = [types.opt(types.bool), types.vec(types.int), types.record('x' => types.text),
                    types.variant('ok' => types.null), func, types.service('run' => func)]
    (primitives.take(17) + constructors + [primitives.last]).each_with_index do |type, index|
      expect(type.id).to eq(-index - 1)
      expect(type.display).to be_a(String)
    end
    expect(types.tuple(types.int).display).to include('int')
    expect(types.tuple(types.nat).id).to eq(-20)
  end

  [8, 16, 32, 64].each do |bits|
    it "round trips signed and unsigned #{bits}-bit boundaries without truncation" do
      [[types.public_send("int#{bits}"), -(2**(bits - 1))], [types.public_send("nat#{bits}"), 0]].each do |type, min|
        max = min + 2**bits - 1
        [min, max].each { |value| expect(roundtrip(type, value)).to eq(value) }
        [min - 1, max + 1, 0.5].each { |value| expect { roundtrip(type, value) }.to raise_error(IcAgent::TypeError) }
      end
    end
  end

  it 'rejects malformed and mismatched primitive values' do
    expect(roundtrip(types.bool, false)).to be(false)
    expect(roundtrip(types.reserved, 1)).to be_nil
    expect(described_class.decode('4449444c00017d05', types.reserved).first['value']).to be_nil
    expect { described_class.decode('4449444c00017d05', types.text) }.to raise_error(IcAgent::ValueError)
    %w[000000000000 4449444c00017e02 4449444c00016f 4449444c016e7f010002
       4449444c00016800 4449444c016c02007f007f00 4449444c017f00].each do |hex|
      expect { described_class.decode(hex) }.to raise_error(IcAgent::ValueError)
    end
    expect { described_class.decode('4449444c0000', types.text) }.to raise_error(IcAgent::ValueError)
    expect(types.empty.covariant(nil)).to be(false)
    expect { types.empty.encode_value(nil) }.to raise_error(IcAgent::ValueError)
    expect(types.empty.encode_type).to eq('o')
    expect { described_class::FixedNatClass.new(9) }.to raise_error(ArgumentError)
    expect { described_class::FixedIntClass.new(9) }.to raise_error(ArgumentError)
  end

  it 'encodes bound recursive options and refuses unbound definitions' do
    rec = types.rec
    expect(rec.covariant(nil)).to be(false)
    expect { rec.display }.to raise_error(IcAgent::ValueError)
    expect { rec.encode_value([]) }.to raise_error(IcAgent::ValueError)
    expect { rec.build_type_table(described_class::TypeTable.new) }.to raise_error(IcAgent::ValueError)
    expect { rec.decode_value(nil, nil) }.to raise_error(IcAgent::ValueError)
    expect { types.opt(types.nat).check_type(rec) }.to raise_error(IcAgent::ValueError)
    rec.fill(types.opt(rec))
    expect(rec.display).to include('opt')
    expect(roundtrip(rec, [[[]]])).to eq([[[]]])
    primitive = types.rec
    primitive.fill(types.nat)
    expect(roundtrip(primitive, 64)).to eq(64)
  end

  it 'checks tuple, variant, function and principal encodings' do
    tuple = types.tuple(types.nat)
    expect { tuple.covariant(nil) }.to raise_error(IcAgent::ValueError)
    expect(tuple.covariant([-1])).to be(false)
    expect(types.variant('x' => types.nat).covariant('x' => -1)).to be(false)
    expect(roundtrip(types.principal, [4])).to eq('2vxsx-fae')
    expect(roundtrip(types.service({}), [4])).to eq('2vxsx-fae')
    expect(roundtrip(types.func([], [], ['oneway']), [[4], 'run'])).to eq(['2vxsx-fae', 'run'])
    expect { types.principal.covariant(nil) }.to raise_error(IcAgent::ValueError)
    expect { types.service({}).covariant(nil) }.to raise_error(ArgumentError)
  end
end

RSpec.describe IcAgent::Principal do
  it 'orders principals bytewise including proper prefixes' do
    empty = described_class.management_canister
    a = described_class.anonymous
    b = described_class.new(bytes: "\x05".b)
    [empty, a, b].each_cons(2) do |x, y|
      expect(x.lt_eq(y)).to be(true)
      expect(y.gt_eq(x)).to be(true)
      expect(x.compare_to(x)).to eq('eq')
    end
  end

  it 'uses a single big endian subaccount with CRC32 checksum' do
    owner = described_class.anonymous
    digest = OpenSSL::Digest::SHA224.digest("\naccount-id\x04".b + ("\x00".b * 31) + "\x0a".b)
    expected = [Zlib.crc32(digest)].pack('N') + digest
    expect(owner.to_account_id(10).to_s).to eq("0x#{expected.unpack1('H*')}")
    expect { owner.to_account_id(-1) }.to raise_error(ArgumentError)
    expect { owner.to_account_id(2**256) }.to raise_error(ArgumentError)
    expect { IcAgent::AccountIdentifier.new('') }.to raise_error(RuntimeError)
  end
end

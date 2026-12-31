"""Generate independent public test vectors with icp-py-core 2.3.1."""
import json
from importlib.metadata import version

import cbor2
from icp_agent.agent import to_request_id
from icp_candid.candid import Types as T, encode, decode

assert version("icp-py-core") == "2.3.1"
postorder = bytes.fromhex("4449444c026d796e0001010102000000002a000000")
assert decode(postorder, [T.Opt(T.Vec(T.Nat32))])[0]["value"] == [[0, 42]]
variant = T.Variant({"Ok": T.Opt(T.Nat32), "Err": T.Text})
child_first = bytes.fromhex("4449444c026e796b02bc8a0100c5fed20171010100012a000000")
assert decode(child_first, [variant])[0]["value"] == {"Ok": [42]}
out = {}
for name, typ, value in [
    ("signed_edges", T.Vec(T.Int64), [-(2**63), -1, 0, 2**63-1]),
    ("shorts", T.Vec(T.Nat16), [0, 255, 65535]),
    ("large", T.Vec(T.Nat8), [173] * (1 << 20)),
    ("variant", variant, {"Ok": [42]}),
    ("u64", T.Nat64, 2**64-1), ("i32", T.Int32, -(2**31)),
    ("flag", T.Bool, True), ("empty_blob", T.Vec(T.Nat8), []),
    ("optional", T.Opt(T.Nat32), []), ("ticks", T.Vec(T.Nat64), [0, 2**63]),
    ("empty", None, None), ("unicode", T.Text, "測試🚀"), ("int", T.Int64, -129),
    ("nested", T.Opt(T.Vec(T.Nat32)), [[0, 42]]),
    ("record", T.Record({"n": T.Nat32, "text": T.Text}), {"n": 7, "text": "ruby"}),
    ("blob", T.Vec(T.Nat8), [0, 128, 255]),
]:
    data = encode([] if typ is None else [{"type": typ, "value": value}])
    if typ:
        decoded = decode(data, [typ])[0]["value"]
        assert (list(decoded) if name in ("blob", "large", "empty_blob") else decoded) == value, name
    req = dict(request_type="query", method_name="echo", ingress_expiry=1700000000000000000,
               canister_id=bytes([1]), sender=bytes([4]), arg=data)
    out[name] = [str(len(data)) if name == "large" else data.hex(), to_request_id(req).hex()]
out["reject"] = cbor2.dumps(dict(status="rejected", reject_code=4, reject_message="denied")).hex()
print(json.dumps(out, indent=2, sort_keys=True))

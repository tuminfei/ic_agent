"""Re-sign one ephemeral Rust request using icp-py-core. No envelope output."""
import sys
from importlib.metadata import version

import cbor2
from icp_agent.agent import sign_request
from icp_identity.identity import Identity

assert version("icp-py-core") == "2.3.1"
pem, expected, wire = cbor2.loads(sys.stdin.buffer.read())
original = cbor2.loads(wire)
content = dict(original["content"])
if "paths" in content:
    content["paths"] = [list(path) for path in content["paths"]]
request_id, encoded = sign_request(content, Identity.from_pem(pem.decode()))
assert request_id == expected
replay = cbor2.loads(encoded)
for field in ("sender_pubkey", "sender_sig"):
    assert original[field] == replay[field]

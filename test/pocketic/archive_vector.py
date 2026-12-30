"""Independent ICRC-3 hash and CBOR witness for archives.mo, no SDK imports."""
import hashlib
import json


def h(data):
    return hashlib.sha256(data).digest()


def tree(kind, data):
    label = b"ic-hashtree-" + kind
    return h(bytes([len(label)]) + label + data)


parent = h(h(b"n") + h(b"\x01"))
tip = h(h(b"phash") + h(parent))
left = tree(b"labeled", b"last_block_hash" + tree(b"leaf", tip))
right = tree(b"labeled", b"last_block_index" + tree(b"leaf", b"\x01"))
root = tree(b"fork", left + right)
witness = (b"\x83\x01\x83\x02\x4flast_block_hash\x82\x03\x58\x20" + tip +
           b"\x83\x02\x50last_block_index\x82\x03\x41\x01")
print(json.dumps([root.hex(), witness.hex(), parent.hex()]))

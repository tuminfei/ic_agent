"""Synthetic exact-path static site proofs. See test/interop/README.md."""
import base64
import hashlib
import json
import cbor2


def digest(data):
    return hashlib.sha256(data).digest()


def encode(value):
    return base64.b64encode(cbor2.dumps(cbor2.CBORTag(55799, value))).decode()


def proof(path, start, end, body=b"hello"):
    part = body[start:end]
    status = 200 if part == body else 206
    fields = {"content-type": "text/plain", "etag": '"' + digest(body).hex() + '"'}
    if status == 206:
        fields["content-range"] = f"bytes {start}-{end-1}/{len(body)}"
    names = json.dumps(list(fields))
    fields["ic-certificateexpression"] = (
        'default_certification(ValidationArgs{certification: Certification{no_request_certification: Empty{}, '
        'response_certification: ResponseCertification{certified_response_headers: ResponseHeaderList{headers: '
        + names + '}}}})')
    headers = [(k.encode(), v.encode()) for k, v in fields.items()]
    headers.append((b":ic-cert-status", bytes([status, 1])))
    header_hash = digest(b"".join(sorted(digest(k)+digest(v) for k, v in headers)))
    route = ["http_expr", *path.split('/')[1:], "<$>"]
    labels = [s.encode() for s in route] + [digest(fields["ic-certificateexpression"].encode()),
                                           b"", digest(header_hash + digest(part))]
    tree = [3, b""]
    root = digest(b"\x10ic-hashtree-leaf")
    for label in reversed(labels):
        tree = [2, label, tree]
        root = digest(b"\x13ic-hashtree-labeled" + label + root)
    return dict(headers=fields, root=root.hex(), tree=encode(tree), path=encode(route),
                status=status, body=part.decode())


print(json.dumps([proof("/", 0, 5), proof("/docs/", 0, 3), proof("/docs/", 3, 5)], indent=2))

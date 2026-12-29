use serde::Serialize;
#[derive(Serialize)]
struct Request<'a> {
    request_type: &'a str,
    method_name: &'a str,
    ingress_expiry: u64,
    #[serde(with = "serde_bytes")]
    canister_id: &'a [u8],
    #[serde(with = "serde_bytes")]
    sender: &'a [u8],
    #[serde(with = "serde_bytes")]
    arg: &'a [u8],
    sender_info: SenderInfo,
}

// ic-transport-types 0.51.0 SenderInfo. Synthetic, intentionally invalid signature.
#[derive(Serialize)]
struct SenderInfo {
    #[serde(with = "serde_bytes")]
    info: Vec<u8>,
    #[serde(with = "serde_bytes")]
    signer: Vec<u8>,
    #[serde(with = "serde_bytes")]
    sig: Vec<u8>,
}

fn main() {
    for kind in ["query", "call"] {
        let req = Request {
            request_type: kind,
            method_name: "echo",
            ingress_expiry: 1700000000000000000,
            canister_id: &[1],
            sender: &[4],
            arg: b"DIDL\0\0",
            sender_info: SenderInfo {
                info: vec![255, 0],
                signer: vec![1],
                sig: vec![0, 128],
            },
        };
        println!(
            "{} {}",
            kind,
            hex::encode(ic_agent::to_request_id(&req).unwrap().as_slice())
        );
    }
}

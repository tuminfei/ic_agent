use ic_agent::identity::{BasicIdentity, Identity, Secp256k1Identity};
use std::io::{self, Read};

fn main() {
    let mut pem = String::new();
    io::stdin().read_to_string(&mut pem).unwrap();
    let id: Box<dyn Identity> = match std::env::args().nth(1).as_deref() {
        Some("ed25519") => Box::new(BasicIdentity::from_pem(pem).expect("Ed25519 import")),
        Some("secp256k1") => Box::new(Secp256k1Identity::from_pem(pem).expect("EC import")),
        _ => panic!("Expected key type"),
    };
    let sig = id.sign_arbitrary(b"ic-agent-ruby-fixture").unwrap();
    println!("{}", id.sender().unwrap());
    println!("{}", hex::encode(sig.signature.unwrap()));
    let arg = hex::decode(std::env::args().nth(2).unwrap()).unwrap();
    assert_eq!(candid::decode_one::<String>(&arg).unwrap(), "测试");
    let req = Query {
        request_type: "query",
        sender: id.sender().unwrap().as_slice().to_vec(),
        ingress_expiry: 127,
        arg,
    };
    println!(
        "{}",
        hex::encode(ic_agent::to_request_id(&req).unwrap().as_slice())
    );
    println!("{}", hex::encode(candid::encode_one("测试").unwrap()));
}

#[derive(serde::Serialize)]
struct Query {
    request_type: &'static str,
    #[serde(with = "serde_bytes")]
    sender: Vec<u8>,
    ingress_expiry: u64,
    #[serde(with = "serde_bytes")]
    arg: Vec<u8>,
}

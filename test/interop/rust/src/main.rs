use ic_agent::identity::{BasicIdentity, Identity, Prime256v1Identity, Secp256k1Identity};
use std::io::{self, Read};

fn main() {
    let mut pem = String::new();
    io::stdin().read_to_string(&mut pem).unwrap();
    let (ruby, pem) = pem.split_once('\n').unwrap();
    let ruby = hex::decode(ruby).unwrap();
    let id: Box<dyn Identity> = match std::env::args().nth(1).as_deref() {
        Some("ed25519") => Box::new(BasicIdentity::from_pem(pem).expect("Ed25519 import")),
        Some("p256") => Box::new(Prime256v1Identity::from_pem(pem).expect("P-256 import")),
        Some("secp256k1") => Box::new(Secp256k1Identity::from_pem(pem).expect("EC import")),
        _ => panic!("Expected key type"),
    };
    let der = id.public_key().unwrap();
    let verify = |message: &[u8]| {
        if der.len() == 44 {
            use ed25519_consensus::{Signature, VerificationKey};
            let key = VerificationKey::try_from(&der[12..]).unwrap();
            key.verify(&Signature::try_from(ruby.as_slice()).unwrap(), message)
                .is_ok()
        } else if der.len() == 91 {
            use p256::ecdsa::{signature::Verifier, Signature, VerifyingKey};
            let key = VerifyingKey::from_sec1_bytes(&der[26..]).unwrap();
            key.verify(message, &Signature::from_slice(&ruby).unwrap())
                .is_ok()
        } else {
            use k256::ecdsa::{signature::Verifier, Signature, VerifyingKey};
            let key = VerifyingKey::from_sec1_bytes(&der[23..]).unwrap();
            key.verify(message, &Signature::from_slice(&ruby).unwrap())
                .is_ok()
        }
    };
    assert!(verify(b"ic-agent-ruby-fixture"));
    assert!(!verify(b"ic-agent-ruby-modified"));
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
    println!("{}", hex::encode(der));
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

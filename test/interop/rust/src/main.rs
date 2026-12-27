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
}

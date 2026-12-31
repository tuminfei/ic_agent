use ic_agent::identity::{BasicIdentity, DelegatedIdentity, InfoAwareIdentity, SignedDelegation};

fn main() {
    if std::env::args().nth(1).as_deref() == Some("status") {
        let wire: String = serde_json::from_reader(std::io::stdin()).unwrap();
        let bytes = hex::decode(wire).unwrap();
        let env: ic_agent::agent::Envelope = serde_cbor_2::from_slice(&bytes).unwrap();
        println!("{}", hex::encode(env.content.to_request_id().as_slice()));
        return;
    }
    // Synthetic, disposable test vector. The session seed is not read from a file.
    let (key, delegation, info, signature, root): (String, String, String, String, String) =
        serde_json::from_reader(std::io::stdin()).unwrap();
    let root = hex::decode(root).unwrap();
    let link: SignedDelegation =
        serde_cbor_2::from_slice(&hex::decode(delegation).unwrap()).unwrap();
    let session = BasicIdentity::from_raw_key(&[7; 32]);
    let identity = DelegatedIdentity::new_with_root_key(
        hex::decode(key).unwrap(),
        Box::new(session),
        vec![link],
        &root,
    )
    .unwrap();
    let result = InfoAwareIdentity::new_with_root_key(
        identity,
        hex::decode(info).unwrap(),
        hex::decode(signature).unwrap(),
        &root,
    );
    println!("{}", result.is_ok());
}

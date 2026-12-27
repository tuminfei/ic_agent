use candid::Principal;
use ic_agent::Agent;
fn main() {
    let (root, bytes): (String, String) = serde_json::from_reader(std::io::stdin()).unwrap();
    let agent = Agent::builder()
        .with_url("http://127.0.0.1:1")
        .build()
        .unwrap();
    agent.set_root_key(hex::decode(root).unwrap());
    let cert = serde_cbor_2::from_slice(&hex::decode(bytes).unwrap()).unwrap();
    println!(
        "{}",
        agent
            .verify(&cert, Principal::management_canister())
            .is_ok()
    );
}

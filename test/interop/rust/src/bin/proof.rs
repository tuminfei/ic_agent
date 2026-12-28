use candid::Principal;
use ic_agent::{Agent, Certificate};

// The Rust agent reads wall time internally. For archived root-only
// fixtures check the signed tree and timestamp against the fixture clock.
fn archived(cert: &Certificate, der: &[u8], now: u64) -> bool {
    if cert.delegation.is_some() || der.len() != 133 {
        return false;
    }
    let mut message = b"\x0dic-state-root".to_vec();
    message.extend_from_slice(&cert.tree.digest());
    if ic_verify_bls_signature::verify_bls_signature(&cert.signature, &message, &der[37..]).is_err()
    {
        return false;
    }
    let ic_certification::LookupResult::Found(mut bytes) = cert.tree.lookup_path([b"time"]) else {
        return false;
    };
    let time = leb128::read::unsigned(&mut bytes).unwrap();
    bytes.is_empty() && (now - 300_000_000_000..=now + 60_000_000_000).contains(&time)
}

fn main() {
    let (root, bytes, clock): (String, String, Option<u64>) =
        serde_json::from_reader(std::io::stdin()).unwrap();
    let der = hex::decode(root).unwrap();
    let cert = serde_cbor_2::from_slice(&hex::decode(bytes).unwrap()).unwrap();
    if let Some(now) = clock {
        println!("{}", archived(&cert, &der, now));
    } else {
        let agent = Agent::builder()
            .with_url("http://127.0.0.1:1")
            .build()
            .unwrap();
        agent.set_root_key(der);
        println!(
            "{}",
            agent
                .verify(&cert, Principal::management_canister())
                .is_ok()
        );
    }
}

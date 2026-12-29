use ic_agent::{identity::BasicIdentity, Agent};
use std::io::{self, Read, Write};

fn main() {
    use std::io::IsTerminal;
    assert!(!io::stdout().is_terminal(), "Use the Ruby pipe harness");
    let mut pem = Vec::new();
    io::stdin().read_to_end(&mut pem).unwrap();
    let identity = BasicIdentity::from_pem(pem.as_slice()).unwrap();
    let agent = Agent::builder()
        .with_url("http://127.0.0.1:1")
        .with_identity(identity)
        .build()
        .unwrap();
    if std::env::args().nth(1).as_deref() == Some("status") {
        let status = agent
            .sign_request_status(
                candid::Principal::from_slice(&[1]),
                ic_agent::RequestId::new(&[7; 32]),
            )
            .unwrap();
        io::stdout()
            .write_all(&status.signed_request_status)
            .unwrap();
        return;
    }
    if std::env::args().nth(1).as_deref() == Some("update") {
        let update = agent
            .update(&candid::Principal::from_slice(&[1]), "echo")
            .with_arg(candid::encode_one("測試🚀").unwrap())
            .sign()
            .unwrap();
        io::stdout()
            .write_all(update.request_id.as_slice())
            .unwrap();
        io::stdout().write_all(&update.signed_update).unwrap();
        return;
    }
    let query = agent
        .query(&candid::Principal::from_slice(&[1]), "echo")
        .with_arg(candid::encode_one("測試🚀").unwrap())
        .with_nonce_generation()
        .sign()
        .unwrap();
    io::stdout().write_all(&query.signed_query).unwrap();
}

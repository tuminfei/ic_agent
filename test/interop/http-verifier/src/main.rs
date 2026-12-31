use ic_http_certification::{HttpRequest, HttpResponse};
use ic_response_verification::verify_request_response_pair;

// Test-only. Never read the trust root or clock from an HTTP response.
fn main() {
    let (path, body, headers, id, root, now): (
        String,
        String,
        Vec<(String, String)>,
        String,
        String,
        u64,
    ) = serde_json::from_reader(std::io::stdin()).unwrap();
    let result = verify_request_response_pair(
        HttpRequest::get(path)
            .with_headers(vec![("Accept".into(), "text/plain".into())])
            .build(),
        HttpResponse::ok(hex::decode(body).unwrap(), headers).build(),
        &hex::decode(id).unwrap(),
        now as u128,
        300_000_000_000,
        &hex::decode(root).unwrap(),
        2,
    );
    println!("{}", result.is_ok_and(|v| v.response.is_some()));
}

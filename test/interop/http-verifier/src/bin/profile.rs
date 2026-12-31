use ic_http_certification::{utils::cbor_encode_to_base64, *};
use serde_json::json;
fn main() {
    let fallback = std::env::args().nth(1).unwrap() == "fallback";
    let cel = DefaultCelBuilder::full_certification()
        .with_request_headers(vec!["Accept"])
        .with_request_query_parameters(vec!["lang"])
        .with_response_certification(DefaultResponseCertification::certified_response_headers(
            vec!["Content-Type"],
        ))
        .build();
    let request = HttpRequest::get("/hello?lang=en")
        .with_headers(vec![("Accept".into(), "text/plain".into())])
        .build();
    let response = HttpResponse::ok(
        b"hello".to_vec(),
        vec![
            ("Content-Type".into(), "text/plain".into()),
            (CERTIFICATE_EXPRESSION_HEADER_NAME.into(), cel.to_string()),
        ],
    )
    .build();
    let path = if fallback {
        HttpCertificationPath::wildcard("")
    } else {
        HttpCertificationPath::exact("/hello")
    };
    let cert = HttpCertification::full(&cel, &request, &response, None).unwrap();
    let entry = HttpCertificationTreeEntry::new(&path, &cert);
    let mut tree = HttpCertificationTree::default();
    tree.insert(&entry);
    let witness = tree.witness(&entry, "/hello").unwrap();
    println!(
        "{}",
        json!({"expression": cel.to_string(), "path": cbor_encode_to_base64(&path.to_expr_path()),
        "root": hex::encode(tree.root_hash()), "tree": cbor_encode_to_base64(&witness)})
    );
}

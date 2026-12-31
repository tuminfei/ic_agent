use ic_http_certification::{utils::cbor_encode_to_base64, *};
use serde_json::json;
fn main() {
    let cel = DefaultCelBuilder::full_certification()
        .with_response_certification(DefaultResponseCertification::certified_response_headers(
            vec!["Content-Type"],
        ))
        .build();
    let request = HttpRequest::get("/hello").build();
    let response = HttpResponse::ok(
        b"hello".to_vec(),
        vec![
            ("Content-Type".into(), "text/plain".into()),
            (CERTIFICATE_EXPRESSION_HEADER_NAME.into(), cel.to_string()),
        ],
    )
    .build();
    let path = HttpCertificationPath::exact("/hello");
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

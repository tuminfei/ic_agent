use candid::{encode_args, encode_one, CandidType};
use serde::Serialize;
use serde_json::json;

#[derive(CandidType)]
struct Row {
    n: u32,
    text: String,
}
#[derive(Serialize)]
struct Request<'a> {
    request_type: &'a str,
    method_name: &'a str,
    ingress_expiry: u64,
    #[serde(with = "serde_bytes")]
    canister_id: &'a [u8],
    #[serde(with = "serde_bytes")]
    sender: &'a [u8],
    #[serde(with = "serde_bytes")]
    arg: &'a [u8],
}
#[derive(Serialize)]
struct Reject {
    status: String,
    reject_code: u64,
    reject_message: String,
}
#[derive(CandidType, serde::Deserialize, PartialEq, Debug)]
enum Reply {
    Ok(Option<u32>),
    Err(String),
}

fn main() {
    let alt = hex::decode("4449444c026d796e0001010102000000002a000000").unwrap();
    assert_eq!(
        candid::decode_one::<Option<Vec<u32>>>(&alt).unwrap(),
        Some(vec![0, 42])
    );
    let variant = hex::decode("4449444c026e796b02bc8a0100c5fed20171010100012a000000").unwrap();
    assert_eq!(
        candid::decode_one::<Reply>(&variant).unwrap(),
        Reply::Ok(Some(42))
    );
    let mut out = json!({});
    for (name, arg) in [
        ("variant", encode_one(Reply::Ok(Some(42)))),
        ("signed_edges", encode_one(vec![i64::MIN, -1, 0, i64::MAX])),
        ("shorts", encode_one(vec![0u16, 255, u16::MAX])),
        ("large", encode_one(vec![0xadu8; 1 << 20])),
        ("u64", encode_one(u64::MAX)),
        ("i32", encode_one(i32::MIN)),
        ("flag", encode_one(true)),
        ("empty_blob", encode_one(Vec::<u8>::new())),
        ("optional", encode_one(None::<u32>)),
        ("ticks", encode_one(vec![0u64, 1u64 << 63])),
        ("empty", encode_args(())),
        ("unicode", encode_one("測試🚀")),
        ("int", encode_one(-129i64)),
        ("nested", encode_one(Some(vec![0u32, 42]))),
        (
            "record",
            encode_one(Row {
                n: 7,
                text: "ruby".into(),
            }),
        ),
        ("blob", encode_one(vec![0u8, 128, 255])),
    ] {
        let arg = arg.unwrap();
        if name == "variant" {
            assert_eq!(
                candid::decode_one::<Reply>(&arg).unwrap(),
                Reply::Ok(Some(42))
            );
        } else if name == "large" {
            assert_eq!(
                candid::decode_one::<Vec<u8>>(&arg).unwrap(),
                vec![0xad; 1 << 20]
            );
        }
        let req = Request {
            request_type: "query",
            method_name: "echo",
            ingress_expiry: 1700000000000000000,
            canister_id: &[1],
            sender: &[4],
            arg: &arg,
        };
        out[name] = json!([
            if name == "large" {
                arg.len().to_string()
            } else {
                hex::encode(&arg)
            },
            hex::encode(ic_agent::to_request_id(&req).unwrap().as_slice())
        ]);
    }
    out["reject"] = json!(hex::encode(
        serde_cbor_2::to_vec(&Reject {
            status: "rejected".into(),
            reject_code: 4,
            reject_message: "denied".into()
        })
        .unwrap()
    ));
    println!("{}", out);
}

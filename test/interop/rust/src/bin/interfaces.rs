use candid::types::{Label, Type, TypeInner::*};
use serde_json::{json, Map, Value};
use std::collections::BTreeMap;
fn form(t: &Type) -> Value {
    match t.as_ref() {
        Var(name) => json!(["ref", name]),
        Opt(item) => json!(["opt", form(item)]),
        Vec(item) => json!(["vec", form(item)]),
        Record(fs) | Variant(fs) => {
            let kind = if matches!(t.as_ref(), Record(_)) {
                "record"
            } else {
                "variant"
            };
            let mut fields = Map::new();
            for f in fs {
                let name = match f.id.as_ref() {
                    Label::Named(n) => n.clone(),
                    Label::Id(n) | Label::Unnamed(n) => format!("_{n}_"),
                };
                fields.insert(name, form(&f.ty));
            }
            json!([kind, fields])
        }
        Func(f) => json!([
            "func",
            f.args.iter().map(form).collect::<std::vec::Vec<_>>(),
            f.rets.iter().map(form).collect::<std::vec::Vec<_>>(),
            f.is_query()
        ]),
        _ => json!(t.to_string()),
    }
}
fn main() {
    let path = std::env::args().nth(1).unwrap();
    let (env, actor, _) = candid_parser::check_file(std::path::Path::new(&path)).unwrap();
    let actor = actor.unwrap();
    let types: BTreeMap<_, _> = env.0.iter().map(|(k, t)| (k, form(t))).collect();
    let methods: BTreeMap<_, _> = env
        .as_service(&actor)
        .unwrap()
        .iter()
        .map(|(k, t)| (k, form(&env.trace_type(t).unwrap())))
        .collect();
    println!("{}", json!({"types":types,"methods":methods}));
}

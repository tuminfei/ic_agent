use candid::types::{FuncMode, Type, TypeEnv, TypeInner};
use serde_json::{json, Value};
use std::{collections::HashMap, path::Path, rc::Rc};

// Number resolved types before visiting children so cycles become back references.
#[derive(Default)]
struct Graph {
    ids: HashMap<*const TypeInner, usize>,
    nodes: Vec<Value>,
}

impl Graph {
    fn visit(&mut self, env: &TypeEnv, ty: &Type) -> usize {
        let ty = env.trace_type(ty).unwrap();
        let ptr = Rc::as_ptr(&ty.0);
        if let Some(id) = self.ids.get(&ptr) {
            return *id;
        }
        let id = self.nodes.len();
        self.ids.insert(ptr, id);
        self.nodes.push(Value::Null);
        use TypeInner::*;
        let node = match ty.as_ref() {
            Opt(t) => json!(["opt", self.visit(env, t)]),
            Vec(t) => json!(["vec", self.visit(env, t)]),
            Record(fs) | Variant(fs) => {
                let fields: std::vec::Vec<_> = fs
                    .iter()
                    .map(|f| (f.id.get_id(), self.visit(env, &f.ty)))
                    .collect();
                let kind = if matches!(ty.as_ref(), Record(_)) {
                    "record"
                } else {
                    "variant"
                };
                json!([kind, fields])
            }
            Func(f) => {
                let modes: std::vec::Vec<_> = f
                    .modes
                    .iter()
                    .map(|m| match m {
                        FuncMode::Oneway => "oneway",
                        FuncMode::Query => "query",
                        FuncMode::CompositeQuery => "composite_query",
                    })
                    .collect();
                let args: std::vec::Vec<_> = f.args.iter().map(|t| self.visit(env, t)).collect();
                let rets: std::vec::Vec<_> = f.rets.iter().map(|t| self.visit(env, t)).collect();
                json!(["func", modes, args, rets])
            }
            Service(ms) => json!(["service", self.methods(env, ms)]),
            _ => json!([ty.to_string()]),
        };
        self.nodes[id] = node;
        id
    }

    fn methods(&mut self, env: &TypeEnv, ms: &[(String, Type)]) -> Vec<(String, usize)> {
        ms.iter()
            .map(|(name, ty)| (name.clone(), self.visit(env, ty)))
            .collect()
    }
}

fn main() {
    let filename = std::env::args().nth(1).unwrap();
    let file = Path::new(&filename);
    assert!(file.is_file());
    let Ok((env, actor, _)) = candid_parser::check_file(file) else {
        println!("null");
        return;
    };
    let mut graph = Graph::default();
    let methods = actor.map(|t| graph.methods(&env, env.as_service(&t).unwrap()));
    println!(
        "{}",
        json!({"types":env.0.len(),"methods":methods,"nodes":graph.nodes})
    );
}

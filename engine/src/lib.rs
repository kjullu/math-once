pub mod builder;
#[cfg(target_arch = "wasm32")]
mod bump;
pub mod cbor;
pub mod eval;
pub mod mathenc;
pub mod render;
pub mod symbols;
pub mod symbols_data;
pub mod tokenize;
pub mod units;
pub mod units_data;

use std::collections::{HashMap, HashSet};
use std::hash::{BuildHasherDefault, Hasher};

/// Fast non-cryptographic 64-bit FxHash hasher (avoids SipHash + RandomState overhead in Wasmi).
#[derive(Default)]
pub struct FxHasher {
    hash: u64,
}

impl Hasher for FxHasher {
    #[inline]
    fn finish(&self) -> u64 {
        self.hash
    }

    #[inline]
    fn write(&mut self, bytes: &[u8]) {
        let mut h = self.hash;
        for &b in bytes {
            h = (h.rotate_left(5) ^ (b as u64)).wrapping_mul(0x517cc1b727220a95);
        }
        self.hash = h;
    }

    #[inline]
    fn write_usize(&mut self, i: usize) {
        self.hash = (self.hash.rotate_left(5) ^ (i as u64)).wrapping_mul(0x517cc1b727220a95);
    }
}

pub type FastMap<K, V> = HashMap<K, V, BuildHasherDefault<FxHasher>>;
pub type FastSet<K> = HashSet<K, BuildHasherDefault<FxHasher>>;

#[inline]
pub fn fast_map<K, V>() -> FastMap<K, V> {
    FastMap::default()
}

#[inline]
pub fn fast_map_cap<K, V>(cap: usize) -> FastMap<K, V> {
    FastMap::with_capacity_and_hasher(cap, Default::default())
}

#[inline]
pub fn fast_set<K>() -> FastSet<K> {
    FastSet::default()
}

#[inline]
pub fn fast_set_cap<K>(cap: usize) -> FastSet<K> {
    FastSet::with_capacity_and_hasher(cap, Default::default())
}

#[cfg(target_arch = "wasm32")]
#[global_allocator]
static ALLOC: bump::Bump = bump::Bump;

use cbor::CborVal;
use eval::*;
use symbols::is_built_in_constant;
use tokenize::{decode_math_ast, is_ascii_ident_with_sub};
use units::resolve_unit;

#[cfg(target_arch = "wasm32")]
#[link(wasm_import_module = "typst_env")]
unsafe extern "C" {
    fn wasm_minimal_protocol_write_args_to_buffer(ptr: *mut u8);
    fn wasm_minimal_protocol_send_result_to_host(ptr: *const u8, len: usize);
}

#[cfg(target_arch = "wasm32")]
fn read_arg(len: usize) -> Vec<u8> {
    // Each exported call starts with a fresh arena; see bump.rs.
    bump::reset();
    eval::reset_parse_depth();
    let mut buf = vec![0u8; len];
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(buf.as_mut_ptr());
    }
    buf
}

#[cfg(target_arch = "wasm32")]
fn send_result(data: &[u8]) -> i32 {
    unsafe {
        wasm_minimal_protocol_send_result_to_host(data.as_ptr(), data.len());
    }
    0
}

pub fn handle_calculate(input: &[u8]) -> Vec<u8> {
    let req = match cbor::decode(input) {
        Ok(v) => v,
        Err(e) => {
            return cbor::encode(&CborVal::Map(vec![
                ("ok".to_string(), CborVal::Bool(false)),
                ("error".to_string(), CborVal::Text(e)),
            ]));
        }
    };
    let source = req.get("source").and_then(|v| v.as_str()).unwrap_or("");
    let source_is_math = req
        .get("is_math")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let precision = req
        .get("precision")
        .map(builder::parse_precision_cbor)
        .unwrap_or(Precision::Fixed(4));
    let scope = req
        .get("scope")
        .map(scope_from_cbor)
        .unwrap_or_default();
    let unit = builder::parse_unit_input_cbor(req.get("unit"));
    let size = builder::parse_size_input_cbor(req.get("size"));
    let block = req.get("block").and_then(|v| v.as_bool()).unwrap_or(true);
    let strict_units = req
        .get("strict_units")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let approx = builder::parse_approx_cbor(req.get("approx"));
    let unloaded = fast_set();
    let aliases = fast_map();

    let res = calculate_core(&CalcRequest {
        source,
        source_is_math,
        prepared_tokens: None,
        precision,
        scope: &scope,
        unit: &unit,
        size: &size,
        block,
        unloaded: &unloaded,
        aliases: &aliases,
        strict_units,
        render: true,
        approx,
    });

    let out = match res {
        Ok(EvalOutcome::Scalar(s)) => CborVal::Map(vec![
            ("ok".to_string(), CborVal::Bool(true)),
            ("result".to_string(), scalar_to_cbor(&s, false)),
        ]),
        Ok(EvalOutcome::Alternatives(a)) => CborVal::Map(vec![
            ("ok".to_string(), CborVal::Bool(true)),
            ("result".to_string(), alternatives_to_cbor(&a)),
        ]),
        Ok(EvalOutcome::Vector(v)) => CborVal::Map(vec![
            ("ok".to_string(), CborVal::Bool(true)),
            ("result".to_string(), vector_to_cbor(&v)),
        ]),
        Ok(EvalOutcome::Matrix(m)) => CborVal::Map(vec![
            ("ok".to_string(), CborVal::Bool(true)),
            ("result".to_string(), matrix_to_cbor(&m)),
        ]),
        Err(msg) => CborVal::Map(vec![
            ("ok".to_string(), CborVal::Bool(false)),
            ("error".to_string(), CborVal::Text(split_hard_error(&msg).0)),
        ]),
    };
    cbor::encode(&out)
}

pub fn handle_eval_batch(input: &[u8]) -> Vec<u8> {
    let req = match cbor::decode(input) {
        Ok(v) => v,
        Err(e) => {
            return cbor::encode(&CborVal::Map(vec![
                ("error".to_string(), CborVal::Text(e)),
            ]));
        }
    };
    let out = builder::run_eval_batch(&req);
    cbor::encode(&out)
}

/// Fast path for the wrapper's `_encode-math`: the result is the tagged
/// string, or `none` to make the wrapper run its own walker.
pub fn handle_encode_math(input: &[u8]) -> Vec<u8> {
    match mathenc::encode_math_cbor(input) {
        Some(s) => cbor::encode(&CborVal::Text(s)),
        None => cbor::encode(&CborVal::Null),
    }
}

pub fn handle_check_initial_keys(input: &[u8]) -> Vec<u8> {
    let req = match cbor::decode(input) {
        Ok(v) => v,
        Err(e) => {
            return cbor::encode(&CborVal::Map(vec![
                ("error".to_string(), CborVal::Text(e)),
            ]));
        }
    };
    let keys = req.as_array().unwrap_or(&[]);
    for k in keys {
        if let Some(name) = k.as_str() {
            if name == "math-once--initial-state" {
                return cbor::encode(&CborVal::Text("reserved initial-state key".to_string()));
            }
            if resolve_unit(name).is_some() {
                return cbor::encode(&CborVal::Text(format!(
                    "`{}` is a unit name and cannot be used as a variable",
                    name
                )));
            }
            if is_built_in_constant(name) {
                return cbor::encode(&CborVal::Text(format!(
                    "`{}` is a built-in constant; use unload before assigning it",
                    name
                )));
            }
        }
    }
    cbor::encode(&CborVal::Null)
}

pub fn handle_state_name(input: &[u8]) -> Vec<u8> {
    let req = match cbor::decode(input) {
        Ok(v) => v,
        Err(e) => {
            return cbor::encode(&CborVal::Map(vec![
                ("ok".to_string(), CborVal::Bool(false)),
                ("error".to_string(), CborVal::Text(e)),
            ]));
        }
    };
    let text = req.get("text").and_then(|v| v.as_str()).unwrap_or("");
    let is_math = req.get("is_math").and_then(|v| v.as_bool()).unwrap_or(false);
    let action = req.get("action").and_then(|v| v.as_str()).unwrap_or("");
    let name = if is_math {
        match decode_math_ast(text, false) {
            Ok(s) => s,
            Err(e) => {
                return cbor::encode(&CborVal::Map(vec![
                    ("ok".to_string(), CborVal::Bool(false)),
                    ("error".to_string(), CborVal::Text(format!("math-once calculate: {}", e))),
                ]));
            }
        }
    } else {
        text.trim().to_string()
    };
    if !is_ascii_ident_with_sub(&name) {
        return cbor::encode(&CborVal::Map(vec![
            ("ok".to_string(), CborVal::Bool(false)),
            (
                "error".to_string(),
                CborVal::Text(format!(
                    "math-once {}: names must contain letters and optional letter or number subscripts",
                    action
                )),
            ),
        ]));
    }
    cbor::encode(&CborVal::Map(vec![
        ("ok".to_string(), CborVal::Bool(true)),
        ("name".to_string(), CborVal::Text(name)),
    ]))
}

pub fn handle_check_hidden(input: &[u8]) -> Vec<u8> {
    let req = match cbor::decode(input) {
        Ok(v) => v,
        Err(e) => return cbor::encode(&CborVal::Text(e)),
    };
    let text = req.get("text").and_then(|v| v.as_str()).unwrap_or("");
    let is_math = req.get("is_math").and_then(|v| v.as_bool()).unwrap_or(false);
    let source = if is_math {
        match decode_math_ast(text, true) {
            Ok(s) => s,
            Err(e) => return cbor::encode(&CborVal::Text(format!("math-once calculate: {}", e))),
        }
    } else {
        text.trim().to_string()
    };
    let assignment = tokenize::match_assignment(&source);
    let stores = assignment.as_ref().map_or(false, |(_, _, op, _)| *op == ":=");
    let is_fn = assignment.is_none()
        && eval::parse_function_definition(&source)
            .ok()
            .flatten()
            .is_some();
    if !stores || is_fn {
        return cbor::encode(&CborVal::Text(
            "math-once calculation-builder: hidden requires a stored scalar, vector, or matrix assignment"
                .to_string(),
        ));
    }
    cbor::encode(&CborVal::Null)
}

#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn eval_calculate(len: usize) -> i32 {
    let arg = read_arg(len);
    let out = handle_calculate(&arg);
    send_result(&out)
}

#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn check_hidden(len: usize) -> i32 {
    let arg = read_arg(len);
    let out = handle_check_hidden(&arg);
    send_result(&out)
}

#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn eval_batch(len: usize) -> i32 {
    let arg = read_arg(len);
    let out = handle_eval_batch(&arg);
    send_result(&out)
}

#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn encode_math(len: usize) -> i32 {
    let arg = read_arg(len);
    let out = handle_encode_math(&arg);
    send_result(&out)
}

#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn check_initial_keys(len: usize) -> i32 {
    let arg = read_arg(len);
    let out = handle_check_initial_keys(&arg);
    send_result(&out)
}

#[cfg(target_arch = "wasm32")]
#[unsafe(no_mangle)]
pub extern "C" fn parse_state_name(len: usize) -> i32 {
    let arg = read_arg(len);
    let out = handle_state_name(&arg);
    send_result(&out)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cbor_roundtrip_order_and_floats() {
        let v = CborVal::Map(vec![
            ("b".to_string(), CborVal::Int(-42)),
            ("a".to_string(), CborVal::Float(3.141592653589793)),
            (
                "c".to_string(),
                CborVal::Array(vec![
                    CborVal::Bool(true),
                    CborVal::Bool(false),
                    CborVal::Null,
                    CborVal::Text("kg".to_string()),
                    CborVal::Bytes(vec![0, 1, 255]),
                    CborVal::Int(0),
                    CborVal::Int(24),
                    CborVal::Int(65536),
                    CborVal::Int(-100000),
                ]),
            ),
        ]);
        let enc = cbor::encode(&v);
        let dec = cbor::decode(&enc).unwrap();
        assert_eq!(v, dec);
        // Verify exact insertion order preserved (b, a, c)
        let keys: Vec<&str> = dec
            .as_map()
            .unwrap()
            .iter()
            .map(|(k, _)| k.as_str())
            .collect();
        assert_eq!(keys, vec!["b", "a", "c"]);
    }

    #[test]
    fn cbor_f16_f32_indefinite_and_depth_limit() {
        // f16 1.5 = 0x3e00 -> CBOR 0xf9 0x3e 0x00
        assert_eq!(cbor::decode(&[0xf9, 0x3e, 0x00]).unwrap(), CborVal::Float(1.5));
        // f16 -0.0 = 0x8000
        if let CborVal::Float(f) = cbor::decode(&[0xf9, 0x80, 0x00]).unwrap() {
            assert_eq!(f, 0.0);
        } else {
            panic!("expected float");
        }
        // f32 2.25
        let mut f32_bytes = vec![0xfa];
        f32_bytes.extend_from_slice(&2.25f32.to_be_bytes());
        assert_eq!(cbor::decode(&f32_bytes).unwrap(), CborVal::Float(2.25));
        // Indefinite-length array [1, 2]
        assert_eq!(
            cbor::decode(&[0x9f, 0x01, 0x02, 0xff]).unwrap(),
            CborVal::Array(vec![CborVal::Int(1), CborVal::Int(2)])
        );
        // Deeply nested arrays (> 64) must fail safely instead of blowing the stack
        let mut deep = vec![0x81u8; 70];
        deep.push(0xf6);
        assert!(cbor::decode(&deep).is_err());
        // Truncated input returns Err
        assert!(cbor::decode(&[0x65, b'a', b'b']).is_err());
    }

    #[test]
    fn unit_resolution_and_prefixes() {
        assert_eq!(units::resolve_unit("km").unwrap().scale, 1000.0);
        assert_eq!(units::resolve_unit("dam").unwrap().scale, 10.0);
        assert_eq!(units::resolve_unit("dm").unwrap().scale, 0.1);
        assert_eq!(units::resolve_unit("µm").unwrap().scale, 1e-6);
        assert_eq!(units::resolve_unit("μm").unwrap().scale, 1e-6);
        assert_eq!(units::resolve_unit("um").unwrap().scale, 1e-6);
        assert_eq!(units::resolve_unit("kohm").unwrap().scale, 1000.0);
        assert_eq!(units::unit_display_name("kohm"), "kΩ");
        assert_eq!(units::resolve_unit("KiB").unwrap().scale, 8192.0);
        assert_eq!(units::resolve_unit("MiB").unwrap().scale, 8388608.0);
        assert_eq!(units::resolve_unit("°C").unwrap().offset, 273.15);
        assert!(units::resolve_unit("k°C").is_none());
        assert!(units::resolve_unit("m_1").is_none());
        assert!(units::resolve_unit("m_(42)").is_none());
        assert!(units::resolve_unit("not_a_unit").is_none());
    }

    #[test]
    fn math_ast_and_tokenizer_regressions() {
        // Lone quote / colon / period tokens must normalize as display symbols, never leak raw quotes
        let q_toks = tokenize::tokenize("\"").unwrap();
        assert_eq!(q_toks.len(), 1);
        assert!(symbols::is_math_symbol(&q_toks[0]));
        let c_toks = tokenize::tokenize(":").unwrap();
        assert_eq!(c_toks.len(), 1);
        assert!(symbols::is_math_symbol(&c_toks[0]));
        let assign_toks = tokenize::tokenize("x := 1.5 \"kg\"").unwrap();
        assert_eq!(assign_toks, vec!["x", ":=", "1.5", "\"kg\""]);

        // Decode math AST tags (T/S/C/U/A)
        let e = tokenize::AST_ESC;
        let sub = format!("{e}T4:maks");
        let encoded = format!("{e}C1:n{e}U{}:{sub} {e}S3:≔ {e}T2:10 {e}T2:mm", sub.len());
        let decoded = tokenize::decode_math_ast(&encoded, true).unwrap();
        assert_eq!(decoded, "n_maks := 10 \"mm\"");

        // Invalid subscript must error cleanly
        let bad_sub = format!("{e}T3:a+b");
        let bad_enc = format!("{e}C1:x{e}U{}:{bad_sub}", bad_sub.len());
        assert!(tokenize::decode_math_ast(&bad_enc, true).is_err());

        // Malformed escape must error cleanly without panicking
        assert!(tokenize::decode_math_ast(&format!("{e}T999:hi"), true).is_err());
        assert!(tokenize::decode_math_ast(&format!("{e}"), true).is_err());
    }

    #[test]
    fn basic_calculate_and_batch() {
        let req = CborVal::Map(vec![
            ("source".to_string(), CborVal::Text("10 m/s + 1 km/h".to_string())),
            ("is_math".to_string(), CborVal::Bool(false)),
            ("precision".to_string(), CborVal::Int(2)),
        ]);
        let out = cbor::decode(&handle_calculate(&cbor::encode(&req))).unwrap();
        assert_eq!(out.get("ok").unwrap().as_bool(), Some(true));
        let res = out.get("result").unwrap();
        assert_eq!(res.get("value").unwrap().as_f64(), Some(10.28));
        assert_eq!(res.get("unit").unwrap().as_str(), Some("m/s"));
    }

    #[test]
    fn overflow_roots_trig_and_affine_safety() {
        let calc = |src: &str| {
            let req = CborVal::Map(vec![
                ("source".to_string(), CborVal::Text(src.to_string())),
                ("is_math".to_string(), CborVal::Bool(false)),
                ("precision".to_string(), CborVal::Int(4)),
            ]);
            cbor::decode(&handle_calculate(&cbor::encode(&req))).unwrap()
        };
        // Huge exponent on dimensioned value must return clean overflow error, never panic
        assert_eq!(calc("(2 m)^(1e20)").get("ok").unwrap().as_bool(), Some(false));
        // Huge root index on negative / dimensioned / extreme i64::MIN-like float
        assert_eq!(calc("root(1e20, -8)").get("ok").unwrap().as_bool(), Some(false));
        assert_eq!(calc("root(1e20, 4 m^2)").get("ok").unwrap().as_bool(), Some(false));
        assert_eq!(calc("root(-9.223372036854776e18, 4)").get("ok").unwrap().as_bool(), Some(true));
        // Undefined operations
        assert_eq!(calc("0^0").get("ok").unwrap().as_bool(), Some(false));
        assert_eq!(calc("tan(90 deg)").get("ok").unwrap().as_bool(), Some(false));
        assert_eq!(calc("1 / 0").get("ok").unwrap().as_bool(), Some(false));
        // Affine temperature difference vs invalid addition
        let diff = calc("30 °C - 20 °C");
        assert_eq!(diff.get("ok").unwrap().as_bool(), Some(true));
        assert_eq!(diff.get("result").unwrap().get("exact").unwrap().as_f64(), Some(10.0));
        assert_eq!(calc("30 °C + 20 °C").get("ok").unwrap().as_bool(), Some(false));
    }

    #[test]
    fn vectors_matrices_and_builder_epochs() {
        let make_eq = |src: &str| {
            CborVal::Array(vec![
                CborVal::Text("eq".into()),
                CborVal::Text(src.into()),
                CborVal::Bool(false),
                CborVal::Int(2),
                CborVal::Null,
                CborVal::Null,
                CborVal::Int(15),
                CborVal::Bool(false),
            ])
        };
        let init_map = CborVal::Map(vec![("grav".into(), CborVal::Float(9.82))]);
        // Epoch 0 (allow_init: true): inherits initial-state `grav` and runs vector + function + alias
        let batch0 = CborVal::Map(vec![
            (
                "ops".into(),
                CborVal::Array(vec![
                    make_eq("f(x) := 2 * x + grav"),
                    make_eq("y := f(5)"),
                    CborVal::Map(vec![
                        ("kind".into(), CborVal::Text("rename-unit".into())),
                        ("from".into(), CborVal::Text("m".into())),
                        ("to".into(), CborVal::Text("len".into())),
                    ]),
                    make_eq("m := 4 kg"),
                    make_eq("dist := 3 len"),
                    make_eq("v := vec(3, 4)"),
                    make_eq("n := abs(v)"),
                ]),
            ),
            ("trace".into(), CborVal::Bool(true)),
            ("default_init".into(), init_map.clone()),
            ("allow_init".into(), CborVal::Bool(true)),
            ("cas_results".into(), CborVal::Map(vec![])),
        ]);
        let resp0 = cbor::decode(&handle_eval_batch(&cbor::encode(&batch0))).unwrap();
        let steps = resp0.get("changes").unwrap().as_array().unwrap();
        assert_eq!(steps.len(), 8);
        // The last value each operation gave a name.
        let snap0 = CborVal::Map(
            steps
                .iter()
                .flat_map(|step| step.as_array().unwrap())
                .filter_map(|change| {
                    let change = change.as_array().unwrap();
                    Some((change[0].as_str().unwrap().to_string(), change.get(1)?.clone()))
                })
                .collect(),
        );
        assert_eq!(snap0.get("y").unwrap().get("exact").unwrap().as_f64(), Some(19.82));
        assert_eq!(snap0.get("m").unwrap().get("unit").unwrap().as_str(), Some("kg"));
        assert_eq!(snap0.get("dist").unwrap().get("si-value").unwrap().as_f64(), Some(3.0));
        assert_eq!(snap0.get("n").unwrap().get("exact").unwrap().as_f64(), Some(5.0));

        // Epoch > 0 (allow_init: false): post-reset epoch ignores initial-state `grav`
        let batch1 = CborVal::Map(vec![
            ("ops".into(), CborVal::Array(vec![make_eq("y := grav")])),
            ("default_init".into(), init_map),
            ("allow_init".into(), CborVal::Bool(false)),
            ("cas_results".into(), CborVal::Map(vec![])),
        ]);
        let resp1 = cbor::decode(&handle_eval_batch(&cbor::encode(&batch1))).unwrap();
        let r0 = &resp1.get("results").unwrap().as_array().unwrap()[0];
        assert!(r0.get("error").is_some(), "post-reset epoch should not inherit initial-state grav");
    }

    #[test]
    fn whole_powers_are_correctly_rounded() {
        for (source, exact) in [
            ("1.45^3", 3.048625),
            ("3.65^3", 48.627125),
            ("7.05^3", 350.402625),
            ("7.55^3", 430.36887499999995),
            ("0.15^3", 0.0033749999999999995),
            ("(-1.45)^3", -3.048625),
            ("2.5^-2", 0.16),
            ("10^-300", 1e-300),
        ] {
            let req = CborVal::Map(vec![
                ("source".to_string(), CborVal::Text(source.to_string())),
                ("is_math".to_string(), CborVal::Bool(false)),
                ("precision".to_string(), CborVal::Int(4)),
            ]);
            let r = cbor::decode(&handle_calculate(&cbor::encode(&req))).unwrap();
            assert_eq!(r.get("result").unwrap().get("exact").unwrap().as_f64(), Some(exact), "{source}");
        }
    }

    #[test]
    fn rounding_edge_cases() {
        assert_eq!(eval::typst_round(2.5, 0), 3.0);
        assert_eq!(eval::typst_round(-2.5, 0), -3.0);
        // Typst keeps the sign of zero: `calc.round(-0.001, digits: 1)` is -0.0.
        assert_eq!(eval::typst_round(-0.001, 1).to_bits(), (-0.0f64).to_bits());
        assert_eq!(eval::typst_round(-0.4, 0).to_bits(), (-0.0f64).to_bits());
        assert_eq!(eval::typst_round(-5.0, -400).to_bits(), (-0.0f64).to_bits());
        assert_eq!(eval::typst_round(1.797e308, 2), 1.797e308);
        assert_eq!(eval::typst_round(1.23e-310, 2), 0.0);
        assert_eq!(eval::typst_round(1234.5, -2), 1200.0);
        // Typst `calc.round` early returns: digits >= 15 and |x| >= 2^53 for digits >= 0
        assert_eq!(eval::typst_round(0.1 + 0.2, 16), 0.1 + 0.2);
        assert_eq!(eval::typst_round(1.0 / 3.0, 15), 1.0 / 3.0);
        assert_eq!(eval::typst_round(3.337834435248e16, 4), 3.337834435248e16);
    }

    #[test]
    fn int_initial_state_preserves_int_type_in_snapshot() {
        let init_map = CborVal::Map(vec![("hz".into(), CborVal::Int(2))]);
        let batch = CborVal::Map(vec![
            ("ops".into(), CborVal::Array(vec![])),
            ("trace".into(), CborVal::Bool(true)),
            ("default_init".into(), init_map),
            ("allow_init".into(), CborVal::Bool(true)),
            ("cas_results".into(), CborVal::Map(vec![])),
        ]);
        let resp = cbor::decode(&handle_eval_batch(&cbor::encode(&batch))).unwrap();
        let steps = resp.get("changes").unwrap().as_array().unwrap();
        let change = steps[0].as_array().unwrap().last().unwrap().as_array().unwrap();
        assert_eq!(change[0].as_str(), Some("hz"));
        // The wrapper returns the caller's own value, so its type cannot change.
        assert_eq!(change[1].get("__initial").unwrap().as_str(), Some("hz"));
    }
}

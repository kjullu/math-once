mod alloc;
mod eval;
mod protocol;
mod render;
mod repr_parser;
mod tables;
mod units;

use eval::{PrecisionMode, Scope, evaluate_scalar};
use protocol::{
    CborBuf, decode_entries_cbor_array, decode_entry, decode_scope_cbor, encode_entry, get_str,
    get_u16, put_str, put_u16,
};
use render::{render_full_assignment, render_variable};
use repr_parser::{ParseErr, analyze_tokens, parse_math_repr, tokenize_source};
use units::{
    DIM_LENGTH_1, bucket_index, compact_unit_tokens, is_built_in_constant,
    normalize_math_unit_tokens, resolve_unit,
};

#[link(wasm_import_module = "typst_env")]
unsafe extern "C" {
    fn wasm_minimal_protocol_write_args_to_buffer(ptr: *mut u8);
    fn wasm_minimal_protocol_send_result_to_host(ptr: *const u8, len: usize);
}

fn send(bytes: &[u8]) -> i32 {
    unsafe {
        wasm_minimal_protocol_send_result_to_host(bytes.as_ptr(), bytes.len());
    }
    0
}

fn send_fallback() -> i32 {
    send(&[0xf6])
}

fn parse_precision(s: &str) -> Result<PrecisionMode, ParseErr> {
    match s {
        "AD" => Ok(PrecisionMode::AutoDecimal),
        "AS" => Ok(PrecisionMode::SignificantAuto),
        _ => {
            if let Some(rest) = s.strip_prefix("S:") {
                let n: i32 = rest.parse().map_err(|_| ParseErr::Fallback)?;
                Ok(PrecisionMode::SignificantFixed(n))
            } else if let Some(rest) = s.strip_prefix("F:") {
                let n: i32 = rest.parse().map_err(|_| ParseErr::Fallback)?;
                Ok(PrecisionMode::Fixed(n))
            } else {
                Err(ParseErr::Fallback)
            }
        }
    }
}

fn parse_unit_arg(kind: u8, s: &str) -> Result<Option<Vec<String>>, ParseErr> {
    match kind {
        b'N' => Ok(None),
        b'M' => {
            let toks = parse_math_repr(s, true)?;
            Ok(Some(normalize_math_unit_tokens(compact_unit_tokens(toks))))
        }
        b'S' => {
            if resolve_unit(s).is_some() {
                Ok(Some(vec![s.to_string()]))
            } else {
                Ok(Some(compact_unit_tokens(tokenize_source(s)?)))
            }
        }
        _ => Err(ParseErr::Fallback),
    }
}

/// Encode a compiled equation spec for dependent `eval_store` calls (includes `lhs_math`).
fn encode_compiled(
    lhs_math: &str,
    expr_tokens: &[String],
    target_tokens: Option<&[String]>,
    prec_str: &str,
    flags: u8,
) -> Vec<u8> {
    let mut b = Vec::with_capacity(64);
    b.push(flags);
    put_str(&mut b, prec_str);
    put_str(&mut b, lhs_math);
    put_u16(&mut b, expr_tokens.len() as u16);
    for t in expr_tokens {
        put_str(&mut b, t);
    }
    match target_tokens {
        None => b.push(0),
        Some(tt) => {
            b.push(1);
            put_u16(&mut b, tt.len() as u16);
            for t in tt {
                put_str(&mut b, t);
            }
        }
    }
    b
}

/// Export 1: `parse_store(expr_arg, unit_arg, cfg_arg)`
/// Returns CBOR:
/// - `null` -> fallback to `fallback.typ`
/// - `[0, name, bidx, full_math, entry_bytes, res_math, ro_digits]`
///     -> CONSTANT stored assignment (0 variable refs, already evaluated in 1 WASM call!)
/// - `[1, name, bidx, compiled_bytes, [[ref_name, ref_bidx], ...]]`
///     -> DEPENDENT stored assignment (needs bucket lookup + `eval_store`)
#[unsafe(no_mangle)]
pub extern "C" fn parse_store(l1: usize, l2: usize, l3: usize) -> i32 {
    alloc::arena_reset();
    let mut buf = vec![0u8; l1 + l2 + l3];
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(buf.as_mut_ptr());
    }
    let expr_arg = &buf[..l1];
    let unit_arg = &buf[l1..l1 + l2];
    let cfg_arg = &buf[l1 + l2..];

    match parse_store_impl(expr_arg, unit_arg, cfg_arg) {
        Ok(cbor) => send(&cbor),
        Err(_) => send_fallback(),
    }
}

fn parse_store_impl(expr_arg: &[u8], unit_arg: &[u8], cfg_arg: &[u8]) -> Result<Vec<u8>, ParseErr> {
    if expr_arg.is_empty() || unit_arg.is_empty() || cfg_arg.len() < 2 {
        return Err(ParseErr::Fallback);
    }
    let expr_kind = expr_arg[0];
    let expr_str = core::str::from_utf8(&expr_arg[1..]).map_err(|_| ParseErr::Fallback)?;
    let unit_kind = unit_arg[0];
    let unit_str = core::str::from_utf8(&unit_arg[1..]).map_err(|_| ParseErr::Fallback)?;
    let flags = cfg_arg[0];
    let prec_str = core::str::from_utf8(&cfg_arg[1..]).map_err(|_| ParseErr::Fallback)?;

    let strict_units = (flags & 1) != 0;
    let sub_consts = (flags & 2) != 0;
    let show_result = (flags & 4) != 0;
    let show_sub = (flags & 8) != 0;
    let show_unit = (flags & 16) != 0;
    let precision = parse_precision(prec_str)?;

    let raw_tokens = match expr_kind {
        b'M' => parse_math_repr(expr_str, true)?,
        b'S' => tokenize_source(expr_str)?,
        _ => return Err(ParseErr::Fallback),
    };
    let parsed = analyze_tokens(raw_tokens)?;
    if !parsed.is_assignment || !parsed.stores_result || parsed.has_conversion {
        return Err(ParseErr::Fallback);
    }
    let name = parsed.lhs_name.ok_or(ParseErr::Fallback)?;
    if resolve_unit(&name).is_some() || is_built_in_constant(&name) {
        return Err(ParseErr::Fallback);
    }
    if parsed.eval_tokens.iter().any(|t| t == "log") {
        return Err(ParseErr::Fallback);
    }

    let target_tokens = parse_unit_arg(unit_kind, unit_str)?;
    let lhs_math = render_variable(&name);
    let bidx = bucket_index(&name);

    let mut var_refs: Vec<(String, usize)> = Vec::new();
    for r in &parsed.refs {
        if is_built_in_constant(r) {
            continue;
        }
        if resolve_unit(r).is_some() {
            continue;
        }
        var_refs.push((r.clone(), bucket_index(r)));
    }

    if var_refs.is_empty() {
        let empty_scope = Scope::empty();
        let out = evaluate_scalar(
            &parsed.eval_tokens,
            target_tokens.as_deref(),
            &empty_scope,
            precision,
            strict_units,
        )?;
        let (full_math, res_math) = render_full_assignment(
            &lhs_math,
            &parsed.eval_tokens,
            &out,
            &empty_scope,
            sub_consts,
            show_result,
            show_sub,
            show_unit,
        );
        let entry_bytes = encode_entry(&out);
        let len_guard =
            out.dims == DIM_LENGTH_1 && out.si_value != 0.0 && out.si_value.abs() < 1.0;
        let ro_digits: i64 = if out.significant_digits.is_some()
            || out.affine_kind.is_some()
            || !out.opaque.is_empty()
            || len_guard
            || !show_unit
        {
            -999
        } else {
            out.digits as i64
        };

        let mut c = CborBuf::new();
        c.array(7);
        c.int(0);
        c.str(&name);
        c.int(bidx as i64);
        c.str(&full_math);
        c.bytes(&entry_bytes);
        c.str(&res_math);
        c.int(ro_digits);
        return Ok(c.0);
    }

    let compiled = encode_compiled(
        &lhs_math,
        &parsed.eval_tokens,
        target_tokens.as_deref(),
        prec_str,
        flags,
    );
    let mut c = CborBuf::new();
    c.array(5);
    c.int(1);
    c.str(&name);
    c.int(bidx as i64);
    c.bytes(&compiled);
    c.array(var_refs.len());
    for (rn, rb) in &var_refs {
        c.array(2);
        c.str(rn);
        c.int(*rb as i64);
    }
    Ok(c.0)
}

/// Export 2: `eval_store(compiled_bytes, scope_bytes)`
/// Returns CBOR:
/// - `null` -> fallback
/// - `[entry_bytes, full_math, res_math, ro_digits]`
#[unsafe(no_mangle)]
pub extern "C" fn eval_store(l1: usize, l2: usize) -> i32 {
    alloc::arena_reset();
    let mut buf = vec![0u8; l1 + l2];
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(buf.as_mut_ptr());
    }
    match eval_store_impl(&buf[..l1], &buf[l1..]) {
        Ok(cbor) => send(&cbor),
        Err(_) => send_fallback(),
    }
}

fn eval_store_impl(compiled: &[u8], scope_buf: &[u8]) -> Result<Vec<u8>, ParseErr> {
    if compiled.is_empty() {
        return Err(ParseErr::Fallback);
    }
    let mut p = 0usize;
    let flags = compiled[p];
    p += 1;
    let prec_str = get_str(compiled, &mut p)?;
    let lhs_math = get_str(compiled, &mut p)?;
    let expr_len = get_u16(compiled, &mut p)? as usize;
    let mut expr_tokens = Vec::with_capacity(expr_len);
    for _ in 0..expr_len {
        expr_tokens.push(get_str(compiled, &mut p)?);
    }
    if p >= compiled.len() {
        return Err(ParseErr::Fallback);
    }
    let has_target = compiled[p] != 0;
    p += 1;
    let target_tokens = if has_target {
        let tlen = get_u16(compiled, &mut p)? as usize;
        let mut tt = Vec::with_capacity(tlen);
        for _ in 0..tlen {
            tt.push(get_str(compiled, &mut p)?);
        }
        Some(tt)
    } else {
        None
    };

    let strict_units = (flags & 1) != 0;
    let sub_consts = (flags & 2) != 0;
    let show_result = (flags & 4) != 0;
    let show_sub = (flags & 8) != 0;
    let show_unit = (flags & 16) != 0;
    let precision = parse_precision(&prec_str)?;

    let scope = decode_scope_cbor(scope_buf)?;
    let out = evaluate_scalar(
        &expr_tokens,
        target_tokens.as_deref(),
        &scope,
        precision,
        strict_units,
    )?;
    let (full_math, res_math) = render_full_assignment(
        &lhs_math,
        &expr_tokens,
        &out,
        &scope,
        sub_consts,
        show_result,
        show_sub,
        show_unit,
    );
    let entry_bytes = encode_entry(&out);
    let len_guard = out.dims == DIM_LENGTH_1 && out.si_value != 0.0 && out.si_value.abs() < 1.0;
    let ro_digits: i64 = if out.significant_digits.is_some()
        || out.affine_kind.is_some()
        || !out.opaque.is_empty()
        || len_guard
        || !show_unit
    {
        -999
    } else {
        out.digits as i64
    };

    let mut c = CborBuf::new();
    c.array(4);
    c.bytes(&entry_bytes);
    c.str(&full_math);
    c.str(&res_math);
    c.int(ro_digits);
    Ok(c.0)
}

/// Export 3: `decode_entry_cbor(entry_bytes)`
#[unsafe(no_mangle)]
pub extern "C" fn decode_entry_cbor(l1: usize) -> i32 {
    alloc::arena_reset();
    let mut buf = vec![0u8; l1];
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(buf.as_mut_ptr());
    }
    match decode_entry(&buf) {
        Ok(e) => {
            let mut c = CborBuf::new();
            c.entry_to_cbor(&e);
            send(&c.0)
        }
        Err(_) => send_fallback(),
    }
}

/// Export 4: `decode_entries_batch(cbor_array_of_entry_bytes)`
#[unsafe(no_mangle)]
pub extern "C" fn decode_entries_batch(l1: usize) -> i32 {
    alloc::arena_reset();
    let mut buf = vec![0u8; l1];
    unsafe {
        wasm_minimal_protocol_write_args_to_buffer(buf.as_mut_ptr());
    }
    match decode_entries_batch_impl(&buf) {
        Ok(cbor) => send(&cbor),
        Err(_) => send_fallback(),
    }
}

fn decode_entries_batch_impl(buf: &[u8]) -> Result<Vec<u8>, ParseErr> {
    let entries = decode_entries_cbor_array(buf)?;
    let mut c = CborBuf::new();
    c.array(entries.len());
    for e in &entries {
        c.entry_to_cbor(e);
    }
    Ok(c.0)
}

use crate::tables::{
    BASE_UNITS, BINARY_PREFIXABLE_UNITS, PREFIXABLE_UNITS, TYPST_SYMBOL_NAMES, UnitDef,
    VAR_SYMBOLS_BY_NAME, VAR_SYMBOLS_BY_VAL,
};

pub type Dims = [i8; 9];

pub const ZERO_DIM: Dims = [0; 9];
pub const DIM_LENGTH_1: Dims = [1, 0, 0, 0, 0, 0, 0, 0, 0];
pub const DIM_TEMPERATURE_1: Dims = [0, 0, 0, 0, 1, 0, 0, 0, 0];

pub const DIM_NAMES: [&str; 9] = [
    "length",
    "mass",
    "time",
    "current",
    "temperature",
    "amount",
    "luminosity",
    "information",
    "logratio",
];

pub const CANONICAL_DIM_SYMBOLS: [&str; 9] = ["m", "kg", "s", "A", "K", "mol", "cd", "bit", "Np"];

#[inline]
pub fn dims_add(a: Dims, b: Dims, factor: i8) -> Option<Dims> {
    if b == ZERO_DIM {
        return Some(a);
    }
    let mut out = [0i8; 9];
    for i in 0..9 {
        let v = (a[i] as i32) + (factor as i32) * (b[i] as i32);
        if v < i8::MIN as i32 || v > i8::MAX as i32 {
            return None;
        }
        out[i] = v as i8;
    }
    Some(out)
}

#[inline]
pub fn dims_scale(a: Dims, factor: i32) -> Option<Dims> {
    if a == ZERO_DIM || factor == 0 {
        return Some(ZERO_DIM);
    }
    if factor == 1 {
        return Some(a);
    }
    let mut out = [0i8; 9];
    for i in 0..9 {
        let v = (a[i] as i32).checked_mul(factor)?;
        if v < i8::MIN as i32 || v > i8::MAX as i32 {
            return None;
        }
        out[i] = v as i8;
    }
    Some(out)
}

#[inline]
pub fn dims_div(a: Dims, degree: i32) -> Option<Dims> {
    if degree == 0 {
        return None;
    }
    let mut out = [0i8; 9];
    for i in 0..9 {
        let e = a[i] as i32;
        if e % degree != 0 {
            return None;
        }
        out[i] = (e / degree) as i8;
    }
    Some(out)
}

#[inline]
pub fn lookup_base_unit(name: &str) -> Option<UnitDef> {
    BASE_UNITS
        .binary_search_by_key(&name, |u| u.name)
        .ok()
        .map(|idx| BASE_UNITS[idx])
}

#[inline]
fn lookup_prefixable(name: &str) -> Option<UnitDef> {
    PREFIXABLE_UNITS
        .binary_search_by_key(&name, |u| u.name)
        .ok()
        .map(|idx| PREFIXABLE_UNITS[idx])
}

#[inline]
fn lookup_binary_prefixable(name: &str) -> Option<UnitDef> {
    BINARY_PREFIXABLE_UNITS
        .binary_search_by_key(&name, |u| u.name)
        .ok()
        .map(|idx| BINARY_PREFIXABLE_UNITS[idx])
}

pub fn resolve_unit(name: &str) -> Option<UnitDef> {
    // Fast-path for subscripted variable names (e.g., m_1, F_25): no unit has a digit after `_`.
    if let Some(pos) = name.find('_') {
        if name.as_bytes().get(pos + 1).is_some_and(|b| b.is_ascii_digit()) {
            return None;
        }
        return lookup_base_unit(name);
    }
    // O(1) fast-path for the most frequent SI and everyday units before 480-entry binary search.
    match name {
        "m" => return Some(UnitDef { name: "m", scale: 1.0, offset: 0.0, dims: [1, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "s" => return Some(UnitDef { name: "s", scale: 1.0, offset: 0.0, dims: [0, 0, 1, 0, 0, 0, 0, 0, 0] }),
        "kg" => return Some(UnitDef { name: "kg", scale: 1.0, offset: 0.0, dims: [0, 1, 0, 0, 0, 0, 0, 0, 0] }),
        "N" => return Some(UnitDef { name: "N", scale: 1.0, offset: 0.0, dims: [1, 1, -2, 0, 0, 0, 0, 0, 0] }),
        "J" => return Some(UnitDef { name: "J", scale: 1.0, offset: 0.0, dims: [2, 1, -2, 0, 0, 0, 0, 0, 0] }),
        "W" => return Some(UnitDef { name: "W", scale: 1.0, offset: 0.0, dims: [2, 1, -3, 0, 0, 0, 0, 0, 0] }),
        "g" => return Some(UnitDef { name: "g", scale: 0.001, offset: 0.0, dims: [0, 1, 0, 0, 0, 0, 0, 0, 0] }),
        "Pa" => return Some(UnitDef { name: "Pa", scale: 1.0, offset: 0.0, dims: [-1, 1, -2, 0, 0, 0, 0, 0, 0] }),
        "A" => return Some(UnitDef { name: "A", scale: 1.0, offset: 0.0, dims: [0, 0, 0, 1, 0, 0, 0, 0, 0] }),
        "V" => return Some(UnitDef { name: "V", scale: 1.0, offset: 0.0, dims: [2, 1, -3, -1, 0, 0, 0, 0, 0] }),
        "K" => return Some(UnitDef { name: "K", scale: 1.0, offset: 0.0, dims: [0, 0, 0, 0, 1, 0, 0, 0, 0] }),
        "C" => return Some(UnitDef { name: "C", scale: 1.0, offset: 0.0, dims: [0, 0, 1, 1, 0, 0, 0, 0, 0] }),
        "Hz" => return Some(UnitDef { name: "Hz", scale: 1.0, offset: 0.0, dims: [0, 0, -1, 0, 0, 0, 0, 0, 0] }),
        "mol" => return Some(UnitDef { name: "mol", scale: 1.0, offset: 0.0, dims: [0, 0, 0, 0, 0, 1, 0, 0, 0] }),
        "rad" => return Some(UnitDef { name: "rad", scale: 1.0, offset: 0.0, dims: [0, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "deg" => return Some(UnitDef { name: "deg", scale: 0.017453292519943295, offset: 0.0, dims: [0, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "min" => return Some(UnitDef { name: "min", scale: 60.0, offset: 0.0, dims: [0, 0, 1, 0, 0, 0, 0, 0, 0] }),
        "h" => return Some(UnitDef { name: "h", scale: 3600.0, offset: 0.0, dims: [0, 0, 1, 0, 0, 0, 0, 0, 0] }),
        "L" => return Some(UnitDef { name: "L", scale: 0.001, offset: 0.0, dims: [3, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "l" => return Some(UnitDef { name: "l", scale: 0.001, offset: 0.0, dims: [3, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "cm" => return Some(UnitDef { name: "m", scale: 1e-2, offset: 0.0, dims: [1, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "mm" => return Some(UnitDef { name: "m", scale: 1e-3, offset: 0.0, dims: [1, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "km" => return Some(UnitDef { name: "m", scale: 1e3, offset: 0.0, dims: [1, 0, 0, 0, 0, 0, 0, 0, 0] }),
        "ms" => return Some(UnitDef { name: "s", scale: 1e-3, offset: 0.0, dims: [0, 0, 1, 0, 0, 0, 0, 0, 0] }),
        _ => {}
    }
    if let Some(u) = lookup_base_unit(name) {
        return Some(u);
    }
    if name.len() < 2 {
        return None;
    }
    if let Some(rest) = name.strip_prefix("da") {
        if let Some(u) = lookup_prefixable(rest) {
            return Some(UnitDef {
                name: u.name,
                scale: 1e1 * u.scale,
                offset: 0.0,
                dims: u.dims,
            });
        }
    }
    let mut chars = name.chars();
    let head = chars.next()?;
    let rest = chars.as_str();
    if rest.len() >= 2 && rest.starts_with('i') {
        let factor = match head {
            'Q' => Some(1024.0_f64.powi(10)),
            'R' => Some(1024.0_f64.powi(9)),
            'Y' => Some(1024.0_f64.powi(8)),
            'Z' => Some(1024.0_f64.powi(7)),
            'E' => Some(1024.0_f64.powi(6)),
            'P' => Some(1024.0_f64.powi(5)),
            'T' => Some(1024.0_f64.powi(4)),
            'G' => Some(1024.0_f64.powi(3)),
            'M' => Some(1024.0_f64.powi(2)),
            'K' => Some(1024.0_f64),
            _ => None,
        };
        if let Some(f) = factor {
            if let Some(u) = lookup_binary_prefixable(&rest[1..]) {
                return Some(UnitDef {
                    name: u.name,
                    scale: f * u.scale,
                    offset: 0.0,
                    dims: u.dims,
                });
            }
        }
    }
    let si_factor = match head {
        'Q' => Some(1e30),
        'R' => Some(1e27),
        'Y' => Some(1e24),
        'Z' => Some(1e21),
        'E' => Some(1e18),
        'P' => Some(1e15),
        'T' => Some(1e12),
        'G' => Some(1e9),
        'M' => Some(1e6),
        'k' => Some(1e3),
        'h' => Some(1e2),
        'd' => Some(1e-1),
        'c' => Some(1e-2),
        'm' => Some(1e-3),
        'µ' | 'μ' | 'u' => Some(1e-6),
        'n' => Some(1e-9),
        'p' => Some(1e-12),
        'f' => Some(1e-15),
        'a' => Some(1e-18),
        'z' => Some(1e-21),
        'y' => Some(1e-24),
        'r' => Some(1e-27),
        'q' => Some(1e-30),
        _ => None,
    };
    if let Some(f) = si_factor {
        if let Some(u) = lookup_prefixable(rest) {
            return Some(UnitDef {
                name: u.name,
                scale: f * u.scale,
                offset: 0.0,
                dims: u.dims,
            });
        }
    }
    None
}

pub fn is_ambiguous_unit(dims: Dims) -> bool {
    matches!(
        dims,
        [0, 0, -1, 0, 0, 0, 0, 0, 0]
            | [2, 0, -2, 0, 0, 0, 0, 0, 0]
            | [2, 1, -2, 0, 0, 0, 0, 0, 0]
            | [0, 0, 0, 0, 0, 0, 1, 0, 0]
    )
}

pub fn canonical_unit(dims: Dims) -> String {
    let known = match dims {
        [1, 0, 0, 0, 0, 0, 0, 0, 0] => Some("m"),
        [0, 1, 0, 0, 0, 0, 0, 0, 0] => Some("kg"),
        [0, 0, 1, 0, 0, 0, 0, 0, 0] => Some("s"),
        [1, 0, -1, 0, 0, 0, 0, 0, 0] => Some("m/s"),
        [1, 0, -2, 0, 0, 0, 0, 0, 0] => Some("m/s^2"),
        [2, 0, 0, 0, 0, 0, 0, 0, 0] => Some("m^2"),
        [3, 0, 0, 0, 0, 0, 0, 0, 0] => Some("m^3"),
        [1, 1, -2, 0, 0, 0, 0, 0, 0] => Some("N"),
        [-1, 1, -2, 0, 0, 0, 0, 0, 0] => Some("Pa"),
        [2, 1, -2, 0, 0, 0, 0, 0, 0] => Some("J"),
        [-2, -1, 2, 0, 0, 0, 0, 0, 0] => Some("1/J"),
        [2, 1, -3, 0, 0, 0, 0, 0, 0] => Some("W"),
        [0, 0, 1, 1, 0, 0, 0, 0, 0] => Some("C"),
        [2, 1, -3, -1, 0, 0, 0, 0, 0] => Some("V"),
        [-2, -1, 4, 2, 0, 0, 0, 0, 0] => Some("F"),
        [2, 1, -3, -2, 0, 0, 0, 0, 0] => Some("Ω"),
        [-2, -1, 3, 2, 0, 0, 0, 0, 0] => Some("S"),
        [2, 1, -2, -1, 0, 0, 0, 0, 0] => Some("Wb"),
        [0, 1, -2, -1, 0, 0, 0, 0, 0] => Some("T"),
        [2, 1, -2, -2, 0, 0, 0, 0, 0] => Some("H"),
        [-2, 0, 0, 0, 0, 0, 1, 0, 0] => Some("lx"),
        [0, 0, -1, 0, 0, 1, 0, 0, 0] => Some("kat"),
        [0, 0, 0, 1, 0, 0, 0, 0, 0] => Some("A"),
        [0, 0, 0, 0, 1, 0, 0, 0, 0] => Some("K"),
        [0, 0, 0, 0, 0, 1, 0, 0, 0] => Some("mol"),
        [0, 0, 0, 0, 0, 0, 1, 0, 0] => Some("cd"),
        [0, 0, 0, 0, 0, 0, 0, 1, 0] => Some("bit"),
        [0, 0, 0, 0, 0, 0, 0, 0, 1] => Some("Np"),
        _ => None,
    };
    if let Some(s) = known {
        return s.to_string();
    }
    let mut num: Vec<String> = Vec::new();
    let mut den: Vec<String> = Vec::new();
    for (i, &exp) in dims.iter().enumerate() {
        if exp != 0 {
            let sym = CANONICAL_DIM_SYMBOLS[i];
            let mag = (exp as i32).abs();
            let part = if mag == 1 {
                sym.to_string()
            } else {
                format!("{sym}^{mag}")
            };
            if exp > 0 {
                num.push(part);
            } else {
                den.push(part);
            }
        }
    }
    if num.is_empty() {
        num.push("1".to_string());
    }
    if den.is_empty() {
        num.join(" ")
    } else {
        format!("{}/{}", num.join(" "), den.join(" "))
    }
}

pub fn canonical_opaque_unit(opaque: &[(String, i32)], dims: Dims) -> String {
    let mut num: Vec<String> = Vec::new();
    let mut den: Vec<String> = Vec::new();
    for (name, exp) in opaque {
        let mag = exp.abs();
        let part = if mag == 1 {
            name.clone()
        } else {
            format!("{name}^{mag}")
        };
        if *exp > 0 {
            num.push(part);
        } else {
            den.push(part);
        }
    }
    if dims != ZERO_DIM {
        let phys = canonical_unit(dims);
        let mut parts = phys.split('/');
        if let Some(n) = parts.next() {
            if n != "1" {
                for p in n.split(' ') {
                    num.push(p.to_string());
                }
            }
        }
        if let Some(d) = parts.next() {
            for p in d.split(' ') {
                den.push(p.to_string());
            }
        }
    }
    if num.is_empty() {
        num.push("1".to_string());
    }
    if den.is_empty() {
        num.join(" ")
    } else {
        format!("{}/{}", num.join(" "), den.join(" "))
    }
}

pub const ENGINEERING_LENGTH_UNITS: &[(&str, f64)] = &[
    ("Ym", 1e24),
    ("Zm", 1e21),
    ("Em", 1e18),
    ("Pm", 1e15),
    ("Tm", 1e12),
    ("Gm", 1e9),
    ("Mm", 1e6),
    ("km", 1e3),
    ("hm", 1e2),
    ("dam", 1e1),
    ("m", 1.0),
    ("dm", 1e-1),
    ("cm", 1e-2),
    ("mm", 1e-3),
    ("µm", 1e-6),
    ("nm", 1e-9),
    ("pm", 1e-12),
    ("fm", 1e-15),
    ("am", 1e-18),
    ("zm", 1e-21),
    ("ym", 1e-24),
];

pub fn is_si_length_spelling(u: &str) -> bool {
    matches!(
        u,
        "Ym" | "Zm"
            | "Em"
            | "Pm"
            | "Tm"
            | "Gm"
            | "Mm"
            | "km"
            | "hm"
            | "dam"
            | "m"
            | "dm"
            | "cm"
            | "mm"
            | "µm"
            | "μm"
            | "um"
            | "nm"
            | "pm"
            | "fm"
            | "am"
            | "zm"
            | "ym"
    )
}

pub fn auto_length_unit<'a>(si_value: f64, current_unit: &'a str) -> &'a str {
    if si_value == 0.0 {
        return current_unit;
    }
    let mag = si_value.abs();
    if mag >= 1.0 || !is_si_length_spelling(current_unit) {
        return current_unit;
    }
    for &(u, scale) in ENGINEERING_LENGTH_UNITS {
        if mag >= scale && mag < scale * 1000.0 {
            return u;
        }
    }
    current_unit
}

#[inline]
pub fn var_symbol_by_name(name: &str) -> Option<&'static str> {
    if name.len() < 2 {
        return None;
    }
    VAR_SYMBOLS_BY_NAME
        .binary_search_by_key(&name, |p| p.0)
        .ok()
        .map(|i| VAR_SYMBOLS_BY_NAME[i].1)
}

#[inline]
pub fn var_symbol_by_val(val: &str) -> Option<&'static str> {
    if val.is_ascii() {
        return None;
    }
    VAR_SYMBOLS_BY_VAL
        .binary_search_by_key(&val, |p| p.0)
        .ok()
        .map(|i| VAR_SYMBOLS_BY_VAL[i].1)
}

#[inline]
pub fn is_typst_symbol(name: &str) -> bool {
    TYPST_SYMBOL_NAMES.binary_search(&name).is_ok()
}

#[inline]
pub fn is_built_in_constant(name: &str) -> bool {
    name == "e" || name == "pi"
}

#[inline]
pub fn is_cas_function(name: &str) -> bool {
    matches!(
        name,
        "simplify" | "diff" | "integrate" | "solve" | "factor" | "limit" | "taylor"
    )
}

#[inline]
pub fn is_rounding_function(name: &str) -> bool {
    matches!(name, "floor" | "ceil" | "round")
}

#[inline]
pub fn is_math_function(name: &str) -> bool {
    matches!(
        name,
        "sin"
            | "cos"
            | "tan"
            | "asin"
            | "acos"
            | "atan"
            | "arcsin"
            | "arccos"
            | "arctan"
            | "atan2"
            | "sqrt"
            | "root"
            | "abs"
            | "ln"
            | "log"
            | "floor"
            | "ceil"
            | "round"
    )
}

#[inline]
pub fn is_structure_function(name: &str) -> bool {
    matches!(name, "vec" | "matrix" | "mat")
}

#[inline]
pub fn is_source_function(name: &str) -> bool {
    is_math_function(name) || is_cas_function(name) || is_structure_function(name)
}

#[inline]
pub fn is_rendered_operator_name(name: &str) -> bool {
    is_cas_function(name)
        || matches!(
            name,
            "asin" | "acos" | "atan" | "arcsin" | "arccos" | "arctan" | "atan2"
        )
}

#[inline]
pub fn is_degree_token(tok: &str) -> bool {
    let b = tok.as_bytes();
    if b.is_empty() || !matches!(b[0], b'd' | b'"' | 0xc2) {
        return false;
    }
    matches!(
        tok,
        "deg" | "degree" | "degrees" | "°" | "\"deg\"" | "\"degree\"" | "\"degrees\"" | "\"°\""
    )
}

#[inline]
pub fn is_operator_token(tok: &str) -> bool {
    let b = tok.as_bytes();
    if b.is_empty() || b.len() > 3 {
        return false;
    }
    if b.len() == 1 {
        return matches!(
            b[0],
            b'+' | b'-' | b'*' | b'/' | b'^' | b'(' | b')' | b',' | b';' | b'=' | b'|'
        );
    }
    matches!(tok, ":=" | "×" | "±" | "∓")
}

#[inline]
pub fn is_quoted_unit(tok: &str) -> bool {
    tok.len() >= 2 && tok.starts_with('"') && tok.ends_with('"')
}

#[inline]
pub fn quoted_unit_name(tok: &str) -> &str {
    &tok[1..tok.len() - 1]
}

#[inline]
pub fn push_unit_display_name(out: &mut String, name: &str) {
    if let Some(prefix) = name.strip_suffix("ohm") {
        if resolve_unit(name).is_some() {
            out.push_str(prefix);
            out.push('Ω');
            return;
        }
    }
    out.push_str(name);
}

/// Exact match to `bucket-index` in fallback.typ (0..31).
#[inline]
pub fn bucket_index(name: &str) -> usize {
    let b = name.as_bytes();
    let n = b.len();
    if n == 0 {
        return 0;
    }
    let code_byte = |c: u8, def: usize| -> usize {
        match c {
            b'a'..=b'z' => (c - b'a') as usize + 1,
            b'A'..=b'Z' => (c - b'A') as usize + 27,
            b'0'..=b'9' => (c - b'0') as usize + 53,
            b'_' => 63,
            _ => def,
        }
    };
    let c0 = if b[0] < 128 { code_byte(b[0], 7) } else { 7 };
    let c1 = if b[n - 1] < 128 { code_byte(b[n - 1], 11) } else { 11 };
    (c0 * 13 + c1 * 5 + n) % 32
}

/// Matches `is-number` / `number-pattern`: ^(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?$
pub fn is_number_token(s: &str) -> bool {
    let b = s.as_bytes();
    if b.is_empty() {
        return false;
    }
    let mut i = 0;
    let mut has_digits = false;
    while i < b.len() && b[i].is_ascii_digit() {
        has_digits = true;
        i += 1;
    }
    if i < b.len() && b[i] == b'.' {
        i += 1;
        let mut frac_digits = false;
        while i < b.len() && b[i].is_ascii_digit() {
            frac_digits = true;
            i += 1;
        }
        if !has_digits && !frac_digits {
            return false;
        }
    } else if !has_digits {
        return false;
    }
    if i < b.len() && (b[i] == b'e' || b[i] == b'E') {
        i += 1;
        if i < b.len() && (b[i] == b'+' || b[i] == b'-') {
            i += 1;
        }
        let mut exp_digits = false;
        while i < b.len() && b[i].is_ascii_digit() {
            exp_digits = true;
            i += 1;
        }
        if !exp_digits {
            return false;
        }
    }
    i == b.len()
}

pub fn is_native_number(s: &str) -> bool {
    let b = s.as_bytes();
    if b.is_empty() || !b[0].is_ascii_digit() {
        return false;
    }
    let mut i = 0;
    while i < b.len() && b[i].is_ascii_digit() {
        i += 1;
    }
    if i == b.len() {
        return true;
    }
    if b[i] == b'.' {
        i += 1;
        if i == b.len() {
            return false;
        }
        while i < b.len() && b[i].is_ascii_digit() {
            i += 1;
        }
        return i == b.len();
    }
    false
}

#[inline]
pub fn is_name_start(c: char) -> bool {
    c.is_ascii_alphabetic()
        || (!c.is_ascii() && (c.is_alphabetic() || matches!(c, '°' | '℃' | '℉' | 'ℏ' | '₂' | '☉')))
}

#[inline]
pub fn is_name_cont(c: char) -> bool {
    c.is_ascii_alphanumeric() || (!c.is_ascii() && is_name_start(c))
}

#[cold]
fn is_name_token_unicode(s: &str) -> bool {
    let mut chars = s.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !is_name_start(first) {
        return false;
    }
    let mut after_underscore = false;
    for c in chars {
        if c == '_' {
            if after_underscore {
                return false;
            }
            after_underscore = true;
        } else if is_name_cont(c) {
            after_underscore = false;
        } else {
            return false;
        }
    }
    !after_underscore
}

/// Matches `name-pattern`: ^[\p{L}°℃℉ℏ₂☉][\p{L}0-9°℃℉ℏ₂☉]*(?:_[\p{L}0-9°℃℉ℏ₂☉]+)*$
#[inline]
pub fn is_name_token(s: &str) -> bool {
    let b = s.as_bytes();
    if b.is_empty() {
        return false;
    }
    if b[0] < 128 {
        if !b[0].is_ascii_alphabetic() {
            return false;
        }
        let mut after_underscore = false;
        let mut i = 1;
        while i < b.len() {
            let c = b[i];
            if c >= 128 {
                return is_name_token_unicode(s);
            }
            if c == b'_' {
                if after_underscore {
                    return false;
                }
                after_underscore = true;
            } else if c.is_ascii_alphanumeric() {
                after_underscore = false;
            } else {
                return false;
            }
            i += 1;
        }
        return !after_underscore;
    }
    is_name_token_unicode(s)
}

pub fn is_ascii_ident(s: &str) -> bool {
    let b = s.as_bytes();
    if b.is_empty() || !b[0].is_ascii_alphabetic() {
        return false;
    }
    let mut i = 1;
    while i < b.len() && b[i].is_ascii_alphabetic() {
        i += 1;
    }
    while i < b.len() {
        if b[i] != b'_' {
            return false;
        }
        i += 1;
        let start = i;
        while i < b.len() && b[i].is_ascii_alphanumeric() {
            i += 1;
        }
        if i == start {
            return false;
        }
    }
    true
}

pub fn is_ascii_sub(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_alphanumeric())
}

pub fn normalize_math_unit_tokens(tokens: Vec<String>) -> Vec<String> {
    let has_special = tokens
        .iter()
        .any(|t| t == "Omega" || t == "°" || t == "mu");
    if !has_special {
        return tokens;
    }
    let mapped: Vec<String> = tokens
        .into_iter()
        .map(|t| if t == "Omega" { "Ω".to_string() } else { t })
        .collect();
    let mut out = Vec::with_capacity(mapped.len());
    let mut i = 0;
    while i < mapped.len() {
        let tok = &mapped[i];
        if tok == "°" && i + 1 < mapped.len() {
            let next = &mapped[i + 1];
            if next == "C" || next == "F" {
                out.push(format!("°{next}"));
                i += 2;
                continue;
            }
        }
        if tok == "mu" && i + 1 < mapped.len() {
            let next = &mapped[i + 1];
            if is_name_token(next) {
                let candidate = format!("μ{next}");
                if resolve_unit(&candidate).is_some() {
                    out.push(candidate);
                    i += 2;
                    continue;
                }
            }
        }
        out.push(tok.clone());
        i += 1;
    }
    out
}

pub fn compact_unit_tokens(tokens: Vec<String>) -> Vec<String> {
    if !tokens.iter().any(|t| t == "(") {
        return tokens;
    }
    let mut out = Vec::with_capacity(tokens.len());
    let mut i = 0;
    while i < tokens.len() {
        if i + 2 < tokens.len()
            && tokens[i] == "("
            && tokens[i + 2] == ")"
            && (is_name_token(&tokens[i + 1]) || is_quoted_unit(&tokens[i + 1]))
        {
            out.push(tokens[i + 1].clone());
            i += 3;
        } else {
            out.push(tokens[i].clone());
            i += 1;
        }
    }
    out
}

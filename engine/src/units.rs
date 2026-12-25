use crate::FastMap as HashMap;

use crate::cbor::CborVal;
use crate::units_data::{BASE_UNITS, UnitDef};

pub type Dims = [i64; 9];

pub const ZERO_DIM: Dims = [0; 9];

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

pub const DIM_SYMBOLS: [&str; 9] = ["m", "kg", "s", "A", "K", "mol", "cd", "bit", "Np"];

pub const DIM_LENGTH: usize = 0;
pub const DIM_MASS: usize = 1;
pub const DIM_TIME: usize = 2;
pub const DIM_CURRENT: usize = 3;
pub const DIM_TEMPERATURE: usize = 4;
pub const DIM_AMOUNT: usize = 5;
pub const DIM_LUMINOSITY: usize = 6;
pub const DIM_INFORMATION: usize = 7;
pub const DIM_LOGRATIO: usize = 8;

pub const PREFIXES: &[(&str, f64)] = &[
    ("Q", 1e30),
    ("R", 1e27),
    ("da", 1e1),
    ("Y", 1e24),
    ("Z", 1e21),
    ("E", 1e18),
    ("P", 1e15),
    ("T", 1e12),
    ("G", 1e9),
    ("M", 1e6),
    ("k", 1e3),
    ("h", 1e2),
    ("d", 1e-1),
    ("c", 1e-2),
    ("m", 1e-3),
    ("µ", 1e-6),
    ("μ", 1e-6),
    ("u", 1e-6),
    ("n", 1e-9),
    ("p", 1e-12),
    ("f", 1e-15),
    ("a", 1e-18),
    ("z", 1e-21),
    ("y", 1e-24),
    ("r", 1e-27),
    ("q", 1e-30),
];

pub const BINARY_PREFIXES: &[(&str, f64)] = &[
    ("Qi", 1267650600228229401496703205376.0),
    ("Ri", 1237940039285380274899124224.0),
    ("Yi", 1208925819614629174706176.0),
    ("Zi", 1180591620717411303424.0),
    ("Ei", 1152921504606846976.0),
    ("Pi", 1125899906842624.0),
    ("Ti", 1099511627776.0),
    ("Gi", 1073741824.0),
    ("Mi", 1048576.0),
    ("Ki", 1024.0),
];

pub const PREFIXABLE: &[&str] = &[
    "m", "g", "s", "A", "K", "mol", "cd", "rad", "sr", "Hz", "N", "Nm", "Pa", "J", "W", "C", "V",
    "F", "ohm", "S", "Wb", "T", "H", "lm", "lx", "Bq", "Gy", "Sv", "kat", "L", "l", "Wh", "eV",
    "Ω", "bit", "B", "byte", "bar", "cal", "Da", "barn", "Ci",
];

pub const BINARY_PREFIXABLE: &[&str] = &["bit", "B", "byte", "o", "octet"];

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

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct ResolvedUnit {
    pub scale: f64,
    pub dims: Dims,
    pub offset: f64,
}

impl From<UnitDef> for ResolvedUnit {
    fn from(u: UnitDef) -> Self {
        let mut d = [0i64; 9];
        for i in 0..9 {
            d[i] = u.dims[i] as i64;
        }
        ResolvedUnit {
            scale: u.scale,
            dims: d,
            offset: u.offset,
        }
    }
}

#[inline]
pub fn lookup_base_unit(name: &str) -> Option<ResolvedUnit> {
    BASE_UNITS
        .binary_search_by_key(&name, |(k, _)| *k)
        .ok()
        .map(|i| ResolvedUnit::from(BASE_UNITS[i].1))
}

#[inline]
fn is_prefixable(rest: &str) -> bool {
    matches!(
        rest,
        "m" | "g"
            | "s"
            | "A"
            | "K"
            | "mol"
            | "cd"
            | "rad"
            | "sr"
            | "Hz"
            | "N"
            | "Nm"
            | "Pa"
            | "J"
            | "W"
            | "C"
            | "V"
            | "F"
            | "ohm"
            | "S"
            | "Wb"
            | "T"
            | "H"
            | "lm"
            | "lx"
            | "Bq"
            | "Gy"
            | "Sv"
            | "kat"
            | "L"
            | "l"
            | "Wh"
            | "eV"
            | "Ω"
            | "bit"
            | "B"
            | "byte"
            | "bar"
            | "cal"
            | "Da"
            | "barn"
            | "Ci"
    )
}

#[inline]
fn is_binary_prefixable(rest: &str) -> bool {
    matches!(rest, "bit" | "B" | "byte" | "o" | "octet")
}

pub fn resolve_unit(name: &str) -> Option<ResolvedUnit> {
    if let Some(u) = lookup_base_unit(name) {
        return Some(u);
    }
    let bytes = name.as_bytes();
    // Every SI or binary prefixed unit has byte length between 2 and 7.
    if bytes.len() < 2 || bytes.len() > 7 {
        return None;
    }
    // Check 2-byte SI prefix "da" first (exact priority order vs "d").
    if bytes.len() >= 3 && bytes[0] == b'd' && bytes[1] == b'a' {
        let rest = &name[2..];
        if is_prefixable(rest) {
            if let Some(base) = lookup_base_unit(rest) {
                if base.offset == 0.0 {
                    return Some(ResolvedUnit {
                        scale: 1e1 * base.scale,
                        dims: base.dims,
                        offset: 0.0,
                    });
                }
            }
        }
    }
    // Check 1-byte ASCII SI prefix or 2-byte UTF-8 micro prefix (µ / μ).
    let si_match: Option<(f64, &str)> = match bytes[0] {
        b'Q' => Some((1e30, &name[1..])),
        b'R' => Some((1e27, &name[1..])),
        b'Y' => Some((1e24, &name[1..])),
        b'Z' => Some((1e21, &name[1..])),
        b'E' => Some((1e18, &name[1..])),
        b'P' => Some((1e15, &name[1..])),
        b'T' => Some((1e12, &name[1..])),
        b'G' => Some((1e9, &name[1..])),
        b'M' => Some((1e6, &name[1..])),
        b'k' => Some((1e3, &name[1..])),
        b'h' => Some((1e2, &name[1..])),
        b'd' => Some((1e-1, &name[1..])),
        b'c' => Some((1e-2, &name[1..])),
        b'm' => Some((1e-3, &name[1..])),
        b'u' => Some((1e-6, &name[1..])),
        b'n' => Some((1e-9, &name[1..])),
        b'p' => Some((1e-12, &name[1..])),
        b'f' => Some((1e-15, &name[1..])),
        b'a' => Some((1e-18, &name[1..])),
        b'z' => Some((1e-21, &name[1..])),
        b'y' => Some((1e-24, &name[1..])),
        b'r' => Some((1e-27, &name[1..])),
        b'q' => Some((1e-30, &name[1..])),
        0xc2 if bytes[1] == 0xb5 && bytes.len() >= 3 => Some((1e-6, &name[2..])), // µ
        0xce if bytes[1] == 0xbc && bytes.len() >= 3 => Some((1e-6, &name[2..])), // μ
        _ => None,
    };
    if let Some((factor, rest)) = si_match {
        if is_prefixable(rest) {
            if let Some(base) = lookup_base_unit(rest) {
                if base.offset == 0.0 {
                    return Some(ResolvedUnit {
                        scale: factor * base.scale,
                        dims: base.dims,
                        offset: 0.0,
                    });
                }
            }
        }
    }
    // Check 2-byte binary prefix ([QRYZEPTGMK]i).
    if bytes.len() >= 3 && bytes[1] == b'i' {
        let bin_factor: Option<f64> = match bytes[0] {
            b'Q' => Some(1267650600228229401496703205376.0),
            b'R' => Some(1237940039285380274899124224.0),
            b'Y' => Some(1208925819614629174706176.0),
            b'Z' => Some(1180591620717411303424.0),
            b'E' => Some(1152921504606846976.0),
            b'P' => Some(1125899906842624.0),
            b'T' => Some(1099511627776.0),
            b'G' => Some(1073741824.0),
            b'M' => Some(1048576.0),
            b'K' => Some(1024.0),
            _ => None,
        };
        if let Some(factor) = bin_factor {
            let rest = &name[2..];
            if is_binary_prefixable(rest) {
                if let Some(base) = lookup_base_unit(rest) {
                    return Some(ResolvedUnit {
                        scale: factor * base.scale,
                        dims: base.dims,
                        offset: 0.0,
                    });
                }
            }
        }
    }
    None
}

pub fn resolve_unit_with_aliases(
    name: &str,
    aliases: &HashMap<String, String>,
) -> Option<ResolvedUnit> {
    if let Some(orig) = aliases.get(name) {
        resolve_unit(orig)
    } else {
        resolve_unit(name)
    }
}

pub fn unit_display_name(name: &str) -> String {
    if let Some(prefix) = name.strip_suffix("ohm") {
        if resolve_unit(name).is_some() {
            return format!("{}Ω", prefix);
        }
    }
    name.to_string()
}

pub fn dims_add(a: Dims, b: Dims, factor: i64) -> Dims {
    let mut out = [0i64; 9];
    for i in 0..9 {
        out[i] = a[i] + factor * b[i];
    }
    out
}

pub fn dims_scale(a: Dims, factor: i64) -> Option<Dims> {
    let mut out = [0i64; 9];
    for i in 0..9 {
        out[i] = a[i].checked_mul(factor)?;
    }
    Some(out)
}

pub fn dims_div(a: Dims, degree: i64) -> Dims {
    let mut out = [0i64; 9];
    for i in 0..9 {
        out[i] = a[i] / degree;
    }
    out
}

pub fn dims_to_cbor(dims: Dims) -> CborVal {
    let mut map = Vec::with_capacity(9);
    for i in 0..9 {
        map.push((DIM_NAMES[i].to_string(), CborVal::Int(dims[i])));
    }
    CborVal::Map(map)
}

pub fn dims_from_cbor(val: &CborVal) -> Option<Dims> {
    let map = val.as_map()?;
    let mut d = ZERO_DIM;
    for (k, v) in map {
        if let Some(idx) = DIM_NAMES.iter().position(|&n| n == k.as_str()) {
            d[idx] = v.as_i64().or_else(|| v.as_f64().map(|x| x as i64))?;
        }
    }
    Some(d)
}

/// Ordered opaque custom-unit dimensions (matches Typst dictionary insertion order).
pub type OpaqueDims = Vec<(String, i64)>;

pub fn opaque_add(a: &OpaqueDims, b: &OpaqueDims, factor: i64) -> OpaqueDims {
    let mut out = a.clone();
    for (name, val) in b {
        if let Some(pos) = out.iter().position(|(k, _)| k == name) {
            let exp = out[pos].1 + factor * val;
            if exp == 0 {
                out.remove(pos);
            } else {
                out[pos].1 = exp;
            }
        } else {
            let exp = factor * val;
            if exp != 0 {
                out.push((name.clone(), exp));
            }
        }
    }
    out
}

pub fn opaque_scale(a: &OpaqueDims, factor: i64) -> Option<OpaqueDims> {
    let mut out = Vec::new();
    for (name, val) in a {
        let exp = val.checked_mul(factor)?;
        if exp != 0 {
            out.push((name.clone(), exp));
        }
    }
    Some(out)
}

pub fn opaque_div(a: &OpaqueDims, degree: i64) -> OpaqueDims {
    let mut out = Vec::new();
    for (name, val) in a {
        let exp = val / degree;
        if exp != 0 {
            out.push((name.clone(), exp));
        }
    }
    out
}

/// Equality of opaque dimensions ignores insertion order (just like Typst dict equality).
pub fn opaque_eq(a: &OpaqueDims, b: &OpaqueDims) -> bool {
    if a.len() != b.len() {
        return false;
    }
    a.iter()
        .all(|(k, v)| b.iter().any(|(bk, bv)| bk == k && bv == v))
}

pub fn opaque_to_cbor(opaque: &OpaqueDims) -> CborVal {
    CborVal::Map(
        opaque
            .iter()
            .map(|(k, v)| (k.clone(), CborVal::Int(*v)))
            .collect(),
    )
}

pub fn opaque_from_cbor(val: &CborVal) -> OpaqueDims {
    let mut out = Vec::new();
    if let Some(map) = val.as_map() {
        for (k, v) in map {
            if let Some(n) = v.as_i64().or_else(|| v.as_f64().map(|x| x as i64)) {
                if n != 0 {
                    out.push((k.clone(), n));
                }
            }
        }
    }
    out
}

pub fn dimensions_name(dims: Dims) -> &'static str {
    match dims {
        [1, 0, 0, 0, 0, 0, 0, 0, 0] => "length",
        [0, 1, 0, 0, 0, 0, 0, 0, 0] => "mass",
        [0, 0, 1, 0, 0, 0, 0, 0, 0] => "time",
        [1, 0, -1, 0, 0, 0, 0, 0, 0] => "speed",
        [1, 0, -2, 0, 0, 0, 0, 0, 0] => "acceleration",
        [2, 0, 0, 0, 0, 0, 0, 0, 0] => "area",
        [3, 0, 0, 0, 0, 0, 0, 0, 0] => "volume",
        [-1, 0, 0, 0, 0, 0, 0, 0, 0] => "inverse length",
        [0, 0, -1, 0, 0, 0, 0, 0, 0] => "inverse time",
        [1, 1, -2, 0, 0, 0, 0, 0, 0] => "force",
        [-1, 1, -2, 0, 0, 0, 0, 0, 0] => "pressure",
        [2, 1, -2, 0, 0, 0, 0, 0, 0] => "energy",
        [2, 1, -3, 0, 0, 0, 0, 0, 0] => "power",
        [0, 0, 0, 0, 0, 0, 0, 1, 0] => "information",
        [0, 0, 0, 0, 0, 0, 0, 0, 1] => "logarithmic ratio",
        _ => "incompatible dimensions",
    }
}

// Join unit factors as `num/den`. A denominator with several factors gets
// parentheses, so `m^2 kg/(s^2 K mol)` is not read as `m^2 kg/s^2 * K mol`.
pub fn join_unit_parts(numerator: &[String], denominator: &[String]) -> String {
    let top = if numerator.is_empty() { "1".to_string() } else { numerator.join(" ") };
    if denominator.is_empty() {
        return top;
    }
    let bottom = denominator.join(" ");
    if denominator.len() > 1 {
        format!("{}/({})", top, bottom)
    } else {
        format!("{}/{}", top, bottom)
    }
}

// A stored unit needs a space where one factor ends and the next begins.
pub fn is_unit_factor_end(token: &str) -> bool {
    token.chars().last().map_or(false, |c| {
        c.is_alphanumeric() || c == '_' || c == '"' || c == ')'
    })
}

pub fn is_unit_factor_start(token: &str) -> bool {
    token.chars().next().map_or(false, |c| c.is_alphabetic() || c == '_' || c == '"' || c == '°')
}

// True when writing two unit factors together names their product, as `N` and
// `m` give `Nm`. False for `m` and `s`, because `ms` is a millisecond.
pub fn unit_factors_merge(left: &str, right: &str) -> bool {
    let (Some(a), Some(b), Some(joined)) = (
        resolve_unit(left),
        resolve_unit(right),
        resolve_unit(&format!("{}{}", left, right)),
    ) else {
        return false;
    };
    let scale = a.scale * b.scale;
    joined.dims == dims_add(a.dims, b.dims, 1) && (joined.scale - scale).abs() <= scale.abs() * 1e-12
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
    let mut num = Vec::new();
    let mut den = Vec::new();
    for i in 0..9 {
        let exp = dims[i];
        if exp != 0 {
            let sym = DIM_SYMBOLS[i];
            let mag = exp.abs();
            let part = if mag == 1 {
                sym.to_string()
            } else {
                format!("{}^{}", sym, mag)
            };
            if exp > 0 {
                num.push(part);
            } else {
                den.push(part);
            }
        }
    }
    join_unit_parts(&num, &den)
}

pub fn ambiguous_unit(dims: Dims) -> Option<&'static [&'static str]> {
    match dims {
        [0, 0, -1, 0, 0, 0, 0, 0, 0] => Some(&["Hz", "Bq", "1/s"]),
        [2, 0, -2, 0, 0, 0, 0, 0, 0] => Some(&["Gy", "Sv", "m^2/s^2"]),
        [2, 1, -2, 0, 0, 0, 0, 0, 0] => Some(&["J", "Nm", "kg*m^2/s^2"]),
        [0, 0, 0, 0, 0, 0, 1, 0, 0] => Some(&["cd", "lm"]),
        _ => None,
    }
}

pub fn ambiguous_unit_message(choices: &[&str]) -> String {
    let wrapped: Vec<String> = choices.iter().map(|c| format!("`${}$`", c)).collect();
    let suggestion = if wrapped.len() == 2 {
        wrapped.join(" or ")
    } else {
        format!(
            "{}, or {}",
            wrapped[..wrapped.len() - 1].join(", "),
            wrapped.last().unwrap()
        )
    };
    format!("ambiguous unit; specify `unit:` as {}", suggestion)
}

pub fn unit_kind_name(dims: Dims, opaque: &OpaqueDims) -> String {
    let physical = dimensions_name(dims);
    let physical_str = if physical == "incompatible dimensions" {
        format!("dimensions `{}`", canonical_unit(dims))
    } else {
        format!("{} (`{}`)", physical, canonical_unit(dims))
    };
    if !opaque.is_empty() && dims != ZERO_DIM {
        let names: Vec<&str> = opaque.iter().map(|(k, _)| k.as_str()).collect();
        format!("custom unit `{}` with {}", names.join(" "), physical_str)
    } else if !opaque.is_empty() {
        let names: Vec<&str> = opaque.iter().map(|(k, _)| k.as_str()).collect();
        format!("custom unit `{}`", names.join(" "))
    } else {
        physical_str
    }
}

pub fn canonical_opaque_unit(opaque: &OpaqueDims, dims: Dims) -> String {
    let mut num = Vec::new();
    let mut den = Vec::new();
    for (name, exp) in opaque {
        let mag = exp.abs();
        let part = if mag == 1 {
            name.clone()
        } else {
            format!("{}^{}", name, mag)
        };
        if *exp > 0 {
            num.push(part);
        } else {
            den.push(part);
        }
    }
    if dims != ZERO_DIM {
        let phys = canonical_unit(dims);
        let parts: Vec<&str> = phys.split('/').collect();
        if parts[0] != "1" {
            for p in parts[0].split(' ') {
                num.push(p.to_string());
            }
        }
        if parts.len() > 1 {
            let bottom = parts[1].strip_prefix('(').unwrap_or(parts[1]);
            let bottom = bottom.strip_suffix(')').unwrap_or(bottom);
            for p in bottom.split(' ') {
                den.push(p.to_string());
            }
        }
    }
    join_unit_parts(&num, &den)
}

pub fn auto_length_unit(si_value: f64, current_unit: &str) -> String {
    let is_si_spelling = ENGINEERING_LENGTH_UNITS
        .iter()
        .any(|&(u, _)| u == current_unit)
        || matches!(current_unit, "cm" | "dm" | "dam" | "hm" | "um" | "μm");
    if !is_si_spelling || si_value == 0.0 {
        return current_unit.to_string();
    }
    let mag = si_value.abs();
    if mag >= 1.0 {
        return current_unit.to_string();
    }
    for &(unit, scale) in ENGINEERING_LENGTH_UNITS {
        if mag >= scale && mag < scale * 1000.0 {
            return unit.to_string();
        }
    }
    current_unit.to_string()
}

pub fn power_of_ten_exponent(value: f64) -> Option<i32> {
    for exp in -30..=30 {
        let cand = 10.0f64.powi(exp);
        if (cand - value).abs() <= cand.max(value) * 1e-12 {
            return Some(exp);
        }
    }
    None
}

pub fn scientific_size_expression(size: f64, notation: Option<&str>) -> Option<String> {
    if let Some(n) = notation {
        return Some(n.to_string());
    }
    let exp = power_of_ten_exponent(size)?;
    if exp < 0 {
        Some(format!("10^(-{})", -exp))
    } else {
        Some(format!("10^({})", exp))
    }
}

pub fn typst_float_str(x: f64) -> String {
    let x = if x == 0.0 { 0.0 } else { x };
    let neg = x.is_sign_negative();
    let ax = x.abs();
    let s = format!("{}", ax);
    if neg {
        format!("\u{2212}{}", s)
    } else {
        s
    }
}

pub fn sized_output_unit(
    dims: Dims,
    size: f64,
    opaque: &OpaqueDims,
    notation: Option<&str>,
) -> String {
    if opaque.is_empty() && dims == [1, 0, 0, 0, 0, 0, 0, 0, 0] {
        for &(unit, scale) in ENGINEERING_LENGTH_UNITS {
            if (scale - size).abs() <= scale.abs().max(size.abs()) * 1e-12 {
                return unit.to_string();
            }
        }
    }
    let base_unit = if !opaque.is_empty() {
        canonical_opaque_unit(opaque, dims)
    } else {
        canonical_unit(dims)
    };
    if let Some(expr) = scientific_size_expression(size, notation) {
        format!("{} {}", expr, base_unit)
    } else {
        format!("({}) {}", typst_float_str(size), base_unit)
    }
}

pub fn sized_requested_unit(
    dims: Dims,
    unit: &str,
    unit_scale: f64,
    size: f64,
    opaque: &OpaqueDims,
    notation: Option<&str>,
) -> String {
    let scale = unit_scale * size;
    let familiar = sized_output_unit(dims, scale, opaque, None);
    if !familiar.starts_with('(') && !familiar.contains("10^(") {
        familiar
    } else if size == 1.0 {
        unit.to_string()
    } else if let Some(expr) = scientific_size_expression(size, notation) {
        format!("{} {}", expr, unit)
    } else {
        format!("({}) {}", typst_float_str(size), unit)
    }
}

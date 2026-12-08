use std::borrow::Cow;

use crate::repr_parser::ParseErr;
use crate::units::{
    DIM_LENGTH_1, DIM_TEMPERATURE_1, Dims, ZERO_DIM, auto_length_unit, canonical_opaque_unit,
    canonical_unit, dims_add, dims_div, dims_scale, is_ambiguous_unit, is_math_function,
    is_name_token, is_number_token, is_operator_token, is_quoted_unit, is_rounding_function,
    is_source_function, quoted_unit_name, resolve_unit,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AffineKind {
    Absolute,
    Difference,
}

impl AffineKind {
    pub fn as_str(self) -> &'static str {
        match self {
            AffineKind::Absolute => "absolute",
            AffineKind::Difference => "difference",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Quantity {
    pub si_value: f64,
    pub dims: Dims,
    pub preferred: Option<String>,
    pub affine: Option<(f64, f64)>, // (scale, offset)
    pub affine_kind: Option<AffineKind>,
    pub opaque: Vec<(String, i32)>, // sorted by name
    pub in_d: Option<i32>,
    pub in_s: Option<i32>,
}

impl Quantity {
    pub fn plain(v: f64) -> Self {
        Self {
            si_value: v,
            dims: ZERO_DIM,
            preferred: None,
            affine: None,
            affine_kind: None,
            opaque: Vec::new(),
            in_d: None,
            in_s: None,
        }
    }

    #[inline]
    pub fn is_dimensionless(&self) -> bool {
        self.dims == ZERO_DIM && self.opaque.is_empty()
    }
}

#[derive(Clone, Debug)]
pub struct ScopeVar {
    pub qty: Quantity,
    pub sub_tokens: Vec<String>,
}

pub struct Scope {
    entries: Vec<(String, ScopeVar)>,
    include_consts: bool,
}

impl Scope {
    #[inline]
    pub fn empty() -> Self {
        Self {
            entries: Vec::new(),
            include_consts: true,
        }
    }

    #[inline]
    pub fn empty_no_consts() -> Self {
        Self {
            entries: Vec::new(),
            include_consts: false,
        }
    }

    #[inline]
    pub fn with_capacity(cap: usize) -> Self {
        Self {
            entries: Vec::with_capacity(cap),
            include_consts: true,
        }
    }

    #[inline]
    pub fn insert(&mut self, name: String, var: ScopeVar) {
        self.entries.push((name, var));
    }

    #[inline]
    pub fn has_user_entries(&self) -> bool {
        !self.entries.is_empty()
    }

    #[inline]
    pub fn contains_key(&self, name: &str) -> bool {
        if self.include_consts && (name == "e" || name == "pi") {
            return true;
        }
        self.entries.iter().any(|(k, _)| k == name)
    }

    #[inline]
    pub fn get_qty(&self, name: &str) -> Option<Quantity> {
        if self.include_consts {
            if name == "e" {
                return Some(Quantity {
                    si_value: std::f64::consts::E,
                    dims: ZERO_DIM,
                    preferred: None,
                    affine: None,
                    affine_kind: None,
                    opaque: Vec::new(),
                    in_d: Some(15),
                    in_s: Some(16),
                });
            }
            if name == "pi" {
                return Some(Quantity {
                    si_value: std::f64::consts::PI,
                    dims: ZERO_DIM,
                    preferred: None,
                    affine: None,
                    affine_kind: None,
                    opaque: Vec::new(),
                    in_d: Some(15),
                    in_s: Some(16),
                });
            }
        }
        self.entries
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.qty.clone())
    }

    #[inline]
    pub fn get_in_precision(&self, name: &str) -> Option<(Option<i32>, Option<i32>)> {
        if self.include_consts && (name == "e" || name == "pi") {
            return Some((Some(15), Some(16)));
        }
        self.entries
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| (v.qty.in_d, v.qty.in_s))
    }

    #[inline]
    pub fn get_user_var(&self, name: &str) -> Option<&ScopeVar> {
        self.entries.iter().find(|(k, _)| k == name).map(|(_, v)| v)
    }

    #[inline]
    pub fn include_consts(&self) -> bool {
        self.include_consts
    }
}

#[derive(Clone, Copy, Debug)]
pub enum PrecisionMode {
    Fixed(i32),
    AutoDecimal,
    SignificantFixed(i32),
    SignificantAuto,
}

#[derive(Clone, Debug)]
pub struct EvalOutput {
    pub value: f64,
    pub exact: f64,
    pub si_value: f64,
    pub dims: Dims,
    pub opaque: Vec<(String, i32)>,
    pub affine_kind: Option<AffineKind>,
    pub public_unit: Option<String>,
    pub unit_source: Option<String>,
    pub digits: i32,
    pub input_digits: i32,
    pub input_significant_digits: i32,
    pub significant_digits: Option<i32>,
    pub source: String,
    pub num_tokens: Vec<String>,
    pub unit_tokens: Vec<String>,
    pub sub_tokens: Vec<String>,
    pub res_tokens: Vec<String>,
}

/// Exact match to Typst `calc.round(x, digits: d)`.
pub fn typst_round(x: f64, digits: i32) -> f64 {
    if !x.is_finite() {
        return x;
    }
    let res = if digits >= 0 {
        let factor = 10.0_f64.powi(digits);
        if !factor.is_finite() {
            x
        } else {
            (x * factor).round() / factor
        }
    } else {
        let factor = 10.0_f64.powi(-digits);
        if !factor.is_finite() {
            0.0
        } else {
            (x / factor).round() * factor
        }
    };
    if res == 0.0 { 0.0 } else { res }
}

const POW10_F: [f64; 7] = [1.0, 10.0, 100.0, 1_000.0, 10_000.0, 100_000.0, 1_000_000.0];

fn format_scaled_u64(neg: bool, mut scaled: u64, d: usize) -> String {
    if scaled == 0 {
        return "0".to_string();
    }
    let mut digits = [0u8; 24];
    let mut len = 0usize;
    while scaled > 0 {
        digits[len] = b'0' + (scaled % 10) as u8;
        scaled /= 10;
        len += 1;
    }
    let mut out = String::with_capacity(len + 6);
    if neg {
        out.push('−');
    }
    if d == 0 {
        for i in (0..len).rev() {
            out.push(digits[i] as char);
        }
    } else if len <= d {
        out.push_str("0.");
        for _ in 0..(d - len) {
            out.push('0');
        }
        let mut lo = 0;
        while lo < len && digits[lo] == b'0' {
            lo += 1;
        }
        for i in (lo..len).rev() {
            out.push(digits[i] as char);
        }
    } else {
        for i in (d..len).rev() {
            out.push(digits[i] as char);
        }
        let mut lo = 0;
        while lo < d && digits[lo] == b'0' {
            lo += 1;
        }
        if lo < d {
            out.push('.');
            for i in (lo..d).rev() {
                out.push(digits[i] as char);
            }
        }
    }
    out
}

/// Exact match to Typst `str(float)` (shortest round-trip, `-0.0` -> `"0"`, `−` Unicode minus).
pub fn typst_float_str(x: f64) -> String {
    if x == 0.0 {
        return "0".to_string();
    }
    if x.is_finite() {
        let neg = x < 0.0;
        let a = x.abs();
        if a < 1e9 {
            let mut d = 0usize;
            while d <= 6 {
                let scale = POW10_F[d];
                let scaled_f = (a * scale).round();
                if scaled_f <= 9_007_199_254_740_991.0 {
                    let scaled = scaled_f as u64;
                    if (scaled as f64) / scale == a {
                        return format_scaled_u64(neg, scaled, d);
                    }
                }
                d += 1;
            }
        }
    }
    let s = format!("{x}");
    if let Some(rest) = s.strip_prefix('-') {
        let mut out = String::with_capacity(rest.len() + 3);
        out.push('−');
        out.push_str(rest);
        out
    } else {
        s
    }
}

fn opaque_add(a: &[(String, i32)], b: &[(String, i32)], factor: i32) -> Vec<(String, i32)> {
    if b.is_empty() {
        return a.to_vec();
    }
    let mut out: Vec<(String, i32)> = a.to_vec();
    for (k, v) in b {
        if let Some(pos) = out.iter().position(|(ek, _)| ek == k) {
            let nv = out[pos].1 + factor * v;
            if nv == 0 {
                out.remove(pos);
            } else {
                out[pos].1 = nv;
            }
        } else {
            let nv = factor * v;
            if nv != 0 {
                out.push((k.clone(), nv));
            }
        }
    }
    out.sort_by(|x, y| x.0.cmp(&y.0));
    out
}

fn opaque_scale(a: &[(String, i32)], factor: i32) -> Vec<(String, i32)> {
    if a.is_empty() || factor == 0 {
        return Vec::new();
    }
    a.iter().map(|(k, v)| (k.clone(), v * factor)).collect()
}

fn opaque_div(a: &[(String, i32)], degree: i32) -> Option<Vec<(String, i32)>> {
    if degree == 0 {
        return None;
    }
    let mut out = Vec::with_capacity(a.len());
    for (k, v) in a {
        if v % degree != 0 {
            return None;
        }
        out.push((k.clone(), v / degree));
    }
    Some(out)
}

fn multiplication_atom(tok: &str) -> bool {
    if is_operator_token(tok) {
        return false;
    }
    is_number_token(tok) || is_quoted_unit(tok) || is_name_token(tok)
}

const POW10_15: [f64; 16] = [
    1.0, 10.0, 100.0, 1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9, 1e10, 1e11, 1e12, 1e13, 1e14, 1e15,
];

/// Fast exact IEEE-754 decimal parser for common numbers (<= 15 digits, optional `.`, no exponent).
/// Falls back to `str::parse::<f64>()` for scientific notation or >15 digits.
#[inline]
pub fn parse_f64_fast(s: &str) -> Option<f64> {
    let b = s.as_bytes();
    if b.is_empty() {
        return None;
    }
    let mut mantissa: u64 = 0;
    let mut digits = 0usize;
    let mut frac = 0usize;
    let mut seen_dot = false;
    let mut i = 0usize;
    while i < b.len() {
        let c = b[i];
        if c.is_ascii_digit() {
            let d = (c - b'0') as u64;
            if digits < 15 {
                if mantissa != 0 || d != 0 {
                    mantissa = mantissa * 10 + d;
                    digits += 1;
                }
                if seen_dot {
                    frac += 1;
                }
            } else {
                return s.parse::<f64>().ok();
            }
        } else if c == b'.' && !seen_dot {
            seen_dot = true;
        } else {
            return s.parse::<f64>().ok();
        }
        i += 1;
    }
    if frac > 15 {
        return s.parse::<f64>().ok();
    }
    if frac == 0 {
        Some(mantissa as f64)
    } else {
        Some((mantissa as f64) / POW10_15[frac])
    }
}

pub fn add_implicit_multiplication(tokens: &[String]) -> Cow<'_, [String]> {
    let mut needs_insert = false;
    let mut prev: Option<&str> = None;
    let mut prev_can_end = false;
    for tok in tokens {
        let atom = multiplication_atom(tok);
        if prev_can_end
            && (atom || tok == "(")
            && !(tok == "(" && prev.is_some_and(is_source_function))
        {
            needs_insert = true;
            break;
        }
        prev = Some(tok.as_str());
        prev_can_end = atom || tok == ")";
    }
    if !needs_insert {
        return Cow::Borrowed(tokens);
    }
    let mut out = Vec::with_capacity(tokens.len() + 4);
    prev = None;
    prev_can_end = false;
    for tok in tokens {
        let atom = multiplication_atom(tok);
        if prev_can_end
            && (atom || tok == "(")
            && !(tok == "(" && prev.is_some_and(is_source_function))
        {
            out.push("*".to_string());
        }
        out.push(tok.clone());
        prev = Some(tok.as_str());
        prev_can_end = atom || tok == ")";
    }
    Cow::Owned(out)
}

pub fn apply_op(op: &str, left: &Quantity, right: &Quantity) -> Result<Quantity, ParseErr> {
    match op {
        "+" | "-" => {
            if left.dims != right.dims || left.opaque != right.opaque {
                return Err(ParseErr::Fallback);
            }
            let mut lk = left.affine_kind;
            let mut rk = right.affine_kind;
            if op == "-" && left.dims == DIM_TEMPERATURE_1 && left.opaque.is_empty() {
                if lk.is_none() {
                    lk = Some(AffineKind::Absolute);
                }
                if rk.is_none() {
                    rk = Some(AffineKind::Absolute);
                }
            }
            let res_kind = match (lk, rk) {
                (Some(AffineKind::Absolute), Some(AffineKind::Absolute)) => {
                    if op == "+" {
                        return Err(ParseErr::Fallback);
                    }
                    Some(AffineKind::Difference)
                }
                (Some(AffineKind::Absolute), Some(AffineKind::Difference)) => {
                    Some(AffineKind::Absolute)
                }
                (Some(AffineKind::Difference), Some(AffineKind::Absolute)) => {
                    if op == "-" {
                        return Err(ParseErr::Fallback);
                    }
                    Some(AffineKind::Absolute)
                }
                (Some(AffineKind::Difference), _) | (_, Some(AffineKind::Difference)) => {
                    Some(AffineKind::Difference)
                }
                (Some(AffineKind::Absolute), _) | (_, Some(AffineKind::Absolute)) => {
                    Some(AffineKind::Absolute)
                }
                (None, None) => None,
            };
            let v = if op == "+" {
                left.si_value + right.si_value
            } else {
                left.si_value - right.si_value
            };
            if !v.is_finite() {
                return Err(ParseErr::Fallback);
            }
            Ok(Quantity {
                si_value: v,
                dims: left.dims,
                preferred: left.preferred.clone().or_else(|| right.preferred.clone()),
                affine: None,
                affine_kind: res_kind,
                opaque: left.opaque.clone(),
                in_d: None,
                in_s: None,
            })
        }
        "*" | "×" => {
            let l_dimless = left.is_dimensionless();
            let r_dimless = right.is_dimensionless();
            if let Some((sc, off)) = right.affine {
                if l_dimless && left.preferred.is_none() {
                    let v = left.si_value * sc + off;
                    if !v.is_finite() {
                        return Err(ParseErr::Fallback);
                    }
                    return Ok(Quantity {
                        si_value: v,
                        dims: right.dims,
                        preferred: right.preferred.clone(),
                        affine: None,
                        affine_kind: Some(AffineKind::Absolute),
                        opaque: Vec::new(),
                        in_d: None,
                        in_s: None,
                    });
                }
                return Err(ParseErr::Fallback);
            }
            if let Some((sc, off)) = left.affine {
                if r_dimless && right.preferred.is_none() {
                    let v = right.si_value * sc + off;
                    if !v.is_finite() {
                        return Err(ParseErr::Fallback);
                    }
                    return Ok(Quantity {
                        si_value: v,
                        dims: left.dims,
                        preferred: left.preferred.clone(),
                        affine: None,
                        affine_kind: Some(AffineKind::Absolute),
                        opaque: Vec::new(),
                        in_d: None,
                        in_s: None,
                    });
                }
                return Err(ParseErr::Fallback);
            }
            let v = left.si_value * right.si_value;
            if !v.is_finite() {
                return Err(ParseErr::Fallback);
            }
            let dims = dims_add(left.dims, right.dims, 1).ok_or(ParseErr::Fallback)?;
            let opaque = opaque_add(&left.opaque, &right.opaque, 1);
            let preferred = if r_dimless && right.preferred.is_none() {
                left.preferred.clone()
            } else if l_dimless && left.preferred.is_none() {
                right.preferred.clone()
            } else {
                None
            };
            let affine_kind = if left.affine_kind.is_some() && r_dimless {
                left.affine_kind
            } else if right.affine_kind.is_some() && l_dimless {
                right.affine_kind
            } else {
                None
            };
            Ok(Quantity {
                si_value: v,
                dims,
                preferred,
                affine: None,
                affine_kind,
                opaque,
                in_d: None,
                in_s: None,
            })
        }
        "/" => {
            if left.affine.is_some() || right.affine.is_some() || right.si_value == 0.0 {
                return Err(ParseErr::Fallback);
            }
            let v = left.si_value / right.si_value;
            if !v.is_finite() {
                return Err(ParseErr::Fallback);
            }
            let dims = dims_add(left.dims, right.dims, -1).ok_or(ParseErr::Fallback)?;
            let opaque = opaque_add(&left.opaque, &right.opaque, -1);
            let r_plain = right.is_dimensionless() && right.preferred.is_none();
            Ok(Quantity {
                si_value: v,
                dims,
                preferred: if r_plain { left.preferred.clone() } else { None },
                affine: None,
                affine_kind: if r_plain { left.affine_kind } else { None },
                opaque,
                in_d: None,
                in_s: None,
            })
        }
        "^" => {
            if left.affine.is_some() || !right.is_dimensionless() {
                return Err(ParseErr::Fallback);
            }
            let exp = right.si_value;
            let is_int_exp = exp == exp.round() && exp.abs() < 1e6;
            if !left.is_dimensionless() && !is_int_exp {
                return Err(ParseErr::Fallback);
            }
            if left.si_value < 0.0 && !is_int_exp {
                return Err(ParseErr::Fallback);
            }
            if left.si_value == 0.0 && exp <= 0.0 {
                return Err(ParseErr::Fallback);
            }
            let v = left.si_value.powf(exp);
            if !v.is_finite() {
                return Err(ParseErr::Fallback);
            }
            let dims = if left.dims == ZERO_DIM {
                ZERO_DIM
            } else {
                dims_scale(left.dims, exp.round() as i32).ok_or(ParseErr::Fallback)?
            };
            let opaque = if left.opaque.is_empty() {
                Vec::new()
            } else {
                opaque_scale(&left.opaque, exp.round() as i32)
            };
            let preferred = if left.is_dimensionless() && left.preferred.is_none() {
                None
            } else if exp == 1.0 {
                left.preferred.clone()
            } else {
                None
            };
            Ok(Quantity {
                si_value: v,
                dims,
                preferred,
                affine: None,
                affine_kind: if exp == 1.0 { left.affine_kind } else { None },
                opaque,
                in_d: None,
                in_s: None,
            })
        }
        _ => Err(ParseErr::Fallback),
    }
}

fn special_angle_value(name: &str, angle: f64) -> Result<Option<f64>, ParseErr> {
    let reduced = ((angle * 180.0 / std::f64::consts::PI) % 360.0 + 360.0) % 360.0;
    let step = (reduced / 15.0).round();
    if (step * 15.0 - reduced).abs() > 1e-9 {
        return Ok(None);
    }
    let idx = ((step as i64).rem_euclid(24)) as usize;
    let s2 = 2.0_f64.sqrt();
    let s3 = 3.0_f64.sqrt();
    let s6 = 6.0_f64.sqrt();
    let sines: [f64; 24] = [
        0.0,
        (s6 - s2) / 4.0,
        0.5,
        s2 / 2.0,
        s3 / 2.0,
        (s6 + s2) / 4.0,
        1.0,
        (s6 + s2) / 4.0,
        s3 / 2.0,
        s2 / 2.0,
        0.5,
        (s6 - s2) / 4.0,
        0.0,
        -(s6 - s2) / 4.0,
        -0.5,
        -s2 / 2.0,
        -s3 / 2.0,
        -(s6 + s2) / 4.0,
        -1.0,
        -(s6 + s2) / 4.0,
        -s3 / 2.0,
        -s2 / 2.0,
        -0.5,
        -(s6 - s2) / 4.0,
    ];
    match name {
        "sin" => Ok(Some(sines[idx])),
        "cos" => Ok(Some(sines[(6 + 24 - idx) % 24])),
        "tan" => {
            if idx == 6 || idx == 18 {
                return Err(ParseErr::Fallback);
            }
            let tans: [f64; 24] = [
                0.0,
                2.0 - s3,
                s3 / 3.0,
                1.0,
                s3,
                2.0 + s3,
                0.0,
                -(2.0 + s3),
                -s3,
                -1.0,
                -s3 / 3.0,
                -(2.0 - s3),
                0.0,
                2.0 - s3,
                s3 / 3.0,
                1.0,
                s3,
                2.0 + s3,
                0.0,
                -(2.0 + s3),
                -s3,
                -1.0,
                -s3 / 3.0,
                -(2.0 - s3),
            ];
            Ok(Some(tans[idx]))
        }
        _ => Err(ParseErr::Fallback),
    }
}

fn apply_root(index: &Quantity, radicand: &Quantity) -> Result<Quantity, ParseErr> {
    if !index.is_dimensionless() || index.preferred.is_some() {
        return Err(ParseErr::Fallback);
    }
    let degree = index.si_value;
    if degree == 0.0 || degree != degree.round() || degree.abs() > 1e6 {
        return Err(ParseErr::Fallback);
    }
    let deg_i = degree.round() as i32;
    if radicand.si_value < 0.0 && deg_i.abs() % 2 == 0 {
        return Err(ParseErr::Fallback);
    }
    if radicand.si_value == 0.0 && deg_i < 0 {
        return Err(ParseErr::Fallback);
    }
    let dims = dims_div(radicand.dims, deg_i).ok_or(ParseErr::Fallback)?;
    let opaque = opaque_div(&radicand.opaque, deg_i).ok_or(ParseErr::Fallback)?;
    let mag = radicand.si_value.abs().powf(1.0 / degree);
    if !mag.is_finite() {
        return Err(ParseErr::Fallback);
    }
    Ok(Quantity {
        si_value: if radicand.si_value < 0.0 { -mag } else { mag },
        dims,
        preferred: None,
        affine: None,
        affine_kind: None,
        opaque,
        in_d: None,
        in_s: None,
    })
}

fn apply_function(
    name: &str,
    arg: &Quantity,
    strict_units: bool,
) -> Result<Quantity, ParseErr> {
    if name == "sqrt" {
        return apply_root(&Quantity::plain(2.0), arg);
    }
    if name == "abs" {
        return Ok(Quantity {
            si_value: arg.si_value.abs(),
            dims: arg.dims,
            preferred: arg.preferred.clone(),
            affine: None,
            affine_kind: arg.affine_kind,
            opaque: arg.opaque.clone(),
            in_d: None,
            in_s: None,
        });
    }
    if name == "ln" {
        if !arg.is_dimensionless() || arg.si_value <= 0.0 {
            return Err(ParseErr::Fallback);
        }
        let v = arg.si_value.ln();
        if !v.is_finite() {
            return Err(ParseErr::Fallback);
        }
        return Ok(Quantity::plain(v));
    }
    if is_rounding_function(name) {
        let (scale, offset) = if let Some(ref pref) = arg.preferred {
            if arg.opaque.is_empty() {
                let p = resolve_preferred_unit(pref, strict_units)?;
                let off = if arg.affine_kind == Some(AffineKind::Difference) {
                    0.0
                } else {
                    p.1
                };
                (p.0, off)
            } else {
                (1.0, 0.0)
            }
        } else {
            (1.0, 0.0)
        };
        let val = (arg.si_value - offset) / scale;
        let rounded = if val.abs() >= 9007199254740992.0 {
            val
        } else {
            match name {
                "floor" => val.floor(),
                "ceil" => val.ceil(),
                "round" => val.round(),
                _ => return Err(ParseErr::Fallback),
            }
        };
        let si = rounded * scale + offset;
        if !si.is_finite() {
            return Err(ParseErr::Fallback);
        }
        return Ok(Quantity {
            si_value: si,
            dims: arg.dims,
            preferred: arg.preferred.clone(),
            affine: None,
            affine_kind: arg.affine_kind,
            opaque: arg.opaque.clone(),
            in_d: None,
            in_s: None,
        });
    }
    let canon = match name {
        "arcsin" => "asin",
        "arccos" => "acos",
        "arctan" => "atan",
        _ => name,
    };
    if !arg.is_dimensionless() {
        return Err(ParseErr::Fallback);
    }
    match canon {
        "asin" | "acos" | "atan" => {
            if (canon == "asin" || canon == "acos") && arg.si_value.abs() > 1.0 {
                return Err(ParseErr::Fallback);
            }
            let rad = match canon {
                "asin" => arg.si_value.asin(),
                "acos" => arg.si_value.acos(),
                _ => arg.si_value.atan(),
            };
            if !rad.is_finite() {
                return Err(ParseErr::Fallback);
            }
            Ok(Quantity {
                si_value: rad,
                dims: ZERO_DIM,
                preferred: Some("degree".to_string()),
                affine: None,
                affine_kind: None,
                opaque: Vec::new(),
                in_d: None,
                in_s: None,
            })
        }
        "sin" | "cos" | "tan" => {
            let angle = if arg.preferred.is_none() {
                arg.si_value * std::f64::consts::PI / 180.0
            } else {
                arg.si_value
            };
            let v = if let Some(sp) = special_angle_value(canon, angle)? {
                sp
            } else {
                match canon {
                    "sin" => angle.sin(),
                    "cos" => angle.cos(),
                    _ => angle.tan(),
                }
            };
            if !v.is_finite() {
                return Err(ParseErr::Fallback);
            }
            Ok(Quantity::plain(v))
        }
        _ => Err(ParseErr::Fallback),
    }
}

fn apply_two_arg(name: &str, a: &Quantity, b: &Quantity) -> Result<Quantity, ParseErr> {
    match name {
        "root" => apply_root(a, b),
        "log" => {
            if !a.is_dimensionless()
                || a.si_value <= 0.0
                || !b.is_dimensionless()
                || b.si_value <= 0.0
                || b.si_value == 1.0
            {
                return Err(ParseErr::Fallback);
            }
            let v = a.si_value.ln() / b.si_value.ln();
            if !v.is_finite() {
                return Err(ParseErr::Fallback);
            }
            Ok(Quantity::plain(v))
        }
        "atan2" => {
            if a.dims != b.dims || a.opaque != b.opaque || (a.si_value == 0.0 && b.si_value == 0.0)
            {
                return Err(ParseErr::Fallback);
            }
            // Note: Typst `calc.atan2(x, y)` has reversed arg order from Rust `y.atan2(x)`.
            // math-once calls `calc.atan2(x.si-value, y.si-value)` which computes atan2(y, x).
            let rad = a.si_value.atan2(b.si_value);
            if !rad.is_finite() {
                return Err(ParseErr::Fallback);
            }
            Ok(Quantity {
                si_value: rad,
                dims: ZERO_DIM,
                preferred: Some("degree".to_string()),
                affine: None,
                affine_kind: None,
                opaque: Vec::new(),
                in_d: None,
                in_s: None,
            })
        }
        _ => Err(ParseErr::Fallback),
    }
}

#[derive(Clone)]
enum OpItem {
    LParen,
    Op(&'static str),
    Fn(String, usize),
}

fn op_prec(op: &str) -> u8 {
    match op {
        "+" | "-" => 1,
        "*" | "×" | "/" => 2,
        "^" => 3,
        _ => 0,
    }
}

fn stack_prec(op: &str) -> u8 {
    match op {
        "+" | "-" => 1,
        "*" | "×" | "/" => 2,
        "u+" | "u-" => 3,
        "^" => 4,
        _ => 0,
    }
}

pub fn parse_tokens(
    tokens: &[String],
    scope: &Scope,
    custom_units: bool,
    override_opaque: bool,
    strict_units: bool,
) -> Result<Quantity, ParseErr> {
    if tokens.is_empty() {
        return Err(ParseErr::Fallback);
    }
    let mut values: Vec<Quantity> = Vec::with_capacity(8);
    let mut ops: Vec<OpItem> = Vec::with_capacity(8);
    let mut pos = 0;
    let mut expect_operand = true;
    let count = tokens.len();

    let apply_top = |op: &str, values: &mut Vec<Quantity>| -> Result<(), ParseErr> {
        if op == "u-" {
            let mut operand = values.pop().ok_or(ParseErr::Fallback)?;
            operand.si_value = -operand.si_value;
            operand.affine = None;
            values.push(operand);
            Ok(())
        } else if op == "u+" {
            Ok(())
        } else {
            let right = values.pop().ok_or(ParseErr::Fallback)?;
            let left = values.pop().ok_or(ParseErr::Fallback)?;
            let combined = apply_op(op, &left, &right)?;
            values.push(combined);
            Ok(())
        }
    };

    while pos < count {
        let token = &tokens[pos];
        if expect_operand {
            if is_number_token(token) {
                let val = parse_f64_fast(token).ok_or(ParseErr::Fallback)?;
                if !val.is_finite() {
                    return Err(ParseErr::Fallback);
                }
                values.push(Quantity::plain(val));
                pos += 1;
                expect_operand = false;
            } else if is_math_function(token) {
                if pos + 1 >= count || tokens[pos + 1] != "(" {
                    return Err(ParseErr::Fallback);
                }
                ops.push(OpItem::Fn(token.clone(), 0));
                pos += 2;
            } else if token == "(" {
                ops.push(OpItem::LParen);
                pos += 1;
            } else if token == "+" {
                ops.push(OpItem::Op("u+"));
                pos += 1;
            } else if token == "-" {
                ops.push(OpItem::Op("u-"));
                pos += 1;
            } else {
                let quoted = is_quoted_unit(token);
                if !quoted && !is_name_token(token) {
                    return Err(ParseErr::Fallback);
                }
                let raw_name = if quoted { quoted_unit_name(token) } else { token.as_str() };
                let unit_name = if quoted && raw_name == "Omega" { "Ω" } else { raw_name };
                let atom = if quoted && resolve_unit(unit_name).is_none() && scope.contains_key(unit_name) {
                    scope.get_qty(unit_name).unwrap()
                } else if !quoted && scope.contains_key(token.as_str()) {
                    scope.get_qty(token.as_str()).unwrap()
                } else if let Some(u) = resolve_unit(unit_name) {
                    let affine = if u.offset == 0.0 {
                        None
                    } else {
                        Some((u.scale, u.offset))
                    };
                    Quantity {
                        si_value: u.scale + u.offset,
                        dims: u.dims,
                        preferred: Some(unit_name.to_string()),
                        affine,
                        affine_kind: None,
                        opaque: Vec::new(),
                        in_d: None,
                        in_s: None,
                    }
                } else if quoted && custom_units && !strict_units {
                    Quantity {
                        si_value: 1.0,
                        dims: ZERO_DIM,
                        preferred: Some(token.clone()),
                        affine: None,
                        affine_kind: None,
                        opaque: Vec::new(),
                        in_d: None,
                        in_s: None,
                    }
                } else if quoted && override_opaque {
                    Quantity::plain(1.0)
                } else if quoted && !strict_units {
                    Quantity {
                        si_value: 1.0,
                        dims: ZERO_DIM,
                        preferred: Some(unit_name.to_string()),
                        affine: None,
                        affine_kind: None,
                        opaque: vec![(unit_name.to_string(), 1)],
                        in_d: None,
                        in_s: None,
                    }
                } else {
                    return Err(ParseErr::Fallback);
                };
                values.push(atom);
                pos += 1;
                expect_operand = false;
            }
        } else if let Some(static_op) = match token.as_str() {
            "+" => Some("+"),
            "-" => Some("-"),
            "*" => Some("*"),
            "×" => Some("×"),
            "/" => Some("/"),
            "^" => Some("^"),
            _ => None,
        } {
            let prec = op_prec(static_op);
            let is_pow = static_op == "^";
            while let Some(OpItem::Op(top)) = ops.last().cloned() {
                let tp = stack_prec(top);
                if tp < prec || (is_pow && tp == prec) {
                    break;
                }
                ops.pop();
                apply_top(top, &mut values)?;
            }
            ops.push(OpItem::Op(static_op));
            pos += 1;
            expect_operand = true;
        } else if token == "," || token == ")" {
            while let Some(OpItem::Op(top)) = ops.last().cloned() {
                ops.pop();
                apply_top(top, &mut values)?;
            }
            let frame = ops.pop().ok_or(ParseErr::Fallback)?;
            match frame {
                OpItem::LParen => {
                    if token == "," {
                        return Err(ParseErr::Fallback);
                    }
                    pos += 1;
                }
                OpItem::Fn(fname, argc) => {
                    let is_two_arg = matches!(fname.as_str(), "root" | "log" | "atan2");
                    if token == "," {
                        if is_two_arg && argc == 0 {
                            ops.push(OpItem::Fn(fname, 1));
                            pos += 1;
                            expect_operand = true;
                        } else {
                            return Err(ParseErr::Fallback);
                        }
                    } else {
                        if is_two_arg && argc == 0 {
                            return Err(ParseErr::Fallback);
                        }
                        let computed = if argc == 1 {
                            let second = values.pop().ok_or(ParseErr::Fallback)?;
                            let first = values.pop().ok_or(ParseErr::Fallback)?;
                            apply_two_arg(&fname, &first, &second)?
                        } else {
                            let first = values.pop().ok_or(ParseErr::Fallback)?;
                            apply_function(&fname, &first, strict_units)?
                        };
                        values.push(computed);
                        pos += 1;
                    }
                }
                OpItem::Op(_) => return Err(ParseErr::Fallback),
            }
        } else {
            return Err(ParseErr::Fallback);
        }
    }
    if expect_operand {
        return Err(ParseErr::Fallback);
    }
    while let Some(item) = ops.pop() {
        match item {
            OpItem::Op(top) => apply_top(top, &mut values)?,
            _ => return Err(ParseErr::Fallback),
        }
    }
    if values.len() != 1 {
        return Err(ParseErr::Fallback);
    }
    Ok(values.pop().unwrap())
}

pub fn parse_output_unit(tokens: &[String], strict_units: bool) -> Result<Quantity, ParseErr> {
    if tokens.len() == 1 {
        let tok = &tokens[0];
        let quoted = is_quoted_unit(tok);
        if quoted || is_name_token(tok) {
            let raw = if quoted { quoted_unit_name(tok) } else { tok.as_str() };
            let uname = if quoted && raw == "Omega" { "Ω" } else { raw };
            if let Some(u) = resolve_unit(uname) {
                return Ok(Quantity {
                    si_value: u.scale + u.offset,
                    dims: u.dims,
                    preferred: Some(uname.to_string()),
                    affine: if u.offset == 0.0 {
                        None
                    } else {
                        Some((u.scale, u.offset))
                    },
                    affine_kind: None,
                    opaque: Vec::new(),
                    in_d: None,
                    in_s: None,
                });
            } else if quoted && !strict_units {
                return Ok(Quantity {
                    si_value: 1.0,
                    dims: ZERO_DIM,
                    preferred: Some(tok.clone()),
                    affine: None,
                    affine_kind: None,
                    opaque: Vec::new(),
                    in_d: None,
                    in_s: None,
                });
            }
        }
    }
    let empty = Scope::empty_no_consts();
    let expanded = add_implicit_multiplication(tokens);
    parse_tokens(&expanded, &empty, true, false, strict_units)
}

pub fn resolve_preferred_unit(output_unit: &str, strict_units: bool) -> Result<(f64, f64), ParseErr> {
    match output_unit {
        "m/s" | "m/s^2" | "m^2" | "m^3" | "kg/m^3" | "N*m" | "J/s" => return Ok((1.0, 0.0)),
        "km/h" => return Ok((1000.0 / 3600.0, 0.0)),
        _ => {}
    }
    if let Some(u) = resolve_unit(output_unit) {
        return Ok((u.scale, u.offset));
    }
    let toks = crate::repr_parser::tokenize_source(output_unit)?;
    let q = parse_output_unit(&toks, strict_units)?;
    if let Some((sc, off)) = q.affine {
        Ok((sc, off))
    } else {
        Ok((q.si_value, 0.0))
    }
}

fn input_decimal_places(tok: &str) -> i32 {
    let lower = tok.to_ascii_lowercase();
    let mut parts = lower.split('e');
    let mantissa = parts.next().unwrap_or("");
    let exp: i32 = parts.next().and_then(|e| e.parse().ok()).unwrap_or(0);
    let frac = mantissa
        .find('.')
        .map(|pos| (mantissa.len() - pos - 1) as i32)
        .unwrap_or(0);
    (frac - exp).max(0)
}

fn input_significant_digits(tok: &str) -> i32 {
    if !tok.contains('e') && !tok.contains('E') && !tok.starts_with('0') && !tok.starts_with('.') {
        return if tok.contains('.') {
            (tok.len() - 1) as i32
        } else {
            tok.len() as i32
        };
    }
    let lower = tok.to_ascii_lowercase();
    let mantissa = lower.split('e').next().unwrap_or("").replace('.', "");
    let trimmed = mantissa.trim_start_matches('0');
    (trimmed.len() as i32).max(1)
}

fn precision_is_unit_token(tok: &str, scope: &Scope) -> bool {
    if is_quoted_unit(tok) {
        let name = quoted_unit_name(tok);
        let uname = if name == "Omega" { "Ω" } else { name };
        return resolve_unit(uname).is_some() || !scope.contains_key(name);
    }
    if !is_name_token(tok) || is_source_function(tok) || scope.contains_key(tok) {
        return false;
    }
    resolve_unit(tok).is_some()
}

fn is_unary_preceding(tok: &str) -> bool {
    matches!(tok, "(" | "," | "+" | "-" | "*" | "×" | "/" | "^")
}

fn is_mul_op(tok: &str) -> bool {
    matches!(tok, "*" | "×" | "/")
}

fn precision_exact_factor(
    tokens: &[String],
    index: usize,
    scope: &Scope,
) -> bool {
    let len = tokens.len();
    let mut after = index + 1;
    if after < len && precision_is_unit_token(&tokens[after], scope) {
        return false;
    }
    let mut before: isize = (index as isize) - 1;
    while before >= 0 {
        let tok = &tokens[before as usize];
        if (tok == "+" || tok == "-")
            && (before == 0 || is_unary_preceding(&tokens[(before - 1) as usize]))
        {
            before -= 1;
        } else if tok == "(" && after < len && tokens[after] == ")" {
            if before > 0 && is_name_token(&tokens[(before - 1) as usize]) {
                return false;
            }
            before -= 1;
            after += 1;
        } else {
            break;
        }
    }
    if after < len && precision_is_unit_token(&tokens[after], scope) {
        return false;
    }
    if after + 1 < len && is_mul_op(&tokens[after]) {
        let mut operand = after + 1;
        while operand < len && tokens[operand] == "(" {
            operand += 1;
        }
        if operand < len && precision_is_unit_token(&tokens[operand], scope) {
            return false;
        }
    }
    if before >= 1 && is_mul_op(&tokens[before as usize]) {
        let mut unit_idx = before - 1;
        while unit_idx >= 0 && tokens[unit_idx as usize] == ")" {
            unit_idx -= 1;
        }
        let mut probe = unit_idx;
        while probe >= 0 {
            let pt = &tokens[probe as usize];
            if is_number_token(pt) || pt == "(" || pt == "+" || pt == "-" {
                probe -= 1;
            } else {
                break;
            }
        }
        if probe >= 1 && probe < unit_idx && tokens[probe as usize] == "^" {
            unit_idx = probe - 1;
            while unit_idx >= 0 && tokens[unit_idx as usize] == ")" {
                unit_idx -= 1;
            }
        }
        if unit_idx >= 0 && precision_is_unit_token(&tokens[unit_idx as usize], scope) {
            let mut prev = unit_idx - 1;
            while prev >= 0 && tokens[prev as usize] == "(" {
                prev -= 1;
            }
            let owned = prev >= 0
                && (is_number_token(&tokens[prev as usize])
                    || tokens[prev as usize] == ")"
                    || (is_name_token(&tokens[prev as usize])
                        && !precision_is_unit_token(&tokens[prev as usize], scope)));
            if !owned {
                return false;
            }
        }
    }
    if before >= 0 && is_mul_op(&tokens[before as usize]) {
        return true;
    }
    if after >= len {
        return false;
    }
    let next = &tokens[after];
    is_mul_op(next)
        || next == "("
        || (is_name_token(next) && !precision_is_unit_token(next, scope))
}

pub fn calculate_input_precision(
    tokens: &[String],
    scope: &Scope,
) -> (i32, i32) {
    let mut min_places: Option<i32> = None;
    let mut min_sig: Option<i32> = None;
    let mut exponent_end: isize = -1;
    let mut index = 0;
    let count = tokens.len();
    while index < count {
        let tok = &tokens[index];
        if tok == "^" && (index as isize) >= exponent_end {
            let mut next = index + 1;
            while next < count && (tokens[next] == "+" || tokens[next] == "-") {
                next += 1;
            }
            if next + 1 < count
                && tokens[next + 1] == "("
                && tokens[next].chars().next().is_some_and(|c| c.is_alphabetic())
            {
                next += 1;
            }
            if next < count && tokens[next] == "(" {
                let mut depth = 0i32;
                while next < count {
                    if tokens[next] == "(" {
                        depth += 1;
                    } else if tokens[next] == ")" {
                        depth -= 1;
                        if depth == 0 {
                            break;
                        }
                    }
                    next += 1;
                }
            }
            exponent_end = (next + 1) as isize;
            index += 1;
            continue;
        }
        if is_number_token(tok) {
            if (index as isize) < exponent_end {
                index += 1;
                continue;
            }
            let has_dot = tok.contains('.');
            let has_exp = tok.contains('e') || tok.contains('E');
            if !has_dot && !has_exp && precision_exact_factor(tokens, index, scope) {
                index += 1;
                continue;
            }
            let p = if !has_exp {
                if !has_dot {
                    0
                } else {
                    (tok.len() - tok.find('.').unwrap() - 1) as i32
                }
            } else {
                input_decimal_places(tok)
            };
            let s = input_significant_digits(tok);
            min_places = Some(min_places.map_or(p, |m| m.min(p)));
            min_sig = Some(min_sig.map_or(s, |m| m.min(s)));
        } else if let Some((in_d, in_s)) = scope.get_in_precision(tok.as_str()) {
            if let Some(p) = in_d {
                min_places = Some(min_places.map_or(p, |m| m.min(p)));
            }
            if let Some(s) = in_s {
                min_sig = Some(min_sig.map_or(s, |m| m.min(s)));
            }
        }
        index += 1;
    }
    (min_places.unwrap_or(4), min_sig.unwrap_or(4))
}

pub fn display_number_tokens(
    value: f64,
    exact: f64,
    digits: Option<i32>,
    significant_digits: Option<i32>,
) -> Vec<String> {
    let magnitude = exact.abs();
    let mut digits = digits;
    if let Some(sig) = significant_digits {
        let rm = value.abs();
        digits = Some(if rm == 0.0 {
            sig - 1
        } else {
            sig - 1 - (rm.log10().floor() as i32)
        });
    }
    if magnitude == 0.0 || (magnitude >= 0.0001 && magnitude < 1_000_000_000.0) {
        let mut rendered = typst_float_str(value);
        let noise = value.abs().max(magnitude) * 8.881784197001252e-16;
        if let Some(d) = digits {
            if d > 0 && (significant_digits.is_some() || (value - exact).abs() > noise) {
                let decimal_places = rendered
                    .find('.')
                    .map(|pos| (rendered.len() - pos - 1) as i32)
                    .unwrap_or(0);
                if decimal_places < d {
                    if decimal_places == 0 {
                        rendered.push('.');
                    }
                    for _ in 0..(d - decimal_places) {
                        rendered.push('0');
                    }
                }
            }
        }
        return vec![rendered];
    }

    let mut normalized = magnitude;
    let mut exponent = 0i32;
    while normalized >= 10.0 {
        normalized /= 10.0;
        exponent += 1;
    }
    while normalized < 1.0 {
        normalized *= 10.0;
        exponent -= 1;
    }
    if exact < 0.0 {
        normalized = -normalized;
    }
    let coeff_digits = if let Some(sig) = significant_digits {
        sig - 1
    } else {
        digits.unwrap_or(10)
    };
    if significant_digits.is_some() {
        digits = Some(coeff_digits);
    }
    let mut coeff = typst_round(normalized, coeff_digits);
    if coeff.abs() >= 10.0 {
        coeff /= 10.0;
        exponent += 1;
    }
    let mut rendered = typst_float_str(coeff);
    if let Some(d) = digits {
        if d > 0 {
            let decimal_places = rendered
                .find('.')
                .map(|pos| (rendered.len() - pos - 1) as i32)
                .unwrap_or(0);
            if decimal_places < d {
                if decimal_places == 0 {
                    rendered.push('.');
                }
                for _ in 0..(d - decimal_places) {
                    rendered.push('0');
                }
            }
        }
    }
    let mut out = vec![
        rendered,
        "*".to_string(),
        "10".to_string(),
        "^".to_string(),
        "(".to_string(),
    ];
    if exponent < 0 {
        out.push("-".to_string());
        out.push((-exponent).to_string());
    } else {
        out.push(exponent.to_string());
    }
    out.push(")".to_string());
    out
}

pub fn evaluate_scalar(
    expr_tokens: &[String],
    target_tokens: Option<&[String]>,
    scope: &Scope,
    precision: PrecisionMode,
    strict_units: bool,
) -> Result<EvalOutput, ParseErr> {
    if expr_tokens.is_empty() {
        return Err(ParseErr::Fallback);
    }
    let expanded = add_implicit_multiplication(expr_tokens);
    let mut result = parse_tokens(
        &expanded,
        scope,
        false,
        target_tokens.is_some(),
        strict_units,
    )?;

    let mut output_unit = result.preferred.clone();
    let mut output_scale = 1.0_f64;
    let mut output_offset = 0.0_f64;

    if let Some(tt) = target_tokens {
        if tt.is_empty() {
            return Err(ParseErr::Fallback);
        }
        let target = parse_output_unit(tt, strict_units)?;
        if target.dims != result.dims || target.opaque != result.opaque {
            if result.is_dimensionless() && !target.is_dimensionless() {
                let assigned = if let Some((sc, off)) = target.affine {
                    result.si_value * sc + off
                } else {
                    result.si_value * target.si_value
                };
                result = Quantity {
                    si_value: assigned,
                    dims: target.dims,
                    preferred: Some(tt.join("")),
                    affine: None,
                    affine_kind: if target.affine.is_some() {
                        Some(AffineKind::Absolute)
                    } else {
                        None
                    },
                    opaque: Vec::new(),
                    in_d: None,
                    in_s: None,
                };
            } else {
                return Err(ParseErr::Fallback);
            }
        }
        output_unit = Some(if tt.len() == 1 {
            let tok = &tt[0];
            if is_quoted_unit(tok) && resolve_unit(quoted_unit_name(tok)).is_some() {
                quoted_unit_name(tok).to_string()
            } else {
                tok.clone()
            }
        } else {
            tt.iter()
                .map(|tok| {
                    if is_quoted_unit(tok) && resolve_unit(quoted_unit_name(tok)).is_some() {
                        quoted_unit_name(tok)
                    } else {
                        tok.as_str()
                    }
                })
                .collect::<Vec<_>>()
                .join("")
        });
        if let Some((sc, off)) = target.affine {
            output_scale = sc;
            output_offset = if result.affine_kind == Some(AffineKind::Difference) {
                0.0
            } else {
                off
            };
        } else {
            output_scale = target.si_value;
            output_offset = 0.0;
        }
    } else if output_unit.is_none() && !result.opaque.is_empty() {
        output_unit = Some(canonical_opaque_unit(&result.opaque, result.dims));
    } else if output_unit.is_none() && result.dims != ZERO_DIM {
        if is_ambiguous_unit(result.dims) {
            return Err(ParseErr::Fallback);
        }
        output_unit = Some(canonical_unit(result.dims));
    } else if let Some(ref ou) = output_unit {
        if result.opaque.is_empty() {
            let (sc, off) = resolve_preferred_unit(ou, strict_units)?;
            output_scale = sc;
            output_offset = if result.affine_kind == Some(AffineKind::Difference) {
                0.0
            } else {
                off
            };
        }
    }

    if target_tokens.is_none() && result.dims == DIM_LENGTH_1 {
        if let Some(ref ou) = output_unit {
            let scaled = auto_length_unit(result.si_value, ou);
            if scaled != ou.as_str() {
                let u = resolve_unit(scaled).ok_or(ParseErr::Fallback)?;
                output_unit = Some(scaled.to_string());
                output_scale = u.scale;
            }
        }
    }

    let exact = (result.si_value - output_offset) / output_scale;
    if !exact.is_finite() || !result.si_value.is_finite() {
        return Err(ParseErr::Fallback);
    }

    let (input_digits, input_significant) = calculate_input_precision(expr_tokens, scope);
    let (out_digits, sig_opt) = match precision {
        PrecisionMode::Fixed(d) => (d, None),
        PrecisionMode::AutoDecimal => (input_digits, None),
        PrecisionMode::SignificantFixed(s) => {
            let d = if exact == 0.0 {
                s - 1
            } else {
                s - 1 - (exact.abs().log10().floor() as i32)
            };
            (d, Some(s))
        }
        PrecisionMode::SignificantAuto => {
            let s = input_significant;
            let d = if exact == 0.0 {
                s - 1
            } else {
                s - 1 - (exact.abs().log10().floor() as i32)
            };
            (d, Some(s))
        }
    };
    let value = typst_round(exact, out_digits);
    let stored_sig = sig_opt.unwrap_or(input_significant);

    let public_unit = output_unit.as_ref().map(|ou| {
        if !ou.contains('"') {
            ou.clone()
        } else {
            ou.replace('"', "")
        }
    });

    let num_tokens = display_number_tokens(value, exact, Some(out_digits), sig_opt);
    let unit_tokens = match &output_unit {
        None => Vec::new(),
        Some(ou) => match ou.as_str() {
            "m/s" => vec!["m".to_string(), "/".to_string(), "s".to_string()],
            "m/s^2" => vec![
                "m".to_string(),
                "/".to_string(),
                "s".to_string(),
                "^".to_string(),
                "2".to_string(),
            ],
            "m^2" => vec!["m".to_string(), "^".to_string(), "2".to_string()],
            "m^3" => vec!["m".to_string(), "^".to_string(), "3".to_string()],
            "km/h" => vec!["km".to_string(), "/".to_string(), "h".to_string()],
            _ => {
                if resolve_unit(ou).is_some() {
                    vec![ou.clone()]
                } else {
                    crate::repr_parser::tokenize_source(ou)?
                }
            }
        },
    };
    let mut sub_tokens = num_tokens.clone();
    sub_tokens.extend(unit_tokens.iter().cloned());
    let res_tokens = sub_tokens.clone();

    Ok(EvalOutput {
        value,
        exact,
        si_value: result.si_value,
        dims: result.dims,
        opaque: result.opaque,
        affine_kind: result.affine_kind,
        public_unit,
        unit_source: output_unit,
        digits: out_digits,
        input_digits,
        input_significant_digits: stored_sig,
        significant_digits: sig_opt,
        source: expr_tokens.join(" "),
        num_tokens,
        unit_tokens,
        sub_tokens,
        res_tokens,
    })
}

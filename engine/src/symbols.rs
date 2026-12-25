use crate::symbols_data::{SYMBOL_CATALOG, SYMBOL_VALUES};

pub const MATH_SYMBOL_PREFIX: &str = "\u{E000}";
pub const MATH_SYMBOL_SUFFIX: &str = "\u{E001}";
pub const TEXT_UNIT_PREFIX: &str = "⟦";
pub const TEXT_UNIT_SUFFIX: &str = "⟧";
pub const DOT_PRODUCT_TOKEN: &str = "\u{E000}bullet\u{E001}";

pub const VARIABLE_SYMBOLS: &[(&str, &str)] = &[
    ("alpha", "α"),
    ("beta", "β"),
    ("gamma", "γ"),
    ("delta", "δ"),
    ("epsilon", "ε"),
    ("zeta", "ζ"),
    ("eta", "η"),
    ("theta", "θ"),
    ("iota", "ι"),
    ("kappa", "κ"),
    ("lambda", "λ"),
    ("mu", "μ"),
    ("nu", "ν"),
    ("xi", "ξ"),
    ("omicron", "ο"),
    ("pi", "π"),
    ("rho", "ρ"),
    ("sigma", "σ"),
    ("tau", "τ"),
    ("upsilon", "υ"),
    ("phi", "φ"),
    ("chi", "χ"),
    ("psi", "ψ"),
    ("omega", "ω"),
    ("Gamma", "Γ"),
    ("Delta", "Δ"),
    ("Theta", "Θ"),
    ("Lambda", "Λ"),
    ("Xi", "Ξ"),
    ("Pi", "Π"),
    ("Sigma", "Σ"),
    ("Upsilon", "Υ"),
    ("Phi", "Φ"),
    ("Psi", "Ψ"),
    ("Omega", "Ω"),
];

pub const CAS_FUNCTIONS: &[&str] = &[
    "simplify",
    "diff",
    "integrate",
    "solve",
    "factor",
    "limit",
    "taylor",
];

pub const ROUNDING_FUNCTIONS: &[&str] = &["floor", "ceil", "round"];
pub const TRIG_FUNCTIONS: &[&str] = &["sin", "cos", "tan"];
pub const INVERSE_TRIG_FUNCTIONS: &[&str] = &["asin", "acos", "atan"];
pub const INVERSE_TRIG_ALIASES: &[&str] = &["arcsin", "arccos", "arctan"];
pub const MATH_FUNCTIONS: &[&str] = &[
    "sin", "cos", "tan", "asin", "acos", "atan", "arcsin", "arccos", "arctan", "atan2", "sqrt",
    "root", "abs", "ln", "log", "floor", "ceil", "round",
];
pub const STRUCTURE_FUNCTIONS: &[&str] = &["vec", "matrix", "mat", "get"];
pub const SOURCE_FUNCTIONS: &[&str] = &[
    "sin", "cos", "tan", "asin", "acos", "atan", "arcsin", "arccos", "arctan", "atan2", "sqrt",
    "root", "abs", "ln", "log", "floor", "ceil", "round", "simplify", "diff", "integrate",
    "solve", "factor", "limit", "taylor", "vec", "matrix", "mat", "get",
];
pub const RENDERED_OPERATOR_NAMES: &[&str] = &[
    "simplify",
    "diff",
    "integrate",
    "solve",
    "factor",
    "limit",
    "taylor",
    "asin",
    "acos",
    "atan",
    "arcsin",
    "arccos",
    "arctan",
    "atan2",
    "get",
];

pub const DEGREE_TOKENS: &[&str] = &[
    "deg",
    "degree",
    "degrees",
    "°",
    "\"deg\"",
    "\"degree\"",
    "\"degrees\"",
    "\"°\"",
];

#[inline]
pub fn is_rounding_function(s: &str) -> bool {
    matches!(s, "floor" | "ceil" | "round")
}

#[inline]
pub fn is_math_function(s: &str) -> bool {
    matches!(
        s,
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
pub fn is_source_function(s: &str) -> bool {
    matches!(
        s,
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
            | "simplify"
            | "diff"
            | "integrate"
            | "solve"
            | "factor"
            | "limit"
            | "taylor"
            | "vec"
            | "matrix"
            | "mat"
            | "get"
    )
}

#[inline]
pub fn is_rendered_operator(s: &str) -> bool {
    matches!(
        s,
        "simplify"
            | "diff"
            | "integrate"
            | "solve"
            | "factor"
            | "limit"
            | "taylor"
            | "asin"
            | "acos"
            | "atan"
            | "arcsin"
            | "arccos"
            | "arctan"
            | "atan2"
            | "get"
    )
}

#[inline]
pub fn is_degree_token_str(s: &str) -> bool {
    matches!(
        s,
        "deg" | "degree" | "degrees" | "°" | "\"deg\"" | "\"degree\"" | "\"degrees\"" | "\"°\""
    )
}

#[inline]
pub fn symbol_by_name(name: &str) -> Option<&'static str> {
    let bytes = name.as_bytes();
    if bytes.is_empty() || !bytes[0].is_ascii_alphabetic() || bytes.contains(&b'_') {
        return None;
    }
    SYMBOL_CATALOG
        .binary_search_by_key(&name, |(k, _)| *k)
        .ok()
        .map(|i| SYMBOL_CATALOG[i].1)
}

pub fn symbol_by_value(value: &str) -> Option<&'static str> {
    SYMBOL_VALUES
        .binary_search_by_key(&value, |(k, _)| *k)
        .ok()
        .map(|i| SYMBOL_VALUES[i].1)
}

#[inline]
pub fn variable_symbol_value(name: &str) -> Option<&'static str> {
    let bytes = name.as_bytes();
    if bytes.len() < 2 || bytes.len() > 7 || !bytes[0].is_ascii_alphabetic() {
        return None;
    }
    match name {
        "alpha" => Some("α"),
        "beta" => Some("β"),
        "gamma" => Some("γ"),
        "delta" => Some("δ"),
        "epsilon" => Some("ε"),
        "zeta" => Some("ζ"),
        "eta" => Some("η"),
        "theta" => Some("θ"),
        "iota" => Some("ι"),
        "kappa" => Some("κ"),
        "lambda" => Some("λ"),
        "mu" => Some("μ"),
        "nu" => Some("ν"),
        "xi" => Some("ξ"),
        "omicron" => Some("ο"),
        "pi" => Some("π"),
        "rho" => Some("ρ"),
        "sigma" => Some("σ"),
        "tau" => Some("τ"),
        "upsilon" => Some("υ"),
        "phi" => Some("φ"),
        "chi" => Some("χ"),
        "psi" => Some("ψ"),
        "omega" => Some("ω"),
        "Gamma" => Some("Γ"),
        "Delta" => Some("Δ"),
        "Theta" => Some("Θ"),
        "Lambda" => Some("Λ"),
        "Xi" => Some("Ξ"),
        "Pi" => Some("Π"),
        "Sigma" => Some("Σ"),
        "Upsilon" => Some("Υ"),
        "Phi" => Some("Φ"),
        "Psi" => Some("Ψ"),
        "Omega" => Some("Ω"),
        _ => None,
    }
}

#[inline]
pub fn variable_symbol_name(symbol: &str) -> Option<&'static str> {
    // Every Greek letter in VARIABLE_SYMBOLS is a 2-byte UTF-8 sequence starting with 0xCE or 0xCF.
    let bytes = symbol.as_bytes();
    if bytes.len() != 2 || (bytes[0] != 0xCE && bytes[0] != 0xCF) {
        return None;
    }
    match symbol {
        "α" => Some("alpha"),
        "β" => Some("beta"),
        "γ" => Some("gamma"),
        "δ" => Some("delta"),
        "ε" => Some("epsilon"),
        "ζ" => Some("zeta"),
        "η" => Some("eta"),
        "θ" => Some("theta"),
        "ι" => Some("iota"),
        "κ" => Some("kappa"),
        "λ" => Some("lambda"),
        "μ" => Some("mu"),
        "ν" => Some("nu"),
        "ξ" => Some("xi"),
        "ο" => Some("omicron"),
        "π" => Some("pi"),
        "ρ" => Some("rho"),
        "σ" => Some("sigma"),
        "τ" => Some("tau"),
        "υ" => Some("upsilon"),
        "φ" => Some("phi"),
        "χ" => Some("chi"),
        "ψ" => Some("psi"),
        "ω" => Some("omega"),
        "Γ" => Some("Gamma"),
        "Δ" => Some("Delta"),
        "Θ" => Some("Theta"),
        "Λ" => Some("Lambda"),
        "Ξ" => Some("Xi"),
        "Π" => Some("Pi"),
        "Σ" => Some("Sigma"),
        "Υ" => Some("Upsilon"),
        "Φ" => Some("Phi"),
        "Ψ" => Some("Psi"),
        "Ω" => Some("Omega"),
        _ => None,
    }
}

pub fn math_symbol_token(name: &str, fallback: bool) -> String {
    if fallback {
        format!("{}:{}{}", MATH_SYMBOL_PREFIX, name, MATH_SYMBOL_SUFFIX)
    } else {
        format!("{}{}{}", MATH_SYMBOL_PREFIX, name, MATH_SYMBOL_SUFFIX)
    }
}

pub fn is_math_symbol(token: &str) -> bool {
    token.starts_with(MATH_SYMBOL_PREFIX) && token.ends_with(MATH_SYMBOL_SUFFIX)
}

pub fn math_symbol_payload(token: &str) -> &str {
    &token[MATH_SYMBOL_PREFIX.len()..token.len() - MATH_SYMBOL_SUFFIX.len()]
}

pub fn is_text_unit(token: &str) -> bool {
    token.starts_with(TEXT_UNIT_PREFIX)
        && token.ends_with(TEXT_UNIT_SUFFIX)
        && token.len() >= TEXT_UNIT_PREFIX.len() + TEXT_UNIT_SUFFIX.len()
}

pub fn text_unit_name(token: &str) -> &str {
    &token[TEXT_UNIT_PREFIX.len()..token.len() - TEXT_UNIT_SUFFIX.len()]
}

pub fn is_quoted_unit(token: &str) -> bool {
    token.len() >= 2 && token.starts_with('"') && token.ends_with('"')
}

pub fn quoted_unit_name(token: &str) -> &str {
    &token[1..token.len() - 1]
}

pub fn is_display_only_token(token: &str) -> bool {
    (is_math_symbol(token) && token != DOT_PRODUCT_TOKEN) || token == "|"
}

pub fn normalized_symbol(name: &str) -> String {
    match name {
        "plus" => "+".to_string(),
        "minus" => "-".to_string(),
        "times" => "×".to_string(),
        "dot.op" | "ast.op" => "*".to_string(),
        "div" => "/".to_string(),
        "bullet" | "bullet.op" => math_symbol_token("bullet", false),
        "eq" => "=".to_string(),
        "plus.minus" => "±".to_string(),
        "minus.plus" => "∓".to_string(),
        _ => math_symbol_token(name, false),
    }
}

pub fn normalized_symbol_value(value: &str) -> String {
    match value {
        "+" => return "+".to_string(),
        "−" => return "-".to_string(),
        "×" => return "×".to_string(),
        "⋅" | "∗" => return "*".to_string(),
        "÷" => return "/".to_string(),
        "=" => return "=".to_string(),
        "±" => return "±".to_string(),
        "∓" => return "∓".to_string(),
        _ => {}
    }
    if let Some(name) = symbol_by_value(value) {
        normalized_symbol(name)
    } else {
        math_symbol_token(value, true)
    }
}

pub fn is_built_in_constant(name: &str) -> bool {
    matches!(name, "e" | "pi")
}

pub fn built_in_constant_value(name: &str) -> Option<f64> {
    match name {
        "e" => Some(std::f64::consts::E),
        "pi" => Some(std::f64::consts::PI),
        _ => None,
    }
}

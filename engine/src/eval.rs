use crate::{FastMap as HashMap, FastSet as HashSet, fast_map, fast_map_cap, fast_set};

use crate::cbor::CborVal;
use crate::symbols::*;
use crate::tokenize::*;
use crate::units::*;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum AffineKind {
    Absolute,
    Difference,
}

impl AffineKind {
    pub fn as_str(&self) -> &'static str {
        match self {
            AffineKind::Absolute => "absolute",
            AffineKind::Difference => "difference",
        }
    }
    pub fn from_str(s: &str) -> Option<Self> {
        match s {
            "absolute" => Some(AffineKind::Absolute),
            "difference" => Some(AffineKind::Difference),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Precision {
    Fixed(i64),
    AutoDecimal,
    SignificantFixed(i64),
    SignificantAuto,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ApproxMode {
    False,
    True,
    Auto,
}

#[derive(Clone, Debug)]
pub struct Quantity {
    pub si_value: f64,
    pub dims: Dims,
    pub preferred: Option<String>,
    pub affine: Option<(f64, f64)>, // (scale, offset)
    pub affine_kind: Option<AffineKind>,
    pub opaque: OpaqueDims,
    // A bare `%` or a written `100 %`, which asks for a percentage.
    pub converts: bool,
}

impl Quantity {
    pub fn scalar(si_value: f64) -> Self {
        Quantity {
            si_value,
            dims: ZERO_DIM,
            preferred: None,
            affine: None,
            affine_kind: None,
            opaque: Vec::new(),
            converts: false,
        }
    }

    pub fn is_dimensionless(&self) -> bool {
        self.dims == ZERO_DIM && self.opaque.is_empty()
    }
}

#[derive(Clone, Debug)]
pub struct ScalarResult {
    pub value: f64,
    pub exact: f64,
    pub si_value: f64,
    pub dimensions: Dims,
    pub custom_units: OpaqueDims,
    pub affine_kind: Option<AffineKind>,
    pub unit: Option<String>,
    pub unit_source: Option<String>,
    pub size: Option<f64>,
    pub digits: i64,
    pub input_digits: i64,
    pub input_significant_digits: i64,
    pub significant_digits: Option<i64>,
    pub source: String,
    pub exact_constant: bool,
    pub display_math: Option<String>,
    pub display_block: bool,
    pub variable: Option<String>,
    pub unloaded: bool,
}

#[derive(Clone, Debug)]
pub struct AlternativesResult {
    pub branches: Vec<ScalarResult>,
    pub source: String,
    pub display_math: Option<String>,
    pub display_block: bool,
    pub variable: Option<String>,
    pub unloaded: bool,
}

#[derive(Clone, Debug)]
pub struct VectorResult {
    pub components: Vec<ScalarResult>,
    pub source: Option<String>,
    pub display_math: Option<String>,
    pub display_block: bool,
    pub variable: Option<String>,
    pub unloaded: bool,
    pub unit_applied: bool,
    pub custom_key_order: Option<Vec<String>>,
}

#[derive(Clone, Debug)]
pub struct MatrixResult {
    pub rows: Vec<Vec<ScalarResult>>,
    pub source: Option<String>,
    pub display_math: Option<String>,
    pub display_block: bool,
    pub variable: Option<String>,
    pub unloaded: bool,
    pub unit_applied: bool,
    pub custom_key_order: Option<Vec<String>>,
}

#[derive(Clone, Debug)]
pub struct FunctionDef {
    pub name: String,
    pub parameters: Vec<String>,
    pub body: String,
    pub body_tokens: Vec<String>,
    pub vector: bool,
    pub matrix: bool,
    pub unloaded: bool,
}

#[derive(Clone, Debug)]
pub enum ScopeItem {
    Int(i64),
    Number(f64),
    /// A Typst `decimal` from a scope: its value and its written text
    /// (`str(d)`, `str(calc.abs(d))`), which 0.54.0 used for precision and display.
    Decimal { value: f64, text: String, abs_text: String },
    Scalar(ScalarResult),
    Vector(VectorResult),
    Matrix(MatrixResult),
    Alternatives(AlternativesResult),
    Function(FunctionDef),
    UnloadedMarker { renamed_unit: bool },
    UnitAlias { original: String },
    Symbolic { id: usize, is_expression: bool },
    Invalid { name: String },
}

impl ScopeItem {
    pub fn is_unloaded(&self) -> bool {
        match self {
            ScopeItem::UnloadedMarker { .. } => true,
            ScopeItem::Scalar(s) => s.unloaded,
            ScopeItem::Vector(v) => v.unloaded,
            ScopeItem::Matrix(m) => m.unloaded,
            ScopeItem::Alternatives(a) => a.unloaded,
            ScopeItem::Function(f) => f.unloaded,
            _ => false,
        }
    }
    pub fn is_unloaded_marker(&self) -> bool {
        matches!(self, ScopeItem::UnloadedMarker { .. })
    }
    pub fn is_unit_alias(&self) -> bool {
        matches!(self, ScopeItem::UnitAlias { .. })
    }
    pub fn is_function(&self) -> bool {
        matches!(self, ScopeItem::Function(_))
    }
    pub fn is_symbolic(&self) -> bool {
        matches!(self, ScopeItem::Symbolic { .. })
    }
    pub fn is_structure(&self) -> bool {
        matches!(self, ScopeItem::Vector(_) | ScopeItem::Matrix(_))
    }
    pub fn is_stored_variable(&self) -> bool {
        !self.is_unloaded_marker() && !self.is_unit_alias() && !self.is_function()
    }
    pub fn is_numeric_scope_entry(&self) -> bool {
        !self.is_unloaded_marker()
            && !self.is_unit_alias()
            && !self.is_function()
            && !self.is_symbolic()
            && !self.is_structure()
    }
}

/// Ordered scope preserving insertion order (matches Typst dictionary semantics).
pub type OrderedScope = Vec<(String, ScopeItem)>;

pub fn scope_get<'a>(scope: &'a OrderedScope, name: &str) -> Option<&'a ScopeItem> {
    scope.iter().find(|(k, _)| k == name).map(|(_, v)| v)
}

pub fn scope_contains(scope: &OrderedScope, name: &str) -> bool {
    scope.iter().any(|(k, _)| k == name)
}

pub fn scope_insert(scope: &mut OrderedScope, name: String, item: ScopeItem) {
    if let Some(pos) = scope.iter().position(|(k, _)| k == &name) {
        scope[pos].1 = item;
    } else {
        scope.push((name, item));
    }
}

pub fn scope_remove(scope: &mut OrderedScope, name: &str) -> Option<ScopeItem> {
    if let Some(pos) = scope.iter().position(|(k, _)| k == name) {
        Some(scope.remove(pos).1)
    } else {
        None
    }
}

#[derive(Clone, Debug)]
pub enum EvalOutcome {
    Scalar(ScalarResult),
    Alternatives(AlternativesResult),
    Vector(VectorResult),
    Matrix(MatrixResult),
}

/// Marks an error that stops the document even in a builder that shows ordinary
/// calculation errors in red: unreadable `unit:` or `size:` input, or a stored
/// unit that no longer exists.
const HARD_ERROR_MARK: char = '\u{0}';

fn hard_error(message: String) -> String {
    format!("{HARD_ERROR_MARK}{message}")
}

/// The message without its mark, and whether it was marked.
pub fn split_hard_error(message: &str) -> (String, bool) {
    (message.replace(HARD_ERROR_MARK, ""), message.contains(HARD_ERROR_MARK))
}

pub const OVERFLOW_MESSAGE: &str = "the result is too large to calculate";
pub const CROSS_PRODUCT_MESSAGE: &str =
    "`times` (cross product) requires two vectors with three components";
pub const DOT_PRODUCT_MESSAGE: &str =
    "`bullet` (dot product) requires two vectors with the same number of components";

#[inline]
pub fn is_finite_number(v: f64) -> bool {
    v.is_finite()
}

/// `a * b` as a rounded product and its exact error (Dekker).
fn two_product(a: f64, b: f64) -> (f64, f64) {
    let split = |x: f64| {
        let t = 134217729.0 * x;
        let high = t - (t - x);
        (high, x - high)
    };
    let product = a * b;
    let (ah, al) = split(a);
    let (bh, bl) = split(b);
    (product, ((ah * bh - product) + ah * bl + al * bh) + al * bl)
}

/// `base^exp` for a whole-number exponent, rounded once at the end. System math
/// libraries round `pow` almost perfectly, while the one compiled into wasm is
/// often one bit off. One bit decides a tie such as 1.45^3 = 3.048625 at 5 digits.
/// Returns none where the error terms could overflow or underflow.
fn whole_pow(base: f64, exp: f64) -> Option<f64> {
    let safe = |x: f64| x.abs() > 1e-280 && x.abs() < 1e280;
    if exp != exp.trunc() || exp == 0.0 || exp.abs() > 1024.0 || !safe(base) {
        return None;
    }
    let n = exp.abs() as u32;
    let multiply = |(ah, al): (f64, f64), (bh, bl): (f64, f64)| {
        let (product, error) = two_product(ah, bh);
        let error = error + (ah * bl + al * bh);
        let high = product + error;
        (high, error - (high - product))
    };
    let mut result = (base, 0.0);
    for bit in (0..n.ilog2()).rev() {
        result = multiply(result, result);
        if !safe(result.0) {
            return None;
        }
        if n >> bit & 1 == 1 {
            result = multiply(result, (base, 0.0));
            if !safe(result.0) {
                return None;
            }
        }
    }
    let (high, low) = result;
    if exp > 0.0 {
        return Some(high);
    }
    let inverse = 1.0 / high;
    let (product, error) = two_product(inverse, high);
    Some(inverse + inverse * (((1.0 - product) - error) - inverse * low))
}

fn float_pow(base: f64, exp: f64) -> f64 {
    whole_pow(base, exp).unwrap_or_else(|| base.powf(exp))
}

/// Match Typst's `calc.round(value, digits: d)`.
pub fn typst_round(value: f64, digits: i64) -> f64 {
    if !value.is_finite() {
        return value;
    }
    // Typst's `calc.round` returns the value unchanged when `digits >= 15`
    // or when `digits >= 0` and `|value| >= 2^53`.
    if digits >= 15 || (digits >= 0 && value.abs() >= 9007199254740992.0) {
        return value;
    }
    // Like Typst, keep the sign of a zero result: `calc.round(-0.4)` is -0.0.
    let result = if digits == 0 {
        value.round()
    } else if digits > 0 {
        if digits > 308 {
            value
        } else {
            let factor = 10.0f64.powi(digits as i32);
            let scaled = value * factor;
            if scaled.is_infinite() {
                value
            } else {
                scaled.round() / factor
            }
        }
    } else {
        let neg = -digits;
        if neg > 308 {
            0.0f64.copysign(value)
        } else {
            let factor = 10.0f64.powi(neg as i32);
            if factor.is_infinite() {
                0.0f64.copysign(value)
            } else {
                (value / factor).round() * factor
            }
        }
    };
    result
}

pub fn parse_f64_token(token: &str) -> Option<f64> {
    token.parse::<f64>().ok()
}

pub fn is_multiplication_atom(token: &str) -> bool {
    is_number(token) || is_name(token) || is_quoted_unit(token) || is_text_unit(token)
}

pub fn can_end(token: &str) -> bool {
    token == ")" || is_multiplication_atom(token)
}

pub fn can_start(token: &str) -> bool {
    token == "(" || is_multiplication_atom(token)
}

pub fn add_implicit_multiplication_refs<'a>(tokens: &'a [String]) -> Vec<&'a str> {
    let mut result = Vec::with_capacity(tokens.len() + 4);
    let mut prev: Option<&str> = None;
    let mut prev_can_end = false;
    for token in tokens {
        let t = token.as_str();
        let atom = is_multiplication_atom(t);
        if prev_can_end
            && (atom || t == "(")
            && !(t == "(" && prev.map_or(false, is_source_function))
        {
            result.push("*");
        }
        result.push(if t == "×" { "*" } else { t });
        prev = Some(t);
        prev_can_end = atom || t == ")";
    }
    result
}

pub fn add_implicit_multiplication(tokens: &[String]) -> Vec<String> {
    let mut result = Vec::with_capacity(tokens.len() + 4);
    let mut prev: Option<&str> = None;
    let mut prev_can_end = false;
    for token in tokens {
        let atom = is_multiplication_atom(token);
        if prev_can_end
            && (atom || token == "(")
            && !(token == "(" && prev.map_or(false, |p| is_source_function(p)))
        {
            result.push("*".to_string());
        }
        result.push(token.clone());
        prev = Some(token.as_str());
        prev_can_end = atom || token == ")";
    }
    result
}

pub fn absolute_value_tokens(tokens: &[String]) -> Option<Vec<String>> {
    if !tokens.iter().any(|t| t == "|") {
        return Some(tokens.to_vec());
    }
    let mut result = Vec::with_capacity(tokens.len() + 4);
    let mut depth = 0usize;
    let mut expects_operand = true;
    for token in tokens {
        if token == "|" {
            if depth > 0 && !expects_operand {
                result.push(")".to_string());
                depth -= 1;
                expects_operand = false;
            } else if expects_operand {
                result.push("abs".to_string());
                result.push("(".to_string());
                depth += 1;
                expects_operand = true;
            } else {
                return None;
            }
        } else {
            result.push(token.clone());
            expects_operand = matches!(
                token.as_str(),
                "(" | "," | "+" | "-" | "*" | "×" | "/" | "^" | "=" | ":="
            );
        }
    }
    if depth == 0 { Some(result) } else { None }
}

pub fn compact_unit_tokens(tokens: &[String]) -> Vec<String> {
    let mut result = Vec::with_capacity(tokens.len());
    let mut i = 0;
    while i < tokens.len() {
        if i + 2 < tokens.len()
            && tokens[i] == "("
            && (is_name(&tokens[i + 1])
                || is_quoted_unit(&tokens[i + 1])
                || is_text_unit(&tokens[i + 1]))
            && tokens[i + 2] == ")"
        {
            result.push(tokens[i + 1].clone());
            i += 3;
        } else {
            result.push(tokens[i].clone());
            i += 1;
        }
    }
    result
}

pub fn normalize_math_unit_tokens(tokens: &[String]) -> Vec<String> {
    let mapped: Vec<String> = tokens
        .iter()
        .map(|t| if t == "Omega" { "Ω".to_string() } else { t.clone() })
        .collect();
    let mut out = Vec::with_capacity(mapped.len());
    let mut pos = 0;
    while pos < mapped.len() {
        let token = &mapped[pos];
        let next = mapped.get(pos + 1).map(|s| s.as_str());
        let combined = if token == "°" && matches!(next, Some("C" | "F" | "R")) {
            Some(format!("{}{}", token, next.unwrap()))
        } else if token == "mu" && next.is_some() {
            Some(format!("µ{}", next.unwrap()))
        } else {
            None
        };
        if let Some(c) = combined {
            if resolve_unit(&c).is_some() {
                out.push(c);
                pos += 2;
                continue;
            }
        }
        out.push(token.clone());
        pos += 1;
    }
    out
}

pub fn split_top_level(tokens: &[String], separator: &str) -> Vec<Vec<String>> {
    let mut parts = Vec::new();
    let mut part = Vec::new();
    let mut depth = 0i32;
    for token in tokens {
        if token == "(" {
            depth += 1;
        } else if token == ")" {
            depth -= 1;
        }
        if token == separator && depth == 0 {
            parts.push(part);
            part = Vec::new();
        } else {
            part.push(token.clone());
        }
    }
    parts.push(part);
    parts
}

pub fn unwrap_tokens(mut tokens: &[String]) -> &[String] {
    while tokens.len() >= 2 && tokens.first().unwrap() == "(" && tokens.last().unwrap() == ")" {
        let mut depth = 0i32;
        let mut closes_at_end = true;
        for (i, tok) in tokens.iter().enumerate() {
            if tok == "(" {
                depth += 1;
            } else if tok == ")" {
                depth -= 1;
            }
            if depth == 0 && i < tokens.len() - 1 {
                closes_at_end = false;
                break;
            }
        }
        if !closes_at_end {
            break;
        }
        tokens = &tokens[1..tokens.len() - 1];
    }
    tokens
}

pub fn complete_structure_call(tokens: &[String]) -> bool {
    let mut depth = 0i32;
    for (i, tok) in tokens[1..].iter().enumerate() {
        if tok == "(" {
            depth += 1;
        } else if tok == ")" {
            depth -= 1;
        }
        if depth == 0 && i < tokens.len() - 2 {
            return false;
        }
    }
    depth == 0
}

pub fn vector_components(tokens: &[String]) -> Option<Vec<Vec<String>>> {
    let tokens = unwrap_tokens(tokens);
    if tokens.len() >= 3
        && tokens[0] == "vec"
        && tokens[1] == "("
        && tokens.last().unwrap() == ")"
        && complete_structure_call(tokens)
    {
        Some(split_top_level(&tokens[2..tokens.len() - 1], ","))
    } else {
        None
    }
}

pub fn matrix_rows(tokens: &[String]) -> Option<Vec<Vec<Vec<String>>>> {
    let tokens = unwrap_tokens(tokens);
    if tokens.len() >= 3
        && matches!(tokens[0].as_str(), "matrix" | "mat")
        && tokens[1] == "("
        && tokens.last().unwrap() == ")"
        && complete_structure_call(tokens)
    {
        Some(
            split_top_level(&tokens[2..tokens.len() - 1], ";")
                .into_iter()
                .map(|row| split_top_level(&row, ","))
                .collect(),
        )
    } else {
        None
    }
}

pub fn parse_function_definition(source: &str) -> Result<Option<FunctionDef>, String> {
    let Some((name, parameters, body)) = match_function_definition(source) else {
        return Ok(None);
    };
    let body_tokens = tokenize(&body)?;
    let vector = body_tokens.len() >= 3
        && body_tokens[0] == "vec"
        && body_tokens[1] == "("
        && body_tokens.last().unwrap() == ")";
    let matrix = body_tokens.len() >= 3
        && matches!(body_tokens[0].as_str(), "matrix" | "mat")
        && body_tokens[1] == "("
        && body_tokens.last().unwrap() == ")";
    Ok(Some(FunctionDef {
        name,
        parameters,
        body,
        body_tokens,
        vector,
        matrix,
        unloaded: false,
    }))
}

pub fn substitute_function(
    def: &FunctionDef,
    arguments: &[Vec<String>],
    scope: &OrderedScope,
) -> Result<Vec<String>, String> {
    if arguments.len() != def.parameters.len() {
        return Err(format!(
            "function `{}` expects {} argument{}",
            def.name,
            def.parameters.len(),
            if def.parameters.len() == 1 { "" } else { "s" }
        ));
    }
    let mut subs: HashMap<&str, &[String]> = fast_map();
    for (param, arg) in def.parameters.iter().zip(arguments.iter()) {
        subs.insert(param.as_str(), arg.as_slice());
    }
    let mut result = Vec::with_capacity(def.body_tokens.len() + 8);
    let selectors = selector_positions(&def.body_tokens, scope);
    for (i, tok) in def.body_tokens.iter().enumerate() {
        if let Some(arg) = subs.get(tok.as_str()).filter(|_| !selectors.contains(&i)) {
            result.push("(".to_string());
            result.extend(arg.iter().cloned());
            result.push(")".to_string());
        } else {
            result.push(tok.clone());
        }
    }
    Ok(result)
}

pub fn expand_function_calls(
    tokens: &[String],
    scope: &OrderedScope,
    stack: &[String],
    depth: usize,
) -> Result<(Vec<String>, bool), String> {
    if depth > 64 {
        return Err("stored function expansion exceeded 64 nested calls".to_string());
    }
    if !tokens.iter().any(|t| t == "(") {
        return Ok((tokens.to_vec(), false));
    }
    let mut result = Vec::with_capacity(tokens.len());
    let mut changed = false;
    let mut i = 0;
    while i < tokens.len() {
        let token = &tokens[i];
        if let Some(ScopeItem::Function(def)) = scope_get(scope, token) {
            if i + 1 < tokens.len() && tokens[i + 1] == "(" {
                let mut paren_depth = 1i32;
                let mut closing = i + 2;
                while closing < tokens.len() && paren_depth > 0 {
                    if tokens[closing] == "(" {
                        paren_depth += 1;
                    } else if tokens[closing] == ")" {
                        paren_depth -= 1;
                    }
                    closing += 1;
                }
                if paren_depth != 0 {
                    return Err("missing closing parenthesis in function call".to_string());
                }
                let arguments = split_top_level(&tokens[i + 2..closing - 1], ",");
                if stack.iter().any(|s| s == token) {
                    let mut cycle = stack.to_vec();
                    cycle.push(token.clone());
                    return Err(format!(
                        "recursive stored function cycle: {}",
                        cycle.join(" -> ")
                    ));
                }
                let mut expanded_args = Vec::with_capacity(arguments.len());
                for arg in &arguments {
                    let (ea, _) = expand_function_calls(arg, scope, stack, depth + 1)?;
                    expanded_args.push(ea);
                }
                let expanded = substitute_function(def, &expanded_args, scope)?;
                let mut next_stack = stack.to_vec();
                next_stack.push(token.clone());
                let (nested, _) = expand_function_calls(&expanded, scope, &next_stack, depth + 1)?;
                result.push("(".to_string());
                result.extend(nested);
                result.push(")".to_string());
                changed = true;
                i = closing;
                continue;
            }
        }
        result.push(token.clone());
        i += 1;
    }
    Ok((result, changed))
}

pub fn numeric_scope(scope: &OrderedScope) -> OrderedScope {
    scope
        .iter()
        .filter(|(_, item)| item.is_numeric_scope_entry())
        .cloned()
        .collect()
}

pub fn missing_variables(
    tokens: &[String],
    scope: &OrderedScope,
    unloaded: &HashSet<String>,
    aliases: &HashMap<String, String>,
) -> Vec<String> {
    let mut missing = Vec::new();
    let selectors = selector_positions(tokens, scope);
    for (i, token) in tokens.iter().enumerate() {
        if selectors.contains(&i) {
            continue;
        }
        if is_name(token)
            && !is_source_function(token)
            && token != "to"
            && match scope_get(scope, token) {
                None => true,
                Some(item) => item.is_unloaded_marker(),
            }
            && ((resolve_unit(token).is_none() && !aliases.contains_key(token))
                || unloaded.contains(token))
            && !missing.iter().any(|m| m == token)
        {
            missing.push(token.clone());
        }
    }
    missing
}

pub fn input_decimal_places(token: &str) -> i64 {
    let lower = token.replace('E', "e");
    let mut parts = lower.split('e');
    let mantissa = parts.next().unwrap_or("");
    let places = if let Some(dot) = mantissa.find('.') {
        (mantissa.len() - dot - 1) as i64
    } else {
        0
    };
    let exponent = parts
        .next()
        .and_then(|e| e.parse::<i64>().ok())
        .unwrap_or(0);
    (places - exponent).max(0)
}

pub fn input_significant_digits(token: &str) -> i64 {
    let lower = token.replace('E', "e");
    let mantissa = lower.split('e').next().unwrap_or("").replace('.', "");
    let meaningful = mantissa.trim_start_matches('0');
    (meaningful.len() as i64).max(1)
}

pub fn precision_tokens<'a>(
    tokens: &'a [String],
    scope: &OrderedScope,
    aliases: &HashMap<String, String>,
    unloaded: &HashSet<String>,
) -> Vec<&'a str> {
    let is_unit_token = |tok: &str| -> bool {
        is_quoted_unit(tok)
            || is_text_unit(tok)
            || (is_name(tok)
                && !scope_contains(scope, tok)
                && !unloaded.contains(tok)
                && resolve_unit_with_aliases(tok, aliases).is_some())
    };
    let is_mul_op = |tok: &str| matches!(tok, "*" | "×" | "/");

    let exact_factor = |index: usize| -> bool {
        let mut after = index + 1;
        if after < tokens.len() && is_unit_token(&tokens[after]) {
            return false;
        }
        let mut before = index as isize - 1;
        while before >= 0 {
            let tok = &tokens[before as usize];
            if matches!(tok.as_str(), "+" | "-")
                && (before == 0
                    || matches!(
                        tokens[(before - 1) as usize].as_str(),
                        "(" | "+" | "-" | "," | ";" | "=" | "*" | "×" | "/"
                    ))
            {
                before -= 1;
            } else if tok == "(" && after < tokens.len() && tokens[after] == ")" {
                if before > 0 && is_name(&tokens[(before - 1) as usize]) {
                    return false;
                }
                before -= 1;
                after += 1;
            } else {
                break;
            }
        }
        if after < tokens.len() && is_unit_token(&tokens[after]) {
            return false;
        }
        if after + 1 < tokens.len() && is_mul_op(&tokens[after]) {
            let mut operand = after + 1;
            while operand < tokens.len() && tokens[operand] == "(" {
                operand += 1;
            }
            if operand < tokens.len() && is_unit_token(&tokens[operand]) {
                return false;
            }
        }
        if before >= 1 && is_mul_op(&tokens[before as usize]) {
            let mut unit_index = before - 1;
            while unit_index >= 0 && tokens[unit_index as usize] == ")" {
                unit_index -= 1;
            }
            let mut probe = unit_index;
            while probe >= 0
                && (is_number(&tokens[probe as usize])
                    || matches!(tokens[probe as usize].as_str(), "(" | "+" | "-"))
            {
                probe -= 1;
            }
            if probe >= 1 && probe < unit_index && tokens[probe as usize] == "^" {
                unit_index = probe - 1;
                while unit_index >= 0 && tokens[unit_index as usize] == ")" {
                    unit_index -= 1;
                }
            }
            if unit_index >= 0 && is_unit_token(&tokens[unit_index as usize]) {
                let mut prev = unit_index - 1;
                while prev >= 0 && tokens[prev as usize] == "(" {
                    prev -= 1;
                }
                let owned = prev >= 0
                    && (is_number(&tokens[prev as usize])
                        || tokens[prev as usize] == ")"
                        || (is_name(&tokens[prev as usize])
                            && !is_unit_token(&tokens[prev as usize])));
                if !owned {
                    return false;
                }
            }
        }
        if before >= 0 && is_mul_op(&tokens[before as usize]) {
            return true;
        }
        if after >= tokens.len() {
            return false;
        }
        let next = &tokens[after];
        is_mul_op(next) || next == "(" || (is_name(next) && !is_unit_token(next))
    };

    let mut kept: Vec<&str> = Vec::with_capacity(tokens.len());
    let mut exponent_end: isize = -1;
    for (index, token) in tokens.iter().enumerate() {
        if token == "^" && (index as isize) >= exponent_end {
            let mut next = index + 1;
            while next < tokens.len() && matches!(tokens[next].as_str(), "+" | "-") {
                next += 1;
            }
            if next + 1 < tokens.len()
                && tokens[next]
                    .chars()
                    .next()
                    .map_or(false, is_unicode_letter)
                && tokens[next + 1] == "("
            {
                next += 1;
            }
            if next < tokens.len() && tokens[next] == "(" {
                let mut depth = 0i32;
                while next < tokens.len() {
                    if tokens[next] == "(" {
                        depth += 1;
                    } else if tokens[next] == ")" {
                        depth -= 1;
                    }
                    if depth == 0 {
                        break;
                    }
                    next += 1;
                }
            }
            exponent_end = (next + 1) as isize;
            continue;
        }
        if (index as isize) < exponent_end && is_number(token) {
            continue;
        }
        if is_whole_number(token) && exact_factor(index) {
            continue;
        }
        kept.push(token.as_str());
    }
    kept
}

pub fn input_precision(tokens: &[&str], scope: &OrderedScope) -> (i64, i64) {
    let mut min_places: Option<i64> = None;
    let mut min_sig: Option<i64> = None;
    for &token in tokens {
        if is_number(token) {
            let p = input_decimal_places(token);
            let s = input_significant_digits(token);
            min_places = Some(min_places.map_or(p, |m| m.min(p)));
            min_sig = Some(min_sig.map_or(s, |m| m.min(s)));
        } else if let Some(item) = scope_get(scope, token) {
            match item {
                ScopeItem::Int(n) => {
                    let s_abs = n.unsigned_abs().to_string();
                    let p = 0i64;
                    let s = input_significant_digits(&s_abs);
                    min_places = Some(min_places.map_or(p, |m| m.min(p)));
                    min_sig = Some(min_sig.map_or(s, |m| m.min(s)));
                }
                ScopeItem::Decimal { text, abs_text, .. } => {
                    let p = input_decimal_places(text);
                    let s = input_significant_digits(abs_text);
                    min_places = Some(min_places.map_or(p, |m| m.min(p)));
                    min_sig = Some(min_sig.map_or(s, |m| m.min(s)));
                }
                ScopeItem::Number(n) => {
                    let p = input_decimal_places(&typst_float_str(*n));
                    let s = input_significant_digits(&typst_float_str(n.abs()));
                    min_places = Some(min_places.map_or(p, |m| m.min(p)));
                    min_sig = Some(min_sig.map_or(s, |m| m.min(s)));
                }
                ScopeItem::Scalar(sc) => {
                    if !sc.exact_constant {
                        min_places = Some(min_places.map_or(sc.input_digits, |m| m.min(sc.input_digits)));
                        min_sig = Some(
                            min_sig.map_or(sc.input_significant_digits, |m| {
                                m.min(sc.input_significant_digits)
                            }),
                        );
                    }
                }
                _ => {}
            }
        }
    }
    (min_places.unwrap_or(4), min_sig.unwrap_or(4))
}

pub enum NormScope<'a> {
    Small(Vec<(&'a str, Quantity)>),
    Map(HashMap<String, Quantity>),
}

impl<'a> NormScope<'a> {
    #[inline]
    pub fn get(&self, key: &str) -> Option<&Quantity> {
        match self {
            NormScope::Small(v) => v.iter().find(|(k, _)| *k == key).map(|(_, q)| q),
            NormScope::Map(m) => m.get(key),
        }
    }

    #[inline]
    pub fn contains_key(&self, key: &str) -> bool {
        self.get(key).is_some()
    }

    pub fn strip_opaque(&mut self) {
        match self {
            NormScope::Small(v) => {
                for (_, item) in v.iter_mut() {
                    if !item.opaque.is_empty() {
                        *item = Quantity::scalar(item.si_value);
                    }
                }
            }
            NormScope::Map(m) => {
                for item in m.values_mut() {
                    if !item.opaque.is_empty() {
                        *item = Quantity::scalar(item.si_value);
                    }
                }
            }
        }
    }
}

pub fn normalize_scope_fast<'a>(scope: &'a OrderedScope) -> Result<NormScope<'a>, String> {
    if scope.len() <= 16 {
        let mut small: Vec<(&'a str, Quantity)> = Vec::with_capacity(scope.len());
        for (name, item) in scope {
            let Some(q) = normalize_scope_entry(name, item)? else {
                continue;
            };
            if let Some(pos) = small.iter().position(|(k, _)| *k == name.as_str()) {
                small[pos].1 = q;
            } else {
                small.push((name.as_str(), q));
            }
        }
        return Ok(NormScope::Small(small));
    }
    Ok(NormScope::Map(normalize_scope(scope)?))
}

fn normalize_scope_entry(name: &str, item: &ScopeItem) -> Result<Option<Quantity>, String> {
    match item {
        ScopeItem::UnloadedMarker { .. }
        | ScopeItem::UnitAlias { .. }
        | ScopeItem::Function(_)
        | ScopeItem::Symbolic { .. } => Ok(None),
        ScopeItem::Invalid { name: bad } => {
            if resolve_unit(name).is_some() {
                return Err(format!(
                    "`{}` is a unit name and cannot be used as a variable",
                    name
                ));
            }
            Err(format!(
                "scope `{}` must be a number or calculate result",
                bad
            ))
        }
        ScopeItem::Scalar(s) => {
            if resolve_unit(name).is_some() && !s.unloaded {
                return Err(format!(
                    "`{}` is a unit name and cannot be used as a variable",
                    name
                ));
            }
            Ok(Some(Quantity {
                si_value: s.si_value,
                dims: s.dimensions,
                preferred: s.unit_source.clone().or_else(|| s.unit.clone()),
                affine: None,
                affine_kind: s.affine_kind,
                opaque: s.custom_units.clone(),
                converts: false,
            }))
        }
        ScopeItem::Int(n) => {
            if resolve_unit(name).is_some() {
                return Err(format!(
                    "`{}` is a unit name and cannot be used as a variable",
                    name
                ));
            }
            Ok(Some(Quantity::scalar(*n as f64)))
        }
        ScopeItem::Number(n) | ScopeItem::Decimal { value: n, .. } => {
            if resolve_unit(name).is_some() {
                return Err(format!(
                    "`{}` is a unit name and cannot be used as a variable",
                    name
                ));
            }
            Ok(Some(Quantity::scalar(*n)))
        }
        _ => {
            if resolve_unit(name).is_some() && !item.is_unloaded() {
                return Err(format!(
                    "`{}` is a unit name and cannot be used as a variable",
                    name
                ));
            }
            Err(format!(
                "scope `{}` must be a number or calculate result",
                name
            ))
        }
    }
}

pub fn normalize_scope(scope: &OrderedScope) -> Result<HashMap<String, Quantity>, String> {
    if scope.is_empty() {
        return Ok(fast_map());
    }
    let mut normalized = fast_map_cap(scope.len());
    for (name, item) in scope {
        if let Some(q) = normalize_scope_entry(name, item)? {
            normalized.insert(name.clone(), q);
        }
    }
    Ok(normalized)
}

pub const RATIO_UNITS: [&str; 2] = ["%", "‰"];

#[inline]
pub fn is_ratio_unit(name: &str) -> bool {
    name == "%" || name == "‰"
}

#[inline]
fn prefers_ratio(q: &Quantity) -> bool {
    q.preferred.as_deref().map_or(false, is_ratio_unit)
}

// `%` and `‰` only choose how a ratio is shown. In a calculation they act as a
// number: `12 % * 200 J` stays J and `799 * (1 + 25 %)` is 998.75. Dividing by
// a plain number keeps the percentage, so an average of percentages does too.
// Multiplying by a bare `%` or a written `100 %` asks for a percentage.
fn drop_ratio_preference(op: &str, mut left: Quantity, mut right: Quantity) -> (Quantity, Quantity) {
    fn yields(op: &str, own: &Quantity, other: &Quantity, first: bool) -> bool {
        if !prefers_ratio(own) {
            return false;
        }
        if prefers_ratio(other) {
            return op == "*" && other.converts && (first || !own.converts);
        }
        if other.preferred.is_some() || !other.is_dimensionless() {
            return true;
        }
        !(op == "/" || (op == "*" && own.converts))
    }
    let drop_left = yields(op, &left, &right, true);
    let drop_right = yields(op, &right, &left, false);
    if drop_left {
        left.preferred = None;
        left.converts = false;
    }
    if drop_right {
        right.preferred = None;
        right.converts = false;
    }
    (left, right)
}

pub fn apply_op(op: &str, left: Quantity, right: Quantity) -> Result<Quantity, String> {
    if op == "+" || op == "-" {
        if left.dims != right.dims || !opaque_eq(&left.opaque, &right.opaque) {
            return Err(format!(
                "cannot {} {} and {}",
                if op == "+" { "add" } else { "subtract" },
                unit_kind_name(left.dims, &left.opaque),
                unit_kind_name(right.dims, &right.opaque),
            ));
        }
        let mut left_kind = left.affine_kind;
        let mut right_kind = right.affine_kind;
        if op == "-" && left.dims == [0, 0, 0, 0, 1, 0, 0, 0, 0] && left.opaque.is_empty() {
            if left_kind.is_none() {
                left_kind = Some(AffineKind::Absolute);
            }
            if right_kind.is_none() {
                right_kind = Some(AffineKind::Absolute);
            }
        }
        let result_kind = match (left_kind, right_kind) {
            (Some(AffineKind::Absolute), Some(AffineKind::Absolute)) => {
                if op == "+" {
                    return Err("absolute affine temperatures cannot be added".to_string());
                }
                Some(AffineKind::Difference)
            }
            (Some(AffineKind::Absolute), Some(AffineKind::Difference)) => {
                Some(AffineKind::Absolute)
            }
            (Some(AffineKind::Difference), Some(AffineKind::Absolute)) => {
                if op == "-" {
                    return Err(
                        "a temperature difference cannot subtract an absolute temperature"
                            .to_string(),
                    );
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
        let preferred = if prefers_ratio(&left) || prefers_ratio(&right) {
            let (l, r) = drop_ratio_preference(op, left.clone(), right.clone());
            l.preferred.or(r.preferred)
        } else {
            left.preferred.clone().or(right.preferred.clone())
        };
        return Ok(Quantity {
            si_value: if op == "+" {
                left.si_value + right.si_value
            } else {
                left.si_value - right.si_value
            },
            dims: left.dims,
            opaque: left.opaque,
            preferred,
            affine: None,
            affine_kind: result_kind,
            converts: false,
        });
    }

    if op == "*" {
        if let Some((r_scale, r_offset)) = right.affine {
            if left.is_dimensionless() && left.preferred.is_none() {
                return Ok(Quantity {
                    si_value: left.si_value * r_scale + r_offset,
                    dims: right.dims,
                    preferred: right.preferred,
                    affine: None,
                    affine_kind: Some(AffineKind::Absolute),
                    opaque: Vec::new(),
                    converts: false,
                });
            }
        }
        if let Some((l_scale, l_offset)) = left.affine {
            if right.is_dimensionless() && right.preferred.is_none() {
                return Ok(Quantity {
                    si_value: right.si_value * l_scale + l_offset,
                    dims: left.dims,
                    preferred: left.preferred,
                    affine: None,
                    affine_kind: Some(AffineKind::Absolute),
                    opaque: Vec::new(),
                    converts: false,
                });
            }
        }
        if left.affine.is_some() || right.affine.is_some() {
            return Err("affine units must be multiplied by a plain number".to_string());
        }
        let (left, right) = if prefers_ratio(&left) || prefers_ratio(&right) {
            drop_ratio_preference(op, left, right)
        } else {
            (left, right)
        };
        let l_dimless = left.is_dimensionless();
        let r_dimless = right.is_dimensionless();
        let preferred = if left.preferred.is_some() && r_dimless && right.preferred.is_none() {
            left.preferred
        } else if right.preferred.is_some() && l_dimless && left.preferred.is_none() {
            right.preferred
        } else if l_dimless && left.preferred.is_none() {
            right.preferred
        } else if r_dimless && right.preferred.is_none() {
            left.preferred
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
        return Ok(Quantity {
            si_value: left.si_value * right.si_value,
            dims: dims_add(left.dims, right.dims, 1),
            opaque: opaque_add(&left.opaque, &right.opaque, 1),
            preferred,
            affine: None,
            affine_kind,
            converts: left.converts != right.converts,
        });
    }

    if op == "/" {
        if left.affine.is_some() || right.affine.is_some() {
            return Err("affine units cannot be divided".to_string());
        }
        if right.si_value == 0.0 {
            return Err("cannot divide by zero".to_string());
        }
        let (left, right) = if prefers_ratio(&left) || prefers_ratio(&right) {
            drop_ratio_preference(op, left, right)
        } else {
            (left, right)
        };
        let r_plain = right.is_dimensionless() && right.preferred.is_none();
        let converts = left.converts && right.preferred.is_none();
        return Ok(Quantity {
            si_value: left.si_value / right.si_value,
            dims: dims_add(left.dims, right.dims, -1),
            opaque: opaque_add(&left.opaque, &right.opaque, -1),
            preferred: if r_plain { left.preferred } else { None },
            affine: None,
            affine_kind: if r_plain { left.affine_kind } else { None },
            converts,
        });
    }

    if op == "^" {
        if left.affine.is_some() {
            return Err("affine units cannot be raised to a power".to_string());
        }
        if !right.is_dimensionless() {
            return Err("exponent must be dimensionless".to_string());
        }
        let exp = right.si_value;
        let is_int_exp = exp.is_finite() && exp == exp.round();
        if !left.is_dimensionless() && !is_int_exp {
            return Err("a unit may only be raised to an integer power".to_string());
        }
        if left.si_value < 0.0 && !is_int_exp {
            return Err(
                "a negative base requires an integer exponent; use root for real odd roots"
                    .to_string(),
            );
        }
        if left.si_value == 0.0 && exp < 0.0 {
            return Err("cannot raise zero to a negative power".to_string());
        }
        if left.si_value == 0.0 && exp == 0.0 {
            return Err("zero to the power of zero is undefined".to_string());
        }
        let (dims, opaque) = if left.is_dimensionless() {
            (ZERO_DIM, Vec::new())
        } else {
            if exp.abs() > 1e15 {
                return Err(OVERFLOW_MESSAGE.to_string());
            }
            let exp_i = exp as i64;
            let d = dims_scale(left.dims, exp_i).ok_or_else(|| OVERFLOW_MESSAGE.to_string())?;
            let o = if left.opaque.is_empty() {
                Vec::new()
            } else {
                opaque_scale(&left.opaque, exp_i).ok_or_else(|| OVERFLOW_MESSAGE.to_string())?
            };
            (d, o)
        };
        // Same branches as Typst's `calc.pow` with a float exponent, which
        // 0.54.0 called: `exp` for base e, `exp2` for base 2, else `powf`.
        let base = left.si_value;
        let pow_val = if base == std::f64::consts::E {
            exp.exp()
        } else if base == 2.0 {
            exp.exp2()
        } else {
            float_pow(base, exp)
        };
        return Ok(Quantity {
            si_value: pow_val,
            dims,
            opaque,
            preferred: None,
            affine: None,
            affine_kind: None,
            converts: false,
        });
    }

    Err(format!("unsupported operator `{}`", op))
}

fn special_angle_sines(index: usize) -> f64 {
    let s6 = 6.0f64.sqrt();
    let s2 = 2.0f64.sqrt();
    let s3 = 3.0f64.sqrt();
    let table: [f64; 24] = [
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
    table[index]
}

fn special_angle_tangents(index: usize) -> f64 {
    let s3 = 3.0f64.sqrt();
    let table: [f64; 24] = [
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
    table[index]
}

fn special_angle_value(name: &str, angle: f64) -> Result<Option<f64>, String> {
    if !angle.is_finite() {
        return Ok(None);
    }
    let reduced = ((angle * 180.0 / std::f64::consts::PI) % 360.0 + 360.0) % 360.0;
    let step = (reduced / 15.0).round();
    if !((step * 15.0 - reduced).abs() <= 0.000000001) {
        return Ok(None);
    }
    let index = (step % 24.0) as usize;
    match name {
        "sin" => Ok(Some(special_angle_sines(index))),
        "cos" => Ok(Some(special_angle_sines((6 + 24 - index) % 24))),
        "tan" => {
            if index == 6 || index == 18 {
                Err("`tan` is undefined at odd multiples of 90 degrees".to_string())
            } else {
                Ok(Some(special_angle_tangents(index)))
            }
        }
        _ => Ok(None),
    }
}

fn apply_logarithm(name: &str, arg: &Quantity, base: &Quantity) -> Result<Quantity, String> {
    if !arg.is_dimensionless() {
        return Err(format!("`{}` requires a dimensionless number", name));
    }
    if arg.si_value <= 0.0 {
        return Err(format!("`{}` requires a positive number", name));
    }
    if !base.is_dimensionless() || base.si_value <= 0.0 || base.si_value == 1.0 {
        return Err("`log` requires a positive, dimensionless base other than 1".to_string());
    }
    Ok(Quantity::scalar(arg.si_value.ln() / base.si_value.ln()))
}

fn apply_function(name: &str, arg: &Quantity) -> Result<Quantity, String> {
    if name == "ln" {
        return apply_logarithm(name, arg, &Quantity::scalar(std::f64::consts::E));
    }
    let canonical = match name {
        "arcsin" => "asin",
        "arccos" => "acos",
        "arctan" => "atan",
        _ => name,
    };
    if !arg.is_dimensionless() {
        let req = if INVERSE_TRIG_FUNCTIONS.contains(&canonical) {
            "a dimensionless number"
        } else {
            "a dimensionless angle"
        };
        return Err(format!("`{}` requires {}", name, req));
    }
    if matches!(canonical, "asin" | "acos") && arg.si_value.abs() > 1.0 {
        return Err(format!("`{}` requires a value from -1 to 1", name));
    }
    if INVERSE_TRIG_FUNCTIONS.contains(&canonical) {
        let angle = match canonical {
            "asin" => arg.si_value.asin(),
            "acos" => arg.si_value.acos(),
            _ => arg.si_value.atan(),
        };
        return Ok(Quantity {
            si_value: angle,
            dims: ZERO_DIM,
            preferred: Some("degree".to_string()),
            affine: None,
            affine_kind: None,
            opaque: Vec::new(),
            converts: false,
        });
    }
    // A percentage is still a plain number, so it is read in degrees too.
    let angle = if arg.preferred.is_none() || prefers_ratio(arg) {
        arg.si_value * std::f64::consts::PI / 180.0
    } else {
        arg.si_value
    };
    let val = if let Some(s) = special_angle_value(name, angle)? {
        s
    } else {
        match name {
            "sin" => angle.sin(),
            "cos" => angle.cos(),
            "tan" => angle.tan(),
            _ => return Err(format!("unsupported function `{}`", name)),
        }
    };
    Ok(Quantity::scalar(val))
}

fn apply_atan2(y: &Quantity, x: &Quantity) -> Result<Quantity, String> {
    if y.dims != x.dims || !opaque_eq(&y.opaque, &x.opaque) {
        return Err("`atan2` requires compatible y and x values".to_string());
    }
    if y.si_value == 0.0 && x.si_value == 0.0 {
        return Err("`atan2` is undefined when y and x are both zero".to_string());
    }
    // Note: Typst's `calc.atan2(x, y)` maps to Rust's `y.atan2(x)`.
    Ok(Quantity {
        si_value: y.si_value.atan2(x.si_value),
        dims: ZERO_DIM,
        preferred: Some("degree".to_string()),
        affine: None,
        affine_kind: None,
        opaque: Vec::new(),
        converts: false,
    })
}

fn apply_rounding(
    name: &str,
    arg: &Quantity,
    preferred_unit: Option<&Quantity>,
) -> Result<Quantity, String> {
    let scale = match preferred_unit {
        None => 1.0,
        Some(pu) => match pu.affine {
            None => pu.si_value,
            Some((sc, _)) => sc,
        },
    };
    let offset = match preferred_unit {
        None => 0.0,
        Some(pu) => match pu.affine {
            None => 0.0,
            Some((_, off)) => {
                if arg.affine_kind == Some(AffineKind::Difference) {
                    0.0
                } else {
                    off
                }
            }
        },
    };
    let val = (arg.si_value - offset) / scale;
    let rounded = if val.abs() >= 9007199254740992.0 {
        val
    } else {
        match name {
            "floor" => val.floor(),
            "ceil" => val.ceil(),
            "round" => val.round(),
            _ => return Err(format!("unsupported rounding function `{}`", name)),
        }
    };
    Ok(Quantity {
        si_value: rounded * scale + offset,
        dims: arg.dims,
        preferred: arg.preferred.clone(),
        affine: None,
        affine_kind: arg.affine_kind,
        opaque: arg.opaque.clone(),
        converts: false,
    })
}

fn apply_absolute(arg: &Quantity) -> Quantity {
    Quantity {
        si_value: arg.si_value.abs(),
        dims: arg.dims,
        preferred: arg.preferred.clone(),
        affine: None,
        affine_kind: arg.affine_kind,
        opaque: arg.opaque.clone(),
        converts: false,
    }
}

fn apply_root(index: &Quantity, radicand: &Quantity) -> Result<Quantity, String> {
    if !index.is_dimensionless() || index.preferred.is_some() {
        return Err("root index must be dimensionless".to_string());
    }
    let degree = index.si_value;
    if degree == 0.0 {
        return Err("root index must not be zero".to_string());
    }
    if !degree.is_finite() || degree != degree.round() {
        return Err("root index must be an integer".to_string());
    }
    if degree.abs() > 1e15 {
        // Every IEEE-754 f64 with |degree| > 2^53 is even; any non-zero dimension cannot be divisible.
        if radicand.si_value < 0.0 {
            return Err("an even root of a negative number is not real".to_string());
        }
        if radicand.dims != ZERO_DIM {
            return Err("unit dimensions must be divisible by the root index".to_string());
        }
        if !radicand.opaque.is_empty() {
            return Err("custom-unit dimensions must be divisible by the root index".to_string());
        }
        if radicand.si_value == 0.0 && degree < 0.0 {
            return Err("cannot take a negative-index root of zero".to_string());
        }
        let mag = if degree == 2.0 {
        radicand.si_value.abs().sqrt()
    } else {
        radicand.si_value.abs().powf(1.0 / degree)
    };
        return Ok(Quantity::scalar(mag));
    }
    let degree_i = degree as i64;
    if radicand.si_value < 0.0 && (degree_i.unsigned_abs() % 2 == 0) {
        return Err("an even root of a negative number is not real".to_string());
    }
    for exp in radicand.dims {
        if exp % degree_i != 0 {
            return Err("unit dimensions must be divisible by the root index".to_string());
        }
    }
    for (_, exp) in &radicand.opaque {
        if exp % degree_i != 0 {
            return Err("custom-unit dimensions must be divisible by the root index".to_string());
        }
    }
    if radicand.si_value == 0.0 && degree < 0.0 {
        return Err("cannot take a negative-index root of zero".to_string());
    }
    let mag = if degree == 2.0 {
        radicand.si_value.abs().sqrt()
    } else {
        radicand.si_value.abs().powf(1.0 / degree)
    };
    Ok(Quantity {
        si_value: if radicand.si_value < 0.0 { -mag } else { mag },
        dims: dims_div(radicand.dims, degree_i),
        preferred: None,
        affine: None,
        affine_kind: None,
        opaque: opaque_div(&radicand.opaque, degree_i),
        converts: false,
    })
}

fn precedence(op: &str) -> Option<u8> {
    match op {
        "+" | "-" => Some(1),
        "*" | "/" => Some(2),
        "^" => Some(3),
        _ => None,
    }
}

pub struct ParseOptions<'a> {
    pub scope: &'a OrderedScope,
    pub unloaded: &'a HashSet<String>,
    pub aliases: &'a HashMap<String, String>,
    pub custom_units: bool,
    pub override_opaque: bool,
    pub strict_units: bool,
}

pub fn parse(raw_tokens: &[String], opts: &ParseOptions) -> Result<Quantity, String> {
    let refs: Vec<&str> = raw_tokens
        .iter()
        .map(|t| if t == "×" { "*" } else { t.as_str() })
        .collect();
    parse_refs(&refs, opts)
}

pub fn parse_refs(tokens: &[&str], opts: &ParseOptions) -> Result<Quantity, String> {
    let mut scope = normalize_scope_fast(opts.scope)?;
    if opts.override_opaque {
        scope.strip_opaque();
    }
    let (result, pos) = parse_expression(tokens, 0, 0, &scope, opts)?;
    if pos != tokens.len() {
        return Err(format!("unexpected token `{}`", tokens[pos]));
    }
    Ok(result)
}

#[inline]
pub fn unquoted_token(token: &str) -> &str {
    if is_quoted_unit(token) { quoted_unit_name(token) } else { token }
}

// The position after `12 %`, or none when the unit does not belong to the
// number alone, as in `1/12 %`, `2^12 %`, and `12 %^2`.
fn ratio_literal_end(tokens: &[&str], position: usize) -> Option<usize> {
    let mut after = position + 1;
    if tokens.get(after) == Some(&"*") {
        after += 1;
    }
    if !tokens.get(after).map_or(false, |t| is_ratio_unit(unquoted_token(t))) {
        return None;
    }
    let mut before = position as isize - 1;
    while before >= 0 && matches!(tokens[before as usize], "+" | "-") {
        before -= 1;
    }
    if before >= 0 && matches!(tokens[before as usize], "/" | "^") {
        return None;
    }
    if tokens.get(after + 1) == Some(&"^") {
        return None;
    }
    Some(after + 1)
}

// The parser recurses once per nesting level. Wasm traps with an unhelpful
// "out of bounds memory access" when the stack runs out, so stop well before.
// 0.54.0 already failed far below this with Typst's call-depth limit.
const MAX_PARSE_DEPTH: u32 = 256;
static PARSE_DEPTH: core::sync::atomic::AtomicU32 = core::sync::atomic::AtomicU32::new(0);

/// Called at the start of every exported call, since a trap in an earlier
/// call can leave the counter raised.
pub fn reset_parse_depth() {
    PARSE_DEPTH.store(0, core::sync::atomic::Ordering::Relaxed);
}

struct DepthGuard;
impl DepthGuard {
    fn enter() -> Result<Self, String> {
        // The guard also undoes the count when the limit is reached.
        let guard = DepthGuard;
        if PARSE_DEPTH.fetch_add(1, core::sync::atomic::Ordering::Relaxed) >= MAX_PARSE_DEPTH {
            return Err("the expression is nested too deeply".to_string());
        }
        Ok(guard)
    }
}
impl Drop for DepthGuard {
    fn drop(&mut self) {
        PARSE_DEPTH.fetch_sub(1, core::sync::atomic::Ordering::Relaxed);
    }
}

fn parse_expression(
    tokens: &[&str],
    pos: usize,
    minimum: u8,
    scope: &NormScope<'_>,
    opts: &ParseOptions,
) -> Result<(Quantity, usize), String> {
    let _guard = DepthGuard::enter()?;
    parse_expression_inner(tokens, pos, minimum, scope, opts)
}

fn parse_expression_inner(
    tokens: &[&str],
    mut pos: usize,
    minimum: u8,
    scope: &NormScope<'_>,
    opts: &ParseOptions,
) -> Result<(Quantity, usize), String> {
    if pos >= tokens.len() {
        return Err("expected a number, variable, unit, or parenthesis".to_string());
    }
    let token = tokens[pos];
    let mut left: Quantity;

    if is_math_function(token) {
        if pos + 1 >= tokens.len() || tokens[pos + 1] != "(" {
            return Err(format!("`{}` must be followed by parentheses", token));
        }
        let (first, next) = parse_expression(tokens, pos + 2, 0, scope, opts)?;
        if token == "log" && (next >= tokens.len() || tokens[next] != ",") {
            return Err(
                "`log(x)` without a base is ambiguous; use `ln(x)`, `log_10(x)`, or `log_b(x)`"
                    .to_string(),
            );
        }
        if matches!(token, "root" | "atan2" | "log") {
            if next >= tokens.len() || tokens[next] != "," {
                let args = if token == "root" {
                    "an index and a radicand"
                } else {
                    "y and x arguments"
                };
                return Err(format!("`{}` requires {}", token, args));
            }
            let (second, closing) = parse_expression(tokens, next + 1, 0, scope, opts)?;
            if closing >= tokens.len() || tokens[closing] != ")" {
                return Err(format!("missing closing parenthesis after `{}`", token));
            }
            left = match token {
                "root" => apply_root(&first, &second)?,
                "log" => apply_logarithm(token, &first, &second)?,
                _ => apply_atan2(&first, &second)?,
            };
            pos = closing + 1;
        } else {
            if next >= tokens.len() || tokens[next] != ")" {
                return Err(format!("missing closing parenthesis after `{}`", token));
            }
            left = if token == "sqrt" {
                apply_root(&Quantity::scalar(2.0), &first)?
            } else if token == "abs" {
                apply_absolute(&first)
            } else if is_rounding_function(token) {
                let preferred_unit = if let Some(ref pref) = first.preferred {
                    if first.opaque.is_empty() {
                        let pt = tokenize(pref).map_err(hard_error)?;
                        let pu = parse_output_unit(&pt, opts.aliases, opts.strict_units)?;
                        Some(pu)
                    } else {
                        None
                    }
                } else {
                    None
                };
                apply_rounding(token, &first, preferred_unit.as_ref())?
            } else {
                apply_function(token, &first)?
            };
            pos = next + 1;
        }
    } else if token == "+" || token == "-" {
        let (operand, next) = parse_expression(tokens, pos + 1, 3, scope, opts)?;
        left = if token == "-" {
            Quantity {
                si_value: -operand.si_value,
                dims: operand.dims,
                preferred: operand.preferred,
                affine: None,
                affine_kind: operand.affine_kind,
                opaque: operand.opaque,
                converts: false,
            }
        } else {
            operand
        };
        pos = next;
    } else if token == "(" {
        let (inside, next) = parse_expression(tokens, pos + 1, 0, scope, opts)?;
        if next >= tokens.len() || tokens[next] != ")" {
            return Err("missing closing parenthesis".to_string());
        }
        left = inside;
        pos = next + 1;
    } else if is_number(token) {
        let val = parse_f64_token(token).unwrap_or(f64::INFINITY);
        if !is_finite_number(val) {
            return Err(format!("the number `{}` is too large to calculate", token));
        }
        left = Quantity::scalar(val);
        if let Some(end) = ratio_literal_end(tokens, pos) {
            let ratio = unquoted_token(tokens[end - 1]);
            let value = val * resolve_unit(ratio).map_or(1.0, |u| u.scale);
            left.si_value = value;
            left.preferred = Some(ratio.to_string());
            left.converts = value == 1.0;
            pos = end;
        } else {
            pos += 1;
        }
    } else if is_name(token) || is_quoted_unit(token) || is_text_unit(token) {
        let symbolic = is_text_unit(token);
        let quoted = is_quoted_unit(token);
        let unit_name_ref = if symbolic {
            text_unit_name(token)
        } else if quoted {
            let q = quoted_unit_name(token);
            if q == "Omega" { "Ω" } else { q }
        } else {
            token
        };
        if symbolic && opts.custom_units {
            left = Quantity {
                si_value: 1.0,
                dims: ZERO_DIM,
                preferred: Some(token.to_string()),
                affine: None,
                affine_kind: None,
                opaque: Vec::new(),
                converts: false,
            };
        } else if quoted
            && resolve_unit_with_aliases(unit_name_ref, opts.aliases).is_none()
            && scope.contains_key(unit_name_ref)
        {
            left = scope.get(unit_name_ref).unwrap().clone();
        } else if let Some(v) = scope.get(token) {
            left = v.clone();
        } else if opts.unloaded.contains(token) {
            return Err(format!("`{}` is not set", token));
        } else {
            let resolved_name = opts
                .aliases
                .get(unit_name_ref)
                .map(|s| s.as_str())
                .unwrap_or(unit_name_ref);
            if let Some(u) = resolve_unit(resolved_name) {
                let affine = if u.offset == 0.0 {
                    None
                } else {
                    Some((u.scale, u.offset))
                };
                left = Quantity {
                    si_value: u.scale + u.offset,
                    dims: u.dims,
                    preferred: Some(unit_name_ref.to_string()),
                    affine,
                    affine_kind: None,
                    opaque: Vec::new(),
                    converts: is_ratio_unit(unit_name_ref),
                };
            } else if quoted && opts.custom_units && opts.strict_units {
                return Err(format!(
                    "unknown unit `{}`; use text-unit for a display-only label",
                    unit_name_ref
                ));
            } else if quoted && opts.custom_units {
                left = Quantity {
                    si_value: 1.0,
                    dims: ZERO_DIM,
                    preferred: Some(token.to_string()),
                    affine: None,
                    affine_kind: None,
                    opaque: Vec::new(),
                    converts: false,
                };
            } else if quoted && opts.override_opaque {
                left = Quantity::scalar(1.0);
            } else if quoted && opts.strict_units {
                return Err(format!(
                    "unknown unit `{}`; strict-units rejects opaque custom units",
                    unit_name_ref
                ));
            } else if quoted {
                left = Quantity {
                    si_value: 1.0,
                    dims: ZERO_DIM,
                    preferred: Some(unit_name_ref.to_string()),
                    affine: None,
                    affine_kind: None,
                    opaque: vec![(unit_name_ref.to_string(), 1)],
                    converts: false,
                };
            } else {
                return Err(format!("unknown variable or unit `{}`", token));
            }
        }
        pos += 1;
    } else {
        return Err(format!("unexpected token `{}`", token));
    }

    while pos < tokens.len() {
        let op = tokens[pos];
        if op == ")" {
            break;
        }
        let Some(op_prec) = precedence(op) else {
            break;
        };
        if op_prec < minimum {
            break;
        }
        let next_min = if op == "^" { op_prec } else { op_prec + 1 };
        let (right, next) = parse_expression(tokens, pos + 1, next_min, scope, opts)?;
        left = apply_op(op, left, right)?;
        if !is_finite_number(left.si_value) {
            return Err(OVERFLOW_MESSAGE.to_string());
        }
        pos = next;
    }
    Ok((left, pos))
}

pub fn parse_output_unit(
    tokens: &[String],
    aliases: &HashMap<String, String>,
    strict_units: bool,
) -> Result<Quantity, String> {
    // Fast path for a single plain unit name (e.g., `N`, `J`, `W`, `kg`, `m`, `s`).
    if tokens.len() == 1 {
        let tok = &tokens[0];
        if is_name(tok) && !is_math_function(tok) {
            let resolved_name = aliases.get(tok).map(|s| s.as_str()).unwrap_or(tok.as_str());
            if let Some(u) = resolve_unit(resolved_name) {
                return Ok(Quantity {
                    si_value: u.scale + u.offset,
                    dims: u.dims,
                    preferred: Some(tok.clone()),
                    affine: if u.offset == 0.0 {
                        None
                    } else {
                        Some((u.scale, u.offset))
                    },
                    affine_kind: None,
                    opaque: Vec::new(),
                    converts: false,
                });
            }
        }
    }
    let empty_scope = Vec::new();
    let empty_unloaded = fast_set();
    let opts = ParseOptions {
        scope: &empty_scope,
        unloaded: &empty_unloaded,
        aliases,
        custom_units: true,
        override_opaque: false,
        strict_units,
    };
    parse_refs(&add_implicit_multiplication_refs(tokens), &opts)
}

#[derive(Clone, Debug)]
pub enum SizeInput {
    None,
    Number(f64),
    Source { text: String, is_math: bool },
    /// A value of the wrong type, reported when the equation is calculated.
    Invalid(String),
}

pub fn normalize_size(size: &SizeInput) -> Result<Option<(f64, Option<String>)>, String> {
    match size {
        SizeInput::None => Ok(None),
        SizeInput::Invalid(message) => Err(message.clone()),
        SizeInput::Number(v) => {
            if *v <= 0.0 {
                return Err("size must be greater than zero".to_string());
            }
            if !is_finite_number(*v) {
                return Err("size is too large".to_string());
            }
            Ok(Some((*v, None)))
        }
        SizeInput::Source { text, is_math } => {
            let source = if *is_math {
                decode_math_ast(text, false).map_err(hard_error)?
            } else {
                text.trim().to_string()
            };
            let tokens = tokenize(&source).map_err(hard_error)?;
            let empty_scope = Vec::new();
            let empty_unloaded = fast_set();
            let empty_aliases = fast_map();
            let opts = ParseOptions {
                scope: &empty_scope,
                unloaded: &empty_unloaded,
                aliases: &empty_aliases,
                custom_units: false,
                override_opaque: false,
                strict_units: false,
            };
            let parsed = parse_refs(&add_implicit_multiplication_refs(&tokens), &opts)?;
            if !parsed.is_dimensionless() {
                return Err("size must not contain a physical unit".to_string());
            }
            let compact: String = source.chars().filter(|c| !c.is_whitespace()).collect();
            let notation = match_scientific_size(&compact);
            let value = parsed.si_value;
            if value <= 0.0 {
                return Err("size must be greater than zero".to_string());
            }
            if !is_finite_number(value) {
                return Err("size is too large".to_string());
            }
            Ok(Some((value, notation)))
        }
    }
}

/// Match `^(?:([0-9]+(?:\.[0-9]*)?|\.[0-9]+)\*)?10\^\(?(-?[0-9]+)\)?$`
fn match_scientific_size(compact: &str) -> Option<String> {
    let idx = compact.find("10^")?;
    let prefix = &compact[..idx];
    let coeff = if prefix.is_empty() {
        None
    } else if let Some(c) = prefix.strip_suffix('*') {
        if !c.is_empty() && is_plain_decimal(c) {
            Some(c)
        } else {
            return None;
        }
    } else {
        return None;
    };
    let mut rest = &compact[idx + 3..];
    if let Some(r) = rest.strip_prefix('(') {
        rest = r;
    }
    if let Some(r) = rest.strip_suffix(')') {
        rest = r;
    }
    let exp_digits = rest.strip_prefix('-').unwrap_or(rest);
    if exp_digits.is_empty() || !exp_digits.bytes().all(|b| b.is_ascii_digit()) {
        return None;
    }
    let exp = rest;
    let coeff_is_one = match coeff {
        None => true,
        Some(c) => c.parse::<f64>().ok() == Some(1.0),
    };
    if coeff_is_one {
        Some(format!("10^({})", exp))
    } else {
        Some(format!("({}*10^({}))", coeff.unwrap(), exp))
    }
}

fn is_plain_decimal(s: &str) -> bool {
    let bytes = s.as_bytes();
    if bytes.is_empty() {
        return false;
    }
    let mut i = 0;
    let mut has_d = false;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        has_d = true;
        i += 1;
    }
    if i < bytes.len() && bytes[i] == b'.' {
        i += 1;
        let frac_start = i;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            i += 1;
        }
        if !has_d && i == frac_start {
            return false;
        }
        has_d = true;
    }
    has_d && i == bytes.len()
}

#[derive(Clone, Debug)]
pub enum UnitInput {
    None,
    Source { text: String, is_math: bool },
}

pub struct CalcRequest<'a> {
    pub source: &'a str,
    pub source_is_math: bool,
    pub prepared_tokens: Option<&'a [String]>,
    pub precision: Precision,
    pub scope: &'a OrderedScope,
    pub unit: &'a UnitInput,
    pub size: &'a SizeInput,
    pub block: bool,
    pub unloaded: &'a HashSet<String>,
    pub aliases: &'a HashMap<String, String>,
    pub strict_units: bool,
    pub render: bool,
    pub approx: ApproxMode,
}

pub fn paired_sign_branches(tokens: &[String]) -> (Vec<String>, Vec<String>) {
    let plus = tokens
        .iter()
        .map(|t| match t.as_str() {
            "±" => "+".to_string(),
            "∓" => "-".to_string(),
            _ => t.clone(),
        })
        .collect();
    let minus = tokens
        .iter()
        .map(|t| match t.as_str() {
            "±" => "-".to_string(),
            "∓" => "+".to_string(),
            _ => t.clone(),
        })
        .collect();
    (plus, minus)
}

pub fn strip_outer_quotes_in_unit(s: &str) -> String {
    // Replaces `"([^"]*)"` with `$1`, matching math-once.typ:6337.
    let mut out = String::with_capacity(s.len());
    let mut chars = s.chars().peekable();
    while let Some(c) = chars.next() {
        if c == '"' {
            let mut inner = String::new();
            let mut closed = false;
            while let Some(ic) = chars.next() {
                if ic == '"' {
                    closed = true;
                    break;
                }
                inner.push(ic);
            }
            if closed {
                out.push_str(&inner);
            } else {
                out.push('"');
                out.push_str(&inner);
            }
        } else {
            out.push(c);
        }
    }
    out
}

pub const WRITTEN_RESULT_MESSAGE: &str =
    "leave out the typed result after `=`; only an output unit can follow, such as `= %`";

// Tell a written result (`= 80 %`, `= 0.034 = 3.4 %`) from an output unit
// (`= %`, `= m^2`, `= 1/m`, `= 10^3 J`). Only the result has a number of its own.
pub fn has_written_result(tokens: &[String]) -> bool {
    let mut depth = 0i32;
    let mut after_equals = false;
    let mut powers_of_ten = false;
    let mut names = false;
    for (index, token) in tokens.iter().enumerate() {
        if token == "(" {
            depth += 1;
        }
        if token == ")" {
            depth -= 1;
        }
        if token == "=" && depth == 0 {
            if powers_of_ten && !names {
                return true;
            }
            after_equals = true;
            powers_of_ten = false;
            names = false;
        } else if after_equals && is_number(token) {
            let mut before = index as isize - 1;
            while before >= 0 && matches!(tokens[before as usize].as_str(), "(" | "+" | "-") {
                before -= 1;
            }
            if before >= 0 && tokens[before as usize] == "^" {
                continue;
            }
            let mut after = index + 1;
            while tokens.get(after).map_or(false, |t| t == ")") {
                after += 1;
            }
            let next = tokens.get(after).map(|t| t.as_str());
            if token == "10" && next == Some("^") {
                powers_of_ten = true;
            } else if !(token == "1" && next == Some("/")) {
                return true;
            }
        } else if is_name(unquoted_token(token)) {
            names = true;
        }
    }
    powers_of_ten && !names
}

// `100 ± 5 %` usually means 5 % of 100, but adding the ratio gives 100 ± 0.05.
// Refuse it instead of guessing. `20 % ± 5 %` and `1 ± 5 %` have one meaning.
pub fn has_ambiguous_tolerance(tokens: &[String], opts: &ParseOptions) -> bool {
    for (index, token) in tokens.iter().enumerate() {
        if !matches!(token.as_str(), "±" | "∓") {
            continue;
        }
        let mut start = index;
        let mut depth = 0i32;
        while start > 0 {
            let previous = tokens[start - 1].as_str();
            if previous == ")" {
                depth += 1;
            }
            if matches!(previous, "(" | ",") && depth == 0 {
                break;
            }
            if previous == "(" {
                depth -= 1;
            }
            start -= 1;
        }
        let mut end = index + 1;
        while end < tokens.len() {
            let next = tokens[end].as_str();
            if depth == 0 && matches!(next, ")" | "," | "+" | "-" | "±" | "∓") {
                break;
            }
            if next == "(" {
                depth += 1;
            }
            if next == ")" {
                depth -= 1;
            }
            end += 1;
        }
        let base_side = &tokens[start..index];
        let tolerance_side = &tokens[index + 1..end];
        if base_side.is_empty() || tolerance_side.is_empty() || (base_side.len() == 1 && base_side[0] == "1") {
            continue;
        }
        let parse_side = |side: &[String]| {
            let (plus, _) = paired_sign_branches(side);
            parse(&add_implicit_multiplication(&plus), opts)
        };
        let (Ok(base), Ok(tolerance)) = (parse_side(base_side), parse_side(tolerance_side)) else {
            continue;
        };
        if prefers_ratio(&tolerance) && !prefers_ratio(&base) {
            return true;
        }
    }
    false
}

pub fn calculate_core(req: &CalcRequest) -> Result<EvalOutcome, String> {
    let norm_size = normalize_size(req.size)?;
    let size = norm_size.as_ref().map(|(v, _)| *v);
    let size_notation = norm_size.as_ref().and_then(|(_, n)| n.clone());

    let decoded_source: String;
    let source_str: &str;
    let owned_tokens: Vec<String>;
    let raw_tokens_init: &[String];
    if let Some(prep) = req.prepared_tokens {
        source_str = req.source;
        raw_tokens_init = prep;
    } else {
        decoded_source = if req.source_is_math {
            decode_math_ast(req.source, true)?
        } else {
            req.source.trim().to_string()
        };
        source_str = &decoded_source;
        owned_tokens = tokenize(source_str)?;
        raw_tokens_init = &owned_tokens;
    }

    let abs_owned: Vec<String>;
    let raw_tokens: &[String] = if raw_tokens_init.iter().any(|t| t == "|") {
        if let Some(abs_toks) = absolute_value_tokens(raw_tokens_init) {
            abs_owned = abs_toks;
            &abs_owned
        } else {
            raw_tokens_init
        }
    } else {
        raw_tokens_init
    };
    if raw_tokens.iter().any(|t| t == DOT_PRODUCT_TOKEN) {
        return Err(DOT_PRODUCT_MESSAGE.to_string());
    }
    if raw_tokens.iter().any(|t| is_display_only_token(t)) {
        return Err(
            "display-only mathematical symbols cannot be evaluated as one numeric value"
                .to_string(),
        );
    }
    if raw_tokens.iter().any(|t| t == "=") && has_written_result(raw_tokens) {
        return Err(WRITTEN_RESULT_MESSAGE.to_string());
    }

    let mut depth = 0i32;
    let mut conversion_index: Option<usize> = None;
    for (idx, tok) in raw_tokens.iter().enumerate() {
        if tok == "(" {
            depth += 1;
        } else if tok == ")" {
            depth -= 1;
        }
        if matches!(tok.as_str(), "to" | "=") && depth == 0 {
            if conversion_index.is_some() {
                return Err("only one output-unit separator is allowed".to_string());
            }
            conversion_index = Some(idx);
        }
    }
    if depth != 0 {
        return Err("unbalanced parentheses".to_string());
    }
    let has_unit_arg = !matches!(req.unit, UnitInput::None);
    if conversion_index.is_some() && has_unit_arg {
        return Err("use only one of `to`, `=`, or `unit`".to_string());
    }
    if size.is_some() && conversion_index.is_some() {
        return Err("use `size` with the `unit` parameter, not with `to` or `=`".to_string());
    }

    let expression_tokens: &[String] = match conversion_index {
        None => raw_tokens,
        Some(idx) => &raw_tokens[..idx],
    };
    let mut target_tokens: Option<Vec<String>> = if let Some(idx) = conversion_index {
        let toks = raw_tokens[idx + 1..].to_vec();
        Some(if req.source_is_math {
            normalize_math_unit_tokens(&toks)
        } else {
            toks
        })
    } else if let UnitInput::Source { text, is_math } = req.unit {
        let u_src = if *is_math {
            decode_math_ast(text, true).map_err(hard_error)?
        } else {
            text.trim().to_string()
        };
        if is_name(&u_src)
            && u_src != "Omega"
            && !u_src.contains('_')
            && symbol_by_name(&u_src).is_none()
        {
            Some(vec![u_src])
        } else {
            let toks = compact_unit_tokens(&tokenize(&u_src).map_err(hard_error)?);
            Some(if *is_math {
                normalize_math_unit_tokens(&toks)
            } else {
                toks
            })
        }
    } else {
        None
    };

    if expression_tokens.is_empty() {
        return Err("missing expression before output conversion".to_string());
    }
    if let Some(ref tt) = target_tokens {
        if tt.is_empty() {
            return Err("missing output unit".to_string());
        }
    }

    if expression_tokens
        .iter()
        .any(|t| matches!(t.as_str(), "±" | "∓"))
    {
        let tolerance_opts = ParseOptions {
            scope: req.scope,
            unloaded: req.unloaded,
            aliases: req.aliases,
            custom_units: false,
            override_opaque: false,
            strict_units: req.strict_units,
        };
        if has_ambiguous_tolerance(expression_tokens, &tolerance_opts) {
            return Err("`±` with a percentage of another value is ambiguous; write a relative tolerance as a factor, such as `100 * (1 ± 5 %)`".to_string());
        }
        let (b1, b2) = paired_sign_branches(&raw_tokens);
        let mut branches = Vec::with_capacity(2);
        for bt in [b1, b2] {
            let b_src = bt.join(" ");
            let sub = calculate_core(&CalcRequest {
                source: &b_src,
                source_is_math: false,
                prepared_tokens: None,
                precision: req.precision,
                scope: req.scope,
                unit: req.unit,
                size: req.size,
                block: false,
                unloaded: req.unloaded,
                aliases: req.aliases,
                strict_units: req.strict_units,
                render: true,
                approx: ApproxMode::False,
            })?;
            match sub {
                EvalOutcome::Scalar(sr) => branches.push(sr),
                _ => return Err("unexpected non-scalar branch".to_string()),
            }
        }
        let mut alt = AlternativesResult {
            branches,
            source: source_str.to_string(),
            display_math: None,
            display_block: req.block,
            variable: None,
            unloaded: false,
        };
        if req.render {
            let expr_math = crate::render::render_tokens_to_math(
                &expression_tokens,
                req.scope,
                req.aliases,
            );
            let rounded = crate::render::alternatives_rounded(&alt);
            let sign = crate::render::result_sign_math(req.approx, rounded);
            let res_math = crate::render::render_alternatives_to_math(&alt, req.aliases, true);
            alt.display_math = Some(format!(
                "{}#h(0.25em);{}#h(0.25em);{}",
                expr_math, sign, res_math
            ));
        }
        return Ok(EvalOutcome::Alternatives(alt));
    }

    let written_tokens: &[String] = expression_tokens;
    let resolved_get;
    let (mut expression_tokens, mut scope): (std::borrow::Cow<[String]>, std::borrow::Cow<OrderedScope>) =
        if uses_builtin_get(expression_tokens, req.scope) {
            resolved_get = resolve_get(
                expression_tokens,
                req.precision,
                req.scope,
                req.aliases,
                req.unloaded,
                req.strict_units,
            )?;
            (
                std::borrow::Cow::Borrowed(resolved_get.0.as_slice()),
                std::borrow::Cow::Owned(numeric_scope(&resolved_get.1)),
            )
        } else {
            (
                std::borrow::Cow::Borrowed(expression_tokens),
                std::borrow::Cow::Borrowed(req.scope),
            )
        };
    if expression_tokens.iter().any(|t| t == "get") {
        if let Some(user_get) = scope_get(&scope, "get").cloned() {
            // A variable named `get` multiplies a bracket after it, as other names do.
            let name = "mathoncegetvalue";
            expression_tokens = std::borrow::Cow::Owned(
                expression_tokens
                    .iter()
                    .map(|t| if t == "get" { name.to_string() } else { t.clone() })
                    .collect(),
            );
            scope_insert(scope.to_mut(), name.to_string(), user_get);
        }
    }
    let expression_tokens: &[String] = &expression_tokens;
    let scope: &OrderedScope = &scope;
    let parse_opts = ParseOptions {
        scope,
        unloaded: req.unloaded,
        aliases: req.aliases,
        custom_units: false,
        override_opaque: has_unit_arg,
        strict_units: req.strict_units,
    };
    let mut result = parse_refs(&add_implicit_multiplication_refs(expression_tokens), &parse_opts)?;
    let mut output_unit = result.preferred.clone();
    let mut output_scale = 1.0f64;
    let mut output_offset = 0.0f64;

    if let Some(ref tt) = target_tokens {
        let target = parse_output_unit(tt, req.aliases, req.strict_units)?;
        if target.dims != result.dims || !opaque_eq(&target.opaque, &result.opaque) {
            if result.is_dimensionless() && !target.is_dimensionless() {
                let assigned_value = match target.affine {
                    None => result.si_value * target.si_value,
                    Some((sc, off)) => result.si_value * sc + off,
                };
                result = Quantity {
                    si_value: assigned_value,
                    dims: target.dims,
                    preferred: Some(tt.join("")),
                    affine: None,
                    affine_kind: target.affine.map(|_| AffineKind::Absolute),
                    opaque: Vec::new(),
                    converts: false,
                };
            } else {
                let hint = if expression_tokens.iter().any(|t| t == "/") {
                    "; check parentheses around compound denominators"
                } else {
                    ""
                };
                return Err(format!(
                    "cannot convert {} to {}{}",
                    unit_kind_name(result.dims, &result.opaque),
                    unit_kind_name(target.dims, &target.opaque),
                    hint
                ));
            }
        }
        // Keep quotes on custom labels so a stored preferred unit can be parsed again.
        // Keep a space between adjacent factors, so `1/(m s)` is not stored as `1/(ms)`.
        let stored: Vec<&str> = tt
            .iter()
            .map(|tok| {
                if is_quoted_unit(tok) && resolve_unit(quoted_unit_name(tok)).is_some() {
                    quoted_unit_name(tok)
                } else {
                    tok.as_str()
                }
            })
            .collect();
        let mut joined = String::new();
        let mut merged_previous = false;
        for (index, token) in stored.iter().enumerate() {
            let previous = if index > 0 { Some(stored[index - 1]) } else { None };
            if let Some(previous) = previous.filter(|p| is_unit_factor_end(p) && is_unit_factor_start(token)) {
                // Write `N m` as `Nm` only when that cannot change what is parsed back:
                // no division or power next to the pair, no renamed units, and the
                // joined name is the same product.
                let before = if index > 1 { Some(stored[index - 2]) } else { None };
                let after = stored.get(index + 1).copied();
                let merge = !merged_previous
                    && !matches!(before, Some("/") | Some("^"))
                    && after != Some("^")
                    && !req.aliases.contains_key(previous)
                    && !req.aliases.contains_key(*token)
                    && !req.aliases.contains_key(&format!("{}{}", previous, token))
                    && unit_factors_merge(previous, token);
                if !merge {
                    joined.push(' ');
                }
                merged_previous = merge;
            } else {
                merged_previous = false;
            }
            joined.push_str(token);
        }
        output_unit = Some(joined);
        output_scale = match target.affine {
            None => target.si_value,
            Some((sc, _)) => sc,
        };
        output_offset = match target.affine {
            None => 0.0,
            Some((_, off)) => {
                if result.affine_kind == Some(AffineKind::Difference) {
                    0.0
                } else {
                    off
                }
            }
        };
    } else if output_unit.is_none() && !result.opaque.is_empty() {
        output_unit = Some(canonical_opaque_unit(&result.opaque, result.dims));
    } else if output_unit.is_none() && !result.is_dimensionless() {
        if let Some(choices) = ambiguous_unit(result.dims) {
            return Err(ambiguous_unit_message(choices));
        }
        output_unit = Some(canonical_unit(result.dims));
    } else if let Some(ref ou) = output_unit {
        if result.opaque.is_empty() {
            // Fast path when preferred unit is a single known unit (e.g. `kg`, `m`, `s`, `N`).
            let fast_u = if is_name(ou) && !is_math_function(ou) {
                resolve_unit_with_aliases(ou, req.aliases)
            } else {
                None
            };
            if let Some(u) = fast_u {
                output_scale = u.scale;
                output_offset = if u.offset != 0.0
                    && result.affine_kind != Some(AffineKind::Difference)
                {
                    u.offset
                } else {
                    0.0
                };
            } else {
                let pref = tokenize(ou)
                    .and_then(|toks| parse_output_unit(&toks, req.aliases, req.strict_units))
                    .map_err(hard_error)?;
                output_scale = match pref.affine {
                    None => pref.si_value,
                    Some((sc, _)) => sc,
                };
                output_offset = match pref.affine {
                    None => 0.0,
                    Some((_, off)) => {
                        if result.affine_kind == Some(AffineKind::Difference) {
                            0.0
                        } else {
                            off
                        }
                    }
                };
            }
        }
    }

    if let Some(sz) = size {
        if result.is_dimensionless() {
            return Err("size requires a result with a physical unit".to_string());
        }
        if output_offset != 0.0 {
            return Err("size cannot scale an affine output unit".to_string());
        }
        if target_tokens.is_none() {
            output_unit = Some(sized_output_unit(
                result.dims,
                sz,
                &result.opaque,
                size_notation.as_deref(),
            ));
            output_scale = sz;
        } else {
            let ou = output_unit.as_deref().unwrap_or("");
            output_unit = Some(sized_requested_unit(
                result.dims,
                ou,
                output_scale,
                sz,
                &result.opaque,
                size_notation.as_deref(),
            ));
            output_scale *= sz;
            target_tokens = None;
        }
    } else if target_tokens.is_none() && result.dims == [1, 0, 0, 0, 0, 0, 0, 0, 0] {
        if let Some(ref ou) = output_unit {
            if !req.aliases.contains_key(ou) {
                let scaled = auto_length_unit(result.si_value, ou);
                if scaled != *ou {
                    output_scale = resolve_unit(&scaled).unwrap().scale;
                    output_unit = Some(scaled);
                }
            }
        }
    }

    let exact = (result.si_value - output_offset) / output_scale;
    if !is_finite_number(exact) || !is_finite_number(result.si_value) {
        return Err(OVERFLOW_MESSAGE.to_string());
    }

    let counted_tokens = precision_tokens(&expression_tokens, scope, req.aliases, req.unloaded);
    let (input_digits, input_sig) = input_precision(&counted_tokens, scope);

    let (digits, significant_digits) = match req.precision {
        Precision::Fixed(d) => (d, None),
        Precision::AutoDecimal => (input_digits, None),
        Precision::SignificantFixed(s) => {
            let d = if exact == 0.0 {
                s - 1
            } else {
                s - 1 - (exact.abs().log10().floor() as i64)
            };
            (d, Some(s))
        }
        Precision::SignificantAuto => {
            let s = input_sig;
            let d = if exact == 0.0 {
                s - 1
            } else {
                s - 1 - (exact.abs().log10().floor() as i64)
            };
            (d, Some(s))
        }
    };

    let value = typst_round(exact, digits);

    let public_unit = match &output_unit {
        None => None,
        Some(ou) => {
            if !ou.contains(TEXT_UNIT_PREFIX) {
                Some(strip_outer_quotes_in_unit(ou))
            } else {
                let toks = tokenize(ou)?;
                let joined: String = toks
                    .iter()
                    .map(|t| {
                        if is_text_unit(t) {
                            text_unit_name(t)
                        } else if is_quoted_unit(t) {
                            quoted_unit_name(t)
                        } else {
                            t.as_str()
                        }
                    })
                    .collect();
                Some(joined)
            }
        }
    };

    let mut sr = ScalarResult {
        value,
        exact,
        si_value: result.si_value,
        dimensions: result.dims,
        custom_units: result.opaque,
        affine_kind: result.affine_kind,
        unit: public_unit,
        unit_source: output_unit.clone(),
        size,
        digits,
        input_digits,
        input_significant_digits: significant_digits.unwrap_or(input_sig),
        significant_digits,
        source: source_str.to_string(),
        exact_constant: false,
        display_math: None,
        display_block: req.block,
        variable: None,
        unloaded: false,
    };

    if req.render {
        let sign = if req.approx == ApproxMode::False {
            "#math.eq;"
        } else {
            let rounded = crate::render::displayed_number_rounded(
                value,
                Some(exact),
                Some(digits),
                significant_digits,
            );
            crate::render::result_sign_math(req.approx, rounded)
        };
        let lhs = crate::render::render_tokens_to_math(written_tokens, scope, req.aliases);
        let rhs = if let Some(ref ou) = output_unit {
            let out_toks = match target_tokens {
                Some(ref tt) => tt.clone(),
                None => tokenize(ou)?,
            };
            let num_toks = crate::render::display_number_tokens(
                value,
                Some(exact),
                Some(digits),
                significant_digits,
            );
            if crate::render::is_scientific_size_unit(Some(ou.as_str())) {
                let mut combined = num_toks;
                combined.push("*".to_string());
                combined.extend(out_toks);
                crate::render::render_tokens_to_math(&combined, &Vec::new(), req.aliases)
            } else {
                let rendered_val =
                    crate::render::render_tokens_to_math(&num_toks, &Vec::new(), req.aliases);
                let gap = crate::render::unit_gap_math(&out_toks, req.aliases);
                let rendered_u =
                    crate::render::render_tokens_to_math(&out_toks, &Vec::new(), req.aliases);
                format!("{}{}{}", rendered_val, gap, rendered_u)
            }
        } else {
            let num_toks = crate::render::display_number_tokens(
                value,
                Some(exact),
                Some(digits),
                significant_digits,
            );
            crate::render::render_tokens_to_math(&num_toks, &Vec::new(), req.aliases)
        };
        sr.display_math = Some(format!("{}#h(0.25em);{}#h(0.25em);{}", lhs, sign, rhs));
    }

    Ok(EvalOutcome::Scalar(sr))
}

fn intermediate_calculation(
    source: &str,
    precision: Precision,
    scope: &OrderedScope,
    aliases: &HashMap<String, String>,
    unloaded: &HashSet<String>,
    strict_units: bool,
) -> Result<ScalarResult, String> {
    let none_unit = UnitInput::None;
    let none_size = SizeInput::None;
    let res = calculate_core(&CalcRequest {
        source,
        source_is_math: false,
        prepared_tokens: None,
        precision,
        scope,
        unit: &none_unit,
        size: &none_size,
        block: false,
        unloaded,
        aliases,
        strict_units,
        render: true,
        approx: ApproxMode::False,
    });
    match res {
        Ok(EvalOutcome::Scalar(sr)) => Ok(sr),
        Ok(_) => Err("unexpected non-scalar intermediate result".to_string()),
        Err(err) if err.starts_with("ambiguous unit") => {
            for fallback in INTERMEDIATE_FALLBACK_UNITS {
                let u = UnitInput::Source {
                    text: fallback.to_string(),
                    is_math: false,
                };
                if let Ok(EvalOutcome::Scalar(sr)) = calculate_core(&CalcRequest {
                    source,
                    source_is_math: false,
                    prepared_tokens: None,
                    precision,
                    scope,
                    unit: &u,
                    size: &none_size,
                    block: false,
                    unloaded,
                    aliases,
                    strict_units,
                    render: true,
                    approx: ApproxMode::False,
                }) {
                    return Ok(sr);
                }
            }
            Err(err)
        }
        Err(err) => Err(err),
    }
}

fn top_level_structure_operator(tokens: &[String]) -> Option<usize> {
    let mut depth = 0i32;
    let mut best_prec = 99u8;
    let mut best_idx = None;
    for (i, tok) in tokens.iter().enumerate() {
        if tok == "(" {
            depth += 1;
        } else if tok == ")" {
            depth -= 1;
        }
        let unary = i == 0
            || matches!(
                tokens[i - 1].as_str(),
                "(" | "," | ";" | "+" | "-" | "*" | "×" | "/" | "^" | DOT_PRODUCT_TOKEN
            );
        if depth == 0
            && matches!(
                tok.as_str(),
                "+" | "-" | "*" | "×" | "/" | "^" | DOT_PRODUCT_TOKEN
            )
            && !unary
        {
            let prec = match tok.as_str() {
                "+" | "-" => 1,
                "^" => 3,
                _ => 2,
            };
            if prec < best_prec || (prec <= best_prec && tok != "^") {
                best_prec = prec;
                best_idx = Some(i);
            }
        }
    }
    best_idx
}

#[derive(Clone, Debug)]
enum StructVal {
    Scalar(ScalarResult),
    Vector(VectorResult),
    Matrix(MatrixResult),
}

impl StructVal {
    fn is_vector(&self) -> bool {
        matches!(self, StructVal::Vector(_))
    }
    fn is_matrix(&self) -> bool {
        matches!(self, StructVal::Matrix(_))
    }
    fn is_structure(&self) -> bool {
        self.is_vector() || self.is_matrix()
    }
}

fn structure_operation(
    left: StructVal,
    mut operator: &str,
    right: StructVal,
    precision: Precision,
    aliases: &HashMap<String, String>,
    unit: &UnitInput,
    size: &SizeInput,
    is_final: bool,
) -> Result<StructVal, String> {
    let empty_unloaded = fast_set();
    let finish = |src: &str, sc: &OrderedScope| -> Result<ScalarResult, String> {
        if is_final {
            match calculate_core(&CalcRequest {
                source: src,
                source_is_math: false,
                prepared_tokens: None,
                precision,
                scope: sc,
                unit,
                size,
                block: false,
                unloaded: &empty_unloaded,
                aliases,
                strict_units: false,
                render: true,
                approx: ApproxMode::False,
            })? {
                EvalOutcome::Scalar(sr) => Ok(sr),
                _ => Err("unexpected non-scalar component".to_string()),
            }
        } else {
            intermediate_calculation(src, precision, sc, aliases, &empty_unloaded, false)
        }
    };
    let combine = |a: &ScalarResult, op: &str, b: &ScalarResult| -> Result<ScalarResult, String> {
        let sc = vec![
            ("mathonceleft".to_string(), ScopeItem::Scalar(a.clone())),
            ("mathonceright".to_string(), ScopeItem::Scalar(b.clone())),
        ];
        finish(&format!("mathonceleft {} mathonceright", op), &sc)
    };
    let sum_of_products =
        |l_items: &[ScalarResult], r_items: &[ScalarResult]| -> Result<ScalarResult, String> {
            let mut sc = Vec::with_capacity(l_items.len() * 2);
            let mut terms = Vec::with_capacity(l_items.len());
            for (i, (a, b)) in l_items.iter().zip(r_items.iter()).enumerate() {
                sc.push((format!("mathoncel{}", i), ScopeItem::Scalar(a.clone())));
                sc.push((format!("mathoncer{}", i), ScopeItem::Scalar(b.clone())));
                terms.push(format!("mathoncel{} * mathoncer{}", i, i));
            }
            finish(&terms.join(" + "), &sc)
        };
    let has_unit_or_size =
        !matches!(unit, UnitInput::None) || !matches!(size, SizeInput::None);
    let make_vec = |components: Vec<ScalarResult>| -> StructVal {
        StructVal::Vector(VectorResult {
            components,
            source: None,
            display_math: None,
            display_block: false,
            variable: None,
            unloaded: false,
            unit_applied: is_final && has_unit_or_size,
            custom_key_order: None,
        })
    };
    let make_mat = |rows: Vec<Vec<ScalarResult>>| -> StructVal {
        StructVal::Matrix(MatrixResult {
            rows,
            source: None,
            display_math: None,
            display_block: false,
            variable: None,
            unloaded: false,
            unit_applied: is_final && has_unit_or_size,
            custom_key_order: None,
        })
    };

    if operator == "×" && !(left.is_vector() && right.is_vector()) {
        operator = "*";
    }
    if !left.is_structure()
        && !right.is_structure()
        && matches!(operator, "+" | "-" | "*" | "/" | "^")
    {
        if let (StructVal::Scalar(a), StructVal::Scalar(b)) = (&left, &right) {
            return Ok(StructVal::Scalar(combine(a, operator, b)?));
        }
    }
    if operator == "^" {
        return Err("vectors and matrices cannot be raised to a power".to_string());
    }
    if operator == DOT_PRODUCT_TOKEN {
        match (&left, &right) {
            (StructVal::Vector(lv), StructVal::Vector(rv))
                if lv.components.len() == rv.components.len() =>
            {
                return Ok(StructVal::Scalar(sum_of_products(
                    &lv.components,
                    &rv.components,
                )?));
            }
            _ => return Err(DOT_PRODUCT_MESSAGE.to_string()),
        }
    }
    if operator == "×" {
        let (StructVal::Vector(lv), StructVal::Vector(rv)) = (&left, &right) else {
            return Err(CROSS_PRODUCT_MESSAGE.to_string());
        };
        if lv.components.len() != 3 || rv.components.len() != 3 {
            return Err(CROSS_PRODUCT_MESSAGE.to_string());
        }
        let mut sc = Vec::with_capacity(6);
        for i in 0..3 {
            sc.push((
                format!("mathoncel{}", i),
                ScopeItem::Scalar(lv.components[i].clone()),
            ));
            sc.push((
                format!("mathoncer{}", i),
                ScopeItem::Scalar(rv.components[i].clone()),
            ));
        }
        let mut comps = Vec::with_capacity(3);
        for (i, j) in [(1, 2), (2, 0), (0, 1)] {
            let expr = format!(
                "mathoncel{} * mathoncer{} - mathoncel{} * mathoncer{}",
                i, j, j, i
            );
            comps.push(finish(&expr, &sc)?);
        }
        return Ok(make_vec(comps));
    }
    if matches!(operator, "+" | "-") {
        match (&left, &right) {
            (StructVal::Vector(lv), StructVal::Vector(rv)) => {
                if lv.components.len() != rv.components.len() {
                    return Err("vectors must have the same number of components".to_string());
                }
                let mut comps = Vec::with_capacity(lv.components.len());
                for (a, b) in lv.components.iter().zip(rv.components.iter()) {
                    comps.push(combine(a, operator, b)?);
                }
                return Ok(make_vec(comps));
            }
            (StructVal::Matrix(lm), StructVal::Matrix(rm)) => {
                let l_shape = (lm.rows.len(), lm.rows.first().map_or(0, |r| r.len()));
                let r_shape = (rm.rows.len(), rm.rows.first().map_or(0, |r| r.len()));
                if l_shape != r_shape {
                    return Err("matrices must have the same shape".to_string());
                }
                let mut rows = Vec::with_capacity(lm.rows.len());
                for (lr, rr) in lm.rows.iter().zip(rm.rows.iter()) {
                    let mut row = Vec::with_capacity(lr.len());
                    for (a, b) in lr.iter().zip(rr.iter()) {
                        row.push(combine(a, operator, b)?);
                    }
                    rows.push(row);
                }
                return Ok(make_mat(rows));
            }
            _ => {
                return Err(format!(
                    "`{}` requires two vectors or two matrices of the same kind",
                    operator
                ));
            }
        }
    }
    if operator == "/" {
        if !left.is_structure() || right.is_structure() {
            return Err("only a vector or matrix divided by a scalar is supported".to_string());
        }
        let StructVal::Scalar(rs) = &right else {
            unreachable!()
        };
        match &left {
            StructVal::Vector(lv) => {
                let mut comps = Vec::with_capacity(lv.components.len());
                for c in &lv.components {
                    comps.push(combine(c, "/", rs)?);
                }
                return Ok(make_vec(comps));
            }
            StructVal::Matrix(lm) => {
                let mut rows = Vec::with_capacity(lm.rows.len());
                for sr in &lm.rows {
                    let mut row = Vec::with_capacity(sr.len());
                    for cell in sr {
                        row.push(combine(cell, "/", rs)?);
                    }
                    rows.push(row);
                }
                return Ok(make_mat(rows));
            }
            _ => unreachable!(),
        }
    }
    if operator != "*" {
        return Err("structural values support only `+`, `-`, `*`, and `/`".to_string());
    }
    match (&left, &right) {
        (StructVal::Scalar(ls), StructVal::Vector(rv)) => {
            let mut comps = Vec::with_capacity(rv.components.len());
            for c in &rv.components {
                comps.push(combine(ls, "*", c)?);
            }
            Ok(make_vec(comps))
        }
        (StructVal::Scalar(ls), StructVal::Matrix(rm)) => {
            let mut rows = Vec::with_capacity(rm.rows.len());
            for sr in &rm.rows {
                let mut row = Vec::with_capacity(sr.len());
                for cell in sr {
                    row.push(combine(ls, "*", cell)?);
                }
                rows.push(row);
            }
            Ok(make_mat(rows))
        }
        (StructVal::Vector(lv), StructVal::Scalar(rs)) => {
            let mut comps = Vec::with_capacity(lv.components.len());
            for c in &lv.components {
                comps.push(combine(c, "*", rs)?);
            }
            Ok(make_vec(comps))
        }
        (StructVal::Matrix(lm), StructVal::Scalar(rs)) => {
            let mut rows = Vec::with_capacity(lm.rows.len());
            for sr in &lm.rows {
                let mut row = Vec::with_capacity(sr.len());
                for cell in sr {
                    row.push(combine(cell, "*", rs)?);
                }
                rows.push(row);
            }
            Ok(make_mat(rows))
        }
        (StructVal::Vector(_), StructVal::Vector(_)) => Err(
            "vector multiplication with `*` is ambiguous; use `bullet` for the dot product or `times` for the cross product".to_string(),
        ),
        (StructVal::Matrix(lm), StructVal::Vector(rv)) => {
            let cols = lm.rows.first().map_or(0, |r| r.len());
            if cols != rv.components.len() {
                return Err("matrix columns must match vector components".to_string());
            }
            let mut comps = Vec::with_capacity(lm.rows.len());
            for row in &lm.rows {
                comps.push(sum_of_products(row, &rv.components)?);
            }
            Ok(make_vec(comps))
        }
        (StructVal::Vector(lv), StructVal::Matrix(rm)) => {
            if lv.components.len() != rm.rows.len() {
                return Err("vector components must match matrix rows".to_string());
            }
            let cols = rm.rows.first().map_or(0, |r| r.len());
            let mut comps = Vec::with_capacity(cols);
            for col in 0..cols {
                let col_vec: Vec<ScalarResult> = rm.rows.iter().map(|r| r[col].clone()).collect();
                comps.push(sum_of_products(&lv.components, &col_vec)?);
            }
            Ok(make_vec(comps))
        }
        (StructVal::Matrix(lm), StructVal::Matrix(rm)) => {
            let l_cols = lm.rows.first().map_or(0, |r| r.len());
            if l_cols != rm.rows.len() {
                return Err("left matrix columns must match right matrix rows".to_string());
            }
            let r_cols = rm.rows.first().map_or(0, |r| r.len());
            let mut rows = Vec::with_capacity(lm.rows.len());
            for lrow in &lm.rows {
                let mut row = Vec::with_capacity(r_cols);
                for col in 0..r_cols {
                    let col_vec: Vec<ScalarResult> =
                        rm.rows.iter().map(|r| r[col].clone()).collect();
                    row.push(sum_of_products(lrow, &col_vec)?);
                }
                rows.push(row);
            }
            Ok(make_mat(rows))
        }
        (StructVal::Scalar(_), StructVal::Scalar(_)) => unreachable!(),
    }
}

fn evaluate_structure(
    raw_tokens: &[String],
    precision: Precision,
    scope: &OrderedScope,
    aliases: &HashMap<String, String>,
    unloaded: &HashSet<String>,
    strict_units: bool,
    unit: &UnitInput,
    size: &SizeInput,
    is_final: bool,
    mut implicit: bool,
) -> Result<Option<StructVal>, String> {
    let _guard = DepthGuard::enter()?;
    let mut owned_tokens: Vec<String>;
    let mut tokens: &[String] = raw_tokens;
    if implicit && scope_contains(scope, "*") {
        owned_tokens = add_implicit_multiplication(tokens);
        tokens = &owned_tokens;
        implicit = false;
    }
    let has_structure = tokens.iter().any(|t| {
        t == DOT_PRODUCT_TOKEN
            || matches!(t.as_str(), "vec" | "mat" | "matrix")
            || scope_get(scope, t).map_or(false, |item| item.is_structure())
    });
    if !has_structure {
        return Ok(None);
    }
    if implicit {
        owned_tokens = add_implicit_multiplication(tokens);
        tokens = &owned_tokens;
    }
    tokens = unwrap_tokens(tokens);
    let scalar_scope = numeric_scope(scope);
    let none_unit = UnitInput::None;
    let none_size = SizeInput::None;

    if let Some(components) = vector_components(tokens) {
        if components.is_empty() || components.iter().any(|c| c.is_empty()) {
            return Err("a vector must contain at least one component".to_string());
        }
        let mut results = Vec::with_capacity(components.len());
        for comp in &components {
            let src = comp.join(" ");
            match calculate_core(&CalcRequest {
                source: &src,
                source_is_math: false,
                prepared_tokens: None,
                precision,
                scope: &scalar_scope,
                unit: &none_unit,
                size: &none_size,
                block: false,
                unloaded,
                aliases,
                strict_units,
                render: true,
                approx: ApproxMode::False,
            })? {
                EvalOutcome::Scalar(sr) => results.push(sr),
                EvalOutcome::Alternatives(_) => {
                    return Err(
                        "paired plus/minus results are not supported inside a vector".to_string(),
                    );
                }
                _ => return Err("unexpected structure inside vector".to_string()),
            }
        }
        return Ok(Some(StructVal::Vector(VectorResult {
            components: results,
            source: Some(tokens.join(" ")),
            display_math: None,
            display_block: false,
            variable: None,
            unloaded: false,
            unit_applied: false,
            custom_key_order: None,
        })));
    }

    if let Some(rows) = matrix_rows(tokens) {
        if rows.is_empty() || rows.iter().any(|r| r.is_empty()) {
            return Err("a matrix must contain at least one cell".to_string());
        }
        if rows.iter().any(|r| r.iter().any(|c| c.is_empty())) {
            return Err("matrix cells must not be empty".to_string());
        }
        let cols = rows[0].len();
        if rows.iter().any(|r| r.len() != cols) {
            return Err("all matrix rows must have the same number of cells".to_string());
        }
        let mut result_rows = Vec::with_capacity(rows.len());
        for srow in &rows {
            let mut rrow = Vec::with_capacity(srow.len());
            for cell in srow {
                let src = cell.join(" ");
                match calculate_core(&CalcRequest {
                    source: &src,
                    source_is_math: false,
                    prepared_tokens: None,
                    precision,
                    scope: &scalar_scope,
                    unit: &none_unit,
                    size: &none_size,
                    block: false,
                    unloaded,
                    aliases,
                    strict_units,
                    render: true,
                    approx: ApproxMode::False,
                })? {
                    EvalOutcome::Scalar(sr) => rrow.push(sr),
                    EvalOutcome::Alternatives(_) => {
                        return Err(
                            "paired plus/minus results are not supported inside a matrix"
                                .to_string(),
                        );
                    }
                    _ => return Err("unexpected structure inside matrix".to_string()),
                }
            }
            result_rows.push(rrow);
        }
        return Ok(Some(StructVal::Matrix(MatrixResult {
            rows: result_rows,
            source: Some(tokens.join(" ")),
            display_math: None,
            display_block: false,
            variable: None,
            unloaded: false,
            unit_applied: false,
            custom_key_order: None,
        })));
    }

    if tokens.len() == 1 {
        if let Some(stored) = scope_get(scope, &tokens[0]) {
            match stored {
                // Unit reservations belong to the name, not the value being copied.
                ScopeItem::Vector(v) => {
                    let mut v = v.clone();
                    v.unloaded = false;
                    return Ok(Some(StructVal::Vector(v)));
                }
                ScopeItem::Matrix(m) => {
                    let mut m = m.clone();
                    m.unloaded = false;
                    return Ok(Some(StructVal::Matrix(m)));
                }
                _ => {}
            }
        }
    }

    if let Some(op_idx) = top_level_structure_operator(tokens) {
        let left_toks = &tokens[..op_idx];
        let right_toks = &tokens[op_idx + 1..];
        let left_opt = evaluate_structure(
            left_toks,
            precision,
            scope,
            aliases,
            unloaded,
            strict_units,
            &none_unit,
            &none_size,
            false,
            false,
        )?;
        let right_opt = evaluate_structure(
            right_toks,
            precision,
            scope,
            aliases,
            unloaded,
            strict_units,
            &none_unit,
            &none_size,
            false,
            false,
        )?;
        if left_opt.is_none() && right_opt.is_none() {
            return Ok(None);
        }
        let mut left = match left_opt {
            Some(v) => v,
            None => StructVal::Scalar(intermediate_calculation(
                &left_toks.join(" "),
                precision,
                &scalar_scope,
                aliases,
                unloaded,
                strict_units,
            )?),
        };
        let mut right = match right_opt {
            Some(v) => v,
            None => StructVal::Scalar(intermediate_calculation(
                &right_toks.join(" "),
                precision,
                &scalar_scope,
                aliases,
                unloaded,
                strict_units,
            )?),
        };
        if matches!(tokens[op_idx].as_str(), "*" | "×" | "/") {
            let is_const_side = |side: &[String]| -> bool {
                let mut inner = side;
                while inner.len() >= 2 {
                    if inner.len() >= 3
                        && inner.first().unwrap() == "("
                        && inner.last().unwrap() == ")"
                    {
                        inner = &inner[1..inner.len() - 1];
                    } else if matches!(inner[0].as_str(), "+" | "-") {
                        inner = &inner[1..];
                    } else {
                        break;
                    }
                }
                inner.len() == 1 && is_whole_number(&inner[0])
            };
            if let StructVal::Scalar(ref mut s) = left {
                if is_const_side(left_toks) {
                    s.exact_constant = true;
                }
            }
            if let StructVal::Scalar(ref mut s) = right {
                if is_const_side(right_toks) {
                    s.exact_constant = true;
                }
            }
        }
        return Ok(Some(structure_operation(
            left,
            &tokens[op_idx],
            right,
            precision,
            aliases,
            unit,
            size,
            is_final,
        )?));
    }

    if tokens.len() >= 4
        && is_math_function(&tokens[0])
        && !matches!(tokens[0].as_str(), "atan2" | "root" | "log")
        && tokens[1] == "("
        && tokens.last().unwrap() == ")"
    {
        let arg_toks = unwrap_tokens(&tokens[1..]);
        if arg_toks != &tokens[1..] {
            let arg = evaluate_structure(
                arg_toks,
                precision,
                scope,
                aliases,
                unloaded,
                strict_units,
                &none_unit,
                &none_size,
                false,
                false,
            )?;
            if let Some(StructVal::Matrix(_)) = arg {
                return Err(format!(
                    "{} requires a scalar{}",
                    tokens[0],
                    if tokens[0] == "abs" {
                        " or vector, not a matrix"
                    } else {
                        ", not a matrix"
                    }
                ));
            }
            if let Some(StructVal::Vector(v)) = arg {
                if tokens[0] == "abs" {
                    let mut comp_scope = Vec::with_capacity(v.components.len());
                    let mut terms = Vec::with_capacity(v.components.len());
                    for (i, c) in v.components.iter().enumerate() {
                        let nm = format!("mathoncenorm{}", i);
                        comp_scope.push((nm.clone(), ScopeItem::Scalar(c.clone())));
                        terms.push(format!("{}^2", nm));
                    }
                    let src = format!("sqrt({})", terms.join(" + "));
                    let sr = if is_final {
                        match calculate_core(&CalcRequest {
                            source: &src,
                            source_is_math: false,
                            prepared_tokens: None,
                            precision,
                            scope: &comp_scope,
                            unit,
                            size,
                            block: false,
                            unloaded: &fast_set(),
                            aliases,
                            strict_units,
                            render: true,
                            approx: ApproxMode::False,
                        })? {
                            EvalOutcome::Scalar(sr) => sr,
                            _ => unreachable!(),
                        }
                    } else {
                        intermediate_calculation(
                            &src,
                            precision,
                            &comp_scope,
                            aliases,
                            &fast_set(),
                            strict_units,
                        )?
                    };
                    return Ok(Some(StructVal::Scalar(sr)));
                }
            } else if let Some(StructVal::Scalar(sc_val)) = arg {
                let src = format!("{}(mathonceargument)", tokens[0]);
                let comp_scope = vec![(
                    "mathonceargument".to_string(),
                    ScopeItem::Scalar(sc_val),
                )];
                let sr = if is_final {
                    match calculate_core(&CalcRequest {
                        source: &src,
                        source_is_math: false,
                        prepared_tokens: None,
                        precision,
                        scope: &comp_scope,
                        unit,
                        size,
                        block: false,
                        unloaded: &fast_set(),
                        aliases,
                        strict_units,
                        render: true,
                        approx: ApproxMode::False,
                    })? {
                        EvalOutcome::Scalar(sr) => sr,
                        _ => unreachable!(),
                    }
                } else {
                    intermediate_calculation(
                        &src,
                        precision,
                        &comp_scope,
                        aliases,
                        &fast_set(),
                        strict_units,
                    )?
                };
                return Ok(Some(StructVal::Scalar(sr)));
            }
        }
    }

    if tokens.len() > 1 && tokens[0] == "-" {
        if let Some(inner) = evaluate_structure(
            &tokens[1..],
            precision,
            scope,
            aliases,
            unloaded,
            strict_units,
            &none_unit,
            &none_size,
            false,
            false,
        )? {
            let minus_one = match calculate_core(&CalcRequest {
                source: "-1",
                source_is_math: false,
                prepared_tokens: None,
                precision,
                scope: &Vec::new(),
                unit: &none_unit,
                size: &none_size,
                block: false,
                unloaded: &fast_set(),
                aliases: &fast_map(),
                strict_units: false,
                render: false,
                approx: ApproxMode::False,
            })? {
                EvalOutcome::Scalar(sr) => StructVal::Scalar(sr),
                _ => unreachable!(),
            };
            return Ok(Some(structure_operation(
                minus_one, "*", inner, precision, aliases, unit, size, is_final,
            )?));
        }
    }

    if tokens.iter().any(|t| t == DOT_PRODUCT_TOKEN) {
        return Err(DOT_PRODUCT_MESSAGE.to_string());
    }
    if tokens
        .iter()
        .any(|t| scope_get(scope, t).map_or(false, |it| it.is_structure()))
    {
        return Err(
            "vectors and matrices support only `+`, `-`, `*`, `bullet`, `times`, and scalar division"
                .to_string(),
        );
    }
    Ok(None)
}

pub const INTERMEDIATE_FALLBACK_UNITS: [&str; 4] = ["1/s", "m^2/s^2", "kg*m^2/s^2", "cd"];

// A function or variable the user named `get` replaces the built-in lookup.
pub fn uses_builtin_get(tokens: &[String], scope: &OrderedScope) -> bool {
    tokens.iter().any(|t| t == "get") && !scope_contains(scope, "get")
}

// Selectors are literal labels, even when x, y or z is also a variable.
pub fn selector_positions(tokens: &[String], scope: &OrderedScope) -> Vec<usize> {
    if !uses_builtin_get(tokens, scope) {
        return Vec::new();
    }
    let mut stack: Vec<bool> = Vec::new();
    let mut positions = Vec::new();
    for (i, token) in tokens.iter().enumerate() {
        if token == "(" {
            stack.push(i > 0 && tokens[i - 1] == "get");
        } else if token == ")" && !stack.is_empty() {
            stack.pop();
        } else if token == "," && stack.last() == Some(&true) {
            positions.push(i + 1);
        }
    }
    positions
}

fn get_index_of(selector: &[String], count: usize) -> Option<usize> {
    if selector.len() != 1 {
        return None;
    }
    let label = &selector[0];
    if label.is_empty()
        || !label.bytes().all(|b| b.is_ascii_digit())
        || label.len() > count.to_string().len()
    {
        return None;
    }
    let n: usize = label.parse().ok()?;
    if n >= 1 && n <= count { Some(n - 1) } else { None }
}

// Keep type-specific selectors here. Return the original scalar result so
// arithmetic uses its exact value, units and input precision.
fn get_item_from(
    vector: Option<&[ScalarResult]>,
    matrix: Option<&[Vec<ScalarResult>]>,
    selectors: &[Vec<String>],
) -> Result<ScalarResult, String> {
    if let Some(components) = vector {
        if selectors.len() != 1 {
            return Err("get expects one vector coordinate".to_string());
        }
        let selector = &selectors[0];
        let axis = ["x", "y", "z"]
            .iter()
            .position(|name| selector.len() == 1 && selector[0] == *name);
        let index = axis.or_else(|| get_index_of(selector, components.len()));
        return match index {
            Some(i) if i < components.len() => Ok(components[i].clone()),
            _ => Err(
                "get expects an available vector coordinate (x, y, z or a 1-based index)"
                    .to_string(),
            ),
        };
    }
    if let Some(rows) = matrix {
        if selectors.len() != 2 {
            return Err("get expects a matrix row and column".to_string());
        }
        let row = get_index_of(&selectors[0], rows.len());
        let column = get_index_of(&selectors[1], rows.first().map_or(0, |r| r.len()));
        return match (row, column) {
            (Some(r), Some(c)) => Ok(rows[r][c].clone()),
            _ => Err(
                "get expects 1-based row and column indices within the matrix".to_string(),
            ),
        };
    }
    Err("get expects a vector or matrix".to_string())
}

fn get_item(value: Option<&StructVal>, selectors: &[Vec<String>]) -> Result<ScalarResult, String> {
    match value {
        Some(StructVal::Vector(v)) => get_item_from(Some(&v.components), None, selectors),
        Some(StructVal::Matrix(m)) => get_item_from(None, Some(&m.rows), selectors),
        _ => get_item_from(None, None, selectors),
    }
}

pub fn get_scope_item(item: Option<&ScopeItem>, selectors: &[Vec<String>]) -> Result<ScalarResult, String> {
    match item {
        Some(ScopeItem::Vector(v)) => get_item_from(Some(&v.components), None, selectors),
        Some(ScopeItem::Matrix(m)) => get_item_from(None, Some(&m.rows), selectors),
        _ => get_item_from(None, None, selectors),
    }
}

pub fn temporary_get_name(counter: &mut usize, scope: &OrderedScope, tokens: &[String]) -> String {
    loop {
        let name = format!("mathonceget{}", counter);
        if !scope_contains(scope, &name) && !tokens.iter().any(|t| *t == name) {
            return name;
        }
        *counter += 1;
    }
}

// Resolve inner calls first. Temporary names exist only in this calculation.
pub fn resolve_get(
    tokens: &[String],
    precision: Precision,
    scope: &OrderedScope,
    aliases: &HashMap<String, String>,
    unloaded: &HashSet<String>,
    strict_units: bool,
) -> Result<(Vec<String>, OrderedScope), String> {
    let mut scope = scope.clone();
    let mut output: Vec<String> = Vec::with_capacity(tokens.len());
    let mut stack: Vec<Option<usize>> = Vec::new();
    let mut counter = 0usize;
    let none_unit = UnitInput::None;
    let none_size = SizeInput::None;
    for token in tokens {
        if token == "(" {
            stack.push(if output.last().map_or(false, |t| t == "get") {
                Some(output.len() - 1)
            } else {
                None
            });
        } else if token == ")" && !stack.is_empty() {
            if let Some(start) = stack.pop().unwrap() {
                let args = split_top_level(&output[start + 2..], ",");
                let target = &args[0];
                let value = evaluate_structure(
                    target,
                    precision,
                    &scope,
                    aliases,
                    unloaded,
                    strict_units,
                    &none_unit,
                    &none_size,
                    false,
                    true,
                )?;
                let is_structure = value.as_ref().map_or(false, |v| v.is_structure());
                if !is_structure
                    && target.len() == 1
                    && !scope_contains(&scope, &target[0])
                    && resolve_unit(&target[0]).is_some()
                {
                    let name = &target[0];
                    return Err(format!(
                        "`{}` is a unit name; use `#unload(${}$)` before storing a vector in it",
                        name, name
                    ));
                }
                let mut item = get_item(value.as_ref(), &args[1..])?;
                // A base SI unit chosen only because J and Nm were both possible is no
                // answer to that ambiguity: drop it so the final result reports it.
                let source_unit = item.unit_source.as_deref().or(item.unit.as_deref());
                if ambiguous_unit(item.dimensions).is_some()
                    && source_unit.map_or(false, |u| INTERMEDIATE_FALLBACK_UNITS.contains(&u))
                {
                    item.unit = None;
                    item.unit_source = None;
                }
                let name = temporary_get_name(&mut counter, &scope, tokens);
                scope_insert(&mut scope, name.clone(), ScopeItem::Scalar(item));
                output.truncate(start);
                output.push(name);
                continue;
            }
        }
        output.push(token.clone());
    }
    if stack.iter().any(|s| s.is_some()) {
        return Err("missing closing parenthesis in get".to_string());
    }
    Ok((output, scope))
}

pub fn calculate_expanded(
    tokens: &[String],
    precision: Precision,
    scope: &OrderedScope,
    unit: &UnitInput,
    size: &SizeInput,
    block: bool,
    unloaded: &HashSet<String>,
    aliases: &HashMap<String, String>,
    strict_units: bool,
    render: bool,
    approx: ApproxMode,
) -> Result<EvalOutcome, String> {
    let has_unit_or_size =
        !matches!(unit, UnitInput::None) || !matches!(size, SizeInput::None);
    let written = tokens;
    let resolved;
    let (tokens, scope): (&[String], &OrderedScope) = if uses_builtin_get(tokens, scope) {
        resolved = resolve_get(tokens, precision, scope, aliases, unloaded, strict_units)?;
        (&resolved.0, &resolved.1)
    } else {
        (tokens, scope)
    };
    if let Some(sv) = evaluate_structure(
        tokens,
        precision,
        scope,
        aliases,
        unloaded,
        strict_units,
        unit,
        size,
        true,
        true,
    )? {
        return match sv {
            StructVal::Scalar(sr) => Ok(EvalOutcome::Scalar(sr)),
            StructVal::Vector(mut vr) => {
                if has_unit_or_size && !vr.unit_applied {
                    return Err(
                        "unit and size are not supported for a whole vector or matrix result"
                            .to_string(),
                    );
                }
                vr.unit_applied = false;
                Ok(EvalOutcome::Vector(vr))
            }
            StructVal::Matrix(mut mr) => {
                if has_unit_or_size && !mr.unit_applied {
                    return Err(
                        "unit and size are not supported for a whole vector or matrix result"
                            .to_string(),
                    );
                }
                mr.unit_applied = false;
                Ok(EvalOutcome::Matrix(mr))
            }
        };
    }
    let joined = written.join(" ");
    let num_scope = numeric_scope(scope);
    calculate_core(&CalcRequest {
        source: &joined,
        source_is_math: false,
        prepared_tokens: Some(tokens),
        precision,
        scope: &num_scope,
        unit,
        size,
        block,
        unloaded,
        aliases,
        strict_units,
        render,
        approx,
    })
}

/// Convert a ScalarResult to CBOR map with exact public key order.
pub fn scalar_to_cbor(s: &ScalarResult, include_builder_fields: bool) -> CborVal {
    let mut map = Vec::with_capacity(18);
    map.push(("value".to_string(), CborVal::Float(s.value)));
    map.push(("exact".to_string(), CborVal::Float(s.exact)));
    map.push(("si-value".to_string(), CborVal::Float(s.si_value)));
    map.push(("dimensions".to_string(), dims_to_cbor(s.dimensions)));
    map.push(("custom-units".to_string(), opaque_to_cbor(&s.custom_units)));
    map.push((
        "affine-kind".to_string(),
        match s.affine_kind {
            None => CborVal::Null,
            Some(ak) => CborVal::Text(ak.as_str().to_string()),
        },
    ));
    map.push((
        "unit".to_string(),
        match &s.unit {
            None => CborVal::Null,
            Some(u) => CborVal::Text(u.clone()),
        },
    ));
    map.push((
        "unit-source".to_string(),
        match &s.unit_source {
            None => CborVal::Null,
            Some(u) => CborVal::Text(u.clone()),
        },
    ));
    map.push((
        "size".to_string(),
        match s.size {
            None => CborVal::Null,
            Some(sz) => CborVal::Float(sz),
        },
    ));
    map.push(("digits".to_string(), CborVal::Int(s.digits)));
    map.push(("input-digits".to_string(), CborVal::Int(s.input_digits)));
    map.push((
        "input-significant-digits".to_string(),
        CborVal::Int(s.input_significant_digits),
    ));
    if let Some(sd) = s.significant_digits {
        map.push(("significant-digits".to_string(), CborVal::Int(sd)));
    }
    map.push(("source".to_string(), CborVal::Text(s.source.clone())));
    // Placeholder display metadata for Typst wrapper to materialize math.equation
    map.push((
        "display".to_string(),
        match &s.display_math {
            None => CborVal::Null,
            Some(m) => CborVal::Map(vec![
                ("math".to_string(), CborVal::Text(m.clone())),
                ("block".to_string(), CborVal::Bool(s.display_block)),
            ]),
        },
    ));
    if include_builder_fields {
        if let Some(ref v) = s.variable {
            map.push(("variable".to_string(), CborVal::Text(v.clone())));
        }
        if s.unloaded {
            map.push(("unloaded".to_string(), CborVal::Bool(true)));
        }
    }
    CborVal::Map(map)
}

pub fn vector_to_cbor(v: &VectorResult) -> CborVal {
    let mut fields: HashMap<&str, CborVal> = fast_map();
    fields.insert("vector", CborVal::Bool(true));
    fields.insert(
        "components",
        CborVal::Array(v.components.iter().map(|c| scalar_to_cbor(c, false)).collect()),
    );
    fields.insert(
        "values",
        CborVal::Array(v.components.iter().map(|c| CborVal::Float(c.value)).collect()),
    );
    fields.insert(
        "source",
        match &v.source {
            None => CborVal::Null,
            Some(s) => CborVal::Text(s.clone()),
        },
    );
    if let Some(ref m) = v.display_math {
        fields.insert(
            "display",
            CborVal::Map(vec![
                ("math".to_string(), CborVal::Text(m.clone())),
                ("block".to_string(), CborVal::Bool(v.display_block)),
            ]),
        );
    }
    if let Some(ref var) = v.variable {
        fields.insert("variable", CborVal::Text(var.clone()));
    }
    if v.unloaded {
        fields.insert("unloaded", CborVal::Bool(true));
    }

    let default_order: &[&str] = &[
        "vector",
        "components",
        "values",
        "source",
        "display",
        "variable",
        "unloaded",
    ];
    let mut map = Vec::with_capacity(fields.len());
    if let Some(ref order) = v.custom_key_order {
        let mut used = fast_set();
        for k in order {
            if let Some(val) = fields.remove(k.as_str()) {
                used.insert(k.as_str());
                map.push((k.clone(), val));
            }
        }
        for &k in default_order {
            if let Some(val) = fields.remove(k) {
                map.push((k.to_string(), val));
            }
        }
    } else {
        for &k in default_order {
            if let Some(val) = fields.remove(k) {
                map.push((k.to_string(), val));
            }
        }
    }
    CborVal::Map(map)
}

pub fn matrix_to_cbor(m: &MatrixResult) -> CborVal {
    let mut fields: HashMap<&str, CborVal> = fast_map();
    fields.insert("matrix", CborVal::Bool(true));
    fields.insert(
        "rows",
        CborVal::Array(
            m.rows
                .iter()
                .map(|r| CborVal::Array(r.iter().map(|c| scalar_to_cbor(c, false)).collect()))
                .collect(),
        ),
    );
    fields.insert(
        "values",
        CborVal::Array(
            m.rows
                .iter()
                .map(|r| CborVal::Array(r.iter().map(|c| CborVal::Float(c.value)).collect()))
                .collect(),
        ),
    );
    fields.insert(
        "shape",
        CborVal::Array(vec![
            CborVal::Int(m.rows.len() as i64),
            CborVal::Int(m.rows.first().map_or(0, |r| r.len()) as i64),
        ]),
    );
    fields.insert(
        "source",
        match &m.source {
            None => CborVal::Null,
            Some(s) => CborVal::Text(s.clone()),
        },
    );
    if let Some(ref dm) = m.display_math {
        fields.insert(
            "display",
            CborVal::Map(vec![
                ("math".to_string(), CborVal::Text(dm.clone())),
                ("block".to_string(), CborVal::Bool(m.display_block)),
            ]),
        );
    }
    if let Some(ref var) = m.variable {
        fields.insert("variable", CborVal::Text(var.clone()));
    }
    if m.unloaded {
        fields.insert("unloaded", CborVal::Bool(true));
    }

    let default_order: &[&str] = &[
        "matrix", "rows", "values", "shape", "source", "display", "variable", "unloaded",
    ];
    let mut map = Vec::with_capacity(fields.len());
    if let Some(ref order) = m.custom_key_order {
        for k in order {
            if let Some(val) = fields.remove(k.as_str()) {
                map.push((k.clone(), val));
            }
        }
        for &k in default_order {
            if let Some(val) = fields.remove(k) {
                map.push((k.to_string(), val));
            }
        }
    } else {
        for &k in default_order {
            if let Some(val) = fields.remove(k) {
                map.push((k.to_string(), val));
            }
        }
    }
    CborVal::Map(map)
}

pub fn alternatives_to_cbor(a: &AlternativesResult) -> CborVal {
    let mut map = vec![
        ("alternatives".to_string(), CborVal::Bool(true)),
        (
            "branches".to_string(),
            CborVal::Array(a.branches.iter().map(|b| scalar_to_cbor(b, false)).collect()),
        ),
        (
            "values".to_string(),
            CborVal::Array(a.branches.iter().map(|b| CborVal::Float(b.value)).collect()),
        ),
        (
            "exacts".to_string(),
            CborVal::Array(a.branches.iter().map(|b| CborVal::Float(b.exact)).collect()),
        ),
        (
            "si-values".to_string(),
            CborVal::Array(a.branches.iter().map(|b| CborVal::Float(b.si_value)).collect()),
        ),
        (
            "units".to_string(),
            CborVal::Array(
                a.branches
                    .iter()
                    .map(|b| match &b.unit {
                        None => CborVal::Null,
                        Some(u) => CborVal::Text(u.clone()),
                    })
                    .collect(),
            ),
        ),
        ("source".to_string(), CborVal::Text(a.source.clone())),
        (
            "display".to_string(),
            match &a.display_math {
                None => CborVal::Null,
                Some(m) => CborVal::Map(vec![
                    ("math".to_string(), CborVal::Text(m.clone())),
                    ("block".to_string(), CborVal::Bool(a.display_block)),
                ]),
            },
        ),
    ];
    if let Some(ref v) = a.variable {
        map.push(("variable".to_string(), CborVal::Text(v.clone())));
    }
    if a.unloaded {
        map.push(("unloaded".to_string(), CborVal::Bool(true)));
    }
    CborVal::Map(map)
}

pub fn function_to_cbor(f: &FunctionDef) -> CborVal {
    let mut map = vec![
        ("function".to_string(), CborVal::Bool(true)),
        ("name".to_string(), CborVal::Text(f.name.clone())),
        (
            "parameters".to_string(),
            CborVal::Array(f.parameters.iter().map(|p| CborVal::Text(p.clone())).collect()),
        ),
        ("body".to_string(), CborVal::Text(f.body.clone())),
        (
            "body-tokens".to_string(),
            CborVal::Array(f.body_tokens.iter().map(|t| CborVal::Text(t.clone())).collect()),
        ),
        ("vector".to_string(), CborVal::Bool(f.vector)),
        ("matrix".to_string(), CborVal::Bool(f.matrix)),
    ];
    if f.unloaded {
        map.push(("unloaded".to_string(), CborVal::Bool(true)));
    }
    CborVal::Map(map)
}

pub fn scalar_from_cbor(val: &CborVal) -> Option<ScalarResult> {
    let si_value = val.get("si-value")?.as_f64()?;
    let dims = dims_from_cbor(val.get("dimensions")?)?;
    let exact = val.get("exact").and_then(|v| v.as_f64()).unwrap_or(si_value);
    let value = val.get("value").and_then(|v| v.as_f64()).unwrap_or(exact);
    let custom_units = val
        .get("custom-units")
        .map(opaque_from_cbor)
        .unwrap_or_default();
    let affine_kind = val
        .get("affine-kind")
        .and_then(|v| v.as_str())
        .and_then(AffineKind::from_str);
    let unit = val.get("unit").and_then(|v| v.as_str()).map(|s| s.to_string());
    let unit_source = val
        .get("unit-source")
        .and_then(|v| v.as_str())
        .map(|s| s.to_string())
        .or_else(|| unit.clone());
    let size = val.get("size").and_then(|v| v.as_f64());
    let digits = val
        .get("digits")
        .and_then(|v| v.as_i64())
        .unwrap_or_else(|| input_decimal_places(&typst_float_str(exact)));
    let input_digits = val
        .get("input-digits")
        .and_then(|v| v.as_i64())
        .unwrap_or_else(|| {
            val.get("digits")
                .and_then(|v| v.as_i64())
                .unwrap_or_else(|| input_decimal_places(&typst_float_str(exact)))
        });
    let input_significant_digits = val
        .get("input-significant-digits")
        .and_then(|v| v.as_i64())
        .unwrap_or_else(|| input_significant_digits(&typst_float_str(exact.abs())));
    let significant_digits = val.get("significant-digits").and_then(|v| v.as_i64());
    let source = val
        .get("source")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string();
    let exact_constant = val
        .get("exact-constant")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let unloaded = val
        .get("unloaded")
        .and_then(|v| v.as_bool())
        .unwrap_or(false);
    let variable = val
        .get("variable")
        .and_then(|v| v.as_str())
        .map(|s| s.to_string());
    Some(ScalarResult {
        value,
        exact,
        si_value,
        dimensions: dims,
        custom_units,
        affine_kind,
        unit,
        unit_source,
        size,
        digits,
        input_digits,
        input_significant_digits,
        significant_digits,
        source,
        exact_constant,
        display_math: None,
        display_block: false,
        variable,
        unloaded,
    })
}

pub fn scope_from_cbor(val: &CborVal) -> OrderedScope {
    let mut out = Vec::new();
    let Some(map) = val.as_map() else {
        return out;
    };
    for (name, item) in map {
        let parsed = scope_item_from_cbor(name, item);
        out.push((name.clone(), parsed));
    }
    out
}

pub fn scope_item_from_cbor(name: &str, item: &CborVal) -> ScopeItem {
    match item {
        CborVal::Int(n) => ScopeItem::Int(*n),
        CborVal::Float(x) => ScopeItem::Number(*x),
        CborVal::Map(_) => {
            if let Some(text) = item.get("__decimal").and_then(|v| v.as_str()) {
                return ScopeItem::Decimal {
                    value: item.get("value").and_then(|v| v.as_f64()).unwrap_or(0.0),
                    text: text.to_string(),
                    abs_text: item.get("__abs").and_then(|v| v.as_str()).unwrap_or(text).to_string(),
                };
            }
            if item.get("__invalid").and_then(|v| v.as_bool()) == Some(true) {
                return ScopeItem::Invalid {
                    name: name.to_string(),
                };
            }
            if item.get("symbolic").and_then(|v| v.as_bool()) == Some(true) {
                return ScopeItem::Symbolic {
                    id: item.get("__sym_id").and_then(|v| v.as_i64()).unwrap_or(0) as usize,
                    is_expression: item
                        .get("is_expression")
                        .and_then(|v| v.as_bool())
                        .unwrap_or(true),
                };
            }
            if item.get("unit-alias").and_then(|v| v.as_bool()) == Some(true) {
                return ScopeItem::UnitAlias {
                    original: item
                        .get("original")
                        .and_then(|v| v.as_str())
                        .unwrap_or("")
                        .to_string(),
                };
            }
            // A bare unload marker holds only marker keys. A value stored under an
            // unloaded name also carries `unloaded`, but has value keys too.
            if item.get("unloaded").and_then(|v| v.as_bool()) == Some(true)
                && matches!(item, CborVal::Map(entries) if entries
                    .iter()
                    .all(|(k, _)| k == "unloaded" || k == "renamed-unit"))
            {
                return ScopeItem::UnloadedMarker {
                    renamed_unit: item
                        .get("renamed-unit")
                        .and_then(|v| v.as_bool())
                        .unwrap_or(false),
                };
            }
            if item.get("function").and_then(|v| v.as_bool()) == Some(true) {
                let fname = item
                    .get("name")
                    .and_then(|v| v.as_str())
                    .unwrap_or(name)
                    .to_string();
                let params = item
                    .get("parameters")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                let body = item
                    .get("body")
                    .and_then(|v| v.as_str())
                    .unwrap_or("")
                    .to_string();
                let body_tokens = item
                    .get("body-tokens")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default();
                return ScopeItem::Function(FunctionDef {
                    name: fname,
                    parameters: params,
                    body,
                    body_tokens,
                    vector: item.get("vector").and_then(|v| v.as_bool()).unwrap_or(false),
                    matrix: item.get("matrix").and_then(|v| v.as_bool()).unwrap_or(false),
                    unloaded: item.get("unloaded").and_then(|v| v.as_bool()).unwrap_or(false),
                });
            }
            if item.get("symbolic").and_then(|v| v.as_bool()) == Some(true) {
                let id = item.get("__sym_id").and_then(|v| v.as_i64()).unwrap_or(0) as usize;
                let is_expr = item
                    .get("symbolic-kind")
                    .and_then(|v| v.as_str())
                    .map_or(false, |k| k == "expression");
                return ScopeItem::Symbolic {
                    id,
                    is_expression: is_expr,
                };
            }
            if item.get("vector").and_then(|v| v.as_bool()) == Some(true) {
                let comps = item
                    .get("components")
                    .and_then(|v| v.as_array())
                    .map(|a| a.iter().filter_map(scalar_from_cbor).collect())
                    .unwrap_or_default();
                let custom_key_order = item
                    .get("__keys")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    });
                return ScopeItem::Vector(VectorResult {
                    components: comps,
                    source: item.get("source").and_then(|v| v.as_str()).map(|s| s.to_string()),
                    display_math: None,
                    display_block: false,
                    variable: item
                        .get("variable")
                        .and_then(|v| v.as_str())
                        .map(|s| s.to_string()),
                    unloaded: item
                        .get("unloaded")
                        .and_then(|v| v.as_bool())
                        .unwrap_or(false),
                    unit_applied: false,
                    custom_key_order,
                });
            }
            if item.get("matrix").and_then(|v| v.as_bool()) == Some(true) {
                let rows = item
                    .get("rows")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|r| {
                                r.as_array()
                                    .map(|ra| ra.iter().filter_map(scalar_from_cbor).collect())
                            })
                            .collect()
                    })
                    .unwrap_or_default();
                let custom_key_order = item
                    .get("__keys")
                    .and_then(|v| v.as_array())
                    .map(|a| {
                        a.iter()
                            .filter_map(|x| x.as_str().map(|s| s.to_string()))
                            .collect()
                    });
                return ScopeItem::Matrix(MatrixResult {
                    rows,
                    source: item.get("source").and_then(|v| v.as_str()).map(|s| s.to_string()),
                    display_math: None,
                    display_block: false,
                    variable: item
                        .get("variable")
                        .and_then(|v| v.as_str())
                        .map(|s| s.to_string()),
                    unloaded: item
                        .get("unloaded")
                        .and_then(|v| v.as_bool())
                        .unwrap_or(false),
                    unit_applied: false,
                    custom_key_order,
                });
            }
            if let Some(sr) = scalar_from_cbor(item) {
                return ScopeItem::Scalar(sr);
            }
            ScopeItem::Invalid {
                name: name.to_string(),
            }
        }
        _ => ScopeItem::Invalid {
            name: name.to_string(),
        },
    }
}

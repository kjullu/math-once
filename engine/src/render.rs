use std::borrow::Cow;

use crate::FastMap as HashMap;

use crate::eval::*;
use crate::symbols::*;
use crate::tokenize::*;
use crate::units::*;

pub fn is_scientific_size_unit(unit: Option<&str>) -> bool {
    unit.map_or(false, |u| u.contains("10^("))
}

pub fn display_number_tokens(
    value: f64,
    exact: Option<f64>,
    mut digits: Option<i64>,
    significant_digits: Option<i64>,
) -> Vec<String> {
    let exact = exact.unwrap_or(value);
    let magnitude = exact.abs();
    if let Some(sd) = significant_digits {
        let rounded_mag = value.abs();
        digits = Some(if rounded_mag == 0.0 {
            sd - 1
        } else {
            sd - 1 - (rounded_mag.log10().floor() as i64)
        });
    }
    if magnitude == 0.0 || (magnitude >= 0.0001 && magnitude < 1_000_000_000.0) {
        let mut rendered = typst_float_str(value);
        let rounding_noise = value.abs().max(magnitude) * 8.881784197001252e-16;
        if let Some(d) = digits {
            if d > 0 && (significant_digits.is_some() || (value - exact).abs() > rounding_noise) {
                let dec_places = if let Some(dot) = rendered.find('.') {
                    (rendered.len() - dot - 1) as i64
                } else {
                    0
                };
                if dec_places < d {
                    if dec_places == 0 {
                        rendered.push('.');
                    }
                    for _ in 0..(d - dec_places) {
                        rendered.push('0');
                    }
                }
            }
        }
        return vec![rendered];
    }

    let mut normalized = magnitude;
    let mut exponent = 0i64;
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

    let coeff_digits = if let Some(sd) = significant_digits {
        digits = Some(sd - 1);
        sd - 1
    } else {
        digits.unwrap_or(10)
    };
    let mut coeff = typst_round(normalized, coeff_digits);
    if coeff.abs() >= 10.0 {
        coeff /= 10.0;
        exponent += 1;
    }
    let mut rendered = typst_float_str(coeff);
    if let Some(d) = digits {
        if d > 0 {
            let dec_places = if let Some(dot) = rendered.find('.') {
                (rendered.len() - dot - 1) as i64
            } else {
                0
            };
            if dec_places < d {
                if dec_places == 0 {
                    rendered.push('.');
                }
                for _ in 0..(d - dec_places) {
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

pub fn displayed_number_rounded(
    value: f64,
    exact: Option<f64>,
    digits: Option<i64>,
    significant_digits: Option<i64>,
) -> bool {
    let mut exact = exact.unwrap_or(value);
    let tokens = display_number_tokens(value, Some(exact), digits, significant_digits);
    let mut shown: f64 = tokens[0].replace('\u{2212}', "-").parse().unwrap_or(0.0);
    if tokens.len() > 1 {
        let mut norm = exact.abs();
        while norm >= 10.0 {
            norm /= 10.0;
        }
        while norm < 1.0 {
            norm *= 10.0;
        }
        exact = if exact < 0.0 { -norm } else { norm };
        if shown.abs() < exact.abs() / 5.0 {
            shown *= 10.0;
        }
    }
    (shown - exact).abs() > exact.abs().max(shown.abs()) * 1e-12
}

pub fn scalar_rounded(s: &ScalarResult) -> bool {
    displayed_number_rounded(
        s.value,
        Some(s.exact),
        Some(s.digits),
        s.significant_digits,
    )
}

pub fn alternatives_rounded(a: &AlternativesResult) -> bool {
    a.branches.iter().any(scalar_rounded)
}

pub fn outcome_rounded(outcome: &EvalOutcome) -> bool {
    match outcome {
        EvalOutcome::Scalar(s) => scalar_rounded(s),
        EvalOutcome::Alternatives(a) => alternatives_rounded(a),
        EvalOutcome::Vector(v) => v.components.iter().any(scalar_rounded),
        EvalOutcome::Matrix(m) => m.rows.iter().any(|r| r.iter().any(scalar_rounded)),
    }
}

pub fn result_sign_math(approx: ApproxMode, rounded: bool) -> &'static str {
    if approx == ApproxMode::True || (approx == ApproxMode::Auto && rounded) {
        "#sym.approx;"
    } else {
        "#math.eq;"
    }
}

pub fn result_tokens(s: &ScalarResult) -> Vec<String> {
    let mut tokens = display_number_tokens(
        s.value,
        Some(s.exact),
        Some(s.digits),
        s.significant_digits,
    );
    let unit = s.unit_source.as_deref().or(s.unit.as_deref());
    if let Some(u) = unit {
        if is_scientific_size_unit(Some(u)) {
            tokens.push("*".to_string());
        }
        if is_name(u) && !u.contains('_') && symbol_by_name(u).is_none() {
            tokens.push(u.to_string());
        } else if let Ok(ut) = tokenize(u) {
            tokens.extend(ut);
        }
    }
    tokens
}

pub fn comparable_unit_tokens(tokens: &[String]) -> Vec<String> {
    let mut result = Vec::with_capacity(tokens.len());
    let mut i = 0;
    while i < tokens.len() {
        if tokens[i] == "(" {
            let mut depth = 1i32;
            let mut closing = i + 1;
            while closing < tokens.len() && depth > 0 {
                if tokens[closing] == "(" {
                    depth += 1;
                } else if tokens[closing] == ")" {
                    depth -= 1;
                }
                closing += 1;
            }
            if depth != 0 {
                result.push(tokens[i].clone());
                i += 1;
                continue;
            }
            let inner = comparable_unit_tokens(&tokens[i + 1..closing - 1]);
            let atomic = inner.len() == 1
                && (is_number(&inner[0])
                    || is_name(&inner[0])
                    || is_quoted_unit(&inner[0])
                    || is_text_unit(&inner[0]));
            let atomic_power = inner.len() == 3
                && (is_name(&inner[0]) || is_quoted_unit(&inner[0]) || is_text_unit(&inner[0]))
                && inner[1] == "^"
                && is_number(&inner[2]);
            if atomic || atomic_power {
                result.extend(inner);
            } else {
                result.push("(".to_string());
                result.extend(inner);
                result.push(")".to_string());
            }
            i = closing;
        } else {
            result.push(tokens[i].clone());
            i += 1;
        }
    }
    result
}

pub fn equivalent_tokens(left: &[String], right: &[String]) -> bool {
    let l = comparable_unit_tokens(left);
    let r = comparable_unit_tokens(right);
    if l.len() != r.len() {
        return false;
    }
    for (lt, rt) in l.iter().zip(r.iter()) {
        if is_number(lt) && is_number(rt) {
            if parse_f64_token(lt) != parse_f64_token(rt) {
                return false;
            }
        } else if is_quoted_unit(lt) && quoted_unit_name(lt) == rt {
            continue;
        } else if is_quoted_unit(rt) && quoted_unit_name(rt) == lt {
            continue;
        } else if lt != rt {
            return false;
        }
    }
    true
}

pub fn structure_equivalent(tokens: &[String], outcome: &EvalOutcome) -> bool {
    match outcome {
        EvalOutcome::Vector(v) => {
            let Some(comps) = vector_components(tokens) else {
                return false;
            };
            comps.len() == v.components.len()
                && comps.iter().zip(v.components.iter()).all(|(toks, comp)| {
                    let rt = tokenize(&result_tokens(comp).join(" ")).unwrap_or_default();
                    equivalent_tokens(toks, &rt)
                })
        }
        EvalOutcome::Matrix(m) => {
            let Some(rows) = matrix_rows(tokens) else {
                return false;
            };
            rows.len() == m.rows.len()
                && rows.iter().zip(m.rows.iter()).all(|(trow, rrow)| {
                    trow.len() == rrow.len()
                        && trow.iter().zip(rrow.iter()).all(|(toks, cell)| {
                            let rt = tokenize(&result_tokens(cell).join(" ")).unwrap_or_default();
                            equivalent_tokens(toks, &rt)
                        })
                })
        }
        _ => false,
    }
}

pub fn kept_constant(token: &str, scope: &OrderedScope, substitute_constants: bool) -> bool {
    if substitute_constants || !is_built_in_constant(token) {
        return false;
    }
    matches!(
        scope_get(scope, token),
        None | Some(ScopeItem::Number(_)) | Some(ScopeItem::Int(_)) | Some(ScopeItem::Decimal { .. })
    )
}

// For the substitution step, swap each `get(D, x)` on a stored vector or
// matrix for a temporary name holding the picked value, so the step shows the
// number. Calls on other expressions stay as written.
fn stored_get_values(tokens: &[String], scope: &OrderedScope) -> (Vec<String>, OrderedScope) {
    let mut scope = scope.clone();
    let mut output = Vec::with_capacity(tokens.len());
    let mut index = 0;
    let mut counter = 0usize;
    while index < tokens.len() {
        let token = &tokens[index];
        if token == "get" && tokens.get(index + 1).map_or(false, |t| t == "(") {
            let mut depth = 1i32;
            let mut closing = index + 2;
            while closing < tokens.len() && depth > 0 {
                if tokens[closing] == "(" {
                    depth += 1;
                }
                if tokens[closing] == ")" {
                    depth -= 1;
                }
                closing += 1;
            }
            let args = if depth == 0 {
                split_top_level(&tokens[index + 2..closing - 1], ",")
            } else {
                Vec::new()
            };
            let stored = args
                .first()
                .filter(|target| target.len() == 1)
                .and_then(|target| scope_get(&scope, &target[0]))
                .filter(|item| item.is_structure());
            if let Some(item) = stored {
                if let Ok(picked) = get_scope_item(Some(item), &args[1..]) {
                    let name = temporary_get_name(&mut counter, &scope, tokens);
                    scope_insert(&mut scope, name.clone(), ScopeItem::Scalar(picked));
                    output.push(name);
                    index = closing;
                    continue;
                }
            }
        }
        output.push(token.clone());
        index += 1;
    }
    (output, scope)
}

pub fn expand_variables(
    tokens: &[String],
    scope: &OrderedScope,
    substitute_constants: bool,
) -> (Vec<String>, bool) {
    if scope.is_empty() {
        return (Vec::new(), false);
    }
    let picked;
    let (tokens, scope): (&[String], &OrderedScope) = if uses_builtin_get(tokens, scope) {
        picked = stored_get_values(tokens, scope);
        (&picked.0, &picked.1)
    } else {
        (tokens, scope)
    };
    let selectors = selector_positions(tokens, scope);
    if !tokens.iter().any(|t| {
            is_name(t)
                && scope_get(scope, t).map_or(false, |it| {
                    it.is_numeric_scope_entry() && !kept_constant(t, scope, substitute_constants)
                })
        })
    {
        return (Vec::new(), false);
    }
    let mut expanded = Vec::with_capacity(tokens.len() + 8);
    let mut changed = false;
    for (index, token) in tokens.iter().enumerate() {
        let Some(item) = scope_get(scope, token).filter(|_| !selectors.contains(&index)) else {
            expanded.push(token.clone());
            continue;
        };
        if !is_name(token) {
            expanded.push(token.clone());
            continue;
        }
        if !kept_constant(token, scope, substitute_constants) && item.is_numeric_scope_entry() {
            let previous = if index > 0 {
                Some(tokens[index - 1].as_str())
            } else {
                None
            };
            let implicit_product = previous.map_or(false, can_end);
            if implicit_product {
                expanded.push("*".to_string());
            }
            let mut substituted = match item {
                ScopeItem::Scalar(s) => {
                    let mut vt = display_number_tokens(
                        s.value,
                        Some(s.exact),
                        Some(s.digits),
                        s.significant_digits,
                    );
                    if let Some(u) = s.unit_source.as_deref().or(s.unit.as_deref()) {
                        if is_name(u) && !u.contains('_') && symbol_by_name(u).is_none() {
                            vt.push(u.to_string());
                        } else if let Ok(ut) = tokenize(u) {
                            vt.extend(ut);
                        }
                    }
                    vt
                }
                ScopeItem::Int(n) => vec![if *n < 0 {
                    format!("\u{2212}{}", n.unsigned_abs())
                } else {
                    n.to_string()
                }],
                ScopeItem::Number(n) => vec![typst_float_str(*n)],
                ScopeItem::Decimal { text, .. } => vec![text.clone()],
                _ => vec![token.clone()],
            };
            let negative = substituted[0].starts_with('-') || substituted[0].starts_with('\u{2212}');
            let compound = substituted.len() > 1;
            let follows_op = matches!(previous, Some("+" | "-" | "*" | "×" | "/" | "^"));
            let next_tok = tokens.get(index + 1).map(|s| s.as_str());
            if (negative || compound)
                && (next_tok == Some("^")
                    || (compound && next_tok == Some("/"))
                    || matches!(previous, Some("/" | "^"))
                    || (negative && (follows_op || implicit_product)))
            {
                let mut wrapped = Vec::with_capacity(substituted.len() + 2);
                wrapped.push("(".to_string());
                wrapped.extend(substituted);
                wrapped.push(")".to_string());
                substituted = wrapped;
            }
            expanded.extend(substituted);
            if let Some(nt) = next_tok {
                if can_start(nt)
                    && !(is_name(nt)
                        && scope_contains(scope, nt)
                        && !kept_constant(nt, scope, substitute_constants))
                {
                    expanded.push("*".to_string());
                }
            }
            changed = true;
        } else {
            expanded.push(token.clone());
        }
    }
    (expanded, changed)
}

pub fn is_degree_token(
    token: &str,
    scope: &OrderedScope,
    aliases: &HashMap<String, String>,
) -> bool {
    if !is_degree_token_str(token) {
        return false;
    }
    let name = if is_quoted_unit(token) {
        quoted_unit_name(token)
    } else {
        token
    };
    !scope_contains(scope, name) && !aliases.contains_key(name)
}

pub fn unit_gap_math(tokens: &[String], aliases: &HashMap<String, String>) -> &'static str {
    if let Some(first) = tokens.first() {
        if is_degree_token(first, &Vec::new(), aliases) {
            return "#h(0em);";
        }
    }
    "#h(0.2em);"
}

fn unwrap_part(mut part: Vec<String>) -> Vec<String> {
    while part.len() >= 2 && part[0] == "(" && part.last().unwrap() == ")" {
        let mut depth = 0i32;
        let mut whole = true;
        for (pos, tok) in part.iter().enumerate() {
            if tok == "(" {
                depth += 1;
            } else if tok == ")" {
                depth -= 1;
            }
            if depth == 0 && pos < part.len() - 1 {
                whole = false;
                break;
            }
        }
        if !whole {
            break;
        }
        part = part[1..part.len() - 1].to_vec();
    }
    part
}

pub fn subscript_log_tokens(tokens: &[String]) -> Vec<String> {
    let mut result = Vec::with_capacity(tokens.len() + 4);
    let mut i = 0;
    while i < tokens.len() {
        if tokens[i] == "log" && tokens.get(i + 1).map(|s| s.as_str()) == Some("(") {
            let mut depth = 0i32;
            let mut comma = None;
            let mut close = None;
            for pos in (i + 1)..tokens.len() {
                if tokens[pos] == "(" {
                    depth += 1;
                } else if tokens[pos] == ")" {
                    depth -= 1;
                    if depth == 0 {
                        close = Some(pos);
                        break;
                    }
                } else if tokens[pos] == "," && depth == 1 && comma.is_none() {
                    comma = Some(pos);
                }
            }
            if let (Some(c), Some(cl)) = (comma, close) {
                let inner = unwrap_part(subscript_log_tokens(&tokens[i + 2..c]));
                let base = unwrap_part(subscript_log_tokens(&tokens[c + 1..cl]));
                result.push("log".to_string());
                result.push("_".to_string());
                result.push("(".to_string());
                result.extend(base);
                result.push(")".to_string());
                result.push("(".to_string());
                result.extend(inner);
                result.push(")".to_string());
                i = cl + 1;
                continue;
            }
        }
        result.push(tokens[i].clone());
        i += 1;
    }
    result
}

fn escape_typst_str(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            '"' => out.push_str("\\\""),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            _ => out.push(c),
        }
    }
    out.push('"');
    out
}

fn render_variable(token: &str) -> String {
    if token.contains('_') {
        let mut parts = token.split('_');
        let render_part = |part: &str| -> String {
            if variable_symbol_value(part).is_some()
                || part.chars().count() == 1
                || is_number(part)
            {
                part.to_string()
            } else {
                format!("\"{}\"", part)
            }
        };
        let first = parts.next().unwrap_or("");
        let mut out = render_part(first);
        for p in parts {
            out.push('_');
            out.push_str(&render_part(p));
        }
        out
    } else if variable_symbol_value(token).is_some() {
        token.to_string()
    } else {
        format!("\"{}\"", token)
    }
}

/// Convert tokens into exact Typst math source matching `render-tokens` in `math-once.typ:3777-3943`.
pub fn render_tokens_to_math(
    raw_tokens: &[String],
    scope: &OrderedScope,
    aliases: &HashMap<String, String>,
) -> String {
    let abs_owned: Vec<String>;
    let after_abs: &[String] = if raw_tokens.iter().any(|t| t == "|") {
        if let Some(t) = absolute_value_tokens(raw_tokens) {
            abs_owned = t;
            &abs_owned
        } else {
            raw_tokens
        }
    } else {
        raw_tokens
    };
    let log_owned: Vec<String>;
    let tokens: &[String] = if after_abs.iter().any(|t| t == "log") {
        log_owned = subscript_log_tokens(after_abs);
        &log_owned
    } else {
        after_abs
    };

    let mut abs_opens: Vec<usize> = Vec::new();
    let mut abs_closes: Vec<usize> = Vec::new();
    if tokens.iter().any(|t| t == "abs") {
        let mut parens: Vec<bool> = Vec::new();
        for (idx, tok) in tokens.iter().enumerate() {
            if tok == "(" {
                let mag = idx > 0 && tokens[idx - 1] == "abs";
                parens.push(mag);
                if mag {
                    abs_opens.push(idx);
                }
            } else if tok == ")" && !parens.is_empty() {
                if parens.pop().unwrap() {
                    abs_closes.push(idx);
                }
            }
        }
    }

    let mut source = String::with_capacity(tokens.len() * 6);
    for (idx, token) in tokens.iter().enumerate() {
        let b0 = token.as_bytes().first().copied().unwrap_or(0);
        let piece: Cow<'_, str> = if !abs_opens.is_empty() && abs_opens.contains(&idx) {
            Cow::Borrowed("lr(|")
        } else if !abs_closes.is_empty() && abs_closes.contains(&idx) {
            Cow::Borrowed("|)")
        } else if token == "abs" && abs_opens.contains(&(idx + 1)) {
            continue;
        } else if token == "*" {
            Cow::Borrowed("dot")
        } else if token.len() == 1
            && matches!(
                b0,
                b'(' | b')' | b'+' | b'-' | b'/' | b'^' | b',' | b';' | b'=' | b'|'
            )
        {
            Cow::Borrowed(token.as_str())
        } else if b0.is_ascii_digit() || (b0 == b'.' && is_number(token)) {
            if token.contains('e') || token.contains('E') {
                let lower = token.replace('E', "e");
                let mut sp = lower.split('e');
                let mantissa = sp.next().unwrap_or("");
                let exp_val: i64 = sp.next().unwrap_or("0").parse().unwrap_or(0);
                let exp_str = if exp_val < 0 {
                    format!("\u{2212}{}", -exp_val)
                } else {
                    exp_val.to_string()
                };
                let power = format!("{} dot 10^({})", mantissa, exp_str);
                let prev_is_tight = idx > 0 && matches!(tokens[idx - 1].as_str(), "/" | "^");
                let next_is_tight =
                    idx + 1 < tokens.len() && matches!(tokens[idx + 1].as_str(), "/" | "^");
                if prev_is_tight || next_is_tight {
                    Cow::Owned(format!("({})", power))
                } else {
                    Cow::Owned(power)
                }
            } else {
                Cow::Borrowed(token.as_str())
            }
        } else if is_math_symbol(token) {
            let payload = math_symbol_payload(token);
            if let Some(raw) = payload.strip_prefix(':') {
                Cow::Owned(format!("class(\"normal\", {})", escape_typst_str(raw)))
            } else {
                Cow::Borrowed(payload)
            }
        } else if is_text_unit(token) {
            Cow::Owned(format!("upright(\"{}\")", text_unit_name(token)))
        } else if is_degree_token(token, scope, aliases) {
            Cow::Borrowed("degree")
        } else if is_quoted_unit(token) {
            let name = quoted_unit_name(token);
            let sym_toks = tokenize(name).unwrap_or_default();
            if resolve_unit(name).is_none() && variable_symbol_value(name).is_some() {
                Cow::Borrowed(name)
            } else if sym_toks.len() == 1 && is_math_symbol(&sym_toks[0]) {
                Cow::Owned(render_tokens_to_math(&sym_toks, scope, aliases))
            } else {
                Cow::Owned(format!("upright(\"{}\")", unit_display_name(name)))
            }
        } else if is_name(token) {
            if is_rendered_operator(token)
                && idx + 1 < tokens.len()
                && tokens[idx + 1] == "("
            {
                Cow::Owned(format!("op(\"{}\")", token))
            } else if is_math_function(token) {
                Cow::Borrowed(token.as_str())
            } else if token == "vec" {
                Cow::Borrowed("vec")
            } else if matches!(token.as_str(), "matrix" | "mat") {
                Cow::Borrowed("mat")
            } else if let Some(rest_name) = token.strip_prefix("arrow_") {
                let parts: Vec<&str> = rest_name.split('_').collect();
                if is_point_name_pattern(parts[0]) && variable_symbol_value(parts[0]).is_none() {
                    let points: Vec<String> = parts[0].chars().map(|c| c.to_string()).collect();
                    let mut s = format!("arrow({})", points.join(" "));
                    if parts.len() > 1 {
                        s.push('_');
                        s.push_str(&render_variable(&parts[1..].join("_")));
                    }
                    Cow::Owned(s)
                } else {
                    let mut s = format!("arrow({})", render_variable(parts[0]));
                    if parts.len() > 1 {
                        s.push('_');
                        s.push_str(&render_variable(&parts[1..].join("_")));
                    }
                    Cow::Owned(s)
                }
            } else if aliases.contains_key(token) {
                Cow::Owned(format!("upright(\"{}\")", token))
            } else if scope_contains(scope, token) {
                Cow::Owned(render_variable(token))
            } else if token == "degree" {
                Cow::Borrowed("degree")
            } else if matches!(token.as_str(), "meter" | "metre") {
                Cow::Borrowed("upright(\"m\")")
            } else if resolve_unit(token).is_some() {
                Cow::Owned(format!("upright(\"{}\")", unit_display_name(token)))
            } else {
                Cow::Owned(render_variable(token))
            }
        } else if token == "±" {
            Cow::Borrowed("plus.minus")
        } else if token == "∓" {
            Cow::Borrowed("minus.plus")
        } else {
            Cow::Borrowed(token.as_str())
        };
        if piece.is_empty() {
            continue;
        }
        let suppress_space = source.is_empty()
            || source.ends_with("lr(|")
            || piece.as_ref() == "|)"
            || piece.as_ref() == "_"
            || source.ends_with('_')
            || (idx > 0
                && !abs_opens.contains(&idx)
                && is_source_function(&tokens[idx - 1])
                && tokens[idx] == "(");
        if !suppress_space {
            source.push(' ');
        }
        source.push_str(&piece);
    }
    source
}

pub fn render_scalar_result_to_math(
    s: &ScalarResult,
    aliases: &HashMap<String, String>,
    show_unit: bool,
) -> String {
    let unit = s.unit_source.as_deref().or(s.unit.as_deref());
    let num_toks = display_number_tokens(
        s.value,
        Some(s.exact),
        Some(s.digits),
        s.significant_digits,
    );
    if show_unit && is_scientific_size_unit(unit) {
        let mut combined = num_toks;
        combined.push("*".to_string());
        if let Ok(ut) = tokenize(unit.unwrap()) {
            combined.extend(ut);
        }
        render_tokens_to_math(&combined, &Vec::new(), aliases)
    } else {
        let mut body = if num_toks.len() == 1
            && !num_toks[0].contains('e')
            && !num_toks[0].contains('E')
        {
            num_toks.into_iter().next().unwrap()
        } else {
            render_tokens_to_math(&num_toks, &Vec::new(), aliases)
        };
        if show_unit {
            if let Some(u) = unit {
                if is_name(u)
                    && !u.contains('_')
                    && !is_degree_token_str(u)
                    && !matches!(u, "meter" | "metre")
                    && !u.ends_with("ohm")
                    && !is_math_function(u)
                    && !matches!(u, "vec" | "matrix" | "mat")
                    && symbol_by_name(u).is_none()
                    && (aliases.contains_key(u) || resolve_unit(u).is_some())
                {
                    body.push_str("#h(0.2em);upright(\"");
                    body.push_str(u);
                    body.push_str("\")");
                } else if let Ok(ut) = tokenize(u) {
                    body.push_str(unit_gap_math(&ut, aliases));
                    body.push_str(&render_tokens_to_math(&ut, &Vec::new(), aliases));
                }
            }
        }
        body
    }
}

pub fn render_alternatives_to_math(
    a: &AlternativesResult,
    aliases: &HashMap<String, String>,
    show_unit: bool,
) -> String {
    let parts: Vec<String> = a
        .branches
        .iter()
        .map(|b| render_scalar_result_to_math(b, aliases, show_unit))
        .collect();
    parts.join("#h(0.25em);or#h(0.25em);")
}

pub fn render_outcome_to_math(
    outcome: &EvalOutcome,
    aliases: &HashMap<String, String>,
    show_unit: bool,
) -> String {
    match outcome {
        EvalOutcome::Scalar(s) => render_scalar_result_to_math(s, aliases, show_unit),
        EvalOutcome::Alternatives(a) => render_alternatives_to_math(a, aliases, show_unit),
        EvalOutcome::Vector(v) => {
            let comps: Vec<String> = v
                .components
                .iter()
                .map(|c| render_scalar_result_to_math(c, aliases, show_unit))
                .collect();
            format!("vec({})", comps.join(", "))
        }
        EvalOutcome::Matrix(m) => {
            let rows: Vec<String> = m
                .rows
                .iter()
                .map(|r| {
                    r.iter()
                        .map(|c| render_scalar_result_to_math(c, aliases, show_unit))
                        .collect::<Vec<_>>()
                        .join(", ")
                })
                .collect();
            format!("mat({})", rows.join("; "))
        }
    }
}

pub fn render_assignment_body_to_math(
    name: &str,
    tokens: &[String],
    outcome: &EvalOutcome,
    current: &OrderedScope,
    aliases: &HashMap<String, String>,
    show_result: bool,
    show_substitution: bool,
    show_unit: bool,
    result_only: bool,
    substitute_constants: bool,
    approx: ApproxMode,
) -> String {
    if result_only {
        return render_outcome_to_math(outcome, aliases, show_unit);
    }
    let lhs_name = if !name.starts_with("arrow_")
        && !is_degree_token_str(name)
        && !is_math_function(name)
        && !matches!(name, "vec" | "matrix" | "mat")
        && !aliases.contains_key(name)
        && is_name(name)
    {
        render_variable(name)
    } else {
        let name_scope = vec![(name.to_string(), ScopeItem::Number(0.0))];
        render_tokens_to_math(&[name.to_string()], &name_scope, aliases)
    };
    let mut body = format!(
        "{}#h(0.25em);#math.eq;#h(0.25em);{}",
        lhs_name,
        render_tokens_to_math(tokens, current, aliases),
    );
    if show_result {
        let (expanded, has_vars) = if show_substitution {
            expand_variables(tokens, current, substitute_constants)
        } else {
            (Vec::new(), false)
        };
        let last_visible = if has_vars && show_substitution {
            expanded.as_slice()
        } else {
            tokens
        };
        let is_struct = matches!(outcome, EvalOutcome::Vector(_) | EvalOutcome::Matrix(_));
        let shows_result_step = (is_struct && !structure_equivalent(last_visible, outcome))
            || matches!(outcome, EvalOutcome::Alternatives(_))
            || match outcome {
                EvalOutcome::Scalar(s) => !equivalent_tokens(last_visible, &result_tokens(s)),
                _ => false,
            };
        let sign = result_sign_math(
            approx,
            approx == ApproxMode::Auto && outcome_rounded(outcome),
        );
        if has_vars && show_substitution {
            let sub_sign = if shows_result_step { "#math.eq;" } else { sign };
            body.push_str("#h(0.25em);");
            body.push_str(sub_sign);
            body.push_str("#h(0.25em);");
            body.push_str(&render_tokens_to_math(&expanded, &Vec::new(), aliases));
        }
        if shows_result_step {
            body.push_str("#h(0.25em);");
            body.push_str(sign);
            body.push_str("#h(0.25em);");
            body.push_str(&render_outcome_to_math(outcome, aliases, show_unit));
        }
    }
    body
}

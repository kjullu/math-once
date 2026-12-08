use std::borrow::Cow;

use crate::eval::{EvalOutput, Scope, parse_f64_fast};
use crate::units::{
    is_built_in_constant, is_degree_token, is_math_function, is_name_token, is_number_token,
    is_operator_token, is_quoted_unit, is_rendered_operator_name, is_source_function,
    push_unit_display_name, quoted_unit_name, resolve_unit, var_symbol_by_name,
};

const E_STR: &str = "2.718281828459045";
const PI_STR: &str = "3.141592653589793";

#[inline]
fn fast_upright_scope_ref(name: &str) -> Option<&'static str> {
    match name {
        "m" => Some("#_m;"),
        "s" => Some("#_s;"),
        "kg" => Some("#_kg;"),
        "N" => Some("#_N;"),
        "J" => Some("#_J;"),
        "W" => Some("#_W;"),
        "g" => Some("#_g;"),
        "Pa" => Some("#_Pa;"),
        "A" => Some("#_A;"),
        "V" => Some("#_V;"),
        "K" => Some("#_K;"),
        "C" => Some("#_C;"),
        "Hz" => Some("#_Hz;"),
        "cm" => Some("#_cm;"),
        "mm" => Some("#_mm;"),
        "km" => Some("#_km;"),
        "ms" => Some("#_ms;"),
        "mol" => Some("#_mol;"),
        "rad" => Some("#_rad;"),
        _ => None,
    }
}

#[inline]
fn push_upright_unit(out: &mut String, name: &str) {
    if let Some(sc) = fast_upright_scope_ref(name) {
        out.push_str(sc);
    } else {
        out.push_str("upright(\"");
        push_unit_display_name(out, name);
        out.push_str("\")");
    }
}

fn can_end(tok: &str) -> bool {
    tok == ")"
        || (!is_operator_token(tok)
            && (is_number_token(tok) || is_quoted_unit(tok) || is_name_token(tok)))
}

fn can_start(tok: &str) -> bool {
    tok == "("
        || (!is_operator_token(tok)
            && (is_number_token(tok) || is_quoted_unit(tok) || is_name_token(tok)))
}

/// Exact port of `expand-variables` for scalar scope (with `substitute_constants` flag).
pub fn expand_variables<'a>(
    tokens: &'a [String],
    scope: &Scope,
    substitute_constants: bool,
) -> (Cow<'a, [String]>, bool) {
    if !scope.has_user_entries() && (!substitute_constants || !scope.include_consts()) {
        return (Cow::Borrowed(tokens), false);
    }
    let mut expanded: Vec<String> = Vec::with_capacity(tokens.len() + 8);
    let mut changed = false;
    let count = tokens.len();
    for index in 0..count {
        let token = &tokens[index];
        let mut const_sub: Option<&'static str> = None;
        let user_sub: Option<&[String]> = if let Some(var) = scope.get_user_var(token.as_str()) {
            if var.sub_tokens.is_empty() {
                None
            } else {
                Some(&var.sub_tokens)
            }
        } else if substitute_constants && scope.include_consts() {
            if token == "e" {
                const_sub = Some(E_STR);
                None
            } else if token == "pi" {
                const_sub = Some(PI_STR);
                None
            } else {
                None
            }
        } else {
            None
        };
        if user_sub.is_none() && const_sub.is_none() {
            expanded.push(token.clone());
            continue;
        }
        let prev = if index > 0 {
            Some(tokens[index - 1].as_str())
        } else {
            None
        };
        let implicit_product =
            prev.is_some_and(|p| p == ")" || (!is_operator_token(p) && can_end(p)));
        if implicit_product {
            expanded.push("*".to_string());
        }
        let first_sub = if let Some(us) = user_sub {
            us[0].as_str()
        } else {
            const_sub.unwrap()
        };
        let negative = first_sub.starts_with('-') || first_sub.starts_with('−');
        let compound = user_sub.is_some_and(|us| us.len() > 1);
        let next = if index + 1 < count {
            Some(tokens[index + 1].as_str())
        } else {
            None
        };
        let follows_op = prev.is_some_and(|p| matches!(p, "+" | "-" | "*" | "×" | "/" | "^"));
        let needs_parens = (negative || compound)
            && (next == Some("^")
                || (compound && next == Some("/"))
                || prev.is_some_and(|p| p == "/" || p == "^")
                || (negative && (follows_op || implicit_product)));
        if needs_parens {
            expanded.push("(".to_string());
            if let Some(us) = user_sub {
                expanded.extend(us.iter().cloned());
            } else {
                expanded.push(const_sub.unwrap().to_string());
            }
            expanded.push(")".to_string());
        } else if let Some(us) = user_sub {
            expanded.extend(us.iter().cloned());
        } else {
            expanded.push(const_sub.unwrap().to_string());
        }
        if let Some(nt) = next {
            if nt == "(" || (!is_operator_token(nt) && can_start(nt)) {
                let next_will_sub = scope.contains_key(nt)
                    && (substitute_constants || !is_built_in_constant(nt));
                if !next_will_sub {
                    expanded.push("*".to_string());
                }
            }
        }
        changed = true;
    }
    if changed {
        (Cow::Owned(expanded), true)
    } else {
        (Cow::Borrowed(tokens), false)
    }
}

pub fn comparable_unit_tokens(tokens: &[String]) -> Cow<'_, [String]> {
    if !tokens.iter().any(|t| t == "(") {
        return Cow::Borrowed(tokens);
    }
    let mut result = Vec::with_capacity(tokens.len());
    let mut index = 0;
    while index < tokens.len() {
        if tokens[index] == "(" {
            let mut depth = 1i32;
            let mut closing = index + 1;
            while closing < tokens.len() && depth > 0 {
                if tokens[closing] == "(" {
                    depth += 1;
                } else if tokens[closing] == ")" {
                    depth -= 1;
                }
                closing += 1;
            }
            if depth != 0 {
                result.push(tokens[index].clone());
                index += 1;
                continue;
            }
            let inner = comparable_unit_tokens(&tokens[index + 1..closing - 1]);
            let atomic = inner.len() == 1
                && (is_number_token(&inner[0])
                    || is_name_token(&inner[0])
                    || is_quoted_unit(&inner[0]));
            let atomic_power = inner.len() == 3
                && (is_name_token(&inner[0]) || is_quoted_unit(&inner[0]))
                && inner[1] == "^"
                && is_number_token(&inner[2]);
            if atomic || atomic_power {
                result.extend(inner.iter().cloned());
            } else {
                result.push("(".to_string());
                result.extend(inner.iter().cloned());
                result.push(")".to_string());
            }
            index = closing;
        } else {
            result.push(tokens[index].clone());
            index += 1;
        }
    }
    Cow::Owned(result)
}

pub fn equivalent_tokens(left: &[String], right: &[String]) -> bool {
    if left == right {
        return true;
    }
    let l = comparable_unit_tokens(left);
    let r = comparable_unit_tokens(right);
    if l.len() != r.len() {
        return false;
    }
    for (lt, rt) in l.iter().zip(r.iter()) {
        if lt == rt {
            continue;
        }
        if is_number_token(lt) && is_number_token(rt) {
            let lf = parse_f64_fast(lt);
            let rf = parse_f64_fast(rt);
            if lf != rf {
                return false;
            }
        } else if is_quoted_unit(lt) && quoted_unit_name(lt) == rt.as_str() {
            continue;
        } else if is_quoted_unit(rt) && quoted_unit_name(rt) == lt.as_str() {
            continue;
        } else {
            return false;
        }
    }
    true
}

#[inline]
pub fn push_variable(out: &mut String, tok: &str) {
    if tok.contains('_') {
        for (i, part) in tok.split('_').enumerate() {
            if i > 0 {
                out.push('_');
            }
            if part.len() == 1
                || is_number_token(part)
                || var_symbol_by_name(part).is_some()
                || part.chars().count() == 1
            {
                out.push_str(part);
            } else {
                out.push('"');
                out.push_str(part);
                out.push('"');
            }
        }
    } else if var_symbol_by_name(tok).is_some() {
        out.push_str(tok);
    } else {
        out.push('"');
        out.push_str(tok);
        out.push('"');
    }
}

pub fn render_variable(tok: &str) -> String {
    let mut out = String::with_capacity(tok.len() + 4);
    push_variable(&mut out, tok);
    out
}

fn push_i32(out: &mut String, mut v: i32) {
    if v < 0 {
        out.push('-');
        v = -v;
    }
    if v == 0 {
        out.push('0');
        return;
    }
    let mut buf = [0u8; 12];
    let mut n = 0;
    while v > 0 {
        buf[n] = b'0' + (v % 10) as u8;
        v /= 10;
        n += 1;
    }
    for i in (0..n).rev() {
        out.push(buf[i] as char);
    }
}

/// Emit exact Typst math source string matching `render-tokens` in `math-once.typ`.
pub fn push_tokens_to_typst(out: &mut String, tokens: &[String], scope: &Scope) {
    let len = tokens.len();
    let start_len = out.len();
    for (idx, tok) in tokens.iter().enumerate() {
        if tok.is_empty() {
            continue;
        }
        let no_space = out.len() == start_len
            || out.ends_with('(')
            || tok == ")"
            || tok == "_"
            || out.ends_with('_')
            || (idx > 0 && is_source_function(&tokens[idx - 1]) && tok == "(");
        if !no_space {
            out.push(' ');
        }
        if is_degree_token(tok) {
            let bare = if is_quoted_unit(tok) {
                quoted_unit_name(tok)
            } else {
                tok.as_str()
            };
            if !scope.contains_key(bare) {
                out.push_str("degree");
            } else {
                push_variable(out, bare);
            }
        } else if is_quoted_unit(tok) {
            let name = quoted_unit_name(tok);
            if resolve_unit(name).is_none() && var_symbol_by_name(name).is_some() {
                out.push_str(name);
            } else {
                push_upright_unit(out, name);
            }
        } else if is_name_token(tok) {
            if is_rendered_operator_name(tok) && idx + 1 < len && tokens[idx + 1] == "(" {
                out.push_str("op(\"");
                out.push_str(tok);
                out.push_str("\")");
            } else if is_math_function(tok) {
                out.push_str(tok);
            } else if scope.contains_key(tok.as_str()) {
                push_variable(out, tok);
            } else if tok == "degree" {
                out.push_str("degree");
            } else if tok == "meter" || tok == "metre" {
                out.push_str("#_m;");
            } else if resolve_unit(tok).is_some() {
                push_upright_unit(out, tok);
            } else {
                push_variable(out, tok);
            }
        } else if tok == "*" {
            out.push_str("dot");
        } else if tok == "±" {
            out.push_str("plus.minus");
        } else if tok == "∓" {
            out.push_str("minus.plus");
        } else if is_number_token(tok) && (tok.contains('e') || tok.contains('E')) {
            let epos = tok.find(['e', 'E']).unwrap();
            let mantissa = &tok[..epos];
            let exp: i32 = tok[epos + 1..].parse().unwrap_or(0);
            let prev_is = idx > 0 && (tokens[idx - 1] == "/" || tokens[idx - 1] == "^");
            let next_is = idx + 1 < len && (tokens[idx + 1] == "/" || tokens[idx + 1] == "^");
            if prev_is || next_is {
                out.push('(');
            }
            out.push_str(mantissa);
            out.push_str(" dot 10^(");
            push_i32(out, exp);
            out.push(')');
            if prev_is || next_is {
                out.push(')');
            }
        } else {
            out.push_str(tok);
        }
    }
}

pub fn render_scalar_to_typst(
    num_tokens: &[String],
    unit_source: Option<&str>,
    unit_tokens: &[String],
    show_unit: bool,
) -> String {
    let empty = Scope::empty_no_consts();
    if show_unit && unit_source.is_some_and(|u| u.contains("10^(")) {
        let mut all = Vec::with_capacity(num_tokens.len() + 1 + unit_tokens.len());
        all.extend(num_tokens.iter().cloned());
        all.push("*".to_string());
        all.extend(unit_tokens.iter().cloned());
        let mut out = String::with_capacity(all.len() * 6);
        push_tokens_to_typst(&mut out, &all, &empty);
        return out;
    }
    let mut out = String::with_capacity(32);
    push_tokens_to_typst(&mut out, num_tokens, &empty);
    if show_unit && unit_source.is_some() {
        if !unit_tokens.is_empty() && is_degree_token(&unit_tokens[0]) {
            out.push_str("#_z;");
        } else {
            out.push_str("#_u;");
        }
        push_tokens_to_typst(&mut out, unit_tokens, &empty);
    }
    out
}

pub const EQ_SEP: &str = "#_q;";

/// Build the exact Typst math string for the FULL equation (`lhs + EQ_SEP + rhs [+ sub] [+ res]`),
/// plus the standalone result string.
pub fn render_full_assignment(
    lhs_math: &str,
    display_tokens: &[String],
    eval_out: &EvalOutput,
    scope: &Scope,
    substitute_constants: bool,
    show_result: bool,
    show_substitution: bool,
    show_unit: bool,
) -> (String, String) {
    let res_str = render_scalar_to_typst(
        &eval_out.num_tokens,
        eval_out.unit_source.as_deref(),
        &eval_out.unit_tokens,
        show_unit,
    );
    let mut body = String::with_capacity(lhs_math.len() + 64);
    body.push_str(lhs_math);
    body.push_str(EQ_SEP);
    push_tokens_to_typst(&mut body, display_tokens, scope);
    if show_result {
        let (expanded, has_vars) = if show_substitution {
            expand_variables(display_tokens, scope, substitute_constants)
        } else {
            (Cow::Borrowed(display_tokens), false)
        };
        if has_vars && show_substitution {
            let empty = Scope::empty_no_consts();
            body.push_str(EQ_SEP);
            push_tokens_to_typst(&mut body, &expanded, &empty);
        }
        let last_vis: &[String] = if has_vars && show_substitution {
            &expanded
        } else {
            display_tokens
        };
        if !equivalent_tokens(last_vis, &eval_out.res_tokens) {
            body.push_str(EQ_SEP);
            body.push_str(&res_str);
        }
    }
    (body, res_str)
}

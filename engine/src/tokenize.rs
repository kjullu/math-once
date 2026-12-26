use crate::symbols::*;
use crate::units::resolve_unit;

/// Private-use tag markers emitted by the thin Typst math AST walker so Rust can
/// perform exact `math-source-text` normalization without Typst regex/table overhead.
/// Format inside math-encoded strings:
///   \u{E010}T<len>:<text>   plain Typst `text` element
///   \u{E010}S<len>:<text>   Typst math `symbol` element
///   \u{E010}O<len>:<text>   other element with string `.text`
///   \u{E010}B<len>:<text>   attachment base text/symbol (preserve_text = false)
///   \u{E010}Q<len>:<text>   attachment base non-text-non-symbol (preserve_text = false)
///   \u{E010}A<len>:<text>   arrow accent base (apply vector-point-pattern)
///   \u{E010}U<len>:<text>   subscript content (strip outer quotes + validate subscript_pattern)
/// Any other text is passed through verbatim.
pub const AST_ESC: char = '\u{E010}';

#[inline]
pub fn is_unicode_letter(c: char) -> bool {
    c.is_ascii_alphabetic() || (!c.is_ascii() && c.is_alphabetic())
}

#[inline]
pub fn is_name_start_char(c: char) -> bool {
    c.is_ascii_alphabetic()
        || (!c.is_ascii() && (c.is_alphabetic() || matches!(c, '°' | '℃' | '℉' | 'ℏ' | '₂' | '☉')))
}

#[inline]
pub fn is_name_cont_char(c: char) -> bool {
    c.is_ascii_alphanumeric()
        || (!c.is_ascii() && (c.is_alphabetic() || matches!(c, '°' | '℃' | '℉' | 'ℏ' | '₂' | '☉')))
}

#[inline]
pub fn is_combining_mark(c: char) -> bool {
    let cp = c as u32;
    (0x0300..=0x036F).contains(&cp)
        || (0x1AB0..=0x1AFF).contains(&cp)
        || (0x1DC0..=0x1DFF).contains(&cp)
        || (0x20D0..=0x20FF).contains(&cp)
        || (0xFE00..=0xFE0F).contains(&cp)
        || (0xFE20..=0xFE2F).contains(&cp)
        || (0xE0100..=0xE01EF).contains(&cp)
}

#[inline]
pub fn is_symbol_or_punct(c: char) -> bool {
    !c.is_whitespace() && !c.is_alphanumeric() && !is_combining_mark(c) && !c.is_control()
}

pub fn is_number(s: &str) -> bool {
    let bytes = s.as_bytes();
    if bytes.is_empty() {
        return false;
    }
    let mut i = 0;
    let mut has_digits = false;
    while i < bytes.len() && bytes[i].is_ascii_digit() {
        has_digits = true;
        i += 1;
    }
    if i < bytes.len() && bytes[i] == b'.' {
        i += 1;
        let frac_start = i;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            i += 1;
        }
        if !has_digits && i == frac_start {
            return false;
        }
        has_digits = true;
    }
    if !has_digits {
        return false;
    }
    if i < bytes.len() && (bytes[i] == b'e' || bytes[i] == b'E') {
        i += 1;
        if i < bytes.len() && (bytes[i] == b'+' || bytes[i] == b'-') {
            i += 1;
        }
        let exp_start = i;
        while i < bytes.len() && bytes[i].is_ascii_digit() {
            i += 1;
        }
        if i == exp_start {
            return false;
        }
    }
    i == bytes.len()
}

pub fn is_whole_number(s: &str) -> bool {
    !s.is_empty() && s.bytes().all(|b| b.is_ascii_digit())
}

#[inline]
pub fn is_name(s: &str) -> bool {
    let bytes = s.as_bytes();
    if bytes.is_empty() {
        return false;
    }
    // `%` and `‰` are single-symbol unit names.
    if s == "%" || s == "‰" {
        return true;
    }
    // Fast ASCII path (handles 99%+ of tokens without UTF-8 decoding).
    if bytes[0].is_ascii_alphabetic() {
        let mut in_sub = false;
        let mut sub_len = 0usize;
        let mut all_ascii = true;
        for &b in &bytes[1..] {
            if b >= 128 {
                all_ascii = false;
                break;
            }
            if b == b'_' {
                if in_sub && sub_len == 0 {
                    return false;
                }
                in_sub = true;
                sub_len = 0;
            } else if b.is_ascii_alphanumeric() {
                if in_sub {
                    sub_len += 1;
                }
            } else {
                return false;
            }
        }
        if all_ascii {
            return !in_sub || sub_len > 0;
        }
    } else if bytes[0] < 128 {
        return false;
    }
    let mut chars = s.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !is_name_start_char(first) {
        return false;
    }
    let mut in_sub = false;
    let mut sub_len = 0usize;
    for c in chars {
        if c == '_' {
            if in_sub && sub_len == 0 {
                return false;
            }
            in_sub = true;
            sub_len = 0;
        } else if is_name_cont_char(c) {
            if in_sub {
                sub_len += 1;
            }
        } else {
            return false;
        }
    }
    !in_sub || sub_len > 0
}

pub fn is_variable_symbol_pattern(s: &str) -> bool {
    let mut chars = s.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !is_name_start_char(first) {
        return false;
    }
    let mut in_sub = false;
    let mut sub_len = 0usize;
    for c in chars {
        if c == '_' {
            if in_sub && sub_len == 0 {
                return false;
            }
            in_sub = true;
            sub_len = 0;
        } else if in_sub {
            if !is_name_cont_char(c) {
                return false;
            }
            sub_len += 1;
        } else if !is_name_start_char(c) {
            return false;
        }
    }
    !in_sub || sub_len > 0
}

pub fn is_letters(s: &str) -> bool {
    !s.is_empty() && s.chars().all(is_unicode_letter)
}

pub fn is_subscript_pattern(s: &str) -> bool {
    !s.is_empty() && s.chars().all(|c| is_unicode_letter(c) || c.is_ascii_digit())
}

pub fn is_ascii_ident_with_sub(s: &str) -> bool {
    let mut parts = s.split('_');
    let Some(first) = parts.next() else {
        return false;
    };
    if first.is_empty() || !first.bytes().all(|b| b.is_ascii_alphabetic()) {
        return false;
    }
    for part in parts {
        if part.is_empty() || !part.bytes().all(|b| b.is_ascii_alphanumeric()) {
            return false;
        }
    }
    true
}

pub fn is_vector_point_pattern(s: &str) -> bool {
    let mut count = 0usize;
    for part in s.split(' ') {
        let mut chars = part.chars();
        let Some(c) = chars.next() else {
            return false;
        };
        if chars.next().is_some() || !c.is_uppercase() {
            return false;
        }
        count += 1;
    }
    count >= 2
}

pub fn is_point_name_pattern(s: &str) -> bool {
    s.len() >= 2 && s.bytes().all(|b| b.is_ascii_uppercase())
}

pub fn is_raw_symbol_only(s: &str) -> bool {
    let mut chars = s.chars();
    let Some(first) = chars.next() else {
        return false;
    };
    if !is_symbol_or_punct(first) {
        return false;
    }
    chars.all(is_combining_mark)
}

pub fn math_source_text(
    token: &str,
    plain_text: bool,
    symbol: bool,
    preserve_text: bool,
) -> String {
    if token.starts_with(TEXT_UNIT_PREFIX) && token.ends_with(TEXT_UNIT_SUFFIX) {
        return token.to_string();
    }
    if plain_text
        && preserve_text
        && is_variable_symbol_pattern(token)
        && !SOURCE_FUNCTIONS.contains(&token)
    {
        return format!("\"{}\"", token);
    }
    if let Some(var_name) = variable_symbol_name(token) {
        return var_name.to_string();
    }
    match token {
        "≔" => ":=".to_string(),
        "|" => "|".to_string(),
        "⋅" | "∗" => "*".to_string(),
        "÷" => "/".to_string(),
        "−" => "-".to_string(),
        "(" | ")" | "," | ";" | "+" | "-" | "*" | "×" | "/" | "^" | "=" => token.to_string(),
        "°" | "℃" | "℉" | "ℏ" | "₂" | "☉" => token.to_string(),
        _ => {
            if symbol
                && resolve_unit(token).is_none()
                && (symbol_by_value(token).is_some() || !is_letters(token))
            {
                normalized_symbol_value(token)
            } else {
                token.to_string()
            }
        }
    }
}

/// Decode a compact AST-tagged string produced by the thin Typst math walker into
/// the exact source string produced by `math-source(value, preserve-text)`.
pub fn decode_math_ast(encoded: &str, preserve_text: bool) -> Result<String, String> {
    if !encoded.contains(AST_ESC) {
        return Ok(encoded.trim().to_string());
    }
    let mut out = String::with_capacity(encoded.len());
    let bytes = encoded.as_bytes();
    let mut i = 0;
    let esc_bytes = "\u{E010}".as_bytes();
    while i < bytes.len() {
        if i + esc_bytes.len() <= bytes.len() && &bytes[i..i + esc_bytes.len()] == esc_bytes {
            i += esc_bytes.len();
            if i >= bytes.len() {
                return Err("malformed math AST escape".to_string());
            }
            let tag = bytes[i] as char;
            i += 1;
            let len_start = i;
            while i < bytes.len() && bytes[i] != b':' {
                i += 1;
            }
            if i >= bytes.len() {
                return Err("malformed math AST length".to_string());
            }
            let payload_len: usize = encoded[len_start..i]
                .parse()
                .map_err(|_| "invalid math AST length".to_string())?;
            i += 1; // skip ':'
            let payload_end = i
                .checked_add(payload_len)
                .ok_or_else(|| "math AST length overflow".to_string())?;
            if payload_end > bytes.len() || !encoded.is_char_boundary(payload_end) {
                return Err("malformed math AST payload length".to_string());
            }
            let payload = &encoded[i..payload_end];
            i = payload_end;
            match tag {
                'T' => {
                    let s = math_source_text(payload.trim(), true, false, preserve_text);
                    out.push_str(&s);
                }
                'S' => {
                    let s = math_source_text(payload.trim(), false, true, preserve_text);
                    out.push_str(&s);
                }
                'O' => {
                    let s = math_source_text(payload.trim(), false, false, preserve_text);
                    out.push_str(&s);
                }
                'B' => {
                    // Attachment base text (preserve_text = false)
                    let s = math_source_text(payload.trim(), true, false, false);
                    out.push_str(&s);
                }
                'C' => {
                    // Attachment base symbol (preserve_text = false)
                    let s = math_source_text(payload.trim(), false, true, false);
                    out.push_str(&s);
                }
                'Q' => {
                    // Attachment base other (preserve_text = false)
                    let s = math_source_text(payload.trim(), false, false, false);
                    out.push_str(&s);
                }
                'U' => {
                    // Subscript validation matching math-once.typ:3346-3355
                    let mut sub = decode_math_ast(payload, preserve_text)?;
                    if sub.len() >= 2 && sub.starts_with('"') && sub.ends_with('"') {
                        sub = sub[1..sub.len() - 1].to_string();
                    }
                    if !is_subscript_pattern(&sub) {
                        return Err(
                            "variable subscripts must contain only letters or digits".to_string(),
                        );
                    }
                    out.push('_');
                    out.push_str(&sub);
                }
                'A' => {
                    // Arrow accent base matching math-once.typ:3317-3320
                    let mut base = decode_math_ast(payload, preserve_text)?;
                    if is_vector_point_pattern(&base) {
                        base = base.replace(' ', "");
                    }
                    out.push_str("arrow_");
                    out.push_str(&base);
                }
                'E' => return Err(payload.to_string()),
                _ => return Err(format!("unknown math AST tag {}", tag)),
            }
        } else {
            let ch = encoded[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    Ok(out.trim().to_string())
}

pub fn normalized_token(token: &str) -> String {
    let bytes = token.as_bytes();
    if bytes.is_empty() {
        return String::new();
    }
    let b0 = bytes[0];
    // Fast path: numbers, quoted units, `:=`, and standard ASCII operators never normalize.
    if b0.is_ascii_digit()
        || (b0 == b'"' && bytes.len() >= 2 && bytes[bytes.len() - 1] == b'"')
        || (b0 == b'.' && bytes.len() >= 2 && bytes[1].is_ascii_digit())
        || token == ":="
        || (bytes.len() == 1
            && matches!(
                b0,
                b'=' | b'(' | b')' | b',' | b';' | b'+' | b'-' | b'*' | b'/' | b'^' | b'|'
            ))
    {
        return token.to_string();
    }
    if is_math_symbol(token) {
        return token.to_string();
    }
    if b0.is_ascii_alphabetic() {
        if !bytes.contains(&b'_') {
            if let Some(_entry) = symbol_by_name(token) {
                if variable_symbol_value(token).is_none()
                    && resolve_unit(token).is_none()
                    && !is_source_function(token)
                {
                    return normalized_symbol(token);
                }
            }
        }
        return token.to_string();
    }
    if token != "×" && is_raw_symbol_only(token) && resolve_unit(token).is_none() {
        return normalized_symbol_value(token);
    }
    token.to_string()
}

/// Match raw tokens from `source` with `(start, end, text)`, matching
/// `tokenize-pattern` / `ascii-tokenize-pattern` in `math-once.typ:3403-3432`.
pub fn token_matches(source: &str) -> Vec<(usize, usize, &str)> {
    let mut out = Vec::with_capacity((source.len() / 2).max(4));
    let bytes = source.as_bytes();
    let mut i = 0;
    while i < bytes.len() {
        let b = bytes[i];
        // Fast ASCII path covers ~99% of source characters without UTF-8 decoding.
        if b < 128 {
            if b.is_ascii_whitespace() {
                i += 1;
                continue;
            }
            let start = i;
            // Single ASCII operators: [=(),;+*/^-]
            if matches!(
                b,
                b'=' | b'(' | b')' | b',' | b';' | b'+' | b'*' | b'/' | b'^' | b'-'
            ) {
                i += 1;
                out.push((start, i, &source[start..i]));
                continue;
            }
            // Number: (?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?
            if b.is_ascii_digit()
                || (b == b'.' && i + 1 < bytes.len() && bytes[i + 1].is_ascii_digit())
            {
                if b.is_ascii_digit() {
                    while i < bytes.len() && bytes[i].is_ascii_digit() {
                        i += 1;
                    }
                    if i < bytes.len() && bytes[i] == b'.' {
                        i += 1;
                        while i < bytes.len() && bytes[i].is_ascii_digit() {
                            i += 1;
                        }
                    }
                } else {
                    i += 1; // '.'
                    while i < bytes.len() && bytes[i].is_ascii_digit() {
                        i += 1;
                    }
                }
                if i < bytes.len() && (bytes[i] == b'e' || bytes[i] == b'E') {
                    let save = i;
                    i += 1;
                    if i < bytes.len() && (bytes[i] == b'+' || bytes[i] == b'-') {
                        i += 1;
                    }
                    let exp_start = i;
                    while i < bytes.len() && bytes[i].is_ascii_digit() {
                        i += 1;
                    }
                    if i == exp_start {
                        i = save;
                    }
                }
                out.push((start, i, &source[start..i]));
                continue;
            }
            // ASCII identifier (dotted or subscripted) in a single pass!
            if b.is_ascii_alphabetic() {
                let mut end = i + 1;
                while end < bytes.len() && bytes[end].is_ascii_alphanumeric() {
                    end += 1;
                }
                if end < bytes.len() && bytes[end] == b'.' {
                    if let Some(end_dotted) = match_dotted_name_at(source, i) {
                        i = end_dotted;
                        out.push((start, i, &source[start..i]));
                        continue;
                    }
                }
                // Check for ASCII subscript chain or non-ASCII continuation.
                let mut hit_non_ascii = end < bytes.len() && bytes[end] >= 128;
                if !hit_non_ascii {
                    while end < bytes.len() && bytes[end] == b'_' {
                        let after_u = end + 1;
                        let mut sub_end = after_u;
                        while sub_end < bytes.len() && bytes[sub_end].is_ascii_alphanumeric() {
                            sub_end += 1;
                        }
                        if sub_end < bytes.len() && bytes[sub_end] >= 128 {
                            hit_non_ascii = true;
                            break;
                        }
                        if sub_end > after_u {
                            end = sub_end;
                        } else {
                            break;
                        }
                    }
                }
                if hit_non_ascii {
                    if let Some(end_name) = match_name_at(source, i) {
                        end = end_name;
                    }
                }
                i = end;
                out.push((start, i, &source[start..i]));
                continue;
            }
            // ":="
            if b == b':' && i + 1 < bytes.len() && bytes[i + 1] == b'=' {
                i += 2;
                out.push((start, i, &source[start..i]));
                continue;
            }
            // Quoted name: "<tokenize-name>"
            if b == b'"' {
                let inner_start = i + 1;
                if let Some(end_name) = match_name_at(source, inner_start) {
                    if end_name < bytes.len() && bytes[end_name] == b'"' {
                        i = end_name + 1;
                        out.push((start, i, &source[start..i]));
                        continue;
                    }
                }
            }
            // ASCII punctuation/symbol (e.g. '|') + optional combining marks
            let ch = b as char;
            if is_symbol_or_punct(ch) {
                i += 1;
                while i < bytes.len() && bytes[i] >= 128 {
                    let next = source[i..].chars().next().unwrap();
                    if is_combining_mark(next) {
                        i += next.len_utf8();
                    } else {
                        break;
                    }
                }
                out.push((start, i, &source[start..i]));
                continue;
            }
            i += 1;
            continue;
        }

        // Non-ASCII UTF-8 character path
        let ch = source[i..].chars().next().unwrap();
        if ch.is_whitespace() {
            i += ch.len_utf8();
            continue;
        }
        let start = i;

        // Symbolic text-unit: ⟦[^⟦⟧]+⟧
        if source[i..].starts_with(TEXT_UNIT_PREFIX) {
            let after_open = i + TEXT_UNIT_PREFIX.len();
            if let Some(rel) = source[after_open..].find(TEXT_UNIT_SUFFIX) {
                let inner = &source[after_open..after_open + rel];
                if !inner.is_empty() && !inner.contains(TEXT_UNIT_PREFIX) {
                    i = after_open + rel + TEXT_UNIT_SUFFIX.len();
                    out.push((start, i, &source[start..i]));
                    continue;
                }
            }
        }

        // Math-symbol token: \u{E000}[^\u{E000}\u{E001}]+\u{E001}
        if source[i..].starts_with(MATH_SYMBOL_PREFIX) {
            let after_open = i + MATH_SYMBOL_PREFIX.len();
            if let Some(rel) = source[after_open..].find(MATH_SYMBOL_SUFFIX) {
                let inner = &source[after_open..after_open + rel];
                if !inner.is_empty() && !inner.contains(MATH_SYMBOL_PREFIX) {
                    i = after_open + rel + MATH_SYMBOL_SUFFIX.len();
                    out.push((start, i, &source[start..i]));
                    continue;
                }
            }
        }

        // Name: tokenize-name
        if is_name_start_char(ch) {
            if let Some(end_name) = match_name_at(source, i) {
                i = end_name;
                out.push((start, i, &source[start..i]));
                continue;
            }
        }

        // Raw symbol or punctuation + combining marks: [\p{S}\p{P}]\p{M}*
        if is_symbol_or_punct(ch) {
            i += ch.len_utf8();
            while i < bytes.len() {
                let next = source[i..].chars().next().unwrap();
                if is_combining_mark(next) {
                    i += next.len_utf8();
                } else {
                    break;
                }
            }
            out.push((start, i, &source[start..i]));
            continue;
        }

        // Unmatched character — skip to let tokenize() detect unsupported syntax!
        i += ch.len_utf8();
    }
    out
}

fn match_name_at(source: &str, start: usize) -> Option<usize> {
    let mut it = source[start..].char_indices();
    let (_, first) = it.next()?;
    if !is_name_start_char(first) {
        return None;
    }
    let mut end = start + first.len_utf8();
    while end < source.len() {
        let ch = source[end..].chars().next().unwrap();
        if is_name_cont_char(ch) {
            end += ch.len_utf8();
        } else if ch == '_' {
            let after_u = end + 1;
            let mut sub_end = after_u;
            while sub_end < source.len() {
                let sc = source[sub_end..].chars().next().unwrap();
                if is_name_cont_char(sc) {
                    sub_end += sc.len_utf8();
                } else {
                    break;
                }
            }
            if sub_end > after_u {
                end = sub_end;
            } else {
                break;
            }
        } else {
            break;
        }
    }
    Some(end)
}

fn match_dotted_name_at(source: &str, start: usize) -> Option<usize> {
    let bytes = source.as_bytes();
    if start >= bytes.len() || !bytes[start].is_ascii_alphabetic() {
        return None;
    }
    let mut i = start + 1;
    while i < bytes.len() && bytes[i].is_ascii_alphanumeric() {
        i += 1;
    }
    let mut segments = 0usize;
    while i < bytes.len() && bytes[i] == b'.' {
        let seg_start = i + 1;
        let mut j = seg_start;
        while j < bytes.len() && bytes[j].is_ascii_alphanumeric() {
            j += 1;
        }
        if j > seg_start {
            segments += 1;
            i = j;
        } else {
            break;
        }
    }
    if segments > 0 {
        Some(i)
    } else {
        None
    }
}

pub fn tokenize(source: &str) -> Result<Vec<String>, String> {
    let mut tokens = Vec::new();
    let mut cursor = 0usize;
    for (start, end, text) in token_matches(source) {
        if !source[cursor..start].trim().is_empty() {
            return Err(format!("unsupported syntax near `{}`", &source[cursor..start]));
        }
        tokens.push(normalized_token(text));
        cursor = end;
    }
    if !source[cursor..].trim().is_empty() {
        return Err(format!("unsupported syntax near `{}`", &source[cursor..]));
    }
    if tokens.is_empty() {
        return Err("expression must not be empty".to_string());
    }
    Ok(tokens)
}

/// Match `assignment-pattern` from math-once.typ:3218:
/// `^\s*(?:"([A-Za-z]+(?:_[A-Za-z0-9]+)*)"|([A-Za-z]+(?:_[A-Za-z0-9]+)*))\s*(:?=)\s*(.+)$`
/// Returns `(name, quoted, op, rhs)`
pub fn match_assignment(source: &str) -> Option<(String, bool, &'static str, String)> {
    let s = source.trim_start();
    let (name, quoted, rest) = if let Some(after_q) = s.strip_prefix('"') {
        let close = after_q.find('"')?;
        let n = &after_q[..close];
        if !is_ascii_ident_with_sub(n) {
            return None;
        }
        (n.to_string(), true, &after_q[close + 1..])
    } else {
        let mut end = 0;
        let bytes = s.as_bytes();
        while end < bytes.len()
            && (bytes[end].is_ascii_alphanumeric() || bytes[end] == b'_')
        {
            end += 1;
        }
        let n = &s[..end];
        if !is_ascii_ident_with_sub(n) {
            return None;
        }
        (n.to_string(), false, &s[end..])
    };
    let rest = rest.trim_start();
    let (op, after_op) = if let Some(r) = rest.strip_prefix(":=") {
        (":=", r)
    } else if let Some(r) = rest.strip_prefix('=') {
        ("=", r)
    } else {
        return None;
    };
    let rhs = after_op.trim_start();
    // `.` in the pattern does not match a newline.
    if rhs.is_empty() || rhs.contains('\n') {
        return None;
    }
    Some((name, quoted, op, rhs.to_string()))
}

/// Match `function-definition-pattern` from math-once.typ:3211:
/// `^\s*([A-Za-z]+(?:_[A-Za-z0-9]+)*)\s*\(([^()]*)\)\s*:=\s*(.+)$`
pub fn match_function_definition(source: &str) -> Option<(String, Vec<String>, String)> {
    let s = source.trim_start();
    let bytes = s.as_bytes();
    let mut end = 0;
    while end < bytes.len() && (bytes[end].is_ascii_alphanumeric() || bytes[end] == b'_') {
        end += 1;
    }
    let name = &s[..end];
    if !is_ascii_ident_with_sub(name) {
        return None;
    }
    let rest = s[end..].trim_start();
    let after_open = rest.strip_prefix('(')?;
    let close = after_open.find(')')?;
    let params_str = &after_open[..close];
    if params_str.contains('(') {
        return None;
    }
    let after_close = after_open[close + 1..].trim_start();
    let after_op = after_close.strip_prefix(":=")?;
    let body = after_op.trim_start();
    if body.is_empty() || body.contains('\n') {
        return None;
    }
    let params: Vec<String> = params_str.split(',').map(|p| p.trim().to_string()).collect();
    if params.is_empty() || params.iter().any(|p| !is_name(p)) {
        return None;
    }
    Some((name.to_string(), params, body.trim().to_string()))
}

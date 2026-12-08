use std::borrow::Cow;

use crate::units::{
    is_ascii_ident, is_ascii_sub, is_cas_function, is_name_cont, is_name_start, is_name_token,
    is_native_number, is_number_token, is_operator_token, is_quoted_unit, is_source_function,
    is_structure_function, is_typst_symbol, quoted_unit_name, var_symbol_by_val,
};

#[derive(Debug)]
pub enum ParseErr {
    Fallback,
}

#[derive(Debug)]
pub struct ParsedInput {
    pub is_assignment: bool,
    pub stores_result: bool,
    pub lhs_name: Option<String>,
    pub eval_tokens: Vec<String>,
    pub refs: Vec<String>,
    pub has_conversion: bool,
}

fn map_direct_symbol(s: &str) -> Option<&'static str> {
    match s {
        "≔" => Some(":="),
        "⋅" | "∗" => Some("*"),
        "÷" => Some("/"),
        "−" => Some("-"),
        "(" => Some("("),
        ")" => Some(")"),
        "," => Some(","),
        ";" => Some(";"),
        "+" => Some("+"),
        "-" => Some("-"),
        "*" => Some("*"),
        "×" => Some("×"),
        "/" => Some("/"),
        "^" => Some("^"),
        "=" => Some("="),
        "°" => Some("°"),
        _ => var_symbol_by_val(s),
    }
}

/// Recursive-descent parser for Typst's `repr(math.equation)` output.
/// Produces the exact same normalized token stream as `math-body-to-tokens`,
/// or returns `Err(ParseErr::Fallback)` on any exotic/unsupported construct.
struct ReprCursor<'a> {
    s: &'a str,
    pos: usize,
}

impl<'a> ReprCursor<'a> {
    fn new(s: &'a str) -> Self {
        Self { s, pos: 0 }
    }

    fn skip_ws(&mut self) {
        let b = self.s.as_bytes();
        while self.pos < b.len() && matches!(b[self.pos], b' ' | b'\n' | b'\r' | b'\t') {
            self.pos += 1;
        }
    }

    fn peek(&self) -> Option<u8> {
        self.s.as_bytes().get(self.pos).copied()
    }

    fn starts_with(&self, pat: &str) -> bool {
        self.s[self.pos..].starts_with(pat)
    }

    #[inline]
    fn consume(&mut self, pat: &str) -> Result<(), ParseErr> {
        self.skip_ws();
        let b = self.s.as_bytes();
        let pb = pat.as_bytes();
        if pb.len() == 1 {
            if self.pos < b.len() && b[self.pos] == pb[0] {
                self.pos += 1;
                return Ok(());
            }
            return Err(ParseErr::Fallback);
        }
        if self.pos + pb.len() <= b.len() && &b[self.pos..self.pos + pb.len()] == pb {
            self.pos += pb.len();
            Ok(())
        } else {
            Err(ParseErr::Fallback)
        }
    }

    fn read_ident(&mut self) -> Result<&'a str, ParseErr> {
        self.skip_ws();
        let start = self.pos;
        let b = self.s.as_bytes();
        while self.pos < b.len()
            && (b[self.pos].is_ascii_alphanumeric() || b[self.pos] == b'_' || b[self.pos] == b'-')
        {
            self.pos += 1;
        }
        if self.pos == start {
            Err(ParseErr::Fallback)
        } else {
            Ok(&self.s[start..self.pos])
        }
    }

    /// Parse a content literal `[...]` in Typst's `repr()` without copying when unescaped.
    fn read_content_text(&mut self) -> Result<Cow<'a, str>, ParseErr> {
        self.skip_ws();
        if self.peek() != Some(b'[') {
            return Err(ParseErr::Fallback);
        }
        self.pos += 1;
        let start = self.pos;
        let b = self.s.as_bytes();
        while self.pos < b.len() {
            let c = b[self.pos];
            if c == b']' {
                let slice = &self.s[start..self.pos];
                self.pos += 1;
                return Ok(Cow::Borrowed(slice));
            } else if c == b'\\' {
                let mut out = String::with_capacity(16);
                out.push_str(&self.s[start..self.pos]);
                while self.pos < b.len() {
                    let bc = b[self.pos];
                    if bc == b']' {
                        self.pos += 1;
                        return Ok(Cow::Owned(out));
                    } else if bc == b'\\' {
                        self.pos += 1;
                        if self.pos >= b.len() {
                            return Err(ParseErr::Fallback);
                        }
                        if b[self.pos] == b'u' && self.pos + 1 < b.len() && b[self.pos + 1] == b'{' {
                            return Err(ParseErr::Fallback);
                        }
                        let ch = self.s[self.pos..].chars().next().ok_or(ParseErr::Fallback)?;
                        out.push(ch);
                        self.pos += ch.len_utf8();
                    } else {
                        let seg_start = self.pos;
                        self.pos += 1;
                        while self.pos < b.len() && b[self.pos] != b']' && b[self.pos] != b'\\' {
                            self.pos += 1;
                        }
                        out.push_str(&self.s[seg_start..self.pos]);
                    }
                }
                return Err(ParseErr::Fallback);
            }
            self.pos += 1;
        }
        Err(ParseErr::Fallback)
    }

    /// Skip a simple scalar argument like `true`, `false`, `none`, or a quoted string.
    fn skip_simple_value(&mut self) -> Result<(), ParseErr> {
        self.skip_ws();
        match self.peek() {
            Some(b'"') => {
                self.pos += 1;
                let b = self.s.as_bytes();
                while self.pos < b.len() {
                    if b[self.pos] == b'\\' {
                        self.pos += 2;
                    } else if b[self.pos] == b'"' {
                        self.pos += 1;
                        return Ok(());
                    } else {
                        self.pos += 1;
                    }
                }
                Err(ParseErr::Fallback)
            }
            Some(b'[') => {
                let _ = self.read_content_text()?;
                Ok(())
            }
            _ => {
                let _ = self.read_ident()?;
                Ok(())
            }
        }
    }

    fn parse_node(&mut self, preserve_text: bool, out: &mut Vec<String>) -> Result<(), ParseErr> {
        self.skip_ws();
        if self.peek() == Some(b'[') {
            let raw = self.read_content_text()?;
            return emit_leaf_text(&raw, preserve_text, out);
        }
        let tag = self.read_ident()?;
        self.consume("(")?;
        match tag {
            "equation" => {
                let mut body_seen = false;
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    let field = self.read_ident()?;
                    self.consume(":")?;
                    if field == "body" {
                        self.parse_node(preserve_text, out)?;
                        body_seen = true;
                    } else if field == "block" {
                        self.skip_simple_value()?;
                    } else {
                        return Err(ParseErr::Fallback);
                    }
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                if !body_seen {
                    return Err(ParseErr::Fallback);
                }
                Ok(())
            }
            "sequence" => {
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    self.parse_node(preserve_text, out)?;
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                Ok(())
            }
            "attach" => {
                let mut base_tokens: Option<Vec<String>> = None;
                let mut base_is_lr = false;
                let mut base_raw: Option<Cow<'a, str>> = None;
                let mut b_raw: Option<Cow<'a, str>> = None;
                let mut t_tokens: Option<Vec<String>> = None;
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    let field = self.read_ident()?;
                    self.consume(":")?;
                    match field {
                        "base" => {
                            self.skip_ws();
                            if self.peek() == Some(b'[') {
                                base_raw = Some(self.read_content_text()?);
                            } else if self.starts_with("lr(") {
                                let mut tmp = Vec::new();
                                self.parse_node(preserve_text, &mut tmp)?;
                                base_tokens = Some(tmp);
                                base_is_lr = true;
                            } else {
                                return Err(ParseErr::Fallback);
                            }
                        }
                        "b" => {
                            self.skip_ws();
                            if self.peek() == Some(b'[') {
                                b_raw = Some(self.read_content_text()?);
                            } else {
                                return Err(ParseErr::Fallback);
                            }
                        }
                        "t" => {
                            let mut tmp = Vec::new();
                            self.parse_node(preserve_text, &mut tmp)?;
                            t_tokens = Some(tmp);
                        }
                        _ => return Err(ParseErr::Fallback),
                    }
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                if base_is_lr {
                    if b_raw.is_some() || t_tokens.is_none() {
                        return Err(ParseErr::Fallback);
                    }
                    out.extend(base_tokens.unwrap());
                    out.push("^".to_string());
                    out.push("(".to_string());
                    out.extend(t_tokens.unwrap());
                    out.push(")".to_string());
                    return Ok(());
                }
                let raw_b = base_raw.ok_or(ParseErr::Fallback)?;
                let bt = raw_b.trim();
                if bt.is_empty() {
                    return Err(ParseErr::Fallback);
                }
                // Numeric base with superscript, e.g., 3^2
                if bt.as_bytes()[0].is_ascii_digit() {
                    if b_raw.is_some() || t_tokens.is_none() || !is_native_number(bt) {
                        return Err(ParseErr::Fallback);
                    }
                    out.push(bt.to_string());
                    out.push("^".to_string());
                    out.push("(".to_string());
                    out.extend(t_tokens.unwrap());
                    out.push(")".to_string());
                    return Ok(());
                }
                // Variable symbol base (single ASCII letter or Greek symbol)
                let bname = if bt.len() == 1 && bt.as_bytes()[0].is_ascii_alphabetic() {
                    bt
                } else {
                    var_symbol_by_val(bt).ok_or(ParseErr::Fallback)?
                };
                let full_name = if let Some(sr) = b_raw {
                    let st0 = sr.trim();
                    let st = var_symbol_by_val(st0).unwrap_or(st0);
                    if !is_ascii_sub(st) {
                        return Err(ParseErr::Fallback);
                    }
                    format!("{bname}_{st}")
                } else {
                    bname.to_string()
                };
                out.push(full_name);
                if let Some(tt) = t_tokens {
                    out.push("^".to_string());
                    out.push("(".to_string());
                    out.extend(tt);
                    out.push(")".to_string());
                }
                Ok(())
            }
            "frac" => {
                let mut num_toks: Option<Vec<String>> = None;
                let mut den_toks: Option<Vec<String>> = None;
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    let field = self.read_ident()?;
                    self.consume(":")?;
                    let mut tmp = Vec::new();
                    self.parse_node(preserve_text, &mut tmp)?;
                    match field {
                        "num" => num_toks = Some(tmp),
                        "denom" => den_toks = Some(tmp),
                        _ => return Err(ParseErr::Fallback),
                    }
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                let nt = num_toks.ok_or(ParseErr::Fallback)?;
                let dt = den_toks.ok_or(ParseErr::Fallback)?;
                out.push("(".to_string());
                out.extend(nt);
                out.push(")".to_string());
                out.push("/".to_string());
                out.push("(".to_string());
                out.extend(dt);
                out.push(")".to_string());
                Ok(())
            }
            "root" => {
                let mut idx_toks: Option<Vec<String>> = None;
                let mut rad_toks: Option<Vec<String>> = None;
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    let field = self.read_ident()?;
                    self.consume(":")?;
                    let mut tmp = Vec::new();
                    self.parse_node(preserve_text, &mut tmp)?;
                    match field {
                        "index" => idx_toks = Some(tmp),
                        "radicand" => rad_toks = Some(tmp),
                        _ => return Err(ParseErr::Fallback),
                    }
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                let rt = rad_toks.ok_or(ParseErr::Fallback)?;
                if let Some(it) = idx_toks {
                    out.push("root".to_string());
                    out.push("(".to_string());
                    out.extend(it);
                    out.push(",".to_string());
                    out.extend(rt);
                    out.push(")".to_string());
                } else {
                    out.push("sqrt".to_string());
                    out.push("(".to_string());
                    out.extend(rt);
                    out.push(")".to_string());
                }
                Ok(())
            }
            "lr" => {
                let mut inner_toks = Vec::new();
                let mut saw_body = false;
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    let field = self.read_ident()?;
                    self.consume(":")?;
                    if field == "body" {
                        self.parse_node(preserve_text, &mut inner_toks)?;
                        saw_body = true;
                    } else {
                        return Err(ParseErr::Fallback);
                    }
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                if !saw_body {
                    return Err(ParseErr::Fallback);
                }
                out.extend(inner_toks);
                Ok(())
            }
            "op" => {
                let mut op_text: Option<Cow<'a, str>> = None;
                loop {
                    self.skip_ws();
                    if self.peek() == Some(b')') {
                        self.pos += 1;
                        break;
                    }
                    let field = self.read_ident()?;
                    self.consume(":")?;
                    if field == "text" {
                        op_text = Some(self.read_content_text()?);
                    } else if field == "limits" {
                        self.skip_simple_value()?;
                    } else {
                        return Err(ParseErr::Fallback);
                    }
                    self.skip_ws();
                    if self.peek() == Some(b',') {
                        self.pos += 1;
                    }
                }
                let name = op_text.ok_or(ParseErr::Fallback)?;
                let trimmed = name.trim();
                if is_source_function(trimmed) && !is_structure_function(trimmed) {
                    out.push(trimmed.to_string());
                    Ok(())
                } else {
                    Err(ParseErr::Fallback)
                }
            }
            _ => Err(ParseErr::Fallback),
        }
    }
}

fn emit_leaf_text(raw: &str, preserve_text: bool, out: &mut Vec<String>) -> Result<(), ParseErr> {
    let t = raw.trim();
    if t.is_empty() {
        return Ok(());
    }
    if t.len() == 1 {
        let b0 = t.as_bytes()[0];
        if b0.is_ascii_alphabetic() {
            out.push(t.to_string());
            return Ok(());
        }
        if b0.is_ascii_digit() {
            out.push(t.to_string());
            return Ok(());
        }
    }
    if let Some(mapped) = map_direct_symbol(t) {
        out.push(mapped.to_string());
        return Ok(());
    }
    let first = t.as_bytes()[0];
    if first.is_ascii_digit() {
        if is_native_number(t) {
            out.push(t.to_string());
            return Ok(());
        }
        return Err(ParseErr::Fallback);
    }
    if first.is_ascii_alphabetic() {
        if !is_ascii_ident(t) {
            return Err(ParseErr::Fallback);
        }
        if is_structure_function(t) {
            return Err(ParseErr::Fallback);
        }
        if is_source_function(t) {
            out.push(t.to_string());
            return Ok(());
        }
        if preserve_text {
            out.push(format!("\"{t}\""));
            return Ok(());
        } else if t.len() == 1 || t.contains('_') || !is_typst_symbol(t) {
            out.push(t.to_string());
            return Ok(());
        } else {
            return Err(ParseErr::Fallback);
        }
    }
    Err(ParseErr::Fallback)
}

/// Parse Typst `repr(math.equation)` into tokens.
pub fn parse_math_repr(repr_str: &str, preserve_text: bool) -> Result<Vec<String>, ParseErr> {
    let mut cur = ReprCursor::new(repr_str);
    let mut tokens = Vec::with_capacity(16);
    cur.parse_node(preserve_text, &mut tokens)?;
    cur.skip_ws();
    if cur.pos != cur.s.len() || tokens.is_empty() {
        return Err(ParseErr::Fallback);
    }
    Ok(tokens)
}

/// Tokenize plain string / raw equation source (e.g., `v_0 := 1 * 2`, `10 m/s + 1 km/h`).
/// Returns `Err(ParseErr::Fallback)` on any exotic construct (`|`, `±`, `∓`, `⟦`, display symbols).
pub fn tokenize_source(source: &str) -> Result<Vec<String>, ParseErr> {
    let mut tokens = Vec::with_capacity(16);
    let b = source.as_bytes();
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        if matches!(c, b' ' | b'\t' | b'\n' | b'\r') {
            i += 1;
            continue;
        }
        // Numbers: (?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:[eE][+-]?[0-9]+)?
        if c.is_ascii_digit() || (c == b'.' && i + 1 < b.len() && b[i + 1].is_ascii_digit()) {
            let start = i;
            while i < b.len() && b[i].is_ascii_digit() {
                i += 1;
            }
            if i < b.len() && b[i] == b'.' {
                i += 1;
                while i < b.len() && b[i].is_ascii_digit() {
                    i += 1;
                }
            }
            if i < b.len() && (b[i] == b'e' || b[i] == b'E') {
                let save = i;
                i += 1;
                if i < b.len() && (b[i] == b'+' || b[i] == b'-') {
                    i += 1;
                }
                let exp_start = i;
                while i < b.len() && b[i].is_ascii_digit() {
                    i += 1;
                }
                if i == exp_start {
                    i = save;
                }
            }
            tokens.push(source[start..i].to_string());
            continue;
        }
        // Quoted name: "<name>"
        if c == b'"' {
            let start = i;
            i += 1;
            while i < b.len() && b[i] != b'"' {
                i += 1;
            }
            if i >= b.len() {
                return Err(ParseErr::Fallback);
            }
            let inner = &source[start + 1..i];
            i += 1;
            if !is_name_token(inner) {
                return Err(ParseErr::Fallback);
            }
            tokens.push(format!("\"{inner}\""));
            continue;
        }
        // `:=`
        if c == b':' && i + 1 < b.len() && b[i + 1] == b'=' {
            tokens.push(":=".to_string());
            i += 2;
            continue;
        }
        // Single-byte ASCII operators
        if matches!(c, b'=' | b'(' | b')' | b',' | b';' | b'+' | b'*' | b'/' | b'^' | b'-') {
            tokens.push((c as char).to_string());
            i += 1;
            continue;
        }
        // Reject `|` -> fallback
        if c == b'|' {
            return Err(ParseErr::Fallback);
        }
        // Multi-byte / Unicode or ASCII identifier
        let ch = source[i..].chars().next().ok_or(ParseErr::Fallback)?;
        if is_name_start(ch) {
            let start = i;
            i += ch.len_utf8();
            while i < b.len() {
                let nc = source[i..].chars().next().unwrap();
                if is_name_cont(nc) {
                    i += nc.len_utf8();
                } else if nc == '_' {
                    let after = i + 1;
                    if after < b.len() {
                        let ac = source[after..].chars().next().unwrap();
                        if is_name_cont(ac) {
                            i = after + ac.len_utf8();
                            continue;
                        }
                    }
                    break;
                } else {
                    break;
                }
            }
            let ident = &source[start..i];
            // Dotted typst symbols like `plus.minus` -> fallback
            if i < b.len() && b[i] == b'.' {
                return Err(ParseErr::Fallback);
            }
            if is_structure_function(ident) {
                return Err(ParseErr::Fallback);
            }
            // Normalize Greek symbol chars or Typst symbol names if needed
            if let Some(mapped) = var_symbol_by_val(ident) {
                tokens.push(mapped.to_string());
            } else if ident.len() > 1 && !ident.contains('_') && is_typst_symbol(ident) {
                if is_name_token(ident) && crate::units::var_symbol_by_name(ident).is_some() {
                    tokens.push(ident.to_string());
                } else if ident == "times" {
                    tokens.push("×".to_string());
                } else if ident == "div" {
                    tokens.push("/".to_string());
                } else if ident == "plus" {
                    tokens.push("+".to_string());
                } else if ident == "minus" {
                    tokens.push("-".to_string());
                } else if ident == "eq" {
                    tokens.push("=".to_string());
                } else if ident == "degree" {
                    tokens.push("degree".to_string());
                } else {
                    return Err(ParseErr::Fallback);
                }
            } else {
                tokens.push(ident.to_string());
            }
            continue;
        }
        // Unicode math operators
        let s_ch = &source[i..i + ch.len_utf8()];
        if let Some(mapped) = map_direct_symbol(s_ch) {
            tokens.push(mapped.to_string());
            i += ch.len_utf8();
            continue;
        }
        return Err(ParseErr::Fallback);
    }
    if tokens.is_empty() {
        return Err(ParseErr::Fallback);
    }
    Ok(tokens)
}

/// Analyze a token stream into assignment/expression metadata and referenced variable names.
pub fn analyze_tokens(tokens: Vec<String>) -> Result<ParsedInput, ParseErr> {
    if tokens.is_empty() {
        return Err(ParseErr::Fallback);
    }
    let mut is_assignment = false;
    let mut stores_result = false;
    let mut lhs_name = None;
    let eval_tokens: Vec<String>;

    if tokens.len() >= 3 && (tokens[1] == ":=" || tokens[1] == "=") {
        let first = &tokens[0];
        let name = if is_quoted_unit(first) {
            quoted_unit_name(first)
        } else {
            first.as_str()
        };
        if !name.is_empty() && name.as_bytes()[0].is_ascii_alphabetic() && is_ascii_ident(name) {
            is_assignment = true;
            stores_result = tokens[1] == ":=";
            lhs_name = Some(name.to_string());
            eval_tokens = tokens[2..].to_vec();
        } else {
            return Err(ParseErr::Fallback);
        }
    } else {
        if tokens.iter().any(|t| t == ":=") {
            // Function definition or malformed `:=`
            return Err(ParseErr::Fallback);
        }
        if tokens.iter().any(|t| t == "=") {
            // Display-only equation -> fallback
            return Err(ParseErr::Fallback);
        }
        eval_tokens = tokens;
    }

    if eval_tokens.is_empty() {
        return Err(ParseErr::Fallback);
    }
    // CAS call? -> fallback
    if eval_tokens.len() >= 3 && is_cas_function(&eval_tokens[0]) {
        return Err(ParseErr::Fallback);
    }

    // Scan eval_tokens for parens, conversion, and referenced variable names
    let mut depth: i32 = 0;
    let mut conversion_index: Option<usize> = None;
    let mut refs: Vec<String> = Vec::new();
    for (idx, tok) in eval_tokens.iter().enumerate() {
        if tok == "(" {
            depth += 1;
        } else if tok == ")" {
            depth -= 1;
            if depth < 0 {
                return Err(ParseErr::Fallback);
            }
        } else if tok == "|" || tok == "±" || tok == "∓" {
            return Err(ParseErr::Fallback);
        } else if (tok == "to" || tok == "=") && depth == 0 {
            if conversion_index.is_some() {
                return Err(ParseErr::Fallback);
            }
            conversion_index = Some(idx);
        } else if !is_operator_token(tok) && !is_number_token(tok) {
            let quoted = is_quoted_unit(tok);
            let sname = if quoted {
                quoted_unit_name(tok)
            } else {
                tok.as_str()
            };
            if is_structure_function(sname) {
                return Err(ParseErr::Fallback);
            }
            if !is_source_function(sname) && sname != "to" {
                // Collect potential variable reference (deduplicated)
                if !refs.iter().any(|r| r == sname) {
                    refs.push(sname.to_string());
                }
            }
        }
    }
    if depth != 0 {
        return Err(ParseErr::Fallback);
    }
    let has_conversion = conversion_index.is_some();
    Ok(ParsedInput {
        is_assignment,
        stores_result,
        lhs_name,
        eval_tokens,
        refs,
        has_conversion,
    })
}

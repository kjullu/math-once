//! Fast path for `_encode-math` in `engine/wrapper.typ`.
//!
//! The wrapper sends `cbor.encode(equation.body)`, which Typst produces
//! natively. Each element arrives as a map with a `func` name, so `$m$` (a
//! `symbol`) and `$"m"$` (a `text`) stay distinct, unlike `repr()`. This module
//! walks that tree and builds exactly the tagged string the Typst walker would
//! build.
//!
//! Every function returns `None` when the Typst walker would panic, would fail
//! on a `none` join, or meets an element this port does not mirror. The
//! wrapper then runs `_encode-math` itself, so error messages and unusual
//! input keep their old behaviour. Keep this file in step with `_encode-math`.
//!
//! The input is read with a small borrowing decoder: strings stay slices of
//! the input, which matters because this runs once per equation inside Typst's
//! WebAssembly interpreter.

use crate::tokenize::AST_ESC;

/// A decoded CBOR value whose strings borrow from the input.
enum Val<'a> {
    Null,
    /// UTF-8 is checked only when the walker reads the text.
    Str(&'a [u8]),
    Arr(Vec<Val<'a>>),
    Map(Vec<(&'a [u8], Val<'a>)>),
    /// Numbers, booleans, bytes: never inspected by the walker.
    Other,
}

impl<'a> Val<'a> {
    fn get(&self, key: &str) -> Option<&Val<'a>> {
        match self {
            Val::Map(entries) => entries
                .iter()
                .find(|(k, _)| *k == key.as_bytes())
                .map(|(_, v)| v),
            _ => None,
        }
    }
    fn as_str(&self) -> Option<&'a str> {
        match self {
            Val::Str(s) => utf8(*s),
            _ => None,
        }
    }
    fn as_array(&self) -> Option<&[Val<'a>]> {
        match self {
            Val::Arr(items) => Some(items),
            _ => None,
        }
    }
    fn is_map(&self) -> bool {
        matches!(self, Val::Map(_))
    }
}

struct Reader<'a> {
    data: &'a [u8],
    pos: usize,
}

impl<'a> Reader<'a> {
    fn byte(&mut self) -> Option<u8> {
        let b = *self.data.get(self.pos)?;
        self.pos += 1;
        Some(b)
    }
    fn take(&mut self, len: usize) -> Option<&'a [u8]> {
        let end = self.pos.checked_add(len)?;
        let s = self.data.get(self.pos..end)?;
        self.pos = end;
        Some(s)
    }
    fn arg(&mut self, ai: u8) -> Option<usize> {
        let n = match ai {
            0..=23 => ai as u64,
            24 => self.byte()? as u64,
            25 => u16::from_be_bytes(self.take(2)?.try_into().ok()?) as u64,
            26 => u32::from_be_bytes(self.take(4)?.try_into().ok()?) as u64,
            27 => u64::from_be_bytes(self.take(8)?.try_into().ok()?),
            // Indefinite lengths and reserved values: Typst does not emit them.
            _ => return None,
        };
        usize::try_from(n).ok()
    }
    fn value(&mut self, depth: usize) -> Option<Val<'a>> {
        if depth > 256 {
            return None;
        }
        let head = self.byte()?;
        let ai = head & 0x1f;
        match head >> 5 {
            0 | 1 => {
                self.arg(ai)?;
                Some(Val::Other)
            }
            2 => {
                let len = self.arg(ai)?;
                self.take(len)?;
                Some(Val::Other)
            }
            3 => {
                let len = self.arg(ai)?;
                Some(Val::Str(self.take(len)?))
            }
            4 => {
                let len = self.arg(ai)?;
                let mut items = Vec::with_capacity(len.min(64));
                for _ in 0..len {
                    items.push(self.value(depth + 1)?);
                }
                Some(Val::Arr(items))
            }
            5 => {
                let len = self.arg(ai)?;
                let mut entries = Vec::with_capacity(len.min(16));
                for _ in 0..len {
                    let Val::Str(key) = self.value(depth + 1)? else {
                        return None;
                    };
                    entries.push((key, self.value(depth + 1)?));
                }
                Some(Val::Map(entries))
            }
            6 => {
                self.arg(ai)?;
                self.value(depth + 1)
            }
            _ => match ai {
                20 | 21 => Some(Val::Other),
                22 | 23 => Some(Val::Null),
                25 => self.take(2).map(|_| Val::Other),
                26 => self.take(4).map(|_| Val::Other),
                27 => self.take(8).map(|_| Val::Other),
                _ => None,
            },
        }
    }
}

/// Encode `cbor.encode(body)` bytes. `None` means "use the Typst walker".
pub fn encode_math_cbor(input: &[u8]) -> Option<String> {
    let mut reader = Reader { data: input, pos: 0 };
    let value = reader.value(0)?;
    if reader.pos != input.len() {
        return None;
    }
    let out = encode(&value);
    // In WebAssembly the bump arena is reset by the next call, so walking the
    // tree only to drop it is wasted interpreter time.
    #[cfg(target_arch = "wasm32")]
    core::mem::forget(value);
    out
}

/// Text as `&str`. Typst's keys and most values are ASCII, which is valid
/// UTF-8 as is; anything else gets the full check.
fn utf8<'a>(bytes: &'a [u8]) -> Option<&'a str> {
    if bytes.is_ascii() {
        // SAFETY: ASCII bytes are valid UTF-8.
        Some(unsafe { core::str::from_utf8_unchecked(bytes) })
    } else {
        core::str::from_utf8(bytes).ok()
    }
}

const ARROW_ACCENT: &str = "\u{20d7}";
const CORNERS: [&str; 4] = ["tr", "tl", "br", "bl"];

fn func<'a>(v: &Val<'a>) -> Option<&'a str> {
    v.get("func")?.as_str()
}

/// Typst `value.has(key)`. A field that is present but `none` is not mirrored.
fn has(v: &Val, key: &str) -> Option<bool> {
    match v.get(key) {
        None => Some(false),
        Some(Val::Null) => None,
        Some(_) => Some(true),
    }
}

fn field<'r, 'a>(v: &'r Val<'a>, key: &str) -> Option<&'r Val<'a>> {
    match v.get(key)? {
        Val::Null => None,
        f => Some(f),
    }
}

fn has_corner(v: &Val) -> Option<bool> {
    for key in CORNERS {
        if has(v, key)? {
            return Some(true);
        }
    }
    Some(false)
}

/// `value.text.trim()` for a `text` or `symbol` element.
fn trimmed_text<'a>(v: &Val<'a>) -> Option<&'a str> {
    Some(field(v, "text")?.as_str()?.trim())
}

/// `_ast-esc + code + str(s.len()) + ":" + s`, or "" for empty text.
fn text_tag(code: char, text: &str) -> String {
    if text.is_empty() {
        String::new()
    } else {
        tag(code, text)
    }
}

fn tag(code: char, payload: &str) -> String {
    let mut out = String::with_capacity(payload.len() + 8);
    out.push(AST_ESC);
    out.push(code);
    push_len(&mut out, payload.len());
    out.push(':');
    out.push_str(payload);
    out
}

/// Concatenate string pieces without going through `format!`.
fn cat(pieces: &[&str]) -> String {
    let mut out = String::with_capacity(pieces.iter().map(|p| p.len()).sum());
    for piece in pieces {
        out.push_str(piece);
    }
    out
}

fn push_len(out: &mut String, mut n: usize) {
    let mut digits = [0u8; 20];
    let mut i = digits.len();
    loop {
        i -= 1;
        digits[i] = b'0' + (n % 10) as u8;
        n /= 10;
        if n == 0 {
            break;
        }
    }
    for &d in &digits[i..] {
        out.push(d as char);
    }
}

/// `_math-items(value)`.
fn math_items<'r, 'a>(v: &'r Val<'a>) -> Option<Vec<&'r Val<'a>>> {
    if func(v)? == "sequence" {
        Some(field(v, "children")?.as_array()?.iter().collect())
    } else {
        Some(vec![v])
    }
}

/// A text or symbol leaf as used in fraction parts and attachment scripts:
/// `T`/`S` tag of the trimmed text, or `None` when the value is not a leaf.
fn leaf_tag(v: &Val) -> Option<Option<String>> {
    match func(v)? {
        "text" => Some(Some(text_tag('T', trimmed_text(v)?))),
        "symbol" => Some(Some(text_tag('S', trimmed_text(v)?))),
        _ => Some(None),
    }
}

fn leaf_or_encode(v: &Val) -> Option<String> {
    match leaf_tag(v)? {
        Some(s) => Some(s),
        None => encode(v),
    }
}

/// Typst `parts.join(sep)`: an empty array joins to `none`, which the walker
/// then adds to a string and fails on.
fn join(parts: &[String], sep: &str) -> Option<String> {
    if parts.is_empty() {
        None
    } else {
        Some(parts.join(sep))
    }
}

/// `_encode-math(value)` with `part: none`.
fn encode(v: &Val) -> Option<String> {
    match func(v)? {
        "space" => Some(String::new()),
        "text" => Some(text_tag('T', trimmed_text(v)?)),
        "symbol" => Some(text_tag('S', trimmed_text(v)?)),
        _ => encode_items(&math_items(v)?),
    }
}

/// `_encode-math(value, part: value.func())`.
fn encode_part(v: &Val) -> Option<String> {
    match func(v)? {
        "space" => Some(String::new()),
        "text" => Some(text_tag('B', trimmed_text(v)?)),
        "symbol" => Some(text_tag('C', trimmed_text(v)?)),
        "sequence" => encode_items(&math_items(v)?),
        "accent" => {
            if field(v, "accent")?.as_str()? != ARROW_ACCENT {
                return None;
            }
            Some(tag('A', &encode(field(v, "base")?)?))
        }
        "vec" => {
            let children = field(v, "children")?.as_array()?;
            let parts: Option<Vec<String>> = children.iter().map(encode).collect();
            Some(cat(&["vec(", &join(&parts?, ",")?, ")"]))
        }
        "mat" => {
            let mut rows = Vec::new();
            for row in field(v, "rows")?.as_array()? {
                let cells: Option<Vec<String>> = row.as_array()?.iter().map(encode).collect();
                rows.push(join(&cells?, ",")?);
            }
            Some(cat(&["matrix(", &join(&rows, ";")?, ")"]))
        }
        "frac" => Some(cat(&[
            "(",
            &encode(field(v, "num")?)?,
            ")/(",
            &encode(field(v, "denom")?)?,
            ")",
        ])),
        "root" => {
            let radicand = encode(field(v, "radicand")?)?;
            if has(v, "index")? {
                Some(cat(&["root(", &encode(field(v, "index")?)?, ",", &radicand, ")"]))
            } else {
                Some(cat(&["sqrt(", &radicand, ")"]))
            }
        }
        "attach" => {
            if has_corner(v)? {
                return None;
            }
            let mut base = encode_part(field(v, "base")?)?;
            if has(v, "b")? {
                base.push_str(&tag('U', &encode(field(v, "b")?)?));
            }
            if has(v, "t")? {
                return Some(cat(&[&base, "^(", &encode(field(v, "t")?)?, ")"]));
            }
            Some(base)
        }
        "lr" => {
            let body = field(v, "body")?;
            let parts = math_items(body)?;
            if parts.len() >= 3 {
                let edge = |p: &Val| -> Option<String> {
                    if has(p, "text")? {
                        Some(field(p, "text")?.as_str()?.trim().to_string())
                    } else {
                        Some(String::new())
                    }
                };
                let left = edge(parts[0])?;
                let right = edge(parts[parts.len() - 1])?;
                let rounding = match (left.as_str(), right.as_str()) {
                    ("⌊", "⌋") => Some("floor"),
                    ("⌈", "⌉") => Some("ceil"),
                    ("⌊", "⌉") => Some("round"),
                    _ => None,
                };
                if let Some(name) = rounding {
                    let mut inner = Vec::new();
                    for p in &parts[1..parts.len() - 1] {
                        let s = encode(p)?;
                        if !s.is_empty() {
                            inner.push(s);
                        }
                    }
                    return Some(cat(&[name, "(", &join(&inner, " ")?, ")"]));
                }
            }
            encode(body)
        }
        "op" => {
            let text = field(v, "text")?;
            // `op.text` is content; a plain string would make the walker fail.
            if !text.is_map() {
                return None;
            }
            encode(text)
        }
        // Other elements: the walker emits a `Q` tag for elements with a text
        // field and panics otherwise. Leave both to the walker.
        _ => None,
    }
}

/// `op(text: [log])`: the walker compares the op's text with `[log]`.
fn is_log_op(v: &Val) -> Option<bool> {
    if func(v)? != "op" {
        return Some(false);
    }
    let Some(text) = v.get("text") else {
        return Some(false);
    };
    let Val::Map(entries) = text else {
        return None;
    };
    // `[log]<label>` and styled text carry more fields; `== [log]` in the
    // walker ignores some of them, so leave anything unusual to the walker.
    if entries.len() != 2 {
        return None;
    }
    Some(func(text) == Some("text") && text.get("text")?.as_str() == Some("log"))
}

/// The sequence loop of `_encode-math`.
fn encode_items(items: &[&Val]) -> Option<String> {
    let n = items.len();
    let mut parts: Vec<String> = Vec::new();
    let mut index = 0;
    while index < n {
        let item = items[index];
        index += 1;
        match func(item)? {
            "space" => {}
            "text" => {
                let t = trimmed_text(item)?;
                if !t.is_empty() {
                    parts.push(tag('T', t));
                }
            }
            "symbol" => {
                let t = trimmed_text(item)?;
                if !t.is_empty() {
                    parts.push(tag('S', t));
                }
            }
            "attach" => {
                let base = field(item, "base")?;
                let base_func = func(base)?;
                if base_func == "text" || base_func == "symbol" {
                    if has_corner(item)? {
                        return None;
                    }
                    let code = if base_func == "text" { 'B' } else { 'C' };
                    let mut piece = text_tag(code, trimmed_text(base)?);
                    if has(item, "b")? {
                        let sub = leaf_or_encode(field(item, "b")?)?;
                        piece.push_str(&tag('U', &sub));
                    }
                    if has(item, "t")? {
                        let sup = leaf_or_encode(field(item, "t")?)?;
                        piece.push_str("^(");
                        piece.push_str(&sup);
                        piece.push(')');
                    }
                    if !piece.is_empty() {
                        parts.push(piece);
                    }
                    continue;
                }
                if has(item, "b")? && is_log_op(base)? {
                    if has(item, "t")? || has_corner(item)? {
                        return None;
                    }
                    let sub = field(item, "b")?;
                    let base_items = math_items(sub)?;
                    if base_items.len() >= 2 && func(base_items[base_items.len() - 1])? == "lr" {
                        let mut base_parts = Vec::new();
                        for p in &base_items[..base_items.len() - 1] {
                            let s = encode(p)?;
                            if !s.is_empty() {
                                base_parts.push(s);
                            }
                        }
                        let argument = encode(base_items[base_items.len() - 1])?;
                        parts.push(cat(&["log((", &argument, "),(", &join(&base_parts, " ")?, "))"]));
                    } else {
                        while index < n && func(items[index])? == "space" {
                            index += 1;
                        }
                        if index >= n {
                            return None;
                        }
                        let argument = encode(items[index])?;
                        index += 1;
                        parts.push(cat(&["log((", &argument, "),(", &encode(sub)?, "))"]));
                    }
                    continue;
                }
                let piece = encode_part(item)?;
                if !piece.is_empty() {
                    parts.push(piece);
                }
            }
            "frac" => {
                let num = leaf_or_encode(field(item, "num")?)?;
                let den = leaf_or_encode(field(item, "denom")?)?;
                parts.push(cat(&["(", &num, ")/(", &den, ")"]));
            }
            _ => {
                // The walker turns any other element with a string `text`
                // field into an `O` tag; leave that rare case to it.
                if matches!(item.get("text"), Some(Val::Str(_))) {
                    return None;
                }
                let piece = encode_part(item)?;
                if !piece.is_empty() {
                    parts.push(piece);
                }
            }
        }
    }
    Some(parts.join(" "))
}

#[cfg(test)]
mod tests {
    use super::encode_math_cbor;

    fn hex(s: &str) -> Vec<u8> {
        (0..s.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&s[i..i + 2], 16).unwrap())
            .collect()
    }

    // Inputs are `cbor.encode(x.body)` from Typst 0.14.2; expected outputs are
    // what `_encode-math(x.body)` returns for the same equation.
    #[test]
    fn matches_typst_walker() {
        let cases = [
            (
                // $v := 10 m/s$
                "a26466756e636873657175656e6365686368696c6472656e87a26466756e636673796d626f6c64746578746176a16466756e63657370616365a26466756e636673796d626f6c647465787463e28994a16466756e63657370616365a26466756e6364746578746474657874623130a16466756e63657370616365a36466756e636466726163636e756da26466756e636673796d626f6c6474657874616d6564656e6f6da26466756e636673796d626f6c64746578746173",
                "\u{e010}S1:v \u{e010}S3:\u{2254} \u{e010}T2:10 (\u{e010}S1:m)/(\u{e010}S1:s)",
            ),
            (
                // $log_2 8$
                "a26466756e636873657175656e6365686368696c6472656e83a36466756e63666174746163686462617365a36466756e63626f706474657874a26466756e6364746578746474657874636c6f67666c696d697473f46162a26466756e63647465787464746578746132a16466756e63657370616365a26466756e63647465787464746578746138",
                "log((\u{e010}T1:8),(\u{e010}T1:2))",
            ),
            (
                // $x_"max"^2 + floor(y)$
                "a26466756e636873657175656e6365686368696c6472656e85a46466756e63666174746163686462617365a26466756e636673796d626f6c647465787461786174a26466756e636474657874647465787461326162a26466756e6364746578746474657874636d6178a16466756e63657370616365a26466756e636673796d626f6c6474657874612ba16466756e63657370616365a26466756e63626c7264626f6479a26466756e636873657175656e6365686368696c6472656e83a26466756e636673796d626f6c647465787463e28c8aa26466756e636673796d626f6c64746578746179a26466756e636673796d626f6c647465787463e28c8b",
                "\u{e010}C1:x\u{e010}U9:\u{e010}T3:max^(\u{e010}T1:2) \u{e010}S1:+ floor(\u{e010}S1:y)",
            ),
        ];
        for (input, expected) in cases {
            assert_eq!(encode_math_cbor(&hex(input)).as_deref(), Some(expected));
        }
    }

    #[test]
    fn leaves_errors_to_the_typst_walker() {
        // {"func": "styled", ...} and malformed input.
        let styled = crate::cbor::encode(&crate::cbor::CborVal::Map(vec![(
            "func".to_string(),
            crate::cbor::CborVal::Text("styled".to_string()),
        )]));
        assert_eq!(encode_math_cbor(&styled), None);
        assert_eq!(encode_math_cbor(&[0xff]), None);
    }
}

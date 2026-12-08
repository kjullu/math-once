use crate::eval::{AffineKind, EvalOutput, Quantity, Scope, ScopeVar};
use crate::repr_parser::ParseErr;
use crate::units::{DIM_NAMES, Dims};

/// Compact binary encoding of a stored scalar entry (~60-80 bytes).
pub fn encode_entry(out: &EvalOutput) -> Vec<u8> {
    let mut b = Vec::with_capacity(96);
    b.extend_from_slice(&out.value.to_le_bytes());
    b.extend_from_slice(&out.exact.to_le_bytes());
    b.extend_from_slice(&out.si_value.to_le_bytes());
    for &d in &out.dims {
        b.push(d as u8);
    }
    let mut flags: u8 = 0;
    if out.public_unit.is_some() {
        flags |= 1;
    }
    if out.unit_source.is_some() {
        flags |= 2;
    }
    if out.significant_digits.is_some() {
        flags |= 4;
    }
    match out.affine_kind {
        Some(AffineKind::Absolute) => flags |= 8,
        Some(AffineKind::Difference) => flags |= 16,
        None => {}
    }
    b.push(flags);
    b.extend_from_slice(&out.digits.to_le_bytes());
    b.extend_from_slice(&out.input_digits.to_le_bytes());
    b.extend_from_slice(&out.input_significant_digits.to_le_bytes());
    b.extend_from_slice(&out.significant_digits.unwrap_or(0).to_le_bytes());

    put_u16(&mut b, out.opaque.len() as u16);
    for (k, v) in &out.opaque {
        put_str(&mut b, k);
        b.extend_from_slice(&v.to_le_bytes());
    }
    if let Some(ref pu) = out.public_unit {
        put_str(&mut b, pu);
    }
    if let Some(ref us) = out.unit_source {
        put_str(&mut b, us);
    }
    put_str(&mut b, &out.source);
    put_u16(&mut b, out.sub_tokens.len() as u16);
    for t in &out.sub_tokens {
        put_str(&mut b, t);
    }
    b
}

pub struct DecodedEntry {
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
}

/// Fast zero-clone decoder for `eval_store` scope variables: skips `public_unit` and `source`
/// without allocating or UTF-8 validating them.
pub fn decode_scope_var(buf: &[u8]) -> Result<ScopeVar, ParseErr> {
    let mut p = 16usize; // skip `value` (8) + `exact` (8)
    let si_value = get_f64(buf, &mut p)?;
    if p + 9 + 1 + 16 > buf.len() {
        return Err(ParseErr::Fallback);
    }
    let mut dims = [0i8; 9];
    for d in &mut dims {
        *d = buf[p] as i8;
        p += 1;
    }
    let flags = buf[p];
    p += 1;
    p += 4; // skip `digits`
    let input_digits = get_i32(buf, &mut p)?;
    let input_significant_digits = get_i32(buf, &mut p)?;
    p += 4; // skip `sig_raw`
    let affine_kind = if (flags & 8) != 0 {
        Some(AffineKind::Absolute)
    } else if (flags & 16) != 0 {
        Some(AffineKind::Difference)
    } else {
        None
    };
    let op_len = get_u16(buf, &mut p)? as usize;
    let mut opaque = if op_len == 0 {
        Vec::new()
    } else {
        Vec::with_capacity(op_len)
    };
    for _ in 0..op_len {
        let k = get_str(buf, &mut p)?;
        let v = get_i32(buf, &mut p)?;
        opaque.push((k, v));
    }
    if (flags & 1) != 0 {
        // skip `public_unit`
        let n = get_u16(buf, &mut p)? as usize;
        if p + n > buf.len() {
            return Err(ParseErr::Fallback);
        }
        p += n;
    }
    let unit_source = if (flags & 2) != 0 {
        Some(get_str(buf, &mut p)?)
    } else {
        None
    };
    // skip `source`
    let slen = get_u16(buf, &mut p)? as usize;
    if p + slen > buf.len() {
        return Err(ParseErr::Fallback);
    }
    p += slen;

    let sub_len = get_u16(buf, &mut p)? as usize;
    let mut sub_tokens = Vec::with_capacity(sub_len);
    for _ in 0..sub_len {
        sub_tokens.push(get_str(buf, &mut p)?);
    }
    Ok(ScopeVar {
        qty: Quantity {
            si_value,
            dims,
            preferred: unit_source,
            affine: None,
            affine_kind,
            opaque,
            in_d: Some(input_digits),
            in_s: Some(input_significant_digits),
        },
        sub_tokens,
    })
}

pub fn decode_entry(buf: &[u8]) -> Result<DecodedEntry, ParseErr> {
    let mut p = 0usize;
    let value = get_f64(buf, &mut p)?;
    let exact = get_f64(buf, &mut p)?;
    let si_value = get_f64(buf, &mut p)?;
    if p + 9 + 1 + 16 > buf.len() {
        return Err(ParseErr::Fallback);
    }
    let mut dims = [0i8; 9];
    for d in &mut dims {
        *d = buf[p] as i8;
        p += 1;
    }
    let flags = buf[p];
    p += 1;
    let digits = get_i32(buf, &mut p)?;
    let input_digits = get_i32(buf, &mut p)?;
    let input_significant_digits = get_i32(buf, &mut p)?;
    let sig_raw = get_i32(buf, &mut p)?;
    let significant_digits = if (flags & 4) != 0 { Some(sig_raw) } else { None };
    let affine_kind = if (flags & 8) != 0 {
        Some(AffineKind::Absolute)
    } else if (flags & 16) != 0 {
        Some(AffineKind::Difference)
    } else {
        None
    };
    let op_len = get_u16(buf, &mut p)? as usize;
    let mut opaque = Vec::with_capacity(op_len);
    for _ in 0..op_len {
        let k = get_str(buf, &mut p)?;
        let v = get_i32(buf, &mut p)?;
        opaque.push((k, v));
    }
    let public_unit = if (flags & 1) != 0 {
        Some(get_str(buf, &mut p)?)
    } else {
        None
    };
    let unit_source = if (flags & 2) != 0 {
        Some(get_str(buf, &mut p)?)
    } else {
        None
    };
    let source = get_str(buf, &mut p)?;
    Ok(DecodedEntry {
        value,
        exact,
        si_value,
        dims,
        opaque,
        affine_kind,
        public_unit,
        unit_source,
        digits,
        input_digits,
        input_significant_digits,
        significant_digits,
        source,
    })
}

/// Minimal CBOR reader for Typst `cbor.encode(...)` inputs (`map<str, bytes>` and `array<bytes>`).
fn read_cbor_head(buf: &[u8], p: &mut usize) -> Result<(u8, u64), ParseErr> {
    if *p >= buf.len() {
        return Err(ParseErr::Fallback);
    }
    let b = buf[*p];
    *p += 1;
    let major = b >> 5;
    let ai = b & 31;
    let val = if ai < 24 {
        ai as u64
    } else if ai == 24 {
        if *p >= buf.len() { return Err(ParseErr::Fallback); }
        let v = buf[*p] as u64;
        *p += 1;
        v
    } else if ai == 25 {
        if *p + 2 > buf.len() { return Err(ParseErr::Fallback); }
        let v = u16::from_be_bytes([buf[*p], buf[*p + 1]]) as u64;
        *p += 2;
        v
    } else if ai == 26 {
        if *p + 4 > buf.len() { return Err(ParseErr::Fallback); }
        let v = u32::from_be_bytes([buf[*p], buf[*p + 1], buf[*p + 2], buf[*p + 3]]) as u64;
        *p += 4;
        v
    } else if ai == 27 {
        if *p + 8 > buf.len() { return Err(ParseErr::Fallback); }
        let v = u64::from_be_bytes([
            buf[*p], buf[*p + 1], buf[*p + 2], buf[*p + 3],
            buf[*p + 4], buf[*p + 5], buf[*p + 6], buf[*p + 7],
        ]);
        *p += 8;
        v
    } else {
        return Err(ParseErr::Fallback);
    };
    Ok((major, val))
}

/// Decode CBOR `map<str, bytes>` (from Typst `cbor.encode(ref_blobs)`) into evaluation scope.
pub fn decode_scope_cbor(buf: &[u8]) -> Result<Scope, ParseErr> {
    if buf.is_empty() {
        return Ok(Scope::empty());
    }
    let mut p = 0usize;
    let (major, count) = read_cbor_head(buf, &mut p)?;
    if major != 5 {
        return Err(ParseErr::Fallback);
    }
    let mut scope = Scope::with_capacity(count as usize);
    for _ in 0..count {
        let (km, klen) = read_cbor_head(buf, &mut p)?;
        if km != 3 || p + (klen as usize) > buf.len() {
            return Err(ParseErr::Fallback);
        }
        let name = core::str::from_utf8(&buf[p..p + (klen as usize)])
            .map_err(|_| ParseErr::Fallback)?
            .to_string();
        p += klen as usize;

        let (vm, vlen) = read_cbor_head(buf, &mut p)?;
        if vm != 2 || p + (vlen as usize) > buf.len() {
            return Err(ParseErr::Fallback);
        }
        let var = decode_scope_var(&buf[p..p + (vlen as usize)])?;
        p += vlen as usize;
        scope.insert(name, var);
    }
    Ok(scope)
}

/// Decode CBOR `array<bytes>` (from Typst `cbor.encode(raw_list)`) into decoded entries.
pub fn decode_entries_cbor_array(buf: &[u8]) -> Result<Vec<DecodedEntry>, ParseErr> {
    let mut p = 0usize;
    let (major, count) = read_cbor_head(buf, &mut p)?;
    if major != 4 {
        return Err(ParseErr::Fallback);
    }
    let mut out = Vec::with_capacity(count as usize);
    for _ in 0..count {
        let (bm, blen) = read_cbor_head(buf, &mut p)?;
        if bm != 2 || p + (blen as usize) > buf.len() {
            return Err(ParseErr::Fallback);
        }
        out.push(decode_entry(&buf[p..p + (blen as usize)])?);
        p += blen as usize;
    }
    Ok(out)
}

// --- Tiny zero-dependency CBOR encoder (for `cbor.decode(...)` in Typst) ---

pub struct CborBuf(pub Vec<u8>);

impl CborBuf {
    pub fn new() -> Self {
        Self(Vec::with_capacity(256))
    }

    fn write_type_len(&mut self, major: u8, n: u64) {
        let mt = major << 5;
        if n < 24 {
            self.0.push(mt | (n as u8));
        } else if n <= u8::MAX as u64 {
            self.0.push(mt | 24);
            self.0.push(n as u8);
        } else if n <= u16::MAX as u64 {
            self.0.push(mt | 25);
            self.0.extend_from_slice(&(n as u16).to_be_bytes());
        } else if n <= u32::MAX as u64 {
            self.0.push(mt | 26);
            self.0.extend_from_slice(&(n as u32).to_be_bytes());
        } else {
            self.0.push(mt | 27);
            self.0.extend_from_slice(&n.to_be_bytes());
        }
    }

    pub fn int(&mut self, v: i64) {
        if v >= 0 {
            self.write_type_len(0, v as u64);
        } else {
            self.write_type_len(1, (-1 - v) as u64);
        }
    }

    pub fn float(&mut self, v: f64) {
        self.0.push(0xfb);
        self.0.extend_from_slice(&v.to_be_bytes());
    }

    pub fn null(&mut self) {
        self.0.push(0xf6);
    }

    pub fn bytes(&mut self, b: &[u8]) {
        self.write_type_len(2, b.len() as u64);
        self.0.extend_from_slice(b);
    }

    pub fn str(&mut self, s: &str) {
        self.write_type_len(3, s.len() as u64);
        self.0.extend_from_slice(s.as_bytes());
    }

    pub fn array(&mut self, len: usize) {
        self.write_type_len(4, len as u64);
    }

    pub fn map(&mut self, len: usize) {
        self.write_type_len(5, len as u64);
    }

    pub fn entry_to_cbor(&mut self, e: &DecodedEntry) {
        let count = if e.significant_digits.is_some() { 14 } else { 13 };
        self.map(count);
        self.str("value");
        self.float(e.value);
        self.str("exact");
        self.float(e.exact);
        self.str("si-value");
        self.float(e.si_value);
        self.str("dimensions");
        self.map(9);
        for i in 0..9 {
            self.str(DIM_NAMES[i]);
            self.int(e.dims[i] as i64);
        }
        self.str("custom-units");
        self.map(e.opaque.len());
        for (k, v) in &e.opaque {
            self.str(k);
            self.int(*v as i64);
        }
        self.str("affine-kind");
        match e.affine_kind {
            Some(ak) => self.str(ak.as_str()),
            None => self.null(),
        }
        self.str("unit");
        match &e.public_unit {
            Some(u) => self.str(u),
            None => self.null(),
        }
        self.str("unit-source");
        match &e.unit_source {
            Some(u) => self.str(u),
            None => self.null(),
        }
        self.str("size");
        self.null();
        self.str("digits");
        self.int(e.digits as i64);
        self.str("input-digits");
        self.int(e.input_digits as i64);
        self.str("input-significant-digits");
        self.int(e.input_significant_digits as i64);
        if let Some(sig) = e.significant_digits {
            self.str("significant-digits");
            self.int(sig as i64);
        }
        self.str("source");
        self.str(&e.source);
    }
}

pub fn put_u16(b: &mut Vec<u8>, v: u16) {
    b.extend_from_slice(&v.to_le_bytes());
}

pub fn put_str(b: &mut Vec<u8>, s: &str) {
    put_u16(b, s.len() as u16);
    b.extend_from_slice(s.as_bytes());
}

pub fn get_u16(b: &[u8], p: &mut usize) -> Result<u16, ParseErr> {
    if *p + 2 > b.len() {
        return Err(ParseErr::Fallback);
    }
    let v = u16::from_le_bytes([b[*p], b[*p + 1]]);
    *p += 2;
    Ok(v)
}

pub fn get_i32(b: &[u8], p: &mut usize) -> Result<i32, ParseErr> {
    if *p + 4 > b.len() {
        return Err(ParseErr::Fallback);
    }
    let v = i32::from_le_bytes([b[*p], b[*p + 1], b[*p + 2], b[*p + 3]]);
    *p += 4;
    Ok(v)
}

pub fn get_f64(b: &[u8], p: &mut usize) -> Result<f64, ParseErr> {
    if *p + 8 > b.len() {
        return Err(ParseErr::Fallback);
    }
    let v = f64::from_le_bytes([
        b[*p],
        b[*p + 1],
        b[*p + 2],
        b[*p + 3],
        b[*p + 4],
        b[*p + 5],
        b[*p + 6],
        b[*p + 7],
    ]);
    *p += 8;
    Ok(v)
}

pub fn get_str(b: &[u8], p: &mut usize) -> Result<String, ParseErr> {
    let n = get_u16(b, p)? as usize;
    if *p + n > b.len() {
        return Err(ParseErr::Fallback);
    }
    let s = core::str::from_utf8(&b[*p..*p + n]).map_err(|_| ParseErr::Fallback)?;
    *p += n;
    Ok(s.to_string())
}

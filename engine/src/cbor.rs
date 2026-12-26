//! Minimal, zero-dependency RFC 8949 CBOR encoder and decoder matching Typst's
//! `cbor.encode` / `cbor.decode`, preserving map key insertion order.

#[derive(Clone, Debug, PartialEq)]
pub enum CborVal {
    Null,
    Bool(bool),
    Int(i64),
    Float(f64),
    Bytes(Vec<u8>),
    Text(String),
    Array(Vec<CborVal>),
    Map(Vec<(String, CborVal)>),
}

impl CborVal {
    pub fn as_str(&self) -> Option<&str> {
        match self {
            CborVal::Text(s) => Some(s.as_str()),
            _ => None,
        }
    }

    pub fn as_bool(&self) -> Option<bool> {
        match self {
            CborVal::Bool(b) => Some(*b),
            _ => None,
        }
    }

    pub fn as_i64(&self) -> Option<i64> {
        match self {
            CborVal::Int(n) => Some(*n),
            _ => None,
        }
    }

    pub fn as_f64(&self) -> Option<f64> {
        match self {
            CborVal::Float(x) => Some(*x),
            CborVal::Int(n) => Some(*n as f64),
            _ => None,
        }
    }

    pub fn as_array(&self) -> Option<&[CborVal]> {
        match self {
            CborVal::Array(a) => Some(a.as_slice()),
            _ => None,
        }
    }

    pub fn as_map(&self) -> Option<&[(String, CborVal)]> {
        match self {
            CborVal::Map(m) => Some(m.as_slice()),
            _ => None,
        }
    }

    pub fn get(&self, key: &str) -> Option<&CborVal> {
        match self {
            CborVal::Map(m) => m.iter().find(|(k, _)| k == key).map(|(_, v)| v),
            _ => None,
        }
    }

    pub fn is_null(&self) -> bool {
        matches!(self, CborVal::Null)
    }
}

pub fn encode(val: &CborVal) -> Vec<u8> {
    let mut out = Vec::with_capacity(256);
    encode_into(val, &mut out);
    out
}

pub fn encode_into(val: &CborVal, out: &mut Vec<u8>) {
    match val {
        CborVal::Null => out.push(0xf6),
        CborVal::Bool(false) => out.push(0xf4),
        CborVal::Bool(true) => out.push(0xf5),
        CborVal::Int(n) => {
            if *n >= 0 {
                write_head(0, *n as u64, out);
            } else {
                write_head(1, (-1i64 - *n) as u64, out);
            }
        }
        CborVal::Float(x) => {
            out.push(0xfb);
            out.extend_from_slice(&x.to_bits().to_be_bytes());
        }
        CborVal::Bytes(b) => {
            write_head(2, b.len() as u64, out);
            out.extend_from_slice(b);
        }
        CborVal::Text(s) => {
            write_head(3, s.len() as u64, out);
            out.extend_from_slice(s.as_bytes());
        }
        CborVal::Array(arr) => {
            write_head(4, arr.len() as u64, out);
            for item in arr {
                encode_into(item, out);
            }
        }
        CborVal::Map(entries) => {
            write_head(5, entries.len() as u64, out);
            for (k, v) in entries {
                write_head(3, k.len() as u64, out);
                out.extend_from_slice(k.as_bytes());
                encode_into(v, out);
            }
        }
    }
}

#[inline]
fn write_head(major: u8, n: u64, out: &mut Vec<u8>) {
    let m = major << 5;
    if n < 24 {
        out.push(m | (n as u8));
    } else if n <= 0xff {
        out.push(m | 24);
        out.push(n as u8);
    } else if n <= 0xffff {
        out.push(m | 25);
        out.extend_from_slice(&(n as u16).to_be_bytes());
    } else if n <= 0xffff_ffff {
        out.push(m | 26);
        out.extend_from_slice(&(n as u32).to_be_bytes());
    } else {
        out.push(m | 27);
        out.extend_from_slice(&n.to_be_bytes());
    }
}

const MAX_CBOR_DEPTH: usize = 64;

pub fn decode(data: &[u8]) -> Result<CborVal, String> {
    let mut pos = 0;
    decode_at(data, &mut pos, 0)
}

fn read_u8(data: &[u8], pos: &mut usize) -> Result<u8, String> {
    if *pos >= data.len() {
        return Err("unexpected end of CBOR".to_string());
    }
    let b = data[*pos];
    *pos += 1;
    Ok(b)
}

fn read_slice<'a>(data: &'a [u8], pos: &mut usize, len: usize) -> Result<&'a [u8], String> {
    if data.len().saturating_sub(*pos) < len {
        return Err("unexpected end of CBOR slice".to_string());
    }
    let s = &data[*pos..*pos + len];
    *pos += len;
    Ok(s)
}

fn read_arg(data: &[u8], pos: &mut usize, ai: u8) -> Result<u64, String> {
    match ai {
        0..=23 => Ok(ai as u64),
        24 => Ok(read_u8(data, pos)? as u64),
        25 => {
            let s = read_slice(data, pos, 2)?;
            Ok(u16::from_be_bytes([s[0], s[1]]) as u64)
        }
        26 => {
            let s = read_slice(data, pos, 4)?;
            Ok(u32::from_be_bytes([s[0], s[1], s[2], s[3]]) as u64)
        }
        27 => {
            let s = read_slice(data, pos, 8)?;
            Ok(u64::from_be_bytes([
                s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7],
            ]))
        }
        _ => Err(format!("unsupported CBOR additional info {}", ai)),
    }
}

fn decode_f16(bits: u16) -> f64 {
    let sign = ((bits >> 15) & 1) as u32;
    let exp = ((bits >> 10) & 0x1f) as i32;
    let frac = (bits & 0x03ff) as u32;
    let val = if exp == 0 {
        if frac == 0 {
            0.0
        } else {
            (frac as f64) * 2.0f64.powi(-24)
        }
    } else if exp == 31 {
        if frac == 0 {
            f64::INFINITY
        } else {
            f64::NAN
        }
    } else {
        (1.0 + (frac as f64) / 1024.0) * 2.0f64.powi(exp - 15)
    };
    if sign != 0 { -val } else { val }
}

fn decode_at(data: &[u8], pos: &mut usize, depth: usize) -> Result<CborVal, String> {
    if depth >= MAX_CBOR_DEPTH {
        return Err("CBOR nesting limit exceeded".to_string());
    }
    let head = read_u8(data, pos)?;
    let major = head >> 5;
    let ai = head & 0x1f;
    match major {
        0 => {
            let n = read_arg(data, pos, ai)?;
            if n <= i64::MAX as u64 {
                Ok(CborVal::Int(n as i64))
            } else {
                Ok(CborVal::Float(n as f64))
            }
        }
        1 => {
            let n = read_arg(data, pos, ai)?;
            if n <= i64::MAX as u64 {
                Ok(CborVal::Int(-1i64 - (n as i64)))
            } else {
                Ok(CborVal::Float(-1.0 - (n as f64)))
            }
        }
        2 => {
            if ai == 31 {
                let mut buf = Vec::new();
                while *pos < data.len() && data[*pos] != 0xff {
                    match decode_at(data, pos, depth + 1)? {
                        CborVal::Bytes(chunk) => buf.extend_from_slice(&chunk),
                        _ => return Err("non-bytes chunk in indefinite bytes".to_string()),
                    }
                }
                let _ = read_u8(data, pos)?;
                Ok(CborVal::Bytes(buf))
            } else {
                let len = read_arg(data, pos, ai)? as usize;
                Ok(CborVal::Bytes(read_slice(data, pos, len)?.to_vec()))
            }
        }
        3 => {
            if ai == 31 {
                let mut s = String::new();
                while *pos < data.len() && data[*pos] != 0xff {
                    match decode_at(data, pos, depth + 1)? {
                        CborVal::Text(chunk) => s.push_str(&chunk),
                        _ => return Err("non-text chunk in indefinite text".to_string()),
                    }
                }
                let _ = read_u8(data, pos)?;
                Ok(CborVal::Text(s))
            } else {
                let len = read_arg(data, pos, ai)? as usize;
                let s = read_slice(data, pos, len)?;
                std::str::from_utf8(s)
                    .map(|t| CborVal::Text(t.to_string()))
                    .map_err(|_| "invalid UTF-8 in CBOR text".to_string())
            }
        }
        4 => {
            if ai == 31 {
                let mut items = Vec::new();
                while *pos < data.len() && data[*pos] != 0xff {
                    items.push(decode_at(data, pos, depth + 1)?);
                }
                let _ = read_u8(data, pos)?;
                Ok(CborVal::Array(items))
            } else {
                let len = read_arg(data, pos, ai)? as usize;
                let mut items = Vec::with_capacity(len.min(1024));
                for _ in 0..len {
                    items.push(decode_at(data, pos, depth + 1)?);
                }
                Ok(CborVal::Array(items))
            }
        }
        5 => {
            if ai == 31 {
                let mut map = Vec::new();
                while *pos < data.len() && data[*pos] != 0xff {
                    let k = match decode_at(data, pos, depth + 1)? {
                        CborVal::Text(s) => s,
                        _ => return Err("non-text key in CBOR map".to_string()),
                    };
                    let v = decode_at(data, pos, depth + 1)?;
                    map.push((k, v));
                }
                let _ = read_u8(data, pos)?;
                Ok(CborVal::Map(map))
            } else {
                let len = read_arg(data, pos, ai)? as usize;
                let mut map = Vec::with_capacity(len.min(1024));
                for _ in 0..len {
                    let k = match decode_at(data, pos, depth + 1)? {
                        CborVal::Text(s) => s,
                        _ => return Err("non-text key in CBOR map".to_string()),
                    };
                    let v = decode_at(data, pos, depth + 1)?;
                    map.push((k, v));
                }
                Ok(CborVal::Map(map))
            }
        }
        6 => {
            // Semantic tag: skip tag number and decode tagged value.
            let _tag = read_arg(data, pos, ai)?;
            decode_at(data, pos, depth + 1)
        }
        7 => match ai {
            20 => Ok(CborVal::Bool(false)),
            21 => Ok(CborVal::Bool(true)),
            22 | 23 => Ok(CborVal::Null),
            25 => {
                let s = read_slice(data, pos, 2)?;
                Ok(CborVal::Float(decode_f16(u16::from_be_bytes([s[0], s[1]]))))
            }
            26 => {
                let s = read_slice(data, pos, 4)?;
                Ok(CborVal::Float(f32::from_be_bytes([s[0], s[1], s[2], s[3]]) as f64))
            }
            27 => {
                let s = read_slice(data, pos, 8)?;
                Ok(CborVal::Float(f64::from_be_bytes([
                    s[0], s[1], s[2], s[3], s[4], s[5], s[6], s[7],
                ])))
            }
            _ => Err(format!("unsupported CBOR simple value {}", ai)),
        },
        _ => unreachable!(),
    }
}

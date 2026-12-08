// Faster WebAssembly calculation and rendering engine (0.51.0)
// Reusable calculations with a unit-aware evaluator.

// @MATH-ONCE-LOADER-START
#let _eng = plugin("engine.wasm")
#let _fb() = {
  import "fallback.typ" as fb
  fb
}
// @MATH-ONCE-LOADER-END

#let _eval-scope = (
  _q: h(0.25em) + math.eq + h(0.25em),
  _u: h(0.2em),
  _z: h(0em),
  _m: math.upright("m"),
  _s: math.upright("s"),
  _kg: math.upright("kg"),
  _N: math.upright("N"),
  _J: math.upright("J"),
  _W: math.upright("W"),
  _g: math.upright("g"),
  _Pa: math.upright("Pa"),
  _A: math.upright("A"),
  _V: math.upright("V"),
  _K: math.upright("K"),
  _C: math.upright("C"),
  _Hz: math.upright("Hz"),
  _cm: math.upright("cm"),
  _mm: math.upright("mm"),
  _km: math.upright("km"),
  _ms: math.upright("ms"),
  _mol: math.upright("mol"),
  _rad: math.upright("rad"),
)
#let _eval-math(code) = eval(code, mode: "math", scope: _eval-scope).body
#let _none-unit = bytes("N")
#let _source-symbol = $a$.body.func()
#let _ascii-letters = (
  a: true, b: true, c: true, d: true, e: true, f: true, g: true, h: true, i: true,
  j: true, k: true, l: true, m: true, n: true, o: true, p: true, q: true, r: true,
  s: true, t: true, u: true, v: true, w: true, x: true, y: true, z: true,
  A: true, B: true, C: true, D: true, E: true, F: true, G: true, H: true, I: true,
  J: true, K: true, L: true, M: true, N: true, O: true, P: true, Q: true, R: true,
  S: true, T: true, U: true, V: true, W: true, X: true, Y: true, Z: true,
)
#let _digit-chars = ("0": true, "1": true, "2": true, "3": true, "4": true, "5": true, "6": true, "7": true, "8": true, "9": true)
#let _bucket-codes = (
  a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8, i: 9, j: 10,
  k: 11, l: 12, m: 13, n: 14, o: 15, p: 16, q: 17, r: 18, s: 19, t: 20,
  u: 21, v: 22, w: 23, x: 24, y: 25, z: 26,
  A: 27, B: 28, C: 29, D: 30, E: 31, F: 32, G: 33, H: 34, I: 35, J: 36,
  K: 37, L: 38, M: 39, N: 40, O: 41, P: 42, Q: 43, R: 44, S: 45, T: 46,
  U: 47, V: 48, W: 49, X: 50, Y: 51, Z: 52,
  "0": 53, "1": 54, "2": 55, "3": 56, "4": 57, "5": 58, "6": 59, "7": 60, "8": 61, "9": 62,
  "_": 63,
)

#let _default-initial-state = {
  let buckets = ((:),) * 32
  // "e" -> bucket 27 (seq 0), "pi" -> bucket 31 (seq 1)
  buckets.at(27) = (e: (0, calc.e))
  buckets.at(31) = (pi: (1, calc.pi))
  metadata((
    math-once--state: true,
    buckets: buckets.map(b => metadata(b)),
    meta: metadata((
      initial: (e: calc.e, pi: calc.pi),
      custom-initial: (),
      has-functions: false,
      has-aliases: false,
      has-unloaded: false,
      has-structures: false,
      has-symbolic: false,
      last-write: false,
      last-display: none,
      seq: 2,
    )),
    wo: true,
    lw: false,
    ld: none,
    seq: 2,
  ))
}

#let _pairs-to-dict(value) = if type(value) == dictionary {
  value
} else if type(value) == array and value.all(pair => type(pair) == array and pair.len() == 2 and type(pair.first()) == str) {
  value.to-dict()
}
#let _unit-option-error(unit) = if type(unit) == bool {
  "`unit:` selects an output unit, such as `unit: $m$`, and cannot be a boolean; to hide the unit, use `show-unit: false` instead of `unit: " + repr(unit) + "`"
} else if unit == none or type(unit) == str or (type(unit) == content and unit.func() in (raw, math.equation)) {
  none
} else {
  "`unit:` must be an output unit, such as `unit: $m$`, or none, not " + repr(unit)
}
#let _key-option-error(key) = if type(key) != str {
  "`key:` must be a string naming the builder state, not " + repr(key)
}
#let _supplement-option-error(supplement) = if supplement != auto and supplement != none and type(supplement) not in (content, str, function) {
  "`supplement:` must be auto, none, content, a string, or a function, not " + repr(supplement)
}
#let _valid-auto-digits(v) = v in ("decimal", "significant")
#let _valid-digits(d) = (d == none or d == auto or type(d) == int
  or (type(d) == dictionary and d.keys() == ("significant",)
    and (d.significant == auto or type(d.significant) == int)))
#let _precision-code(digits, auto-digits) = if digits == none {
  if auto-digits == "significant" { "AS" } else { "F:4" }
} else if digits == auto {
  if auto-digits == "significant" { "AS" } else { "AD" }
} else if type(digits) == int {
  "F:" + str(digits)
} else if type(digits) == dictionary {
  if digits.significant == auto { "AS" } else { "S:" + str(digits.significant) }
} else {
  "F:4"
}
#let _precision-int(digits, auto-digits) = if digits == none {
  if auto-digits == "significant" { none } else { 4 }
} else if type(digits) == int {
  digits
} else {
  none
}

#let _run-fb-store(fb-cfg, raw-source, unit, hidden, old) = {
  let (key, digits, auto-digits, block, supplement, strict, strict-units, substitute-constants) = fb-cfg
  let r = (_fb()._internal-builder)(
    initial-state: (:),
    key: key,
    digits: digits,
    auto-digits: auto-digits,
    block: block,
    supplement: supplement,
    strict: strict,
    strict-units: strict-units,
    substitute-constants: substitute-constants,
  )
  let named = (:)
  if unit != none { named.insert("unit", unit) }
  if hidden { named.insert("hidden", true) }
  let res = r(raw-source, ..named, _mo_store_old: old)
  let rv = res.value
  if not rv.meta.value.last-write {
    rv.insert("lw", false)
    rv.insert("ld", none)
    rv.insert("fb", (fb-cfg, (raw-source,), named))
    return metadata(rv)
  }
  res
}

#let _run-fb-body(fb-cfg, pos, named) = {
  let (key, digits, auto-digits, block, supplement, strict, strict-units, substitute-constants) = fb-cfg
  let r = (_fb()._internal-builder)(
    initial-state: (:),
    key: key,
    digits: digits,
    auto-digits: auto-digits,
    block: block,
    supplement: supplement,
    strict: strict,
    strict-units: strict-units,
    substitute-constants: substitute-constants,
  )
  r(..pos, ..named, _mo_eq_body: true)
}

#let _run-fb-call(fb-cfg, pos, named) = {
  let (key, digits, auto-digits, block, supplement, strict, strict-units, substitute-constants) = fb-cfg
  let r = (_fb().calculation-builder)(
    initial-state: (:),
    key: key,
    digits: digits,
    auto-digits: auto-digits,
    block: block,
    supplement: supplement,
    strict: strict,
    strict-units: strict-units,
    substitute-constants: substitute-constants,
  )
  r(..pos, ..named)
}

// Tuple layout for WASM entry metadata:
// 0: "__mo_we", 1: name, 2: raw_bytes, 3: body_content, 4: block_bool, 5: res_math_str, 6: ro_d_int

#let _wasm-store-const(spec, old) = {
  let s = old.value
  let wo = s.at("wo", default: false)
  if not wo {
    let m = s.meta.value
    if (m.custom-initial.len() > 0 or m.has-aliases or m.has-unloaded
      or m.has-functions or m.has-structures or m.has-symbolic) {
      let (_, _, _, _, fb-cfg, raw-source, unit, hidden) = spec
      return _run-fb-store(fb-cfg, raw-source, unit, hidden, old)
    }
  }
  let (name, bidx, body, packed, _, _, _, _) = spec
  let buckets = s.buckets
  let tb = buckets.at(bidx).value
  let prev = tb.at(name, default: none)
  let seq = if wo { s.seq } else { s.at("seq", default: s.meta.value.seq) }
  if prev != none {
    tb.insert(name, (prev.at(0), packed))
  } else {
    tb.insert(name, (seq, packed))
    seq += 1
  }
  buckets.at(bidx) = metadata(tb)
  metadata((math-once--state: true, buckets: buckets, meta: s.meta, wo: wo, lw: true, ld: body, seq: seq))
}

#let _wasm-store-dep(spec, old) = {
  let s = old.value
  let (name, bidx, compiled, refs, block, fb-cfg, raw-source, unit, hidden) = spec
  let wo = s.at("wo", default: false)
  if not wo {
    let m = s.meta.value
    if (m.custom-initial.len() > 0 or m.has-aliases or m.has-unloaded
      or m.has-functions or m.has-structures or m.has-symbolic) {
      return _run-fb-store(fb-cfg, raw-source, unit, hidden, old)
    }
  }
  let buckets = s.buckets
  let ref-blobs = (:)
  if wo {
    let rlen = refs.len()
    if rlen == 2 {
      let r0 = refs.at(0)
      let h0 = buckets.at(r0.at(1)).value.at(r0.at(0), default: none)
      if h0 != none { ref-blobs.insert(r0.at(0), h0.at(1).value.at(2)) }
      let r1 = refs.at(1)
      let h1 = buckets.at(r1.at(1)).value.at(r1.at(0), default: none)
      if h1 != none { ref-blobs.insert(r1.at(0), h1.at(1).value.at(2)) }
    } else if rlen == 1 {
      let r0 = refs.at(0)
      let h0 = buckets.at(r0.at(1)).value.at(r0.at(0), default: none)
      if h0 != none { ref-blobs.insert(r0.at(0), h0.at(1).value.at(2)) }
    } else if rlen == 3 {
      let r0 = refs.at(0)
      let h0 = buckets.at(r0.at(1)).value.at(r0.at(0), default: none)
      if h0 != none { ref-blobs.insert(r0.at(0), h0.at(1).value.at(2)) }
      let r1 = refs.at(1)
      let h1 = buckets.at(r1.at(1)).value.at(r1.at(0), default: none)
      if h1 != none { ref-blobs.insert(r1.at(0), h1.at(1).value.at(2)) }
      let r2 = refs.at(2)
      let h2 = buckets.at(r2.at(1)).value.at(r2.at(0), default: none)
      if h2 != none { ref-blobs.insert(r2.at(0), h2.at(1).value.at(2)) }
    } else {
      for pair-ref in refs {
        let rname = pair-ref.at(0)
        let hit = buckets.at(pair-ref.at(1)).value.at(rname, default: none)
        if hit != none {
          ref-blobs.insert(rname, hit.at(1).value.at(2))
        }
      }
    }
  } else {
    for pair-ref in refs {
      let rname = pair-ref.at(0)
      let hit = buckets.at(pair-ref.at(1)).value.at(rname, default: none)
      if hit != none {
        let raw = hit.at(1)
        if type(raw) == content and raw.func() == metadata {
          let payload = raw.value
          if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
            ref-blobs.insert(rname, payload.at(2))
            continue
          }
        }
        return _run-fb-store(fb-cfg, raw-source, unit, hidden, old)
      }
    }
  }
  let res = cbor(_eng.eval_store(compiled, cbor.encode(ref-blobs)))
  if res == none {
    return _run-fb-store(fb-cfg, raw-source, unit, hidden, old)
  }
  let body = _eval-math(res.at(1))
  let packed = metadata(("__mo_we", name, res.at(0), body, block, res.at(2), res.at(3)))
  let tb = buckets.at(bidx).value
  let prev = tb.at(name, default: none)
  let seq = if wo { s.seq } else { s.at("seq", default: s.meta.value.seq) }
  if prev != none {
    tb.insert(name, (prev.at(0), packed))
  } else {
    tb.insert(name, (seq, packed))
    seq += 1
  }
  buckets.at(bidx) = metadata(tb)
  metadata((math-once--state: true, buckets: buckets, meta: s.meta, wo: wo, lw: true, ld: body, seq: seq))
}

#let _emit-fast-ro(variables, tok, bidx, prec-int, fb-cfg, raw-source) = {
  if query(here()).len() == 0 { return [] }
  let s = variables.get().value
  if s.at("wo", default: false) {
    let pair = s.buckets.at(bidx).value.at(tok, default: none)
    if pair != none {
      let payload = pair.at(1).value
      if payload.at(6) == prec-int {
        return _eval-math(payload.at(5))
      }
    }
  } else {
    let m = s.meta.value
    if m.custom-initial.len() == 0 and not m.has-aliases and not m.has-unloaded {
      let pair = s.buckets.at(bidx).value.at(tok, default: none)
      if pair != none {
        let raw = pair.at(1)
        if type(raw) == content and raw.func() == metadata {
          let payload = raw.value
          if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
            if payload.at(6) == prec-int {
              return _eval-math(payload.at(5))
            }
          }
        }
      }
    }
  }
  _run-fb-body(fb-cfg, (raw-source,), (result-only: true))
}

#let _encode-unit-arg(unit) = if unit == none {
  _none-unit
} else if type(unit) == content and unit.func() == math.equation {
  bytes("M" + repr(unit))
} else if type(unit) == str {
  bytes("S" + unit)
} else if type(unit) == content and unit.func() == raw {
  bytes("S" + unit.text)
} else {
  none
}

#let _make-runner(variables, emit-ctx, default-block, default-supplement, default-prec-int, default-cfg-bytes, fb-cfg) = (..args, unit: none, result-only: false, hidden: false) => {
  let pos = args.pos()
  let extra = args.named()
  let plen = pos.len()
  let elen = extra.len()

  // Ultra-fast path 1: `#eq($ expr $)` or `#eq($ expr $, unit: $ U $)` or `#eq(`expr`)`.
  if plen == 1 and elen == 0 and result-only == false and hidden == false {
    let raw-source = pos.first()
    let is-math = type(raw-source) == content and raw-source.func() == math.equation
    let unit-arg = if unit == none {
      _none-unit
    } else {
      let uerr = _unit-option-error(unit)
      if uerr != none { panic("math-once calculation-builder: " + uerr) }
      _encode-unit-arg(unit)
    }
    let expr-arg = if is-math {
      bytes("M" + repr(raw-source))
    } else if type(raw-source) == str {
      bytes("S" + raw-source)
    } else if type(raw-source) == content and raw-source.func() == raw {
      bytes("S" + raw-source.text)
    } else {
      none
    }
    if expr-arg != none {
      let parsed = cbor(_eng.parse_store(expr-arg, unit-arg, default-cfg-bytes))
      if parsed != none {
        let call-block = if default-block == auto {
          if is-math { raw-source.block } else { true }
        } else { default-block }
        let upd = if parsed.at(0) == 0 {
          let body = _eval-math(parsed.at(3))
          let packed = metadata(("__mo_we", parsed.at(1), parsed.at(4), body, call-block, parsed.at(5), parsed.at(6)))
          _wasm-store-const.with((parsed.at(1), parsed.at(2), body, packed, fb-cfg, raw-source, unit, false))
        } else {
          _wasm-store-dep.with((parsed.at(1), parsed.at(2), parsed.at(3), parsed.at(4), call-block, fb-cfg, raw-source, unit, false))
        }
        let eq-body = [#variables.update(upd)#emit-ctx]
        return if default-supplement == auto {
          math.equation(eq-body, block: call-block)
        } else {
          math.equation(eq-body, block: call-block, supplement: default-supplement)
        }
      }
    }
    let fb-named = if unit != none { (unit: unit) } else { (:) }
    return _run-fb-call(fb-cfg, pos, fb-named)
  }

  // Ultra-fast path 2: `#eq($P_1$, result-only: true)`
  if plen == 1 and elen == 0 and unit == none and hidden == false and result-only == true {
    let raw-source = pos.first()
    if default-prec-int != none and type(raw-source) == content and raw-source.func() == math.equation {
      let b = raw-source.body
      let bf = b.func()
      let tok = if bf == _source-symbol {
        let t = b.text
        if t.len() == 1 and t in _ascii-letters { t } else { none }
      } else if bf == math.attach and not b.has("tr") and not b.has("tl") and not b.has("br") and not b.has("bl") and not b.has("t") and b.has("b") and b.base.func() == _source-symbol {
        let bt = b.base.text
        if bt.len() == 1 and bt in _ascii-letters and b.b.func() == text {
          let st = b.b.text
          let sl = st.len()
          if (sl == 1 and (st in _digit-chars or st in _ascii-letters)) or (sl == 2 and st.first() in _digit-chars and st.last() in _digit-chars) {
            bt + "_" + st
          } else { none }
        } else { none }
      } else { none }
      if tok != none {
        let bidx = calc.rem(
          _bucket-codes.at(tok.first(), default: 7) * 13
            + _bucket-codes.at(tok.last(), default: 11) * 5
            + tok.len(),
          32,
        )
        let ro-block = if default-block == auto { false } else { default-block }
        let eq-body = context _emit-fast-ro(variables, tok, bidx, default-prec-int, fb-cfg, raw-source)
        return if default-supplement == auto {
          math.equation(eq-body, block: ro-block)
        } else {
          math.equation(eq-body, block: ro-block, supplement: default-supplement)
        }
      }
    }
    return _run-fb-call(fb-cfg, pos, (result-only: true))
  }

  if plen > 1 {
    panic("math-once calculate: the runner accepts at most one expression")
  }

  // Zero-argument call: return visible dictionary of stored entries.
  if plen == 0 {
    if elen > 0 or unit != none or result-only != false or hidden != false {
      let all-named = extra
      if unit != none { all-named.insert("unit", unit) }
      if result-only != false { all-named.insert("result-only", result-only) }
      if hidden != false { all-named.insert("hidden", hidden) }
      return _run-fb-call(fb-cfg, pos, all-named)
    }
    let s = variables.get().value
    let wo = s.at("wo", default: false)
    if not wo {
      let m = s.meta.value
      if (m.custom-initial.len() > 0 or m.has-aliases or m.has-unloaded
        or m.has-functions or m.has-structures or m.has-symbolic) {
        return _run-fb-call(fb-cfg, pos, (:))
      }
    }
    let items = ()
    let all-wasm = true
    for b-meta in s.buckets {
      for (name, pair) in b-meta.value {
        if name == "e" or name == "pi" { continue }
        if wo {
          items.push((pair.at(0), name, pair.at(1).value))
        } else {
          let raw = pair.at(1)
          if type(raw) == content and raw.func() == metadata {
            let payload = raw.value
            if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
              items.push((pair.at(0), name, payload))
              continue
            }
          }
          all-wasm = false
          break
        }
      }
      if not all-wasm { break }
    }
    if not all-wasm {
      return _run-fb-call(fb-cfg, pos, (:))
    }
    if items.len() == 0 { return (:) }
    let sorted = items.sorted(key: it => it.at(0))
    let decoded = cbor(_eng.decode_entries_batch(cbor.encode(sorted.map(it => it.at(2).at(2)))))
    let visible = (:)
    for (i, it) in sorted.enumerate() {
      let p = it.at(2)
      let e = decoded.at(i)
      e.insert("display", math.equation(p.at(3), block: p.at(4)))
      e.insert("variable", it.at(1))
      visible.insert(it.at(1), e)
    }
    return visible
  }

  // Fast path 3: `hidden: true` (e.g. bulk variable definitions) via WASM too.
  if elen == 0 and unit == none and result-only == false and hidden == true {
    let raw-source = pos.first()
    let is-math = type(raw-source) == content and raw-source.func() == math.equation
    let expr-arg = if is-math {
      bytes("M" + repr(raw-source))
    } else if type(raw-source) == str {
      bytes("S" + raw-source)
    } else if type(raw-source) == content and raw-source.func() == raw {
      bytes("S" + raw-source.text)
    } else {
      none
    }
    if expr-arg != none {
      let parsed = cbor(_eng.parse_store(expr-arg, _none-unit, default-cfg-bytes))
      if parsed != none {
        let call-block = if default-block == auto {
          if is-math { raw-source.block } else { true }
        } else { default-block }
        let upd = if parsed.at(0) == 0 {
          let body = _eval-math(parsed.at(3))
          let packed = metadata(("__mo_we", parsed.at(1), parsed.at(4), body, call-block, parsed.at(5), parsed.at(6)))
          _wasm-store-const.with((parsed.at(1), parsed.at(2), body, packed, fb-cfg, raw-source, none, true))
        } else {
          _wasm-store-dep.with((parsed.at(1), parsed.at(2), parsed.at(3), parsed.at(4), call-block, fb-cfg, raw-source, none, true))
        }
        let eq-body = [#variables.update(upd)#emit-ctx]
        let output = if default-supplement == auto {
          math.equation(eq-body, block: call-block)
        } else {
          math.equation(eq-body, block: call-block, supplement: default-supplement)
        }
        return box(width: 0pt, height: 0pt, place(hide[#output]))
      }
    }
  }

  let all-named = extra
  if unit != none { all-named.insert("unit", unit) }
  if result-only != false { all-named.insert("result-only", result-only) }
  if hidden != false { all-named.insert("hidden", hidden) }
  _run-fb-call(fb-cfg, pos, all-named)
}

#let _make-emit-ctx(variables) = context {
  if query(here()).len() == 0 { return [] }
  let s = variables.get().value
  if s.at("lw", default: false) {
    s.ld
  } else if s.meta.value.last-write {
    s.meta.value.last-display
  } else {
    let (cfg, p, n) = s.at("fb")
    _run-fb-body(cfg, p, n)
  }
}

#let calculation-builder(
  initial-state: (:),
  key: "math-once-calculation",
  digits: none,
  auto-digits: "decimal",
  block: auto,
  supplement: auto,
  strict: false,
  strict-units: false,
  substitute-constants: false,
) = {
  let init-dict = _pairs-to-dict(initial-state)
  if init-dict == none {
    panic("math-once calculation-builder: `initial-state:` must be a dictionary of starting values, such as `initial-state: (g: 9.82)`, not " + repr(initial-state))
  }
  if init-dict.len() > 0 {
    return (_fb().calculation-builder)(
      initial-state: initial-state,
      key: key,
      digits: digits,
      auto-digits: auto-digits,
      block: block,
      supplement: supplement,
      strict: strict,
      strict-units: strict-units,
      substitute-constants: substitute-constants,
    )
  }
  let key-err = _key-option-error(key)
  if key-err != none { panic("math-once calculation-builder: " + key-err) }
  let sup-err = _supplement-option-error(supplement)
  if sup-err != none { panic("math-once calculation-builder: " + sup-err) }
  if not _valid-auto-digits(auto-digits) {
    panic("math-once calculation-builder: auto-digits must be decimal or significant")
  }
  if not _valid-digits(digits) {
    panic("math-once calculation-builder: digits must be auto or a whole number")
  }
  if block != auto and type(block) != bool {
    panic("math-once calculation-builder: block must be auto or a boolean")
  }
  if type(strict) != bool {
    panic("math-once calculation-builder: strict must be a boolean")
  }
  if type(strict-units) != bool {
    panic("math-once calculation-builder: strict-units must be a boolean")
  }
  if type(substitute-constants) != bool {
    panic("math-once calculation-builder: substitute-constants must be a boolean")
  }

  let variables = state("math-once-state:" + key, _default-initial-state)
  let emit-ctx = _make-emit-ctx(variables)
  let default-prec-str = _precision-code(digits, auto-digits)
  let default-prec-int = _precision-int(digits, auto-digits)
  let base-flags = (if strict-units { 1 } else { 0 }) + (if substitute-constants { 2 } else { 0 })
  let default-cfg-bytes = bytes((base-flags + 28,)) + bytes(default-prec-str)
  let fb-cfg = (key, digits, auto-digits, block, supplement, strict, strict-units, substitute-constants)
  _make-runner(variables, emit-ctx, block, supplement, default-prec-int, default-cfg-bytes, fb-cfg)
}

#let reset(
  key: "math-once-calculation",
  variables: auto,
  functions: auto,
  units: auto,
  aliases: auto,
) = {
  if variables == auto and functions == auto and units == auto and aliases == auto {
    let key-err = _key-option-error(key)
    if key-err != none { panic("math-once reset: " + key-err) }
    state("math-once-state:" + key, _default-initial-state).update(_default-initial-state)
  } else {
    (_fb().reset)(key: key, variables: variables, functions: functions, units: units, aliases: aliases)
  }
}

#let text-unit(label) = {
  if type(label) != str or label.trim() == "" {
    panic("math-once text-unit: label must be a non-empty string")
  }
  if "⟦" in label or "⟧" in label {
    panic("math-once text-unit: label contains reserved characters")
  }
  text("⟦" + label + "⟧")
}

#let matrix = math.mat
#let evaluate-code(..args) = (_fb().evaluate-code)(..args)
#let calculate(..args) = (_fb().calculate)(..args)
#let reset-variables(..args) = (_fb().reset-variables)(..args)
#let reset-functions(..args) = (_fb().reset-functions)(..args)
#let restore-units(..args) = (_fb().restore-units)(..args)
#let reset-unit-aliases(..args) = (_fb().reset-unit-aliases)(..args)
#let unload(..args) = (_fb().unload)(..args)
#let rename-unit(..args) = (_fb().rename-unit)(..args)
#let equation(..args) = (_fb().equation)(..args)
#let equation-outline(..args) = (_fb().equation-outline)(..args)
#let number-labelled-equations(..args) = (_fb().number-labelled-equations)(..args)

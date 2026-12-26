// WebAssembly calculation engine (0.54.0)
// Reusable calculations with a unit-aware WebAssembly evaluator.

// Embedded WebAssembly engine (generated from engine/ by tools/build-wasm.py).
#let _boot = plugin(bytes(__BOOT_WASM_BYTES__))
#let _wasm = plugin(_boot.b64(bytes("__ENGINE_WASM_B64__")))

// Lazy-load typCAS only when a document actually runs a symbolic CAS call.
#let _load-cas() = eval("import \"@preview/typcas:0.2.3\": cas; cas", mode: "code")

// Convert a dictionary or an array of (name, value) pairs to a dictionary.
// Returns none for anything else.
#let _pairs-to-dict(value) = if type(value) == dictionary {
  value
} else if type(value) == array and value.all(pair => type(pair) == array and pair.len() == 2 and type(pair.first()) == str) {
  value.to-dict()
}

/// Evaluate a trusted numerical expression, prepare a visible equation, and
/// return both the rounded and exact values.
#let evaluate-code(source, digits: 0, scope: (:), unit: none, block: false) = {
  let source = if type(source) == str {
    source
  } else if type(source) == content and source.func() == raw {
    source.text
  } else {
    panic("math-once: source must be a string or raw text")
  }

  source = source.trim()
  if source == "" {
    panic("math-once: source must not be empty")
  }

  let scope-dict = _pairs-to-dict(scope)
  if scope-dict == none {
    panic("math-once evaluate-code: `scope:` must be a dictionary of values, such as `scope: (v: 12)`, not " + repr(scope))
  }
  let evaluation-scope = (:)
  for (name, item) in scope-dict {
    let item = if type(item) == dictionary and "exact" in item {
      item.exact
    } else {
      item
    }
    evaluation-scope.insert(name, item)
  }

  let exact = eval(source, mode: "code", scope: evaluation-scope)
  if type(exact) not in (int, float, decimal) {
    panic("math-once: expression must evaluate to an int, float, or decimal")
  }

  let value = calc.round(exact, digits: digits)
  let rendered = eval(
    source + " = #result",
    mode: "math",
    scope: (result: value),
  )

  let unit-body = if unit == none {
    none
  } else if type(unit) == str {
    text(unit)
  } else if type(unit) == content and unit.func() == raw {
    text(unit.text)
  } else if type(unit) == content and unit.func() == math.equation {
    unit.body
  } else if type(unit) == content {
    unit
  } else {
    panic("math-once: unit must be a string, raw text, math, content, or none")
  }

  let display-body = rendered.body
  if unit-body != none {
    display-body += h(0.2em) + math.upright(unit-body)
  }

  (
    value: value,
    exact: exact,
    display: math.equation(display-body, block: block),
    source: source,
    unit: unit,
  )
}

// Shared option checks. Each returns an error message, or none when valid.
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
#let _gap-option-error(gap) = if gap != none and type(gap) not in (length, ratio, relative, fraction) {
  "`gap:` must be a length, such as `gap: 0.65em`, a relative length, a fraction, or none, not " + repr(gap)
}
#let _label-option-error(label-value) = if label-value != none and type(label-value) != label {
  "`label:` must be a label in angle brackets, such as `label: <speed>`, or none, not " + repr(label-value)
}

#let _caption-label = state("math-once-caption-label", none)

#let _captioned-body(body, caption, gap) = if caption == none {
  body
} else {
  let visible-caption = context {
    let label = _caption-label.get()
    let prefix = if label == none { none } else { [#ref(label): ] }
    text(size: 0.9em)[#prefix#caption]
  }
  stack(
    dir: ttb,
    spacing: gap,
    align(center, body),
    align(center, visible-caption + metadata((
      kind: "math-once-caption",
      body: caption,
    ))),
  )
}

#let _equation-caption(equation) = {
  if equation.body.func() != stack or not equation.body.has("children") {
    return none
  }
  let children = equation.body.children
  if children.len() != 2 or children.at(1).func() != align {
    return none
  }
  let caption-line = children.at(1).body
  if not caption-line.has("children") {
    return none
  }
  let marker = caption-line.children.last()
  if marker.func() != metadata or type(marker.value) != dictionary {
    return none
  }
  if marker.value.at("kind", default: none) != "math-once-caption" {
    return none
  }
  marker.value.body
}

#let _make-equation(body, block, supplement) = if supplement == auto {
  math.equation(body, block: block)
} else {
  math.equation(body, block: block, supplement: supplement)
}

// Shared validation helpers.
#let _valid-approx(approx) = approx == auto or type(approx) == bool
#let _approx-message = "approx must be true, false, or auto"
#let _valid-auto-digits(auto-digits) = auto-digits in (auto, "decimal", "significant")
#let _auto-digits-message = "auto-digits must be auto, decimal or significant"
#let _valid-digits(digits) = (digits == none or digits == auto or type(digits) == int
  or (type(digits) == dictionary and digits.keys() == ("significant",)
    and (digits.significant == auto or type(digits.significant) == int)))
#let _digits-message = "digits must be auto or a whole number"

#let _default-digits(digits, auto-digits) = if digits != none { digits } else if auto-digits == "significant" { auto } else { 4 }

#let _encode-precision(digits, auto-digits) = {
  if not _valid-auto-digits(auto-digits) { panic("math-once: " + _auto-digits-message) }
  if not _valid-digits(digits) { panic("math-once: " + _digits-message) }
  let d = _default-digits(digits, auto-digits)
  // The default mode counts significant figures once `digits: auto` is used.
  if d == auto and auto-digits != "decimal" {
    (significant: "auto")
  } else if d == auto {
    "auto"
  } else if type(d) == dictionary {
    (significant: if d.significant == auto { "auto" } else { d.significant })
  } else {
    d
  }
}

#let _encode-approx(approx) = if approx == auto { "auto" } else { approx }

// Minimal Typst math AST encoder (no regexes, no large captured tables).
// Preserves `text` vs `symbol` distinction so Rust performs exact spelling,
// quoting, Greek mapping, symbol normalization, and subscript validation.
#let _text-unit-prefix = "⟦"
#let _text-unit-suffix = "⟧"
#let _source-space = [ ].func()
#let _source-sequence = $a b$.body.func()
#let _source-symbol = $alpha$.body.func()
#let _source-equals = [#math.eq]
#let _source-log = [log]
#let _ast-esc = "\u{E010}"

#let _math-items(value) = if value.func() == _source-sequence { value.children } else { (value,) }
#let _tag(code, s) = _ast-esc + code + str(s.len()) + ":" + s

// Math that cannot be read. The engine reports it once the text is needed.
#let _math-error(message) = _tag("E", message)
#let _math-error-pattern = regex(_ast-esc + "E([0-9]+):")

#let _encode-math(value, part: none) = {
  let func = if part == none { value.func() } else { part }
  if func == _source-space { return "" }
  if func == text {
    let t = value.text.trim()
    return if t == "" { "" } else { _ast-esc + (if part == none { "T" } else { "B" }) + str(t.len()) + ":" + t }
  }
  if func == _source-symbol {
    let t = value.text.trim()
    return if t == "" { "" } else { _ast-esc + (if part == none { "S" } else { "C" }) + str(t.len()) + ":" + t }
  }
  if part == none or func == _source-sequence {
    let items = if func == _source-sequence { value.children } else { (value,) }
    let n = items.len()
    let parts = ()
    let index = 0
    while index < n {
      let item = items.at(index)
      index += 1
      let item-func = item.func()
      if item-func == _source-space { continue }
      if item-func == text {
        let t = item.text.trim()
        if t != "" { parts.push(_ast-esc + "T" + str(t.len()) + ":" + t) }
        continue
      }
      if item-func == _source-symbol {
        let t = item.text.trim()
        if t != "" { parts.push(_ast-esc + "S" + str(t.len()) + ":" + t) }
        continue
      }
      if item-func == math.attach {
        let base-el = item.base
        let base-func = base-el.func()
        if base-func == text or base-func == _source-symbol {
          if item.has("tr") or item.has("tl") or item.has("br") or item.has("bl") {
            parts.push(_math-error("primes and corner attachments are not supported in variable names"))
            continue
          }
          let bt = base-el.text.trim()
          let piece = if bt == "" { "" } else { _ast-esc + (if base-func == text { "B" } else { "C" }) + str(bt.len()) + ":" + bt }
          if item.has("b") {
            let bf = item.b.func()
            let sub = if bf == text or bf == _source-symbol {
              let st = item.b.text.trim()
              if st == "" { "" } else { _ast-esc + (if bf == text { "T" } else { "S" }) + str(st.len()) + ":" + st }
            } else { _encode-math(item.b) }
            piece += _ast-esc + "U" + str(sub.len()) + ":" + sub
          }
          if item.has("t") {
            let tf = item.t.func()
            let sup = if tf == text or tf == _source-symbol {
              let tt = item.t.text.trim()
              if tt == "" { "" } else { _ast-esc + (if tf == text { "T" } else { "S" }) + str(tt.len()) + ":" + tt }
            } else { _encode-math(item.t) }
            piece += "^(" + sup + ")"
          }
          if piece != "" { parts.push(piece) }
          continue
        }
        if item.has("b") and base-func == math.op and base-el.text == _source-log {
          if item.has("t") or item.has("tr") or item.has("tl") or item.has("br") or item.has("bl") {
            parts.push(_math-error("`log_b` supports only a base subscript"))
            continue
          }
          let base-items = _math-items(item.b)
          if base-items.len() >= 2 and base-items.last().func() == math.lr {
            let base = base-items.slice(0, -1).map(p => _encode-math(p)).filter(p => p != "").join(" ")
            parts.push("log((" + _encode-math(base-items.last()) + "),(" + base + "))")
          } else {
            while index < n and items.at(index).func() == _source-space { index += 1 }
            if index >= n {
              parts.push(_math-error("`log_b` must be followed by an argument"))
              continue
            }
            let argument = items.at(index)
            index += 1
            parts.push("log((" + _encode-math(argument) + "),(" + _encode-math(item.b) + "))")
          }
          continue
        }
        let piece = _encode-math(item, part: item-func)
        if piece != "" { parts.push(piece) }
        continue
      }
      if item-func == math.frac {
        let nf = item.num.func()
        let num = if nf == text or nf == _source-symbol {
          let nt = item.num.text.trim()
          if nt == "" { "" } else { _ast-esc + (if nf == text { "T" } else { "S" }) + str(nt.len()) + ":" + nt }
        } else { _encode-math(item.num) }
        let df = item.denom.func()
        let den = if df == text or df == _source-symbol {
          let dt = item.denom.text.trim()
          if dt == "" { "" } else { _ast-esc + (if df == text { "T" } else { "S" }) + str(dt.len()) + ":" + dt }
        } else { _encode-math(item.denom) }
        parts.push("(" + num + ")/(" + den + ")")
        continue
      }
      let piece = if item == _source-equals {
        "="
      } else if item.has("text") and type(item.text) == str {
        let t = item.text.trim()
        if t == "" { "" } else { _ast-esc + "O" + str(t.len()) + ":" + t }
      } else {
        _encode-math(item, part: item-func)
      }
      if piece != "" { parts.push(piece) }
    }
    return if parts.len() == 0 { "" } else { parts.join(" ") }
  }
  if func == math.accent {
    if value.accent != "\u{20d7}" {
      return _math-error("only the `arrow` accent is supported in variable names")
    }
    return _tag("A", _encode-math(value.base))
  }
  if func == math.vec {
    return "vec(" + value.children.map(c => _encode-math(c)).join(",") + ")"
  }
  if func == math.mat {
    return "matrix(" + value.rows.map(r => r.map(c => _encode-math(c)).join(",")).join(";") + ")"
  }
  if func == math.frac {
    return "(" + _encode-math(value.num) + ")/(" + _encode-math(value.denom) + ")"
  }
  if func == math.root {
    return if value.has("index") {
      "root(" + _encode-math(value.index) + "," + _encode-math(value.radicand) + ")"
    } else {
      "sqrt(" + _encode-math(value.radicand) + ")"
    }
  }
  if func == math.attach {
    if value.has("tr") or value.has("tl") or value.has("br") or value.has("bl") {
      return _math-error("primes and corner attachments are not supported in variable names")
    }
    let base = _encode-math(value.base, part: value.base.func())
    if value.has("b") {
      base += _tag("U", _encode-math(value.b))
    }
    if value.has("t") {
      return base + "^(" + _encode-math(value.t) + ")"
    }
    return base
  }
  if func == math.lr {
    let parts = _math-items(value.body)
    if parts.len() >= 3 {
      let left = parts.first()
      let right = parts.last()
      let left-text = if left.has("text") { left.text.trim() } else { "" }
      let right-text = if right.has("text") { right.text.trim() } else { "" }
      let rounding = if left-text == "⌊" and right-text == "⌋" {
        "floor"
      } else if left-text == "⌈" and right-text == "⌉" {
        "ceil"
      } else if left-text == "⌊" and right-text == "⌉" {
        "round"
      } else {
        none
      }
      if rounding != none {
        let inner = parts.slice(1, parts.len() - 1).map(p => _encode-math(p)).filter(p => p != "").join(" ")
        return rounding + "(" + inner + ")"
      }
    }
    return _encode-math(value.body)
  }
  if func == math.op {
    return _encode-math(value.text)
  }
  if not value.has("text") {
    return _math-error("unsupported Typst math element `" + repr(func) + "`")
  }
  let t = value.text.trim()
  if t == "" { "" } else { _tag("Q", t) }
}

// The Rust engine reads `cbor.encode(body)`, which Typst builds natively, and
// returns the same string as `_encode-math`, far faster. It returns none for
// anything it does not mirror (errors, rare elements); the Typst walker then
// handles it, so messages stay the same.
#let _encode-option-math(body) = {
  let fast = cbor(_wasm.encode_math(cbor.encode(body)))
  if fast == none { _encode-math(body) } else { fast }
}

// Equations report unreadable math at once. An unreadable `unit:` or `size:`
// only matters when the equation is calculated.
#let _encode-math-fast(body) = {
  let fast = cbor(_wasm.encode_math(cbor.encode(body)))
  if fast != none { return fast }
  let encoded = _encode-math(body)
  let found = encoded.match(_math-error-pattern)
  if found != none {
    panic("math-once calculate: " + encoded.slice(found.end, found.end + int(found.captures.first())))
  }
  encoded
}

#let _encode-source(source) = if type(source) == str {
  (text: source, is_math: false)
} else if type(source) == content and source.func() == raw {
  (text: source.text, is_math: false)
} else if type(source) == content and source.func() == math.equation {
  (text: _encode-math-fast(source.body), is_math: true)
} else {
  panic("math-once calculate: expression must be a string, raw text, or math equation, such as `$v := 10 m/s$`, not " + repr(source))
}

#let _encode-unit(unit) = if unit == none {
  none
} else if type(unit) == str {
  (text: unit, is_math: false)
} else if type(unit) == content and unit.func() == raw {
  (text: unit.text, is_math: false)
} else if type(unit) == content and unit.func() == math.equation {
  (text: _encode-option-math(unit.body), is_math: true)
} else {
  none
}

#let _encode-size(size) = if size == none {
  (ok: true, value: none)
} else if type(size) in (int, float, decimal) {
  (ok: true, value: float(size))
} else if type(size) == str {
  (ok: true, value: (text: size, is_math: false))
} else if type(size) == content and size.func() == raw {
  (ok: true, value: (text: size.text, is_math: false))
} else if type(size) == content and size.func() == math.equation {
  (ok: true, value: (text: _encode-option-math(size.body), is_math: true))
} else {
  (ok: false, error: "size must be a positive number, a string, or a math expression, such as `size: $2 dot 10^3$`, not " + repr(size))
}

// Convert scope/initial-state dictionaries into CBOR-safe values.
#let _encode-scalar(item) = {
  let out = (:)
  for (k, v) in item {
    if k == "display" { continue }
    if type(v) == decimal {
      out.insert(k, float(v))
    } else if type(v) in (int, float, str, bool, dictionary, array) or v == none {
      out.insert(k, v)
    }
  }
  out
}

#let _encode-scope-item(item) = if type(item) == int {
  item
} else if type(item) == float {
  item
} else if type(item) == decimal {
  // Keep the written digits: 0.54.0 counted precision from `str(item)`.
  (__decimal: str(item), __abs: str(calc.abs(item)), value: float(item))
} else if type(item) == dictionary {
  // A stored function also says whether its body is a vector or matrix.
  if item.at("function", default: false) {
    item
  } else if item.at("vector", default: false) {
    (
      vector: true,
      components: item.components.map(_encode-scalar),
      source: item.at("source", default: none),
      variable: item.at("variable", default: none),
      unloaded: item.at("unloaded", default: false),
      __keys: item.keys(),
    )
  } else if item.at("matrix", default: false) {
    (
      matrix: true,
      rows: item.rows.map(r => r.map(_encode-scalar)),
      source: item.at("source", default: none),
      variable: item.at("variable", default: none),
      unloaded: item.at("unloaded", default: false),
      __keys: item.keys(),
    )
  } else if "si-value" in item and "dimensions" in item {
    _encode-scalar(item)
  } else if item.at("unit-alias", default: false) or item.at("unloaded", default: false) {
    item
  } else {
    (__invalid: true)
  }
} else {
  (__invalid: true)
}

#let _encode-scope(scope) = {
  let out = (:)
  for (name, item) in scope {
    // Skip symbolic CAS entries for standalone `calculate(scope:)` (matching 0.52.0 normalize-scope).
    if type(item) == dictionary and item.at("symbolic", default: false) == true {
      continue
    }
    out.insert(name, _encode-scope-item(item))
  }
  out
}

#let _encode-initial-state(scope) = {
  let out = (:)
  let syms = (:)
  let next-id = 1
  for (name, item) in scope {
    if type(item) == dictionary and item.at("symbolic", default: false) == true {
      syms.insert(str(next-id), item)
      out.insert(name, (
        symbolic: true,
        __sym_id: next-id,
        is_expression: item.at("symbolic-kind", default: "expression") == "expression",
      ))
      next-id += 1
    } else {
      out.insert(name, _encode-scope-item(item))
    }
  }
  (init: out, syms: syms)
}

// Materialize CBOR display descriptors into real Typst math.equation elements,
// preserving exact dictionary key order.
#let _render-math-str(s) = if s == "" { [] } else { eval(s, mode: "math").body }

#let _materialize-result(res, sym-objs: (:)) = {
  if type(res) != dictionary { return res }
  if "__sym_ref" in res {
    return sym-objs.at(str(res.__sym_ref))
  }
  if "__decimal" in res {
    return decimal(res.__decimal)
  }
  let out = (:)
  for (k, v) in res {
    if k == "display" and type(v) == dictionary and "math" in v {
      out.insert(k, math.equation(_render-math-str(v.math), block: v.block))
    } else if k == "components" and type(v) == array {
      out.insert(k, v.map(c => _materialize-result(c, sym-objs: sym-objs)))
    } else if k == "rows" and type(v) == array {
      out.insert(k, v.map(r => r.map(c => _materialize-result(c, sym-objs: sym-objs))))
    } else if k == "branches" and type(v) == array {
      out.insert(k, v.map(b => _materialize-result(b, sym-objs: sym-objs)))
    } else {
      out.insert(k, v)
    }
  }
  out
}

// Lazy typCAS bridge (only executed if a document contains a CAS call).
#let _sym-token-name(token) = if token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2 {
  token.slice(1, token.len() - 1)
} else { token }

#let _sym-name-pattern = regex("^[\\p{L}°℃℉ℏ₂☉][\\p{L}0-9°℃℉ℏ₂☉]*(?:_[\\p{L}0-9°℃℉ℏ₂☉]+)*$")
#let _sym-num-pattern = regex("^(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$")
#let _sym-int-pattern = regex("^[0-9]+$")
#let _sym-mul-atom(tok) = (_sym-num-pattern in tok or _sym-name-pattern in tok
  or (tok.starts-with("\"") and tok.ends-with("\"") and tok.len() >= 2)
  or (tok.starts-with(_text-unit-prefix) and tok.ends-with(_text-unit-suffix) and tok.len() >= 2))
#let _sym-can-end(tok) = tok == ")" or _sym-mul-atom(tok)
#let _sym-can-start(tok) = tok == "(" or _sym-mul-atom(tok)

#let _sym-source(tokens) = {
  let norm = tokens.map(_sym-token-name)
  let out = ()
  for (i, tok) in norm.enumerate() {
    if i > 0 and _sym-can-end(norm.at(i - 1)) and _sym-can-start(tok) and not (_sym-name-pattern in norm.at(i - 1) and tok == "(") {
      out.push("*")
    }
    out.push(tok)
  }
  out.join(" ")
}

#let _sym-ratio-units = ("%", "‰")
#let _sym-ratio-error(name) = (error: "`" + name + "` cannot be used in a CAS expression; write it as a number, such as `0.25`")

#let _sym-name-arg(tokens, op) = {
  if tokens.len() == 1 and _sym-token-name(tokens.first()) in _sym-ratio-units {
    return _sym-ratio-error(_sym-token-name(tokens.first()))
  }
  if tokens.len() != 1 or not (_sym-name-pattern in _sym-token-name(tokens.first())) {
    return (error: op + ": the variable must be a single name")
  }
  _sym-token-name(tokens.first())
}

#let _sym-zero-dim = (length: 0, mass: 0, time: 0, current: 0, temperature: 0, amount: 0, luminosity: 0, information: 0, logratio: 0)

#let _sym-expr(cas, tokens, scope, sym-objs) = {
  if tokens.len() == 0 { return (error: "CAS arguments must not be empty") }
  let names = tokens.map(_sym-token-name)
  // typCAS would read `%` as a variable or operator, so reject it here.
  for name in names {
    if name in _sym-ratio-units { return _sym-ratio-error(name) }
  }
  let expr = cas.parse(_sym-source(tokens))
  for (name, raw-item) in scope {
    if name not in names { continue }
    let item = if type(raw-item) == dictionary and "__sym_ref" in raw-item {
      sym-objs.at(str(raw-item.__sym_ref))
    } else { raw-item }
    let replacement = none
    if type(item) == dictionary and item.at("symbolic", default: false) {
      if item.at("symbolic-kind", default: none) == "expression" {
        replacement = item.expression
      } else {
        return (error: "`" + name + "` is a set of solutions and cannot be used as one expression")
      }
    } else if type(item) in (int, float) {
      replacement = item
    } else if type(item) == decimal {
      replacement = float(item)
    } else if type(item) == dictionary and "exact" in item {
      if (item.at("dimensions", default: _sym-zero-dim) != _sym-zero-dim
        or item.at("custom-units", default: (:)).len() > 0
        or item.at("unit", default: none) != none) {
        return (error: "`" + name + "` has a unit; CAS expressions must be dimensionless")
      }
      replacement = float(item.exact)
    }
    if replacement != none {
      let sub = cas.substitute(expr, name, replacement)
      if not cas.ok(sub) {
        return (error: "CAS substitution failed: " + cas.error-message(sub))
      }
      expr = cas.expr-of(sub)
    }
  }
  expr
}

#let _render-sym-result(cas, res) = {
  if res.symbolic-kind == "expression" {
    return cas.display(res.expression)
  }
  if res.roots.len() == 0 { return math.emptyset }
  let body = []
  for (i, root) in res.roots.enumerate() {
    if i > 0 { body += math.comma + h(0.25em) }
    body += cas.display(root)
  }
  body
}

#let _eval-cas-step(cas, req, sym-objs) = {
  let op = req.operation
  let args = req.arguments
  let expected = if op == "simplify" { "one expression" }
    else if op in ("diff", "integrate") { "an expression and a variable" }
    else if op == "solve" { "an expression and a variable, or a left side, right side, and variable" }
    else if op == "factor" { "an expression and optionally a variable" }
    else if op == "limit" { "an expression, a variable, and a target" }
    else { "an expression, a variable, a center, and a non-negative integer order" }
  let valid-arity = if op == "simplify" { args.len() == 1 }
    else if op in ("diff", "integrate") { args.len() == 2 }
    else if op == "solve" { args.len() in (2, 3) }
    else if op == "factor" { args.len() in (1, 2) }
    else if op == "limit" { args.len() == 3 }
    else { args.len() == 4 }
  if not valid-arity or args.any(a => a.len() == 0) {
    return (ok: false, error: op + " expects " + expected)
  }
  let input = _sym-expr(cas, args.first(), req.scope, sym-objs)
  if type(input) == dictionary and "error" in input { return (ok: false, error: input.error) }
  let result = if op == "simplify" {
    cas.simplify(input)
  } else if op in ("diff", "integrate") {
    let v = _sym-name-arg(args.at(1), op)
    if type(v) == dictionary and "error" in v { return (ok: false, error: v.error) }
    if op == "diff" { cas.diff(input, v) } else { cas.integrate(input, v) }
  } else if op == "solve" {
    let v = _sym-name-arg(args.last(), op)
    if type(v) == dictionary and "error" in v { return (ok: false, error: v.error) }
    let rhs = if args.len() == 3 { _sym-expr(cas, args.at(1), req.scope, sym-objs) } else { 0 }
    if type(rhs) == dictionary and "error" in rhs { return (ok: false, error: rhs.error) }
    cas.solve(input, rhs: rhs, var: v)
  } else if op == "factor" {
    let v = if args.len() == 2 { _sym-name-arg(args.at(1), op) } else { "x" }
    if type(v) == dictionary and "error" in v { return (ok: false, error: v.error) }
    cas.factor(input, v)
  } else if op == "limit" {
    let v = _sym-name-arg(args.at(1), op)
    if type(v) == dictionary and "error" in v { return (ok: false, error: v.error) }
    let target = _sym-expr(cas, args.at(2), req.scope, sym-objs)
    if type(target) == dictionary and "error" in target { return (ok: false, error: target.error) }
    cas.limit(input, v, target)
  } else {
    let v = _sym-name-arg(args.at(1), op)
    if type(v) == dictionary and "error" in v { return (ok: false, error: v.error) }
    let center = _sym-expr(cas, args.at(2), req.scope, sym-objs)
    if type(center) == dictionary and "error" in center { return (ok: false, error: center.error) }
    let order-src = _sym-source(args.at(3))
    if _sym-int-pattern not in order-src {
      return (ok: false, error: "taylor: the order must be a non-negative integer")
    }
    cas.taylor(input, v, center, int(order-src))
  }
  if not cas.ok(result) {
    return (ok: false, error: "CAS " + op + " failed: " + cas.error-message(result))
  }
  let roots = cas.roots-of(result)
  let expr = cas.expr-of(result)
  if op != "solve" and expr == none {
    return (ok: false, error: "CAS " + op + " returned no expression")
  }
  let entry = (
    symbolic: true,
    symbolic-kind: if op == "solve" { "roots" } else { "expression" },
    expression: expr,
    roots: roots,
    operation: op,
    source: req.source,
    restrictions: result.at("restrictions", default: ()),
    warnings: result.at("warnings", default: ()),
  )
  let written = _render-math-str(req.written_math)
  let labelled = if req.name != none {
    _render-math-str(req.name_math) + h(0.25em) + math.eq + h(0.25em) + written
  } else { written }
  if req.name == none or not req.stores_result or req.show_result {
    labelled += h(0.25em) + math.eq + h(0.25em) + _render-sym-result(cas, entry)
  }
  if req.result_only {
    labelled = _render-sym-result(cas, entry)
  }
  if req.stores_result {
    entry.insert("display", math.equation(labelled, block: req.block))
    entry.insert("variable", req.name)
  }
  (ok: true, entry: entry, body: labelled, is_expr: entry.symbolic-kind == "expression")
}

#let _cas-name-pattern = regex("simplify|diff|integrate|solve|factor|limit|taylor")

// Execute one reset-delimited epoch's op batch in ONE WASM call (or pause/resume only when CAS ops exist).
#let _eval-ops-batch(ops, default-init, allow-init, init-syms: (:), trace: false) = {
  let cas-results = (:)
  let cas-bodies = (:)
  let cas-steps = (:)
  let sym-objs = if allow-init { init-syms } else { (:) }
  let next-sym-id = sym-objs.len() + 1
  let cas-mod = none
  let out = none
  let engine-ops = ops.map(op => if type(op) == array { op.slice(0, calc.min(op.len(), 8)) } else { op })
  while true {
    let payload = cbor.encode((
      ops: engine-ops,
      trace: trace,
      default_init: default-init,
      allow_init: allow-init,
      cas_results: cas-results,
    ))
    let resp = cbor(_wasm.eval_batch(payload))
    if "need_cas" in resp {
      let req = resp.need_cas
      let key-str = str(req.op_index)
      // A stored symbolic result is calculated once, from the initial state of the
      // builder that wrote it. Other builders with the same key read that result.
      // The writer also decides whether the name is the CAS operation or its own
      // function, so `step` is none when the equation is an ordinary calculation.
      let (writer-init, writer-syms) = ops.at(req.op_index).at(8, default: (none, (:)))
      let step = if req.stores_result and allow-init and (writer-init, writer-syms) != (default-init, init-syms) {
        let written = _eval-ops-batch(ops.slice(0, req.op_index + 1), writer-init, true, init-syms: writer-syms)
        written.cas_steps.at(key-str, default: none)
      } else if not req.shadowed {
        if cas-mod == none { cas-mod = _load-cas() }
        _eval-cas-step(cas-mod, req, sym-objs)
      }
      if step == none {
        cas-results.insert(key-str, (skip: true))
        continue
      }
      cas-steps.insert(key-str, step)
      if step.ok {
        let sid = next-sym-id
        next-sym-id += 1
        if req.stores_result { sym-objs.insert(str(sid), step.entry) }
        cas-bodies.insert(key-str, step.body)
        cas-results.insert(key-str, (ok: true, id: sid, is_expr: step.is_expr))
      } else {
        cas-results.insert(key-str, (ok: false, error: step.error))
      }
    } else {
      out = resp
      break
    }
  }
  if out.fatal != none { panic(out.fatal) }
  (results: out.results, changes: out.changes, cas_bodies: cas-bodies, cas_steps: cas-steps, sym_objs: sym-objs)
}

#let _idx-counter(key) = counter("math-once-idx:" + key)
#let _epoch-counter(key) = counter("math-once-epoch:" + key)

#let _collect-section-entries(entries) = entries.map(m => m.value.op)

// Fetch only the ops in the current reset-delimited section using bounded `query`.
// O(section size) with zero state-array copying, and edits in one section never
// invalidate `_eval-ops-batch` cache hits in other sections during watch mode.
#let _section-data(key) = {
  let sel = selector(<math-once-op>)
  if query(<math-once-reset>).len() > 0 {
    let loc = here()
    let prev-loc = none
    let next-loc = none
    for m in query(selector(<math-once-reset>).after(loc)) {
      if m.value == key {
        next-loc = m.location()
        break
      }
    }
    for m in query(selector(<math-once-reset>).before(loc)).rev() {
      if m.value == key {
        prev-loc = m.location()
        break
      }
    }
    if prev-loc != none { sel = sel.after(prev-loc) }
    if next-loc != none { sel = sel.before(next-loc) }
  }
  _collect-section-entries(query(sel).filter(m => m.value.key == key))
}

// Builders can share a key but start from different values. As with Typst's
// `state(key, init)`, each one replays the section from its own initial state;
// builders with equal initial states share the cached call.
#let _run-section-render(key, allow-init, init, init-syms) = {
  _eval-ops-batch(_section-data(key), init, allow-init, init-syms: init-syms)
}

// Apply one operation's changes. Each name maps to `(value,)`, or to `()` when readers
// cannot see it.
#let _apply-changes(state, changes) = {
  for change in changes {
    if change.len() == 3 { let _ = state.remove(change.first(), default: none) }
    else { state.insert(change.first(), change.slice(1)) }
  }
  state
}

// Replay a section once and return, for state reads, what each operation changed.
// Every 32 operations the whole state is kept too, so a read applies few changes.
#let _section-history(ops, init, allow-init, init-syms, initial-values) = {
  let batch = _eval-ops-batch(ops, init, allow-init, init-syms: init-syms, trace: true)
  let steps = batch.changes.map(changes => changes.map(change => {
    if change.len() != 2 { return change }
    let (name, item) = change
    if type(item) == dictionary and "__initial" in item {
      // Unchanged since the start: return the caller's own value.
      let value = initial-values.at(item.__initial)
      if item.unloaded and type(value) == dictionary {
        value.insert("unloaded", true)
        if item.renamed { value.insert("renamed-unit", true) }
      }
      return (name, value)
    }
    (name, _materialize-result(item, sym-objs: batch.sym_objs))
  }))
  let checkpoints = ()
  let state = (:)
  for (index, changes) in steps.enumerate() {
    if calc.rem(index, 32) == 0 { checkpoints.push(state) }
    state = _apply-changes(state, changes)
  }
  (steps: steps, checkpoints: checkpoints)
}

// The values visible after the first `count` operations of the section. The replay
// covers the whole section, because reading a Typst state also runs the updates
// after this point, and one of them can fail with these initial values.
#let _run-section-snapshot(key, count, allow-init, init, init-syms, initial-values) = {
  let (steps, checkpoints) = _section-history(_section-data(key), init, allow-init, init-syms, initial-values)
  let last = calc.min(count, steps.len() - 1)
  let block = calc.quo(last, 32)
  let state = checkpoints.at(block)
  for changes in steps.slice(block * 32, last + 1) { state = _apply-changes(state, changes) }
  let visible = (:)
  for (name, entry) in state {
    if entry.len() == 1 { visible.insert(name, entry.first()) }
  }
  visible
}

#let _state-name(value, action) = {
  if not (type(value) == str or (type(value) == content and value.func() in (raw, math.equation))) {
    panic("math-once " + action + ": names must be strings or math, such as `$m$`, not " + repr(value))
  }
  let enc = _encode-source(value)
  let resp = cbor(_wasm.parse_state_name(cbor.encode((text: enc.text, is_math: enc.is_math, action: action))))
  if not resp.ok { panic(resp.error) }
  resp.name
}

/// Create a literal, dimensionless label for a requested output unit.
#let text-unit(label) = {
  if type(label) != str or label.trim() == "" {
    panic("math-once text-unit: label must be a non-empty string")
  }
  if _text-unit-prefix in label or _text-unit-suffix in label {
    panic("math-once text-unit: label contains reserved characters")
  }
  text(_text-unit-prefix + label + _text-unit-suffix)
}

/// Evaluate a dimensional, unit-aware expression.
#let calculate(source, digits: none, auto-digits: auto, scope: (:), unit: none, size: none, block: true, strict-units: false, approx: false) = {
  if not _valid-approx(approx) { panic("math-once calculate: " + _approx-message) }
  let unit-error = _unit-option-error(unit)
  if unit-error != none { panic("math-once calculate: " + unit-error) }
  let scope-dict = _pairs-to-dict(scope)
  if scope-dict == none {
    panic("math-once calculate: `scope:` must be a dictionary of values, such as `scope: (v: 12)`, not " + repr(scope))
  }
  if type(block) != bool {
    panic("math-once calculate: block must be a boolean")
  }
  if type(strict-units) != bool {
    panic("math-once calculate: strict-units must be a boolean")
  }
  let precision = _encode-precision(digits, auto-digits)
  let encoded-size = _encode-size(size)
  if not encoded-size.ok { panic("math-once calculate: " + encoded-size.error) }
  let encoded-src = _encode-source(source)
  let resp = cbor(_wasm.eval_calculate(cbor.encode((
    source: encoded-src.text,
    is_math: encoded-src.is_math,
    precision: precision,
    scope: _encode-scope(scope-dict),
    unit: _encode-unit(unit),
    size: encoded-size.value,
    block: block,
    strict_units: strict-units,
    approx: _encode-approx(approx),
  ))))
  if not resp.ok {
    panic("math-once calculate: " + resp.error)
  }
  _materialize-result(resp.result)
}

/// Create a stateful calculator for sequences of equations.
#let calculation-builder(
  initial-state: (:),
  key: "math-once-calculation",
  digits: none,
  auto-digits: auto,
  block: auto,
  supplement: auto,
  strict: false,
  strict-units: false,
  substitute-constants: false,
  approx: false,
) = {
  if not _valid-approx(approx) {
    panic("math-once calculation-builder: " + _approx-message)
  }
  let initial-state-dict = _pairs-to-dict(initial-state)
  if initial-state-dict == none {
    panic("math-once calculation-builder: `initial-state:` must be a dictionary of starting values, such as `initial-state: (g: 9.82)`, not " + repr(initial-state))
  }
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once calculation-builder: " + key-error) }
  let supplement-error = _supplement-option-error(supplement)
  if supplement-error != none { panic("math-once calculation-builder: " + supplement-error) }
  if not _valid-auto-digits(auto-digits) {
    panic("math-once calculation-builder: " + _auto-digits-message)
  }
  if not _valid-digits(digits) {
    panic("math-once calculation-builder: " + _digits-message)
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
  if initial-state-dict.len() > 0 {
    let key-check = cbor(_wasm.check_initial_keys(cbor.encode(initial-state-dict.keys())))
    if key-check != none {
      panic("math-once calculation-builder: " + key-check)
    }
  }
  let enc-init-pair = if initial-state-dict.len() == 0 {
    (init: none, syms: (:))
  } else {
    _encode-initial-state(initial-state-dict)
  }
  let encoded-init = enc-init-pair.init
  let initial-syms = enc-init-pair.syms
  let default-digits = digits
  let default-auto-digits = auto-digits
  let default-approx-raw = approx
  let default-precision = _encode-precision(digits, auto-digits)
  let default-approx = _encode-approx(approx)
  let default-supplement = supplement
  let base-flags = (if strict-units { 32 } else { 0 }) + (if substitute-constants { 64 } else { 0 })
  let builder-error(message) = if strict {
    panic("math-once calculation-builder: " + message)
  } else {
    text(fill: red, [math-once: #message.])
  }
  let idx-counter = _idx-counter(key)
  let epoch-counter = _epoch-counter(key)
  let runner-options = (
    "digits", "auto-digits", "unit", "size", "show-result", "show-substitution",
    "show-unit", "result-only", "hidden", "block", "label", "caption", "gap", "supplement", "approx",
  )
  (
    ..args,
    digits: digits,
    auto-digits: auto-digits,
    unit: none,
    size: none,
    show-result: true,
    show-substitution: true,
    show-unit: true,
    result-only: false,
    hidden: false,
    block: block,
    label: none,
    caption: none,
    gap: 0.65em,
    supplement: supplement,
    approx: approx,
  ) => {
    if approx != default-approx-raw and not _valid-approx(approx) {
      panic("math-once calculation-builder: " + _approx-message)
    }
    if args.pos().len() > 1 {
      panic("math-once calculate: the runner accepts at most one expression")
    }
    if type(result-only) != bool {
      panic("math-once calculation-builder: result-only must be a boolean")
    }
    if digits != default-digits and not _valid-digits(digits) {
      panic("math-once calculation-builder: " + _digits-message)
    }
    if type(show-substitution) != bool {
      panic("math-once calculation-builder: show-substitution must be a boolean")
    }
    if type(show-unit) != bool {
      panic("math-once calculation-builder: show-unit must be a boolean")
    }
    let unknown = args.named().keys()
    if unknown.len() > 0 {
      panic(
        "math-once calculation-builder: unknown option `" + unknown.first() + ":`; the options are "
        + runner-options.map(option => "`" + option + ":`").join(", "),
      )
    }
    if unit != none {
      let unit-error = _unit-option-error(unit)
      if unit-error != none { panic("math-once calculation-builder: " + unit-error) }
    }
    if type(show-result) != bool {
      panic("math-once calculation-builder: show-result must be a boolean")
    }
    if label != none {
      let err = _label-option-error(label)
      if err != none { panic("math-once calculation-builder: " + err) }
    }
    if gap != 0.65em {
      let err = _gap-option-error(gap)
      if err != none { panic("math-once calculation-builder: " + err) }
    }
    if supplement != default-supplement {
      let err = _supplement-option-error(supplement)
      if err != none { panic("math-once calculation-builder: " + err) }
    }
    if type(hidden) != bool {
      panic("math-once calculation-builder: hidden must be a boolean")
    }
    if auto-digits != default-auto-digits and not _valid-auto-digits(auto-digits) {
      return builder-error(_auto-digits-message)
    }
    let source = args.pos().at(0, default: none)
    if source == none {
      let allow-init = epoch-counter.get().first() == 0
      return if allow-init {
        _run-section-snapshot(key, idx-counter.get().first(), true, encoded-init, initial-syms, initial-state-dict)
      } else {
        _run-section-snapshot(key, idx-counter.get().first(), false, none, (:), (:))
      }
    }

    let source-block = if type(source) == content and source.func() == math.equation {
      source.block
    } else {
      none
    }
    if block != auto and type(block) != bool {
      panic("math-once calculation-builder: block must be auto or a boolean")
    }
    let block = if block == auto {
      if result-only { false } else if source-block == none { true } else { source-block }
    } else {
      block
    }
    if caption != none {
      if not block {
        panic("math-once calculation-builder: captions require block: true")
      }
      if type(caption) not in (content, str) {
        panic("math-once calculation-builder: caption must be content, a string, or none")
      }
    }
    let encoded-src = _encode-source(source)
    if hidden {
      if caption != none or label != none {
        panic("math-once calculation-builder: hidden cannot be combined with caption or label")
      }
      let err = cbor(_wasm.check_hidden(cbor.encode((text: encoded-src.text, is_math: encoded-src.is_math))))
      if err != none { panic(err) }
    }
    let encoded-size = if size == none { (ok: true, value: none) } else { _encode-size(size) }
    let op = {
      let enc-prec = if digits == default-digits and auto-digits == default-auto-digits {
        default-precision
      } else {
        _encode-precision(digits, auto-digits)
      }
      let enc-unit = if unit == none { none } else { _encode-unit(unit) }
      let enc-size = if encoded-size.ok { encoded-size.value } else { (error: encoded-size.error) }
      let enc-approx = if approx == default-approx-raw { default-approx } else { _encode-approx(approx) }
      let flags = (base-flags
        + (if block { 1 } else { 0 })
        + (if show-result { 2 } else { 0 })
        + (if show-substitution { 4 } else { 0 })
        + (if show-unit { 8 } else { 0 })
        + (if result-only { 16 } else { 0 }))
      let fields = ("eq", encoded-src.text, encoded-src.is_math, enc-prec, enc-unit, enc-size, flags, enc-approx)
      if encoded-init != none and _cas-name-pattern in encoded-src.text {
        fields.push((encoded-init, initial-syms))
      }
      fields
    }
    let meta = (key: key, op: op)
    let equation-body = [#metadata(meta)<math-once-op>#idx-counter.step()#context {
      if query(here()).len() == 0 { return [] }
      let idx = idx-counter.get().first() - 1
      let allow-init = epoch-counter.get().first() == 0
      let batch = if allow-init {
        _run-section-render(key, true, encoded-init, initial-syms)
      } else {
        _run-section-render(key, false, none, (:))
      }
      let res = batch.results.at(idx)
      if type(res) == str {
        _render-math-str(res)
      } else if type(res) == dictionary {
        if "cas" in res {
          batch.cas_bodies.at(str(res.cas))
        } else if res.at("hard", default: false) {
          panic(res.error)
        } else {
          builder-error(res.error)
        }
      }
    }]
    let body = if caption == none { equation-body } else { _captioned-body(equation-body, caption, gap) }
    let output = if supplement == auto {
      math.equation(body, block: block)
    } else {
      math.equation(body, block: block, supplement: supplement)
    }
    if hidden {
      box(width: 0pt, height: 0pt, place(hide[#output]))
    } else if label == none {
      output
    } else {
      [#output #label]
    }
  }
}

#let _emit-op(key, op) = [#metadata((key: key, op: op))<math-once-op>#_idx-counter(key).step()]

/// Clear selected or all stored values while preserving functions and unit configuration.
#let reset-variables(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset-variables: " + key-error) }
  let selected = names.pos().map(value => _state-name(value, "reset-variables"))
  _emit-op(key, (kind: "reset-variables", names: selected))
}

/// Clear selected or all stored function definitions.
#let reset-functions(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset-functions: " + key-error) }
  let selected = names.pos().map(value => _state-name(value, "reset-functions"))
  _emit-op(key, (kind: "reset-functions", names: selected))
}

/// Restore selected or all catalog unit names made available with unload.
#let restore-units(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once restore-units: " + key-error) }
  let selected = names.pos().map(value => _state-name(value, "restore-units"))
  _emit-op(key, (kind: "restore-units", names: selected))
}

/// Remove selected or all rename-unit relationships.
#let reset-unit-aliases(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset-unit-aliases: " + key-error) }
  let selected = names.pos().map(value => _state-name(value, "reset-unit-aliases"))
  _emit-op(key, (kind: "reset-unit-aliases", names: selected))
}

/// Reset all builder state, or explicitly select categories and names.
#let reset(
  key: "math-once-calculation",
  variables: auto,
  functions: auto,
  units: auto,
  aliases: auto,
) = {
  let selections = (variables, functions, units, aliases)
  let categories = ("variables", "functions", "units", "aliases")
  for (category, selection) in categories.zip(selections) {
    if selection != auto and type(selection) != bool and type(selection) != array {
      panic("math-once reset: " + category + " must be auto, a boolean, or an array of names")
    }
  }
  if selections.all(value => value == auto) {
    let key-error = _key-option-error(key)
    if key-error != none { panic("math-once reset: " + key-error) }
    [#metadata(key)<math-once-reset>#_epoch-counter(key).step()#_idx-counter(key).update(0)]
  } else {
    let operations = (reset-variables, reset-functions, restore-units, reset-unit-aliases)
    for (operation, selection) in operations.zip(selections) {
      if selection == true {
        operation(key: key)
      } else if type(selection) == array and selection.len() > 0 {
        operation(..selection, key: key)
      }
    }
  }
}

/// Temporarily make unit names available as calculation-builder variables.
#let unload(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once unload: " + key-error) }
  let selected = names.pos().map(value => _state-name(value, "unload"))
  if selected.len() == 0 {
    panic("math-once unload: pass at least one unit name")
  }
  _emit-op(key, (kind: "unload", names: selected))
}

/// Move a unit name to a new alias until the matching reset.
#let rename-unit(from, to, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once rename-unit: " + key-error) }
  let from = _state-name(from, "rename-unit")
  let to = _state-name(to, "rename-unit")
  let idx-counter = _idx-counter(key)
  let epoch-counter = _epoch-counter(key)
  let op = (kind: "rename-unit", from: from, to: to)
  [#metadata((key: key, op: op))<math-once-op>#idx-counter.step()#context {
    if query(here()).len() == 0 { return [] }
    let idx = idx-counter.get().first() - 1
    let allow-init = epoch-counter.get().first() == 0
    // Like 0.54.0, a rename is checked without any builder's initial values.
    let batch = _run-section-render(key, allow-init, none, (:))
    let res = batch.results.at(idx)
    if type(res) == dictionary and "error" in res {
      align(center, text(fill: red, [math-once: #res.error.]))
    }
  }]
}

/// Add a per-equation caption using an interface similar to `figure`.
#let equation(body, caption: none, gap: 0.65em, supplement: auto) = {
  if type(body) != content or body.func() != math.equation {
    panic("math-once equation: body must be a Typst math equation")
  }
  for error in (_gap-option-error(gap), _supplement-option-error(supplement)) {
    if error != none { panic("math-once equation: " + error) }
  }
  if caption == none and supplement == auto {
    return body
  }
  if caption != none and type(caption) not in (content, str) {
    panic("math-once equation: caption must be content, a string, or none")
  }
  if caption != none and not body.block {
    panic("math-once equation: captions require a block equation")
  }

  _make-equation(
    _captioned-body(body.body, caption, gap),
    body.block,
    supplement,
  )
}

/// Create a list of labelled, captioned equations with page numbers.
#let equation-outline(title: [List of Equations], indent: auto) = {
  if indent != auto and type(indent) not in (length, ratio, relative, function) {
    panic("math-once equation-outline: `indent:` must be auto, a length, or a function, not " + repr(indent))
  }
  show outline.entry: entry => {
    let equation = entry.element
    let caption = _equation-caption(equation)
    if caption == none or not equation.has("label") {
      none
    } else {
      entry.indented(
        ref(equation.label),
        [
          #caption
          #box(width: 1fr, entry.fill)
          #entry.page()
        ],
      )
    }
  }
  outline(
    title: title,
    target: math.equation.where(block: true),
    indent: indent,
  )
}

/// Number block equations only when they have a label, while keeping the
/// original equation elements intact so Typst references continue to work.
#let number-labelled-equations(
  body,
  numbering: "(1)",
  supplement: auto,
  captions: (:),
) = {
  if type(captions) != dictionary {
    panic("math-once number-labelled-equations: captions must be a dictionary")
  }
  if numbering != none and type(numbering) not in (str, function) {
    panic("math-once number-labelled-equations: `numbering:` must be a pattern string such as `(1)`, a function, or none, not " + repr(numbering))
  }
  let supplement-error = _supplement-option-error(supplement)
  if supplement-error != none { panic("math-once number-labelled-equations: " + supplement-error) }
  set math.equation(numbering: numbering, supplement: supplement)
  show math.equation: equation => {
    if equation.block and not equation.has("label") and equation.numbering != none {
      counter(math.equation).update(value => calc.max(0, value - 1))
      math.equation(
        equation.body,
        block: true,
        numbering: none,
        number-align: equation.number-align,
        supplement: equation.supplement,
        alt: equation.alt,
      )
    } else if equation.block and equation.has("label") and str(equation.label) in captions {
      let caption = captions.at(str(equation.label))
      [
        #equation
        #align(center, text(size: 0.9em)[#ref(equation.label): #caption])
      ]
    } else if equation.block and equation.has("label") {
      [
        #_caption-label.update(equation.label)
        #equation
        #_caption-label.update(none)
      ]
    } else {
      equation
    }
  }
  body
}

#let matrix = math.mat

/// Use get(v, x), get(v, 1) or get(M, row, column) in math-once equations.
/// Numeric indices start at 1. Vector labels x, y and z are literal axes.
#let get = math.op("get")

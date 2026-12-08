// Faster calculation and rendering pipeline (0.51.0)
// Reusable calculations with a unit-aware evaluator.

// Convert a dictionary or an array of (name, value) pairs to a dictionary.
// Returns none for anything else.
#let _pairs-to-dict(value) = if type(value) == dictionary {
  value
} else if type(value) == array and value.all(pair => type(pair) == array and pair.len() == 2 and type(pair.first()) == str) {
  value.to-dict()
}

/// Evaluate a trusted numerical expression, prepare a visible equation, and
/// return both the rounded and exact values.
///
/// - `source`: A trusted Typst code expression as a string or raw block.
/// - `digits`: Decimal places used for the visible `value`. Default: `0`.
/// - `scope`: Values made available to the expression. Earlier `evaluate-code`
///   results are automatically unwrapped to their exact value.
/// - `unit`: Optional display label as a string, raw block, math, or content.
/// - `block`: Whether the rendered equation is centered. Default: `false`.
///
/// Returns a dictionary with `display`, `value`, `exact`, `source`, and `unit`.
/// Only pass expressions you trust: this function uses unrestricted `eval`.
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

// The show rule exposes the current equation label to its caption without
// replacing the original, referenceable math.equation element.
#let _caption-label = state("math-once-caption-label", none)

// Keep captions inside the equation element. This lets a postfix label attach
// to the real math.equation instead of to a surrounding layout container. The
// metadata makes the caption available to equation-outline without displaying
// anything extra.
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

// Everything in this dictionary is an implementation detail. Keeping the
// parser in one value leaves only the documented wrappers below as public API.
#let _engine = {

let zero-dim = (0, 0, 0, 0, 0, 0, 0, 0, 0)
let zero-dim-dict = (
  length: 0,
  mass: 0,
  time: 0,
  current: 0,
  temperature: 0,
  amount: 0,
  luminosity: 0,
  information: 0,
  logratio: 0,
)
let dim-length-1 = (1, 0, 0, 0, 0, 0, 0, 0, 0)
let dim-temperature-1 = (0, 0, 0, 0, 1, 0, 0, 0, 0)

let dim(
  length: 0,
  mass: 0,
  time: 0,
  current: 0,
  temperature: 0,
  amount: 0,
  luminosity: 0,
  information: 0,
  logratio: 0,
) = (length, mass, time, current, temperature, amount, luminosity, information, logratio)

let dims-to-dict(d) = if d == zero-dim {
  zero-dim-dict
} else {
  (
    length: d.at(0),
    mass: d.at(1),
    time: d.at(2),
    current: d.at(3),
    temperature: d.at(4),
    amount: d.at(5),
    luminosity: d.at(6),
    information: d.at(7),
    logratio: d.at(8),
  )
}

let dict-to-dims(d) = if type(d) == array {
  d
} else if d == zero-dim-dict {
  zero-dim
} else {
  (
    d.at("length", default: 0),
    d.at("mass", default: 0),
    d.at("time", default: 0),
    d.at("current", default: 0),
    d.at("temperature", default: 0),
    d.at("amount", default: 0),
    d.at("luminosity", default: 0),
    d.at("information", default: 0),
    d.at("logratio", default: 0),
  )
}

let dim-key(d) = (
  str(d.at(0)) + "," + str(d.at(1)) + "," + str(d.at(2)) + ","
  + str(d.at(3)) + "," + str(d.at(4)) + "," + str(d.at(5)) + ","
  + str(d.at(6)) + "," + str(d.at(7)) + "," + str(d.at(8))
)

let units = (
  m:   (scale: 1.0, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  km:  (scale: 1000.0, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  dm:  (scale: 0.1, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  cm:  (scale: 0.01, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  mm:  (scale: 0.001, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  um:  (scale: 0.000001, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  nm:  (scale: 0.000000001, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  pm:  (scale: 0.000000000001, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  s:   (scale: 1.0, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  min: (scale: 60.0, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  h:   (scale: 3600.0, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  t:   (scale: 1000.0, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  g:   (scale: 0.001, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  kg:  (scale: 1.0, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  L:   (scale: 0.001, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  mL:  (scale: 0.000001, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  Hz:  (scale: 1.0, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  N:   (scale: 1.0, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  Nm:  (scale: 1.0, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  Ncm: (scale: 0.01, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  Nmm: (scale: 0.001, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  Pa:  (scale: 1.0, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  J:   (scale: 1.0, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  W:   (scale: 1.0, dims: (2, 1, -3, 0, 0, 0, 0, 0, 0)),
  A:   (scale: 1.0, dims: (0, 0, 0, 1, 0, 0, 0, 0, 0)),
  K:   (scale: 1.0, dims: (0, 0, 0, 0, 1, 0, 0, 0, 0)),
  mol: (scale: 1.0, dims: (0, 0, 0, 0, 0, 1, 0, 0, 0)),
  cd:  (scale: 1.0, dims: (0, 0, 0, 0, 0, 0, 1, 0, 0)),
  rad: (scale: 1.0, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  sr:  (scale: 1.0, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  deg: (scale: calc.pi / 180, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  C:   (scale: 1.0, dims: (0, 0, 1, 1, 0, 0, 0, 0, 0)),
  V:   (scale: 1.0, dims: (2, 1, -3, -1, 0, 0, 0, 0, 0)),
  F:   (scale: 1.0, dims: (-2, -1, 4, 2, 0, 0, 0, 0, 0)),
  ohm: (scale: 1.0, dims: (2, 1, -3, -2, 0, 0, 0, 0, 0)),
  S:   (scale: 1.0, dims: (-2, -1, 3, 2, 0, 0, 0, 0, 0)),
  Wb:  (scale: 1.0, dims: (2, 1, -2, -1, 0, 0, 0, 0, 0)),
  T:   (scale: 1.0, dims: (0, 1, -2, -1, 0, 0, 0, 0, 0)),
  H:   (scale: 1.0, dims: (2, 1, -2, -2, 0, 0, 0, 0, 0)),
  lm:  (scale: 1.0, dims: (0, 0, 0, 0, 0, 0, 1, 0, 0)),
  lx:  (scale: 1.0, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  Bq:  (scale: 1.0, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  Gy:  (scale: 1.0, dims: (2, 0, -2, 0, 0, 0, 0, 0, 0)),
  Sv:  (scale: 1.0, dims: (2, 0, -2, 0, 0, 0, 0, 0, 0)),
  kat: (scale: 1.0, dims: (0, 0, -1, 0, 0, 1, 0, 0, 0)),
  Wh:  (scale: 3600.0, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  bar: (scale: 100000.0, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  atm: (scale: 101325.0, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  eV:  (scale: 1.602176634e-19, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  cal: (scale: 4.184, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  day: (scale: 86400.0, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  week: (scale: 604800.0, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  ton: (scale: 1000.0, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  inch: (scale: 0.0254, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  ft: (scale: 0.3048, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  yd: (scale: 0.9144, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  mi: (scale: 1609.344, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  kn: (scale: 1852.0 / 3600, dims: (1, 0, -1, 0, 0, 0, 0, 0, 0)),
  mph: (scale: 1609.344 / 3600, dims: (1, 0, -1, 0, 0, 0, 0, 0, 0)),
)

// Symbol and spelling aliases that cannot all be written as dictionary keys.
units.insert("Ω", units.ohm)
units.insert("°", units.deg)
units.insert("degree", units.deg)
units.insert("degrees", units.deg)
units.insert("meter", units.m)
units.insert("metre", units.m)
units.insert("µm", units.um)
units.insert("μm", units.um)
units.insert("l", units.L)
units.insert("sec", units.s)
units.insert("hr", units.h)

// Generated from Qalculate 5.10's built-in unit catalog; see
// tools/audit-qalc-units.py. Runtime use remains dependency-free.
let qalc-unit-definitions = (
  (names: ("AstronomicalUnit", "au"), scale: 149597870700, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("AtomicMassUnit", "u", "AMU"), scale: 1.66053907e-27, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("BohrUnit",), scale: 5.2917721e-11, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("BoltzmannUnit", "k_Bunit"), scale: 1.380649e-23, dims: (2, 1, -2, 0, -1, 0, 0, 0, 0)),
  (names: ("Btu",), scale: 1055.05585262, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("Calorie",), scale: 4184, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("DryPint", "dry_pt"), scale: 0.0005506104713575, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("DryQuart", "dry_qt"), scale: 0.001101220942715, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ElectronUnit", "m_eunit"), scale: 9.1093837139e-31, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("FluidDrachm", "fl_dr"), scale: 3.696691195313e-06, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("FluidOunce", "fl_oz"), scale: 2.95735295625e-05, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("FootCandle", "fc"), scale: 10.763910417, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("FootLambert",), scale: 3.4262591, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("GregorianYear", "a_g"), scale: 31556952, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialBushel", "bu_UK"), scale: 0.03636872, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialFluidDrachm", "fl_dr_UK"), scale: 3.5516328125e-06, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialFluidOunce", "fl_oz_UK"), scale: 2.84130625e-05, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialFluidScruple",), scale: 1.183877604167e-06, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialGallon", "gal_UK"), scale: 0.00454609, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialGill", "gi_UK"), scale: 0.0001420653125, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialMinim",), scale: 5.9193880208e-08, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialPint", "pt_UK"), scale: 0.00056826125, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ImperialQuart", "qt_UK"), scale: 0.0011365225, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("JohnsonPica",), scale: 0.0042164, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LightHour",), scale: 1079252848800, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LightMinute",), scale: 17987547480, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LightSecond",), scale: 299792458, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LiquidPint", "liq_pt"), scale: 0.000473176473, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LiquidQuart", "liq_qt"), scale: 0.000946352946, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LongHundredweight", "l_cwt"), scale: 50.80234544, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("LongTon", "l_ton"), scale: 1016.0469088, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("NauticalMile", "nmi"), scale: 1852, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("NewDidot",), scale: 0.000375, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("OctalDigit",), scale: 3, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("OunceForce", "ozf"), scale: 0.278013850954, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("PS", "pferdestärke"), scale: 735.49875, dims: (2, 1, -3, 0, 0, 0, 0, 0, 0)),
  (names: ("PiedDuRoi",), scale: 0.324839384971, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("PlanckCharge", "q_P"), scale: 1.87554604e-18, dims: (0, 0, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("PlanckLength", "l_P"), scale: 1.616255e-35, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("PlanckMass", "m_P"), scale: 2.176e-08, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("PlanckTemperature", "T_P"), scale: 1.416784e32, dims: (0, 0, 0, 0, 1, 0, 0, 0, 0)),
  (names: ("PlanckTime", "t_P"), scale: 5.391247e-44, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("PlanckUnit", "ℏ_unit"), scale: 1.054571817e-34, dims: (2, 1, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("PoundForce", "lbf"), scale: 4.448221615, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("RackUnit", "U", "RU"), scale: 0.04445, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("RadRadioactivity",), scale: 0.01, dims: (2, 0, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("RydbergUnit", "Ry"), scale: 2.179872361e-18, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("ShortTon", "s_ton"), scale: 907.18474, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("SolarLuminosity", "L_☉"), scale: 3.828e26, dims: (2, 1, -3, 0, 0, 0, 0, 0, 0)),
  (names: ("SolarMass", "M_☉"), scale: 1.98847e30, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("SolarRadius", "R_☉"), scale: 695700000, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("TexPoint", "pt_TeX"), scale: 0.000351459803515, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("TexScaledPoint", "sp_TeX"), scale: 5.362851006e-09, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ThermISO", "thm_ISO"), scale: 105506000, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("ThermUS", "thm_US"), scale: 105480400, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("TonRefrigaration", "TOR"), scale: 3516.852842067, dims: (2, 1, -3, 0, 0, 0, 0, 0, 0)),
  (names: ("TropicalYear", "a_t"), scale: 31556925.216, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("TroyOunce", "oz_t"), scale: 0.0311034768, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("TroyPound", "lb_t"), scale: 0.3732417216, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("US_foot", "ft_US"), scale: 0.304800609601, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("US_inch", "in_US"), scale: 0.0254000508, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("US_mile", "mi_US"), scale: 1609.347219, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("US_point", "pt_US"), scale: 0.000351366666667, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("US_rod", "rd_US"), scale: 5.029210058, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("abampere", "abA", "Bi", "biot"), scale: 10, dims: (0, 0, 0, 1, 0, 0, 0, 0, 0)),
  (names: ("abcoulomb", "abC", "aC"), scale: 10, dims: (0, 0, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("abhenry", "abH"), scale: 1e-09, dims: (2, 1, -2, -2, 0, 0, 0, 0, 0)),
  (names: ("abohm", "abΩ"), scale: 1e-09, dims: (2, 1, -3, -2, 0, 0, 0, 0, 0)),
  (names: ("abvolt", "abV"), scale: 1e-08, dims: (2, 1, -3, -1, 0, 0, 0, 0, 0)),
  (names: ("acre",), scale: 4046.8564224, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("agate",), scale: 0.001940277778, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ampere", "A", "amp"), scale: 1, dims: (0, 0, 0, 1, 0, 0, 0, 0, 0)),
  (names: ("angstrom", "Å", "ångström"), scale: 1e-10, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("arcminute", "arcmin"), scale: 0.000290888208666, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("arcsecond", "arcsec"), scale: 4.848136811e-06, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("are", "a"), scale: 100, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("atmosphere", "atm"), scale: 101325, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("bar",), scale: 100000, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("barn", "b"), scale: 1e-28, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("barrel", "bbl"), scale: 0.158987295, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("barye", "Ba"), scale: 0.1, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("becquerel", "Bq"), scale: 1, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("bel",), scale: 1.151292546, dims: (0, 0, 0, 0, 0, 0, 0, 0, 1)),
  (names: ("bit", "shannon", "Sh", "BinaryDigit"), scale: 1, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("bushel", "bu"), scale: 0.03523907, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("byte", "B", "octet", "o"), scale: 8, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("c_unit",), scale: 299792458, dims: (1, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("cal_IT",), scale: 4.1868, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("cal_fifteen",), scale: 4.2, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("cal_mean",), scale: 4.19002, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("calorie", "cal"), scale: 4.184, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("candela", "cd"), scale: 1, dims: (0, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("carat",), scale: 0.0002, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("celsius", "oC", "°C", "℃", "centigrade"), scale: 1, dims: (0, 0, 0, 0, 1, 0, 0, 0, 0), offset: 273.15),
  (names: ("cfm",), scale: 0.0004719474432, dims: (3, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("cfs",), scale: 0.028316847, dims: (3, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("chain", "ch"), scale: 20.1168, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("cicero",), scale: 0.004511658125, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("cmil",), scale: 5.06707479097e-10, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("coulomb", "C"), scale: 1, dims: (0, 0, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("cup",), scale: 0.0002365882365, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("curie", "Ci"), scale: 37000000000, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("dalton", "Da"), scale: 1.66053907e-27, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("daraf",), scale: 1, dims: (2, 1, -4, -2, 0, 0, 0, 0, 0)),
  (names: ("darcy",), scale: 9.86923267e-13, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("day", "d"), scale: 86400, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("debye", "D"), scale: 3.33564095198152e-30, dims: (1, 0, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("decare", "da"), scale: 1000, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("decibel", "dB"), scale: 0.115129255, dims: (0, 0, 0, 0, 0, 0, 0, 0, 1)),
  (names: ("declet",), scale: 10, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("degree", "degrees", "deg", "°"), scale: 0.01745329252, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("dessertspoon",), scale: 1e-05, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("didot", "dd"), scale: 0.000375971510383, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("dram", "dr"), scale: 0.001771845195, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("dyne", "dyn"), scale: 1e-05, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("e_unit", "q_A"), scale: 1.602176634e-19, dims: (0, 0, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("einstein",), scale: 1, dims: (0, 0, 0, 0, 0, 1, 0, 0, 0)),
  (names: ("electronvolt", "eV"), scale: 1.602176634e-19, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("erg",), scale: 1e-07, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("fahrenheit", "oF", "°F", "℉"), scale: 0.555555555555556, dims: (0, 0, 0, 0, 1, 0, 0, 0, 0), offset: 255.372222222222),
  (names: ("farad", "F"), scale: 1, dims: (-2, -1, 4, 2, 0, 0, 0, 0, 0)),
  (names: ("fathom",), scale: 1.8288, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("foe",), scale: 1e44, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("foot", "ft"), scale: 0.3048, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("fortnight",), scale: 1209600, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("furlong", "fur"), scale: 201.168, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("galileo", "Gal"), scale: 0.01, dims: (1, 0, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("gallon", "gal"), scale: 0.003785411784, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("gauss",), scale: 0.0001, dims: (0, 1, -2, -1, 0, 0, 0, 0, 0)),
  (names: ("gee",), scale: 9.80665, dims: (1, 0, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("gill", "gi"), scale: 0.00011829411825, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("gph",), scale: 1.051503273e-06, dims: (3, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("gpm",), scale: 6.30901964e-05, dims: (3, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("gradian", "gra", "gon"), scale: 0.015707963268, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("grain", "gr"), scale: 6.479891e-05, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("gram", "g"), scale: 0.001, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("gramTNT", "gTNT"), scale: 4184, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("gray", "Gy"), scale: 1, dims: (2, 0, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("hand",), scale: 0.1016, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("hartley", "Hart", "dit", "DecimalDigit"), scale: 3.32192809488736, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("hartree", "Ha", "E_h"), scale: 4.359744722e-18, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("hectare", "ha"), scale: 10000, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("henry", "H"), scale: 1, dims: (2, 1, -2, -2, 0, 0, 0, 0, 0)),
  (names: ("hertz", "Hz"), scale: 1, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("horsepower", "hp"), scale: 745.699987158, dims: (2, 1, -3, 0, 0, 0, 0, 0, 0)),
  (names: ("hour", "h", "hr", "hrs"), scale: 3600, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("hundredweight", "cwt", "cental", "centals"), scale: 45.359237, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("inHg",), scale: 3386.388158, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("inWC", "iwg", "inH₂O"), scale: 249.08891, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("inch", "in"), scale: 0.0254, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("joule", "J"), scale: 1, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("katal", "kat"), scale: 1, dims: (0, 0, -1, 0, 0, 1, 0, 0, 0)),
  (names: ("kayser",), scale: 100, dims: (-1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("kcmil", "MCM"), scale: 5.06707479e-07, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("kelvin", "K"), scale: 1, dims: (0, 0, 0, 0, 1, 0, 0, 0, 0)),
  (names: ("knot",), scale: 0.514444444444, dims: (1, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("ksi",), scale: 6894757.293, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("l_N", "ƛ_unit"), scale: 3.8615927e-13, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("lambert",), scale: 3183.098862, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("lightyear", "ly"), scale: 9.4607304725808e15, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("ligne",), scale: 0.002255829062, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("link", "li"), scale: 0.201168, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("liter", "L", "l", "litre"), scale: 0.001, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("lumen", "lm"), scale: 1, dims: (0, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("lux", "lx"), scale: 1, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("mWC", "mwg", "mH₂O"), scale: 9806.65, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("maxwell", "Mx"), scale: 1e-08, dims: (2, 1, -2, -1, 0, 0, 0, 0, 0)),
  (names: ("meter", "m", "metre"), scale: 1, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("micron",), scale: 1e-06, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("mile", "mi"), scale: 1609.344, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("minim",), scale: 6.1611519922e-08, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("minute", "min"), scale: 60, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("mmHg",), scale: 133.322368421, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("molar",), scale: 1000, dims: (-3, 0, 0, 0, 0, 1, 0, 0, 0)),
  (names: ("mole", "mol"), scale: 1, dims: (0, 0, 0, 0, 0, 1, 0, 0, 0)),
  (names: ("month",), scale: 2629800, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("mpg",), scale: 425143.707430272, dims: (-2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("mph",), scale: 0.44704, dims: (1, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("nat",), scale: 1.44269504088896, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("neper", "Np"), scale: 1, dims: (0, 0, 0, 0, 0, 0, 0, 0, 1)),
  (names: ("newton", "N"), scale: 1, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("nibble", "nybble", "semioctet", "HexDigit", "HexadecimalDigit"), scale: 4, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("nonet",), scale: 9, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("oersted", "Oe"), scale: 79.577471546, dims: (-1, 0, 0, 1, 0, 0, 0, 0, 0)),
  (names: ("ohm", "Ω"), scale: 1, dims: (2, 1, -3, -2, 0, 0, 0, 0, 0)),
  (names: ("ounce", "oz"), scale: 0.028349523125, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("parsec", "pc"), scale: 3.08567758149137e16, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("pascal", "Pa"), scale: 1, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("peck", "pk"), scale: 0.00880976754172, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("pennyweight", "pwt"), scale: 0.00155517384, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("pfund",), scale: 0.5, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("phot", "ph"), scale: 10000, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("pica",), scale: 0.004233333333, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("point", "pt", "pts", "bp_tex"), scale: 0.000352777777778, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("poise", "P"), scale: 0.1, dims: (-1, 1, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("pond", "gf"), scale: 0.00980665, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("pouce",), scale: 0.027069948748, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("pound", "lb"), scale: 0.45359237, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("poundal", "pdl"), scale: 0.138254954376, dims: (1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("psi",), scale: 6894.757293, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("radian", "rad"), scale: 1, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("rankine", "oR", "oRa", "°R", "°Ra"), scale: 0.555555555556, dims: (0, 0, 0, 0, 1, 0, 0, 0, 0)),
  (names: ("rem",), scale: 0.01, dims: (2, 0, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("rod", "rd"), scale: 5.0292, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("roentgen", "R", "röntgen"), scale: 0.000258, dims: (0, -1, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("rood",), scale: 1011.7141056, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("rpm",), scale: 0.10471975512, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("rutherford", "Rd"), scale: 1000000, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("second", "s"), scale: 1, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("section",), scale: 2589998.47, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("siemens", "S"), scale: 1, dims: (-2, -1, 3, 2, 0, 0, 0, 0, 0)),
  (names: ("sievert", "Sv"), scale: 1, dims: (2, 0, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("slug",), scale: 14.593902937, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("statcoulomb", "statC", "franklin", "Fr", "esu"), scale: 3.33564095198e-10, dims: (0, 0, 1, 1, 0, 0, 0, 0, 0)),
  (names: ("statohm", "statΩ"), scale: 898755179000, dims: (2, 1, -3, -2, 0, 0, 0, 0, 0)),
  (names: ("statvolt", "statV"), scale: 299.792458, dims: (2, 1, -3, -1, 0, 0, 0, 0, 0)),
  (names: ("steradian", "sr"), scale: 1, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("stilb", "sb"), scale: 10000, dims: (-2, 0, 0, 0, 0, 0, 1, 0, 0)),
  (names: ("stokes", "St"), scale: 0.0001, dims: (2, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("stone",), scale: 6.35029318, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("sverdrup",), scale: 1000000, dims: (3, 0, -1, 0, 0, 0, 0, 0, 0)),
  (names: ("tablespoon",), scale: 1.5e-05, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("teaspoon",), scale: 5e-06, dims: (3, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("tesla", "T"), scale: 1, dims: (0, 1, -2, -1, 0, 0, 0, 0, 0)),
  (names: ("therm", "thm"), scale: 105505585.262, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("thermie", "th"), scale: 4186800, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("thou", "mil"), scale: 2.54e-05, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("toise",), scale: 1.94903631, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("tonTNT", "tTNT"), scale: 4184000000, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("tonne", "ton"), scale: 1000, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("torr", "Torr"), scale: 133.322368421, dims: (-1, 1, -2, 0, 0, 0, 0, 0, 0)),
  (names: ("township",), scale: 93239944.932, dims: (2, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("tribble",), scale: 12, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("trit", "TrinaryDigit", "TernaryDigit"), scale: 1.58496250072116, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("turn", "tr", "pla", "rev", "revolution", "cyc", "cycle"), scale: 6.283185307, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("twip",), scale: 1.7638888889e-05, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("volt", "V"), scale: 1, dims: (2, 1, -3, -1, 0, 0, 0, 0, 0)),
  (names: ("watt", "W"), scale: 1, dims: (2, 1, -3, 0, 0, 0, 0, 0, 0)),
  (names: ("weber", "Wb"), scale: 1, dims: (2, 1, -2, -1, 0, 0, 0, 0, 0)),
  (names: ("week",), scale: 604800, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("word",), scale: 16, dims: (0, 0, 0, 0, 0, 0, 0, 1, 0)),
  (names: ("yard", "yd"), scale: 0.9144, dims: (1, 0, 0, 0, 0, 0, 0, 0, 0)),
  (names: ("year", "a_j", "yr", "annus"), scale: 31557600, dims: (0, 0, 1, 0, 0, 0, 0, 0, 0)),
  (names: ("zentner",), scale: 50, dims: (0, 1, 0, 0, 0, 0, 0, 0, 0)),
)

for definition in qalc-unit-definitions {
  let item = (scale: definition.scale, dims: definition.dims,
    offset: definition.at("offset", default: 0.0))
  for name in definition.names { units.insert(name, item) }
}

// Project-specific compatibility aliases and named composites.
units.insert("t", units.tonne)
units.insert("kn", units.knot)
units.insert("Nm", (scale: 1.0, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)))
units.insert("Ncm", (scale: 0.01, dims: units.Nm.dims))
units.insert("Nmm", (scale: 0.001, dims: units.Nm.dims))
units.insert("Wh", (scale: 3600.0, dims: (2, 1, -2, 0, 0, 0, 0, 0, 0)))
for name in ("degree", "degrees", "deg", "°") {
  units.insert(name, (scale: calc.pi / 180, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)))
}
for name in ("arcminute", "arcmin") {
  units.insert(name, (scale: calc.pi / 10800, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)))
}
for name in ("arcsecond", "arcsec") {
  units.insert(name, (scale: calc.pi / 648000, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)))
}
for name in ("gradian", "gra", "gon") {
  units.insert(name, (scale: calc.pi / 200, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)))
}
for name in ("turn", "tr", "pla", "rev", "revolution", "cyc", "cycle") {
  units.insert(name, (scale: 2 * calc.pi, dims: (0, 0, 0, 0, 0, 0, 0, 0, 0)))
}
units.insert("rpm", (scale: 2 * calc.pi / 60, dims: (0, 0, -1, 0, 0, 0, 0, 0, 0)))
// Not representable as linear or affine units: dBW, dBm


let si-prefix-factors = (
  "Q": 1e30, "R": 1e27,
  "Y": 1e24, "Z": 1e21, "E": 1e18, "P": 1e15,
  "T": 1e12, "G": 1e9, "M": 1e6, "k": 1e3, "h": 1e2,
  "d": 1e-1, "c": 1e-2, "m": 1e-3,
  "µ": 1e-6, "μ": 1e-6, "u": 1e-6,
  "n": 1e-9, "p": 1e-12, "f": 1e-15, "a": 1e-18,
  "z": 1e-21, "y": 1e-24,
  "r": 1e-27, "q": 1e-30,
)

let binary-prefix-factors = (
  "Qi": calc.pow(1024.0, 10), "Ri": calc.pow(1024.0, 9),
  "Yi": calc.pow(1024.0, 8), "Zi": calc.pow(1024.0, 7),
  "Ei": calc.pow(1024.0, 6), "Pi": calc.pow(1024.0, 5),
  "Ti": calc.pow(1024.0, 4), "Gi": calc.pow(1024.0, 3),
  "Mi": calc.pow(1024.0, 2), "Ki": 1024.0,
)

let prefixable-units = {
  let map = (:)
  for base in (
    "m", "g", "s", "A", "K", "mol", "cd", "rad", "sr", "Hz", "N", "Nm",
    "Pa", "J", "W", "C", "V", "F", "ohm", "S", "Wb", "T", "H",
    "lm", "lx", "Bq", "Gy", "Sv", "kat", "L", "l", "Wh", "eV", "Ω",
    "bit", "B", "byte", "bar", "cal", "Da", "barn", "Ci",
  ) {
    let unit = units.at(base)
    if unit.at("offset", default: 0.0) == 0.0 {
      map.insert(base, unit)
    }
  }
  map
}

let binary-prefixable-units = (
  bit: units.bit,
  B: units.B,
  byte: units.byte,
  o: units.o,
  octet: units.octet,
)

// Resolve catalog units in O(1), computing prefixed units on demand so
// importing math-once does not build a 1,100-entry prefix table upfront.
let resolve-unit(name) = {
  let direct = units.at(name, default: none)
  if direct != none { return direct }
  if name.len() < 2 or "_" in name { return none }
  if name.starts-with("da") {
    let unit = prefixable-units.at(name.slice(2), default: none)
    if unit != none { return (scale: 1e1 * unit.scale, dims: unit.dims, offset: 0.0) }
  }
  let head = name.first()
  let rest = name.slice(head.len())
  if rest.len() >= 2 and rest.starts-with("i") {
    let factor = binary-prefix-factors.at(head + "i", default: none)
    if factor != none {
      let unit = binary-prefixable-units.at(rest.slice(1), default: none)
      if unit != none { return (scale: factor * unit.scale, dims: unit.dims, offset: 0.0) }
    }
  }
  let factor = si-prefix-factors.at(head, default: none)
  if factor != none {
    let unit = prefixable-units.at(rest, default: none)
    if unit != none { return (scale: factor * unit.scale, dims: unit.dims, offset: 0.0) }
  }
  none
}

let resolve-unit-with-aliases(name, aliases: (:)) = {
  if name in aliases { resolve-unit(aliases.at(name)) } else { resolve-unit(name) }
}

let quantity(si-value, dims: zero-dim, preferred: none, affine: none, affine-kind: none, opaque: (:)) = (
  si-value: si-value,
  dims: dims,
  preferred: preferred,
  affine: affine,
  affine-kind: affine-kind,
  opaque: opaque,
)

let calculation-failure(message) = (error: message)
let is-calculation-failure(value) = type(value) == dictionary and "error" in value
let calculation-fail(message, soft: false) = if soft {
  calculation-failure(message)
} else {
  panic("math-once calculate: " + message)
}

// Floats overflow to infinity (and then to NaN) instead of failing, and Typst's
// own comparisons and rounding stop compilation on those values.
let is-finite-number(value) = not (float.is-nan(float(value)) or float.is-infinite(float(value)))
let overflow-message = "the result is too large to calculate"

let dims-add(a, b, factor: 1) = if b == zero-dim {
  a
} else if a == zero-dim and factor == 1 {
  b
} else if factor == 1 {
  (
    a.at(0) + b.at(0),
    a.at(1) + b.at(1),
    a.at(2) + b.at(2),
    a.at(3) + b.at(3),
    a.at(4) + b.at(4),
    a.at(5) + b.at(5),
    a.at(6) + b.at(6),
    a.at(7) + b.at(7),
    a.at(8) + b.at(8),
  )
} else {
  (
    a.at(0) + factor * b.at(0),
    a.at(1) + factor * b.at(1),
    a.at(2) + factor * b.at(2),
    a.at(3) + factor * b.at(3),
    a.at(4) + factor * b.at(4),
    a.at(5) + factor * b.at(5),
    a.at(6) + factor * b.at(6),
    a.at(7) + factor * b.at(7),
    a.at(8) + factor * b.at(8),
  )
}

let dims-scale(a, factor) = if a == zero-dim or factor == 0 {
  zero-dim
} else if factor == 1 {
  a
} else {
  (
    a.at(0) * factor,
    a.at(1) * factor,
    a.at(2) * factor,
    a.at(3) * factor,
    a.at(4) * factor,
    a.at(5) * factor,
    a.at(6) * factor,
    a.at(7) * factor,
    a.at(8) * factor,
  )
}

let opaque-add(a, b, factor: 1) = if b.len() == 0 {
  a
} else {
  let result = a
  for (name, value) in b {
    let exponent = result.at(name, default: 0) + factor * value
    if exponent == 0 { result.remove(name) } else { result.insert(name, exponent) }
  }
  result
}

let opaque-scale(a, factor) = if a.len() == 0 {
  a
} else {
  let result = (:)
  for (name, value) in a {
    let exponent = value * factor
    if exponent != 0 { result.insert(name, exponent) }
  }
  result
}

let is-dimensionless(q) = q.dims == zero-dim and q.opaque.len() == 0

let dimensions-name-map = {
  let map = (:)
  for (d, name) in (
    ((1, 0, 0, 0, 0, 0, 0, 0, 0), "length"),
    ((0, 1, 0, 0, 0, 0, 0, 0, 0), "mass"),
    ((0, 0, 1, 0, 0, 0, 0, 0, 0), "time"),
    ((1, 0, -1, 0, 0, 0, 0, 0, 0), "speed"),
    ((1, 0, -2, 0, 0, 0, 0, 0, 0), "acceleration"),
    ((2, 0, 0, 0, 0, 0, 0, 0, 0), "area"),
    ((3, 0, 0, 0, 0, 0, 0, 0, 0), "volume"),
    ((-1, 0, 0, 0, 0, 0, 0, 0, 0), "inverse length"),
    ((0, 0, -1, 0, 0, 0, 0, 0, 0), "inverse time"),
    ((1, 1, -2, 0, 0, 0, 0, 0, 0), "force"),
    ((-1, 1, -2, 0, 0, 0, 0, 0, 0), "pressure"),
    ((2, 1, -2, 0, 0, 0, 0, 0, 0), "energy"),
    ((2, 1, -3, 0, 0, 0, 0, 0, 0), "power"),
    ((0, 0, 0, 0, 0, 0, 0, 1, 0), "information"),
    ((0, 0, 0, 0, 0, 0, 0, 0, 1), "logarithmic ratio"),
  ) { map.insert(dim-key(d), name) }
  map
}

let dimensions-name(dims) = dimensions-name-map.at(dim-key(dims), default: "incompatible dimensions")

let canonical-unit-map = {
  let map = (:)
  for (d, symbol) in (
    ((1, 0, 0, 0, 0, 0, 0, 0, 0), "m"),
    ((0, 1, 0, 0, 0, 0, 0, 0, 0), "kg"),
    ((0, 0, 1, 0, 0, 0, 0, 0, 0), "s"),
    ((1, 0, -1, 0, 0, 0, 0, 0, 0), "m/s"),
    ((1, 0, -2, 0, 0, 0, 0, 0, 0), "m/s^2"),
    ((2, 0, 0, 0, 0, 0, 0, 0, 0), "m^2"),
    ((3, 0, 0, 0, 0, 0, 0, 0, 0), "m^3"),
    ((1, 1, -2, 0, 0, 0, 0, 0, 0), "N"),
    ((-1, 1, -2, 0, 0, 0, 0, 0, 0), "Pa"),
    ((2, 1, -2, 0, 0, 0, 0, 0, 0), "J"),
    ((-2, -1, 2, 0, 0, 0, 0, 0, 0), "1/J"),
    ((2, 1, -3, 0, 0, 0, 0, 0, 0), "W"),
    ((0, 0, 1, 1, 0, 0, 0, 0, 0), "C"),
    ((2, 1, -3, -1, 0, 0, 0, 0, 0), "V"),
    ((-2, -1, 4, 2, 0, 0, 0, 0, 0), "F"),
    ((2, 1, -3, -2, 0, 0, 0, 0, 0), "Ω"),
    ((-2, -1, 3, 2, 0, 0, 0, 0, 0), "S"),
    ((2, 1, -2, -1, 0, 0, 0, 0, 0), "Wb"),
    ((0, 1, -2, -1, 0, 0, 0, 0, 0), "T"),
    ((2, 1, -2, -2, 0, 0, 0, 0, 0), "H"),
    ((-2, 0, 0, 0, 0, 0, 1, 0, 0), "lx"),
    ((0, 0, -1, 0, 0, 1, 0, 0, 0), "kat"),
    ((0, 0, 0, 1, 0, 0, 0, 0, 0), "A"),
    ((0, 0, 0, 0, 1, 0, 0, 0, 0), "K"),
    ((0, 0, 0, 0, 0, 1, 0, 0, 0), "mol"),
    ((0, 0, 0, 0, 0, 0, 1, 0, 0), "cd"),
    ((0, 0, 0, 0, 0, 0, 0, 1, 0), "bit"),
    ((0, 0, 0, 0, 0, 0, 0, 0, 1), "Np"),
  ) { map.insert(dim-key(d), symbol) }
  map
}

let canonical-dim-symbols = ("m", "kg", "s", "A", "K", "mol", "cd", "bit", "Np")

let canonical-unit(dims) = {
  let known = canonical-unit-map.at(dim-key(dims), default: none)
  if known != none { return known }

  let numerator = ()
  let denominator = ()
  for (index, exponent) in dims.enumerate() {
    if exponent != 0 {
      let symbol = canonical-dim-symbols.at(index)
      let magnitude = calc.abs(exponent)
      let part = symbol + if magnitude == 1 { "" } else { "^" + str(magnitude) }
      if exponent > 0 { numerator.push(part) } else { denominator.push(part) }
    }
  }
  if numerator.len() == 0 { numerator.push("1") }
  numerator.join(" ") + if denominator.len() == 0 { "" } else { "/" + denominator.join(" ") }
}

let ambiguous-unit-map = {
  let map = (:)
  for (d, choices) in (
    ((0, 0, -1, 0, 0, 0, 0, 0, 0), ("Hz", "Bq", "1/s")),
    ((2, 0, -2, 0, 0, 0, 0, 0, 0), ("Gy", "Sv", "m^2/s^2")),
    ((2, 1, -2, 0, 0, 0, 0, 0, 0), ("J", "Nm", "kg*m^2/s^2")),
    ((0, 0, 0, 0, 0, 0, 1, 0, 0), ("cd", "lm")),
  ) { map.insert(dim-key(d), choices) }
  map
}

let ambiguous-unit(dims) = ambiguous-unit-map.at(dim-key(dims), default: none)

let ambiguous-unit-message(ambiguity) = {
  let choices = ambiguity.map(choice => "`$" + choice + "$`")
  let suggestion = if choices.len() == 2 {
    choices.join(" or ")
  } else {
    choices.slice(0, -1).join(", ") + ", or " + choices.last()
  }
  "ambiguous unit; specify `unit:` as " + suggestion
}

let unit-kind-name(q) = {
  let physical = dimensions-name(q.dims)
  let physical = if physical == "incompatible dimensions" {
    "dimensions `" + canonical-unit(q.dims) + "`"
  } else {
    physical + " (`" + canonical-unit(q.dims) + "`)"
  }
  if q.opaque.len() > 0 and q.dims != zero-dim {
    "custom unit `" + q.opaque.keys().join(" ") + "` with " + physical
  } else if q.opaque.len() > 0 {
    "custom unit `" + q.opaque.keys().join(" ") + "`"
  } else {
    physical
  }
}

let canonical-opaque-unit(opaque, dims: zero-dim) = {
  let numerator = ()
  let denominator = ()
  for (name, exponent) in opaque {
    let magnitude = calc.abs(exponent)
    let part = name + if magnitude == 1 { "" } else { "^" + str(magnitude) }
    if exponent > 0 { numerator.push(part) } else { denominator.push(part) }
  }
  if dims != zero-dim {
    let physical = canonical-unit(dims).split("/")
    if physical.first() != "1" { numerator += physical.first().split(" ") }
    if physical.len() > 1 { denominator += physical.at(1).split(" ") }
  }
  if numerator.len() == 0 { numerator.push("1") }
  numerator.join(" ") + if denominator.len() == 0 { "" } else { "/" + denominator.join(" ") }
}

let engineering-length-units = (
  ("Ym", 1e24), ("Zm", 1e21), ("Em", 1e18), ("Pm", 1e15),
  ("Tm", 1e12), ("Gm", 1e9), ("Mm", 1e6), ("km", 1e3),
  ("hm", 1e2), ("dam", 1e1), ("m", 1.0), ("dm", 1e-1),
  ("cm", 1e-2), ("mm", 1e-3), ("µm", 1e-6), ("nm", 1e-9),
  ("pm", 1e-12), ("fm", 1e-15), ("am", 1e-18), ("zm", 1e-21),
  ("ym", 1e-24),
)

let si-length-spellings = (
  Ym: true, Zm: true, Em: true, Pm: true, Tm: true, Gm: true, Mm: true,
  km: true, hm: true, dam: true, m: true, dm: true, cm: true, mm: true,
  "µm": true, "μm": true, um: true, nm: true, pm: true, fm: true, am: true,
  zm: true, ym: true,
)

let auto-length-unit(si-value, current-unit) = {
  if si-value == 0 { return current-unit }
  let magnitude = calc.abs(si-value)
  // Automatically improve microscopic SI lengths without rewriting ordinary
  // metre-scale results that existing documents deliberately express in m.
  if magnitude >= 1 or current-unit not in si-length-spellings { return current-unit }
  for (unit, scale) in engineering-length-units {
    if magnitude >= scale and magnitude < scale * 1000 {
      return unit
    }
  }
  current-unit
}

let power-of-ten-exponent(value) = {
  for exponent in range(-30, 31) {
    let candidate = calc.pow(10.0, exponent)
    if calc.abs(candidate - value) <= calc.max(candidate, value) * 1e-12 {
      return exponent
    }
  }
  none
}

let scientific-size-expression(size, notation: none) = {
  if notation != none { return notation }
  let exponent = power-of-ten-exponent(size)
  if exponent == none { return none }
  let exponent-text = if exponent < 0 { "-" + str(-exponent) } else { str(exponent) }
  "10^(" + exponent-text + ")"
}

let sized-output-unit(dims, size, opaque: (:), notation: none) = {
  if opaque.len() == 0 and dims == dim-length-1 {
    for (unit, scale) in engineering-length-units {
      if calc.abs(scale - size) <= calc.max(calc.abs(scale), calc.abs(size)) * 1e-12 { return unit }
    }
  }
  let base-unit = if opaque.len() > 0 {
    canonical-opaque-unit(opaque, dims: dims)
  } else {
    canonical-unit(dims)
  }
  let expression = scientific-size-expression(size, notation: notation)
  if expression != none {
    expression + " " + base-unit
  } else {
    "(" + str(size) + ") " + base-unit
  }
}

let sized-requested-unit(dims, unit, unit-scale, size, opaque: (:), notation: none) = {
  let scale = unit-scale * size
  let familiar = sized-output-unit(dims, scale, opaque: opaque)
  if not familiar.starts-with("(") and "10^(" not in familiar {
    familiar
  } else if size == 1 {
    unit
  } else {
    let expression = scientific-size-expression(size, notation: notation)
    if expression != none {
      expression + " " + unit
    } else {
      "(" + str(size) + ") " + unit
    }
  }
}

let source-string(source) = if type(source) == str {
  source.trim()
} else if type(source) == content and source.func() == raw {
  source.text.trim()
} else {
  panic("math-once calculate: expression must be a string, raw text, or math equation, such as `$v := 10 m/s$`, not " + repr(source))
}

// BEGIN GENERATED TYPST SYMBOL CATALOG
// Generated from codex 0.2.0's sym.txt for Typst 0.14.2.
// 1100 canonical named paths; regenerate with tools/generate-symbol-catalog.py.
let load-typst-symbols() = {
  let data = "wj\t⁠\nzwj\t‍\nzwnj\t‌\nzws\t​\nlrm\t‎\nrlm\t‏\nspace\t \nspace.nobreak\t\u{a0}\nspace.nobreak.narrow\t \nspace.en\t \nspace.quad\t \nspace.third\t \nspace.quarter\t \nspace.sixth\t \nspace.med\t \nspace.fig\t \nspace.punct\t \nspace.thin\t \nspace.hair\t \nparen.l\t(\nparen.l.flat\t⟮\nparen.l.closed\t⦇\nparen.l.stroked\t⦅\nparen.r\t)\nparen.r.flat\t⟯\nparen.r.closed\t⦈\nparen.r.stroked\t⦆\nparen.t\t⏜\nparen.b\t⏝\nbrace.l\t{\nbrace.l.stroked\t⦃\nbrace.r\t}\nbrace.r.stroked\t⦄\nbrace.t\t⏞\nbrace.b\t⏟\nbracket.l\t[\nbracket.l.tick.t\t⦍\nbracket.l.tick.b\t⦏\nbracket.l.stroked\t⟦\nbracket.r\t]\nbracket.r.tick.t\t⦐\nbracket.r.tick.b\t⦎\nbracket.r.stroked\t⟧\nbracket.t\t⎴\nbracket.b\t⎵\nshell.l\t❲\nshell.l.stroked\t⟬\nshell.l.filled\t⦗\nshell.r\t❳\nshell.r.stroked\t⟭\nshell.r.filled\t⦘\nshell.t\t⏠\nshell.b\t⏡\nbag.l\t⟅\nbag.r\t⟆\nmustache.l\t⎰\nmustache.r\t⎱\nbar.v\t|\nbar.v.double\t‖\nbar.v.triple\t⦀\nbar.v.broken\t¦\nbar.v.o\t⦶\nbar.h\t―\nfence.l\t⧘\nfence.l.double\t⧚\nfence.r\t⧙\nfence.r.double\t⧛\nfence.dotted\t⦙\nchevron.l\t⟨\nchevron.l.curly\t⧼\nchevron.l.dot\t⦑\nchevron.l.closed\t⦉\nchevron.l.double\t⟪\nchevron.r\t⟩\nchevron.r.curly\t⧽\nchevron.r.dot\t⦒\nchevron.r.closed\t⦊\nchevron.r.double\t⟫\nceil.l\t⌈\nceil.r\t⌉\nfloor.l\t⌊\nfloor.r\t⌋\ncorner.l.t\t⌜\ncorner.l.b\t⌞\ncorner.r.t\t⌝\ncorner.r.b\t⌟\namp\t&\namp.inv\t⅋\nast.op\t∗\nast.op.o\t⊛\nast.basic\t*︎\nast.low\t⁎\nast.double\t⁑\nast.triple\t⁂\nast.square\t⧆\nat\t@\nbackslash\t\\\nbackslash.o\t⦸\nbackslash.not\t⧷\nco\t℅\ncolon\t:\ncolon.currency\t₡\ncolon.double\t∷\ncolon.tri\t⁝\ncolon.tri.op\t⫶\ncolon.eq\t≔\ncolon.double.eq\t⩴\ncomma\t,\ncomma.inv\t⸲\ncomma.rev\t⹁\ndagger\t†\ndagger.double\t‡\ndagger.triple\t⹋\ndagger.l\t⸶\ndagger.r\t⸷\ndagger.inv\t⸸\ndash.en\t–\ndash.em\t—\ndash.em.two\t⸺\ndash.em.three\t⸻\ndash.fig\t‒\ndash.colon\t∹\ndash.o\t⊝\ndash.wave\t〜\ndash.wave.double\t〰︎\ndot.op\t⋅\ndot.basic\t.\ndot.c\t·\ndot.o\t⊙\ndot.o.big\t⨀\ndot.square\t⊡\ndot.double\t¨\ndot.triple\t⃛\ndot.quad\t⃜\nexcl\t!\nexcl.double\t‼︎\nexcl.inv\t¡\nexcl.quest\t⁉︎\nquest\t?\nquest.double\t⁇\nquest.excl\t⁈\nquest.inv\t¿\ninterrobang\t‽\ninterrobang.inv\t⸘\nhash\t#︎\nhyph\t‐\nhyph.minus\t-\nhyph.nobreak\t‑\nhyph.point\t‧\nhyph.soft\t­\nnumero\t№\npercent\t%\npermille\t‰\npermyriad\t‱\npilcrow\t¶\npilcrow.rev\t⁋\nsection\t§\nsemi\t;\nsemi.inv\t⸵\nsemi.rev\t⁏\nslash\t/\nslash.o\t⊘\nslash.double\t⫽\nslash.triple\t⫻\nslash.big\t⧸\ndots.h.c\t⋯\ndots.h\t…\ndots.v\t⋮\ndots.down\t⋱\ndots.up\t⋰\ntilde.op\t∼\ntilde.basic\t~\ntilde.dot\t⩪\ntilde.eq\t≃\ntilde.eq.not\t≄\ntilde.eq.rev\t⋍\ntilde.equiv\t≅\ntilde.equiv.not\t≇\ntilde.nequiv\t≆\ntilde.not\t≁\ntilde.rev\t∽\ntilde.rev.equiv\t≌\ntilde.triple\t≋\nacute\t´\nacute.double\t˝\nbreve\t˘\ncaret\t‸\ncaron\tˇ\nhat\t^\ndiaer\t¨\ngrave\t`\nmacron\t¯\nquote.double\t\"\nquote.single\t'\nquote.l.double\t“\nquote.l.single\t‘\nquote.r.double\t”\nquote.r.single\t’\nquote.chevron.l.double\t«\nquote.chevron.l.single\t‹\nquote.chevron.r.double\t»\nquote.chevron.r.single\t›\nquote.high.double\t‟\nquote.high.single\t‛\nquote.low.double\t„\nquote.low.single\t‚\nprime\t′\nprime.rev\t‵\nprime.double\t″\nprime.double.rev\t‶\nprime.triple\t‴\nprime.triple.rev\t‷\nprime.quad\t⁗\nplus\t+\nplus.o\t⊕\nplus.o.l\t⨭\nplus.o.r\t⨮\nplus.o.arrow\t⟴\nplus.o.big\t⨁\nplus.dot\t∔\nplus.double\t⧺\nplus.minus\t±\nplus.square\t⊞\nplus.triangle\t⨹\nplus.triple\t⧻\nminus\t−\nminus.o\t⊖\nminus.dot\t∸\nminus.plus\t∓\nminus.square\t⊟\nminus.tilde\t≂\nminus.triangle\t⨺\ndiv\t÷\ndiv.o\t⨸\ndiv.slanted.o\t⦼\ntimes\t×\ntimes.big\t⨉\ntimes.o\t⊗\ntimes.o.l\t⨴\ntimes.o.r\t⨵\ntimes.o.hat\t⨶\ntimes.o.big\t⨂\ntimes.div\t⋇\ntimes.three.l\t⋋\ntimes.three.r\t⋌\ntimes.l\t⋉\ntimes.r\t⋊\ntimes.square\t⊠\ntimes.triangle\t⨻\nratio\t∶\neq\t=\neq.star\t≛\neq.o\t⊜\neq.colon\t≕\neq.dots\t≑\neq.dots.down\t≒\neq.dots.up\t≓\neq.def\t≝\neq.delta\t≜\neq.equi\t≚\neq.est\t≙\neq.gt\t⋝\neq.lt\t⋜\neq.m\t≞\neq.not\t≠\neq.prec\t⋞\neq.quest\t≟\neq.succ\t⋟\neq.triple\t≡\neq.triple.not\t≢\neq.quad\t≣\ngt\t>\ngt.o\t⧁\ngt.dot\t⋗\ngt.approx\t⪆\ngt.double\t≫\ngt.eq\t≥\ngt.eq.slant\t⩾\ngt.eq.lt\t⋛\ngt.eq.not\t≱\ngt.equiv\t≧\ngt.lt\t≷\ngt.lt.not\t≹\ngt.neq\t⪈\ngt.napprox\t⪊\ngt.nequiv\t≩\ngt.not\t≯\ngt.ntilde\t⋧\ngt.tilde\t≳\ngt.tilde.not\t≵\ngt.tri\t⊳\ngt.tri.eq\t⊵\ngt.tri.eq.not\t⋭\ngt.tri.not\t⋫\ngt.triple\t⋙\ngt.triple.nested\t⫸\nlt\t<\nlt.o\t⧀\nlt.dot\t⋖\nlt.approx\t⪅\nlt.double\t≪\nlt.eq\t≤\nlt.eq.slant\t⩽\nlt.eq.gt\t⋚\nlt.eq.not\t≰\nlt.equiv\t≦\nlt.gt\t≶\nlt.gt.not\t≸\nlt.neq\t⪇\nlt.napprox\t⪉\nlt.nequiv\t≨\nlt.not\t≮\nlt.ntilde\t⋦\nlt.tilde\t≲\nlt.tilde.not\t≴\nlt.tri\t⊲\nlt.tri.eq\t⊴\nlt.tri.eq.not\t⋬\nlt.tri.not\t⋪\nlt.triple\t⋘\nlt.triple.nested\t⫷\napprox\t≈\napprox.eq\t≊\napprox.not\t≉\nprec\t≺\nprec.approx\t⪷\nprec.curly.eq\t≼\nprec.curly.eq.not\t⋠\nprec.double\t⪻\nprec.eq\t⪯\nprec.equiv\t⪳\nprec.napprox\t⪹\nprec.neq\t⪱\nprec.nequiv\t⪵\nprec.not\t⊀\nprec.ntilde\t⋨\nprec.tilde\t≾\nsucc\t≻\nsucc.approx\t⪸\nsucc.curly.eq\t≽\nsucc.curly.eq.not\t⋡\nsucc.double\t⪼\nsucc.eq\t⪰\nsucc.equiv\t⪴\nsucc.napprox\t⪺\nsucc.neq\t⪲\nsucc.nequiv\t⪶\nsucc.not\t⊁\nsucc.ntilde\t⋩\nsucc.tilde\t≿\nequiv\t≡\nequiv.not\t≢\nsmt\t⪪\nsmt.eq\t⪬\nlat\t⪫\nlat.eq\t⪭\nprop\t∝\noriginal\t⊶\nimage\t⊷\nasymp\t≍\nasymp.not\t≭\nemptyset\t∅\nemptyset.arrow.r\t⦳\nemptyset.arrow.l\t⦴\nemptyset.bar\t⦱\nemptyset.circle\t⦲\nemptyset.rev\t⦰\nnothing\t∅\nnothing.arrow.r\t⦳\nnothing.arrow.l\t⦴\nnothing.bar\t⦱\nnothing.circle\t⦲\nnothing.rev\t⦰\nwithout\t∖\ncomplement\t∁\nin\t∈\nin.not\t∉\nin.rev\t∋\nin.rev.not\t∌\nin.rev.small\t∍\nin.small\t∊\nsubset\t⊂\nsubset.dot\t⪽\nsubset.double\t⋐\nsubset.eq\t⊆\nsubset.eq.not\t⊈\nsubset.eq.sq\t⊑\nsubset.eq.sq.not\t⋢\nsubset.neq\t⊊\nsubset.not\t⊄\nsubset.sq\t⊏\nsubset.sq.neq\t⋤\nsupset\t⊃\nsupset.dot\t⪾\nsupset.double\t⋑\nsupset.eq\t⊇\nsupset.eq.not\t⊉\nsupset.eq.sq\t⊒\nsupset.eq.sq.not\t⋣\nsupset.neq\t⊋\nsupset.not\t⊅\nsupset.sq\t⊐\nsupset.sq.neq\t⋥\nunion\t∪\nunion.arrow\t⊌\nunion.big\t⋃\nunion.dot\t⊍\nunion.dot.big\t⨃\nunion.double\t⋓\nunion.minus\t⩁\nunion.or\t⩅\nunion.plus\t⊎\nunion.plus.big\t⨄\nunion.sq\t⊔\nunion.sq.big\t⨆\nunion.sq.double\t⩏\ninter\t∩\ninter.and\t⩄\ninter.big\t⋂\ninter.dot\t⩀\ninter.double\t⋒\ninter.sq\t⊓\ninter.sq.big\t⨅\ninter.sq.double\t⩎\ninfinity\t∞\ninfinity.bar\t⧞\ninfinity.incomplete\t⧜\ninfinity.tie\t⧝\noo\t∞\npartial\t∂\ngradient\t∇\nnabla\t∇\nsum\t∑\nsum.integral\t⨋\nproduct\t∏\nproduct.co\t∐\nintegral\t∫\nintegral.arrow.hook\t⨗\nintegral.ccw\t⨑\nintegral.cont\t∮\nintegral.cont.ccw\t∳\nintegral.cont.cw\t∲\nintegral.cw\t∱\nintegral.dash\t⨍\nintegral.dash.double\t⨎\nintegral.double\t∬\nintegral.quad\t⨌\nintegral.inter\t⨙\nintegral.slash\t⨏\nintegral.square\t⨖\nintegral.surf\t∯\nintegral.times\t⨘\nintegral.triple\t∭\nintegral.union\t⨚\nintegral.vol\t∰\nlaplace\t∆\nforall\t∀\nexists\t∃\nexists.not\t∄\ntop\t⊤\nbot\t⊥\nnot\t¬\nand\t∧\nand.big\t⋀\nand.curly\t⋏\nand.dot\t⟑\nand.double\t⩓\nor\t∨\nor.big\t⋁\nor.curly\t⋎\nor.dot\t⟇\nor.double\t⩔\nxor\t⊕\nxor.big\t⨁\nmodels\t⊧\nforces\t⊩\nforces.not\t⊮\ntherefore\t∴\nbecause\t∵\nqed\t∎\nmapsto\t↦\nmapsto.long\t⟼\ncompose\t∘\ncompose.o\t⊚\nconvolve\t∗\nconvolve.o\t⊛\nmultimap\t⊸\nmultimap.double\t⧟\ntiny\t⧾\nminy\t⧿\ndivides\t∣\ndivides.not\t∤\ndivides.not.rev\t⫮\ndivides.struck\t⟊\nwreath\t≀\nangle\t∠\nangle.acute\t⦟\nangle.arc\t∡\nangle.arc.rev\t⦛\nangle.azimuth\t⍼\nangle.obtuse\t⦦\nangle.rev\t⦣\nangle.right\t∟\nangle.right.rev\t⯾\nangle.right.arc\t⊾\nangle.right.dot\t⦝\nangle.right.square\t⦜\nangle.s\t⦞\nangle.spatial\t⟀\nangle.spheric\t∢\nangle.spheric.rev\t⦠\nangle.spheric.t\t⦡\nangzarr\t⍼\nparallel\t∥\nparallel.struck\t⫲\nparallel.o\t⦷\nparallel.eq\t⋕\nparallel.equiv\t⩨\nparallel.not\t∦\nparallel.slanted.eq\t⧣\nparallel.slanted.eq.tilde\t⧤\nparallel.slanted.equiv\t⧥\nparallel.tilde\t⫳\nperp\t⟂\nperp.o\t⦹\nearth\t🜨\nearth.alt\t♁\njupiter\t♃\nmars\t♂︎\nmercury\t☿\nneptune\t♆\nneptune.alt\t⯉\nsaturn\t♄\nsun\t☉\nuranus\t⛢\nuranus.alt\t♅\nvenus\t♀︎\ndiameter\t⌀\ninterleave\t⫴\ninterleave.big\t⫼\ninterleave.struck\t⫵\njoin\t⨝\njoin.r\t⟖\njoin.l\t⟕\njoin.l.r\t⟗\nhourglass.stroked\t⧖\nhourglass.filled\t⧗\ndegree\t°\nsmash\t⨳\npower.standby\t⏻\npower.on\t⏽\npower.off\t⭘\npower.on.off\t⏼\npower.sleep\t⏾\nsmile\t⌣\nfrown\t⌢\nafghani\t؋\nbaht\t฿\nbitcoin\t₿\ncedi\t₵\ncent\t¢\ncurrency\t¤\ndollar\t$\ndong\t₫\ndorome\t߾\ndram\t֏\neuro\t€\nguarani\t₲\nhryvnia\t₴\nkip\t₭\nlari\t₾\nlira\t₺\nmanat\t₼\nnaira\t₦\npataca\t$\npeso\t$\npeso.philippine\t₱\npound\t£\nriel\t៛\nruble\t₽\nrupee.indian\t₹\nrupee.generic\t₨\nrupee.tamil\t௹\nrupee.wancho\t𞋿\nshekel\t₪\nsom\t⃀\ntaka\t৳\ntaman\t߿\ntenge\t₸\ntogrog\t₮\nwon\t₩\nyen\t¥\nyuan\t¥\nballot\t☐\nballot.cross\t☒\nballot.check\t☑︎\nballot.check.heavy\t🗹\ncheckmark\t✓\ncheckmark.light\t🗸\ncheckmark.heavy\t✔︎\ncrossmark\t✗\ncrossmark.heavy\t✘\nfloral\t❦\nfloral.l\t☙\nfloral.r\t❧\nrefmark\t※\ncc\t🅭\ncc.by\t🅯\ncc.nc\t🄏\ncc.nd\t⊜\ncc.public\t🅮\ncc.sa\t🄎\ncc.zero\t🄍\ncopyright\t©︎\ncopyright.sound\t℗\ncopyleft\t🄯\ntrademark\t™︎\ntrademark.registered\t®︎\ntrademark.service\t℠\nmaltese\t✠\nsuit.club.filled\t♣︎\nsuit.club.stroked\t♧\nsuit.diamond.filled\t♦︎\nsuit.diamond.stroked\t♢\nsuit.heart.filled\t♥︎\nsuit.heart.stroked\t♡\nsuit.spade.filled\t♠︎\nsuit.spade.stroked\t♤\nnote.up\t🎜\nnote.down\t🎝\nnote.whole\t𝅝\nnote.half\t𝅗𝅥\nnote.quarter\t𝅘𝅥\nnote.quarter.alt\t♩\nnote.eighth\t𝅘𝅥𝅮\nnote.eighth.alt\t♪\nnote.eighth.beamed\t♫\nnote.sixteenth\t𝅘𝅥𝅯\nnote.sixteenth.beamed\t♬\nnote.grace\t𝆕\nnote.grace.slash\t𝆔\nrest.whole\t𝄻\nrest.multiple\t𝄺\nrest.multiple.measure\t𝄩\nrest.half\t𝄼\nrest.quarter\t𝄽\nrest.eighth\t𝄾\nrest.sixteenth\t𝄿\nnatural\t♮\nnatural.t\t𝄮\nnatural.b\t𝄯\nflat\t♭\nflat.t\t𝄬\nflat.b\t𝄭\nflat.double\t𝄫\nflat.quarter\t𝄳\nsharp\t♯\nsharp.t\t𝄰\nsharp.b\t𝄱\nsharp.double\t𝄪\nsharp.quarter\t𝄲\nbullet\t•\nbullet.op\t∙\nbullet.o\t⦿\nbullet.stroked\t◦\nbullet.stroked.o\t⦾\nbullet.hole\t◘\nbullet.hyph\t⁃\nbullet.tri\t‣\nbullet.l\t⁌\nbullet.r\t⁍\ncircle.stroked\t○\ncircle.stroked.tiny\t∘\ncircle.stroked.small\t⚬\ncircle.stroked.big\t◯\ncircle.filled\t●\ncircle.filled.tiny\t⦁\ncircle.filled.small\t∙\ncircle.filled.big\t⬤\ncircle.dotted\t◌\nellipse.stroked.h\t⬭\nellipse.stroked.v\t⬯\nellipse.filled.h\t⬬\nellipse.filled.v\t⬮\ntriangle.stroked.t\t△\ntriangle.stroked.b\t▽\ntriangle.stroked.r\t▷\ntriangle.stroked.l\t◁\ntriangle.stroked.bl\t◺\ntriangle.stroked.br\t◿\ntriangle.stroked.tl\t◸\ntriangle.stroked.tr\t◹\ntriangle.stroked.small.t\t▵\ntriangle.stroked.small.b\t▿\ntriangle.stroked.small.r\t▹\ntriangle.stroked.small.l\t◃\ntriangle.stroked.rounded\t🛆\ntriangle.stroked.nested\t⟁\ntriangle.stroked.dot\t◬\ntriangle.filled.t\t▲\ntriangle.filled.b\t▼\ntriangle.filled.r\t▶︎\ntriangle.filled.l\t◀︎\ntriangle.filled.bl\t◣\ntriangle.filled.br\t◢\ntriangle.filled.tl\t◤\ntriangle.filled.tr\t◥\ntriangle.filled.small.t\t▴\ntriangle.filled.small.b\t▾\ntriangle.filled.small.r\t▸\ntriangle.filled.small.l\t◂\nsquare.stroked\t□\nsquare.stroked.tiny\t▫︎\nsquare.stroked.small\t◽︎\nsquare.stroked.medium\t◻︎\nsquare.stroked.big\t⬜︎\nsquare.stroked.dotted\t⬚\nsquare.stroked.rounded\t▢\nsquare.filled\t■\nsquare.filled.tiny\t▪︎\nsquare.filled.small\t◾︎\nsquare.filled.medium\t◼︎\nsquare.filled.big\t⬛︎\nrect.stroked.h\t▭\nrect.stroked.v\t▯\nrect.filled.h\t▬\nrect.filled.v\t▮\npenta.stroked\t⬠\npenta.filled\t⬟\nhexa.stroked\t⬡\nhexa.filled\t⬢\ndiamond.stroked\t◇\ndiamond.stroked.small\t⋄\ndiamond.stroked.medium\t⬦\ndiamond.stroked.dot\t⟐\ndiamond.filled\t◆\ndiamond.filled.medium\t⬥\ndiamond.filled.small\t⬩\nlozenge.stroked\t◊\nlozenge.stroked.small\t⬫\nlozenge.stroked.medium\t⬨\nlozenge.filled\t⧫\nlozenge.filled.small\t⬪\nlozenge.filled.medium\t⬧\nparallelogram.stroked\t▱\nparallelogram.filled\t▰\nstar.op\t⋆\nstar.stroked\t☆\nstar.filled\t★\narrow.r\t→\narrow.r.long.bar\t⟼\narrow.r.bar\t↦\narrow.r.curve\t⤷\narrow.r.turn\t⮎\narrow.r.dashed\t⇢\narrow.r.dotted\t⤑\narrow.r.double\t⇒\narrow.r.double.bar\t⤇\narrow.r.double.long\t⟹\narrow.r.double.long.bar\t⟾\narrow.r.double.not\t⇏\narrow.r.double.struck\t⤃\narrow.r.filled\t➡︎\narrow.r.hook\t↪︎\narrow.r.long\t⟶\narrow.r.long.squiggly\t⟿\narrow.r.loop\t↬\narrow.r.not\t↛\narrow.r.quad\t⭆\narrow.r.squiggly\t⇝\narrow.r.stop\t⇥\narrow.r.stroked\t⇨\narrow.r.struck\t⇸\narrow.r.dstruck\t⇻\narrow.r.tail\t↣\narrow.r.tail.struck\t⤔\narrow.r.tail.dstruck\t⤕\narrow.r.tilde\t⥲\narrow.r.triple\t⇛\narrow.r.twohead\t↠\narrow.r.twohead.bar\t⤅\narrow.r.twohead.struck\t⤀\narrow.r.twohead.dstruck\t⤁\narrow.r.twohead.tail\t⤖\narrow.r.twohead.tail.struck\t⤗\narrow.r.twohead.tail.dstruck\t⤘\narrow.r.open\t⇾\narrow.r.wave\t↝\narrow.l\t←\narrow.l.bar\t↤\narrow.l.curve\t⤶\narrow.l.turn\t⮌\narrow.l.dashed\t⇠\narrow.l.dotted\t⬸\narrow.l.double\t⇐\narrow.l.double.bar\t⤆\narrow.l.double.long\t⟸\narrow.l.double.long.bar\t⟽\narrow.l.double.not\t⇍\narrow.l.double.struck\t⤂\narrow.l.filled\t⬅︎\narrow.l.hook\t↩︎\narrow.l.long\t⟵\narrow.l.long.bar\t⟻\narrow.l.long.squiggly\t⬳\narrow.l.loop\t↫\narrow.l.not\t↚\narrow.l.quad\t⭅\narrow.l.squiggly\t⇜\narrow.l.stop\t⇤\narrow.l.stroked\t⇦\narrow.l.struck\t⇷\narrow.l.dstruck\t⇺\narrow.l.tail\t↢\narrow.l.tail.struck\t⬹\narrow.l.tail.dstruck\t⬺\narrow.l.tilde\t⭉\narrow.l.triple\t⇚\narrow.l.twohead\t↞\narrow.l.twohead.bar\t⬶\narrow.l.twohead.struck\t⬴\narrow.l.twohead.dstruck\t⬵\narrow.l.twohead.tail\t⬻\narrow.l.twohead.tail.struck\t⬼\narrow.l.twohead.tail.dstruck\t⬽\narrow.l.open\t⇽\narrow.l.wave\t↜\narrow.t\t↑\narrow.t.bar\t↥\narrow.t.curve\t⤴︎\narrow.t.turn\t⮍\narrow.t.dashed\t⇡\narrow.t.double\t⇑\narrow.t.filled\t⬆︎\narrow.t.quad\t⟰\narrow.t.stop\t⤒\narrow.t.stroked\t⇧\narrow.t.struck\t⤉\narrow.t.dstruck\t⇞\narrow.t.triple\t⤊\narrow.t.twohead\t↟\narrow.b\t↓\narrow.b.bar\t↧\narrow.b.curve\t⤵︎\narrow.b.turn\t⮏\narrow.b.dashed\t⇣\narrow.b.double\t⇓\narrow.b.filled\t⬇︎\narrow.b.quad\t⟱\narrow.b.stop\t⤓\narrow.b.stroked\t⇩\narrow.b.struck\t⤈\narrow.b.dstruck\t⇟\narrow.b.triple\t⤋\narrow.b.twohead\t↡\narrow.l.r\t↔︎\narrow.l.r.double\t⇔\narrow.l.r.double.long\t⟺\narrow.l.r.double.not\t⇎\narrow.l.r.double.struck\t⤄\narrow.l.r.filled\t⬌\narrow.l.r.long\t⟷\narrow.l.r.not\t↮\narrow.l.r.stroked\t⬄\narrow.l.r.struck\t⇹\narrow.l.r.dstruck\t⇼\narrow.l.r.open\t⇿\narrow.l.r.wave\t↭\narrow.t.b\t↕︎\narrow.t.b.double\t⇕\narrow.t.b.filled\t⬍\narrow.t.b.stroked\t⇳\narrow.tr\t↗︎\narrow.tr.double\t⇗\narrow.tr.filled\t⬈\narrow.tr.hook\t⤤\narrow.tr.stroked\t⬀\narrow.br\t↘︎\narrow.br.double\t⇘\narrow.br.filled\t⬊\narrow.br.hook\t⤥\narrow.br.stroked\t⬂\narrow.tl\t↖︎\narrow.tl.double\t⇖\narrow.tl.filled\t⬉\narrow.tl.hook\t⤣\narrow.tl.stroked\t⬁\narrow.bl\t↙︎\narrow.bl.double\t⇙\narrow.bl.filled\t⬋\narrow.bl.hook\t⤦\narrow.bl.stroked\t⬃\narrow.tl.br\t⤡\narrow.tr.bl\t⤢\narrow.ccw\t↺\narrow.ccw.half\t↶\narrow.cw\t↻\narrow.cw.half\t↷\narrow.zigzag\t↯\narrows.rr\t⇉\narrows.ll\t⇇\narrows.tt\t⇈\narrows.bb\t⇊\narrows.lr\t⇆\narrows.lr.stop\t↹\narrows.rl\t⇄\narrows.tb\t⇅\narrows.bt\t⇵\narrows.rrr\t⇶\narrows.lll\t⬱\narrowhead.t\t⌃\narrowhead.b\t⌄\nharpoon.rt\t⇀\nharpoon.rt.bar\t⥛\nharpoon.rt.stop\t⥓\nharpoon.rb\t⇁\nharpoon.rb.bar\t⥟\nharpoon.rb.stop\t⥗\nharpoon.lt\t↼\nharpoon.lt.bar\t⥚\nharpoon.lt.stop\t⥒\nharpoon.lb\t↽\nharpoon.lb.bar\t⥞\nharpoon.lb.stop\t⥖\nharpoon.tl\t↿\nharpoon.tl.bar\t⥠\nharpoon.tl.stop\t⥘\nharpoon.tr\t↾\nharpoon.tr.bar\t⥜\nharpoon.tr.stop\t⥔\nharpoon.bl\t⇃\nharpoon.bl.bar\t⥡\nharpoon.bl.stop\t⥙\nharpoon.br\t⇂\nharpoon.br.bar\t⥝\nharpoon.br.stop\t⥕\nharpoon.lt.rt\t⥎\nharpoon.lb.rb\t⥐\nharpoon.lb.rt\t⥋\nharpoon.lt.rb\t⥊\nharpoon.tl.bl\t⥑\nharpoon.tr.br\t⥏\nharpoon.tl.br\t⥍\nharpoon.tr.bl\t⥌\nharpoons.rtrb\t⥤\nharpoons.blbr\t⥥\nharpoons.bltr\t⥯\nharpoons.lbrb\t⥧\nharpoons.ltlb\t⥢\nharpoons.ltrb\t⇋\nharpoons.ltrt\t⥦\nharpoons.rblb\t⥩\nharpoons.rtlb\t⇌\nharpoons.rtlt\t⥨\nharpoons.tlbr\t⥮\nharpoons.tltr\t⥣\ntack.r\t⊢\ntack.r.not\t⊬\ntack.r.long\t⟝\ntack.r.short\t⊦\ntack.r.double\t⊨\ntack.r.double.not\t⊭\ntack.l\t⊣\ntack.l.long\t⟞\ntack.l.short\t⫞\ntack.l.double\t⫤\ntack.t\t⊥\ntack.t.big\t⟘\ntack.t.double\t⫫\ntack.t.short\t⫠\ntack.b\t⊤\ntack.b.big\t⟙\ntack.b.double\t⫪\ntack.b.short\t⫟\ntack.l.r\t⟛\nalpha\tα\nbeta\tβ\nbeta.alt\tϐ\nchi\tχ\ndelta\tδ\ndigamma\tϝ\nepsilon\tε\nepsilon.alt\tϵ\nepsilon.alt.rev\t϶\neta\tη\ngamma\tγ\niota\tι\niota.inv\t℩\nkappa\tκ\nkappa.alt\tϰ\nlambda\tλ\nmu\tμ\nnu\tν\nomega\tω\nomicron\tο\nphi\tφ\nphi.alt\tϕ\npi\tπ\npi.alt\tϖ\npsi\tψ\nrho\tρ\nrho.alt\tϱ\nsigma\tσ\nsigma.alt\tς\ntau\tτ\ntheta\tθ\ntheta.alt\tϑ\nupsilon\tυ\nxi\tξ\nzeta\tζ\nAlpha\tΑ\nBeta\tΒ\nChi\tΧ\nDelta\tΔ\nDigamma\tϜ\nEpsilon\tΕ\nEta\tΗ\nGamma\tΓ\nIota\tΙ\nKappa\tΚ\nLambda\tΛ\nMu\tΜ\nNu\tΝ\nOmega\tΩ\nOmega.inv\t℧\nOmicron\tΟ\nPhi\tΦ\nPi\tΠ\nPsi\tΨ\nRho\tΡ\nSigma\tΣ\nTau\tΤ\nTheta\tΘ\nTheta.alt\tϴ\nUpsilon\tΥ\nXi\tΞ\nZeta\tΖ\nsha\tш\nSha\tШ\naleph\tא\nbeth\tב\ngimel\tג\ndaleth\tד\nAA\t𝔸\nBB\t𝔹\nCC\tℂ\nDD\t𝔻\nEE\t𝔼\nFF\t𝔽\nGG\t𝔾\nHH\tℍ\nII\t𝕀\nJJ\t𝕁\nKK\t𝕂\nLL\t𝕃\nMM\t𝕄\nNN\tℕ\nOO\t𝕆\nPP\tℙ\nQQ\tℚ\nRR\tℝ\nSS\t𝕊\nTT\t𝕋\nUU\t𝕌\nVV\t𝕍\nWW\t𝕎\nXX\t𝕏\nYY\t𝕐\nZZ\tℤ\nangstrom\tÅ\nell\tℓ\nplanck\tħ\nRe\tℜ\nIm\tℑ\ndotless.i\tı\ndotless.j\tȷ\ndie.six\t⚅\ndie.five\t⚄\ndie.four\t⚃\ndie.three\t⚂\ndie.two\t⚁\ndie.one\t⚀\nerrorbar.square.stroked\t⧮\nerrorbar.square.filled\t⧯\nerrorbar.diamond.stroked\t⧰\nerrorbar.diamond.filled\t⧱\nerrorbar.circle.stroked\t⧲\nerrorbar.circle.filled\t⧳\ngender.female\t♀︎\ngender.female.double\t⚢\ngender.female.male\t⚤\ngender.intersex\t⚥\ngender.male\t♂︎\ngender.male.double\t⚣\ngender.male.female\t⚤\ngender.male.stroke\t⚦\ngender.male.stroke.t\t⚨\ngender.male.stroke.r\t⚩\ngender.neuter\t⚲\ngender.trans\t⚧︎"
  let by-name = (:)
  let by-value = (:)
  for line in data.split("\n") {
    let pair = line.split("\t")
    let name = pair.at(0)
    let value = pair.at(1)
    by-name.insert(name, value)
    if value not in by-value { by-value.insert(value, name) }
  }
  (by-name: by-name, by-value: by-value)
}
let typst-symbol-catalog() = load-typst-symbols().by-name
let typst-symbol-values() = load-typst-symbols().by-value
// END GENERATED TYPST SYMBOL CATALOG

let math-symbol-prefix = "\u{E000}"
let math-symbol-suffix = "\u{E001}"

let symbol-by-name(name) = {
  let value = typst-symbol-catalog().at(name, default: none)
  if value == none { none } else { (name: name, value: value) }
}

let symbol-by-value(value) = {
  let name = typst-symbol-values().at(value, default: none)
  if name == none { none } else { (name: name, value: value) }
}

let math-symbol-token(name, fallback: false) = {
  math-symbol-prefix + (if fallback { ":" } else { "" }) + name + math-symbol-suffix
}

let is-math-symbol(token) = {
  token.starts-with(math-symbol-prefix) and token.ends-with(math-symbol-suffix)
}

let math-symbol-payload(token) = token.slice(
  math-symbol-prefix.len(),
  token.len() - math-symbol-suffix.len(),
)

let normalized-symbol(name, value: none) = {
  if name == "plus" { "+" }
  else if name == "minus" { "-" }
  else if name == "times" { "×" }
  else if name in ("dot.op", "ast.op") { "*" }
  else if name == "div" { "/" }
  else if name in ("bullet", "bullet.op") { math-symbol-token("bullet") }
  else if name == "eq" { "=" }
  else if name == "plus.minus" { "±" }
  else if name == "minus.plus" { "∓" }
  else { math-symbol-token(name) }
}

let normalized-symbol-value(value) = {
  if value == "+" { return "+" }
  if value == "−" { return "-" }
  if value == "×" { return "×" }
  if value in ("⋅", "∗") { return "*" }
  if value == "÷" { return "/" }
  if value == "=" { return "=" }
  if value == "±" { return "±" }
  if value == "∓" { return "∓" }
  let entry = symbol-by-value(value)
  if entry == none { math-symbol-token(value, fallback: true) }
  else { normalized-symbol(entry.name) }
}

// Typst turns names such as `lambda` into mathematical symbols before this
// package sees the equation. Store them under readable ASCII keys while
// rendering them as their original Greek symbols.
let variable-symbols = (
  alpha: "α",
  beta: "β",
  gamma: "γ",
  delta: "δ",
  epsilon: "ε",
  zeta: "ζ",
  eta: "η",
  theta: "θ",
  iota: "ι",
  kappa: "κ",
  lambda: "λ",
  mu: "μ",
  nu: "ν",
  xi: "ξ",
  omicron: "ο",
  pi: "π",
  rho: "ρ",
  sigma: "σ",
  tau: "τ",
  upsilon: "υ",
  phi: "φ",
  chi: "χ",
  psi: "ψ",
  omega: "ω",
  Gamma: "Γ",
  Delta: "Δ",
  Theta: "Θ",
  Lambda: "Λ",
  Xi: "Ξ",
  Pi: "Π",
  Sigma: "Σ",
  Upsilon: "Υ",
  Phi: "Φ",
  Psi: "Ψ",
  Omega: "Ω",
)

let variable-symbol-names = variable-symbols.pairs().map(((name, value)) => (value, name)).to-dict()
let variable-symbol-name(symbol) = variable-symbol-names.at(symbol, default: none)

let cas-functions = (
  simplify: true,
  diff: true,
  integrate: true,
  solve: true,
  factor: true,
  limit: true,
  taylor: true,
)
let rounding-functions = (floor: true, ceil: true, round: true)
let trigonometric-functions = (sin: true, cos: true, tan: true)
let inverse-trigonometric-functions = (asin: true, acos: true, atan: true)
let inverse-trigonometric-names = (
  asin: true, acos: true, atan: true,
  arcsin: true, arccos: true, arctan: true,
)
let math-functions = (
  sin: true, cos: true, tan: true,
  asin: true, acos: true, atan: true,
  arcsin: true, arccos: true, arctan: true,
  atan2: true, sqrt: true, root: true, abs: true, ln: true, log: true,
  floor: true, ceil: true, round: true,
)
let structure-functions = (vec: true, matrix: true, mat: true)
let source-functions = math-functions + cas-functions + structure-functions
let digit-chars = ("0": true, "1": true, "2": true, "3": true, "4": true, "5": true, "6": true, "7": true, "8": true, "9": true)
let ascii-letters = (
  a: true, b: true, c: true, d: true, e: true, f: true, g: true, h: true, i: true,
  j: true, k: true, l: true, m: true, n: true, o: true, p: true, q: true, r: true,
  s: true, t: true, u: true, v: true, w: true, x: true, y: true, z: true,
  A: true, B: true, C: true, D: true, E: true, F: true, G: true, H: true, I: true,
  J: true, K: true, L: true, M: true, N: true, O: true, P: true, Q: true, R: true,
  S: true, T: true, U: true, V: true, W: true, X: true, Y: true, Z: true,
)
let operator-tokens = (
  "+": true, "-": true, "*": true, "/": true, "^": true,
  "(": true, ")": true, ",": true, ";": true, "=": true, ":=": true,
  "×": true, "|": true, "±": true, "∓": true,
)
let text-unit-prefix = "⟦"
let text-unit-suffix = "⟧"

/// Create an explicit symbolic text label for an output unit.
///
/// Unlike a quoted known unit such as `"cm"`, `text-unit("cm")` has no
/// physical dimension or conversion factor. Use it inside the `unit:` math
/// expression, for example `unit: $#text-unit("lines") / m$`.
let text-unit(label) = {
  if type(label) != str or label.trim() == "" {
    panic("math-once text-unit: label must be a non-empty string")
  }
  if text-unit-prefix in label or text-unit-suffix in label {
    panic("math-once text-unit: label contains reserved characters")
  }
  text(text-unit-prefix + label + text-unit-suffix)
}

// Convert the supported subset of Typst math back into parser input, including
// the builder's `:=` storage operator.
let subscript-pattern() = regex("^[\\p{L}0-9]+$")
let variable-symbol-pattern() = regex("^[\\p{L}°℃℉ℏ₂☉]+(?:_[\\p{L}0-9°℃℉ℏ₂☉]+)*$")
let letters-pattern() = regex("^[\\p{L}]+$")
let number-pattern() = regex("^(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?$")
let leading-zeros-pattern() = regex("^0+")
let leading-letter-pattern() = regex("^\\p{L}")
let name-pattern() = regex("^[\\p{L}°℃℉ℏ₂☉][\\p{L}0-9°℃℉ℏ₂☉]*(?:_[\\p{L}0-9°℃℉ℏ₂☉]+)*$")
let function-definition-pattern() = regex("^\\s*([A-Za-z]+(?:_[A-Za-z0-9]+)*)\\s*\\(([^()]*)\\)\\s*:=\\s*(.+)$")
let integer-pattern() = regex("^[0-9]+$")
let whitespace-pattern() = regex("\\s+")
let scientific-pattern() = regex(
      "^(?:([0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)\\*)?10\\^\\(?(-?[0-9]+)\\)?$",
    )
let quoted-text-pattern() = regex("\"([^\"]*)\"")
let assignment-pattern() = regex("^\\s*(?:\"([A-Za-z]+(?:_[A-Za-z0-9]+)*)\"|([A-Za-z]+(?:_[A-Za-z0-9]+)*))\\s*(:?=)\\s*(.+)$")
let source-space = [ ].func()
let source-sequence = $a b$.body.func()
// Only a sequence is a list of items. A lone `vec(...)` also has children, and
// treating those as items would turn the vector into a product.
let math-items(value) = if value.func() == source-sequence { value.children } else { (value,) }
let source-symbol = $alpha$.body.func()
let source-equals = [#math.eq]
let source-log = [log]
let vector-point-pattern() = regex("^\\p{Lu}( \\p{Lu})+$")
// Content carries source spans. Cache the spelling rules independently of
// those spans so identical symbols in different equations share conversion.

let math-source-text(token, plain-text, symbol, preserve-text) = {
  if token.starts-with(text-unit-prefix) and token.ends-with(text-unit-suffix) {
    return token
  }
  if (plain-text
    and preserve-text != false
    and variable-symbol-pattern() in token
    and token not in source-functions
    and (preserve-text == true or resolve-unit(token) != none)) {
    return "\"" + token + "\""
  }
  let variable-name = variable-symbol-name(token)
  if variable-name != none { variable-name }
  else if token == "≔" { ":=" }
  else if token == "|" { "|" }
  else if token in ("⋅", "∗") { "*" }
  else if token in ("÷",) { "/" }
  else if token in ("−",) { "-" }
  else if token in ("(", ")", ",", ";", "+", "-", "*", "×", "/", "^", "=") { token }
  else if token in ("°", "℃", "℉", "ℏ", "₂", "☉") { token }
  else if (symbol
    and resolve-unit(token) == none
    and (symbol-by-value(token) != none or letters-pattern() not in token)) {
    normalized-symbol-value(token)
  }
  else { token }
}

// Parse a whole math body or a single element whose function is already
// known. Attachment bases use the element rules, with their text unquoted.
let math-source(value, preserve-text, part: none) = {
  let func = if part == none { value.func() } else { part }
  if func == source-space { return "" }
  if func == text or func == source-symbol {
    return math-source-text(value.text.trim(), func == text, func == source-symbol,
      if part == none { preserve-text } else { false })
  }
  if part == none or func == source-sequence {
    let items = if func == source-sequence { value.children } else { (value,) }
    let parts = ()
    let index = 0
    while index < items.len() {
      let item = items.at(index)
      index += 1
      let item-func = item.func()
      if item-func == source-space { continue }
      let part = if (item-func == math.attach and item.has("b")
        and item.base.func() == math.op and item.base.text == source-log) {
        if item.has("t") or item.has("tr") or item.has("tl") or item.has("br") or item.has("bl") {
          panic("math-once calculate: `log_b` supports only a base subscript")
        }
        // Typst reads `log_a(x)` as the subscript `a(x)`.
        let base-items = math-items(item.b)
        if base-items.len() >= 2 and base-items.last().func() == math.lr {
          let base = base-items.slice(0, -1).map(part => math-source(part, preserve-text))
            .filter(part => part != "").join(" ")
          "log((" + math-source(base-items.last(), preserve-text) + "),(" + base + "))"
        } else {
          while index < items.len() and items.at(index).func() == source-space { index += 1 }
          if index >= items.len() {
            panic("math-once calculate: `log_b` must be followed by an argument")
          }
          let argument = items.at(index)
          index += 1
          ("log((" + math-source(argument, preserve-text)
            + "),(" + math-source(item.b, preserve-text) + "))")
        }
      } else if item-func == text or item-func == source-symbol {
        math-source-text(item.text.trim(), item-func == text, item-func == source-symbol, preserve-text)
      } else if item == source-equals {
        "="
      } else if item.has("text") and type(item.text) == str {
        math-source-text(item.text.trim(), item-func == text, item-func == source-symbol, preserve-text)
      } else {
        math-source(item, preserve-text, part: item-func)
      }
      if part != "" { parts.push(part) }
    }
    return if parts.len() == 0 { "" } else { parts.join(" ") }
  }
  if func == math.accent {
    // Only the arrow is a vector name. Other accents would silently become one.
    if value.accent != "\u{20d7}" {
      panic("math-once calculate: only the `arrow` accent is supported in variable names")
    }
    let base = math-source(value.base, preserve-text)
    // Point names such as `arrow(A B)` form one vector name, `arrow_AB`.
    if vector-point-pattern() in base { base = base.replace(" ", "") }
    return "arrow_" + base
  }
  if func == math.vec {
    return "vec(" + value.children.map(child => math-source(child, preserve-text)).join(",") + ")"
  }
  if func == math.mat {
    return "matrix(" + value.rows.map(row => row.map(child => math-source(child, preserve-text)).join(",")).join(";") + ")"
  }
  if func == math.frac {
    return "(" + math-source(value.num, preserve-text) + ")/(" + math-source(value.denom, preserve-text) + ")"
  }
  if func == math.root {
    return if value.has("index") {
      "root(" + math-source(value.index, preserve-text) + "," + math-source(value.radicand, preserve-text) + ")"
    } else {
      "sqrt(" + math-source(value.radicand, preserve-text) + ")"
    }
  }
  if func == math.attach {
    // A prime or a corner attachment would otherwise be dropped, so that `x'`
    // silently read and overwrote `x`.
    if value.has("tr") or value.has("tl") or value.has("br") or value.has("bl") {
      panic("math-once calculate: primes and corner attachments are not supported in variable names")
    }
    let base = math-source(value.base, preserve-text, part: value.base.func())
    if value.has("b") {
      let subscript = math-source(value.b, preserve-text)
      if (subscript.len() >= 2
        and subscript.starts-with("\"")
        and subscript.ends-with("\"")) {
        subscript = subscript.slice(1, subscript.len() - 1)
      }
      if subscript-pattern() not in subscript {
        panic("math-once calculate: variable subscripts must contain only letters or digits")
      }
      base += "_" + subscript
    }
    if value.has("t") {
      return base + "^(" + math-source(value.t, preserve-text) + ")"
    }
    return base
  }
  if func == math.lr {
    let parts = math-items(value.body)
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
        let inner = parts.slice(1, parts.len() - 1).map(part => math-source(part, preserve-text))
          .filter(part => part != "").join(" ")
        return rounding + "(" + inner + ")"
      }
    }
    return math-source(value.body, preserve-text)
  }
  if func == math.op {
    return math-source(value.text, preserve-text)
  }
  if not value.has("text") {
    panic("math-once calculate: unsupported Typst math element `" + repr(func) + "`")
  }

  math-source-text(value.text.trim(), func == text, func == source-symbol, false)
}

let input-source(source, preserve-text: false) = if type(source) == content and source.func() == math.equation {
  math-source(source.body, preserve-text).trim()
} else {
  source-string(source)
}

let native-number-pattern() = regex("^[0-9]+(?:\\.[0-9]+)?$")
let ascii-ident-pattern() = regex("^[A-Za-z]+(?:_[A-Za-z0-9]+)*$")
let ascii-sub-pattern() = regex("^[A-Za-z0-9]+$")
let direct-math-symbols = variable-symbol-names + (
  "≔": ":=",
  "⋅": "*",
  "∗": "*",
  "÷": "/",
  "−": "-",
  "(": "(",
  ")": ")",
  ",": ",",
  ";": ";",
  "+": "+",
  "-": "-",
  "*": "*",
  "×": "×",
  "/": "/",
  "^": "^",
  "=": "=",
  "|": "|",
  "°": "°",
)

// Convert common Typst math bodies directly into normalized tokens in a single
// iterative pass, avoiding recursive string serialization and regex tokenizing.
// When `with-meta: true`, returns `(tokens, names, has-bar, eq-count, has-to,
// has-struct, paren-depth)` so the runner skips a second scan.
// Returns `none` for uncommon constructs so the full `math-source` + `tokenize`
// pipeline handles them identically.
let math-body-to-tokens(body, preserve-text, with-meta: false) = {
  let tokens = ()
  let names = ()
  let has-bar = false
  let eq-count = 0
  let has-to = false
  let has-struct = false
  let paren-depth = 0
  let bf0 = body.func()
  let top-items = if bf0 == source-sequence { body.children } else { (body,) }
  let stack = ()
  for top-node in top-items {
    let tf0 = top-node.func()
    if tf0 == source-space { continue }
    // Handle common leaf top-level nodes directly without entering the stack loop.
    if tf0 == source-symbol {
      let t = top-node.text
      if t.len() == 1 and t in ascii-letters {
        tokens.push(t)
        if with-meta { names.push(t) }
        continue
      }
      let mapped = direct-math-symbols.at(t, default: none)
      if mapped == none {
        t = t.trim()
        if t == "" { continue }
        if t.len() == 1 and t in ascii-letters {
          tokens.push(t)
          if with-meta { names.push(t) }
          continue
        }
        mapped = direct-math-symbols.at(t, default: none)
        if mapped == none { return none }
      }
      tokens.push(mapped)
      if with-meta {
        if mapped == "(" { paren-depth += 1 }
        else if mapped == ")" { paren-depth -= 1 }
        else if mapped == "=" { eq-count += 1 }
        else if mapped == "|" { has-bar = true }
        else if mapped == "°" or mapped.first() in ascii-letters { names.push(mapped) }
      }
      continue
    }
    if tf0 == text {
      let t = top-node.text
      if t == "" { continue }
      let h = t.first()
      if h not in digit-chars and h not in ascii-letters {
        t = t.trim()
        if t == "" { continue }
        h = t.first()
      } else {
        let last = t.last()
        if last not in digit-chars and last not in ascii-letters and last != "." {
          t = t.trim()
        }
      }
      if h in digit-chars {
        let tl = t.len()
        let ok = if tl == 1 { true }
          else if tl == 2 { t.last() in digit-chars }
          else {
            let r1 = t.slice(1)
            let c1 = r1.first()
            if c1 == "." and r1.len() == 2 and t.last() in digit-chars { true }
            else if c1 in digit-chars and r1.len() == 3 and r1.slice(1).first() == "." and t.last() in digit-chars { true }
            else { native-number-pattern() in t }
          }
        if ok { tokens.push(t) } else { return none }
      } else if h in ascii-letters {
        let tl = t.len()
        let ok = if tl == 1 { true }
          else if tl == 2 { t.last() in ascii-letters }
          else { ascii-ident-pattern() in t }
        if not ok { return none }
        if t in source-functions {
          tokens.push(t)
          if with-meta {
            names.push(t)
            if t == "vec" or t == "mat" or t == "matrix" { has-struct = true }
          }
        } else if preserve-text == true {
          let q = "\"" + t + "\""
          tokens.push(q)
          if with-meta { names.push(q) }
        } else if preserve-text == false and (tl == 1 or "_" in t or t not in typst-symbol-catalog()) {
          tokens.push(t)
          if with-meta {
            names.push(t)
            if t == "to" { has-to = true }
          }
        } else {
          return none
        }
      } else {
        return none
      }
      continue
    }
    if tf0 == math.attach {
      if top-node.has("tr") or top-node.has("tl") or top-node.has("br") or top-node.has("bl") { return none }
      let base = top-node.base
      let bf = base.func()
      if bf == source-symbol and not top-node.has("t") {
        let bt = base.text
        let bname = if bt.len() == 1 and bt in ascii-letters { bt } else { variable-symbol-names.at(bt.trim(), default: none) }
        if bname == none { return none }
        if top-node.has("b") {
          let sub-node = top-node.b
          let sf = sub-node.func()
          if sf != text and sf != source-symbol { return none }
          let st = sub-node.text
          let sl = st.len()
          let sok = if sf == text and sl == 1 { st in digit-chars or st in ascii-letters }
            else if sf == text and sl == 2 { st.first() in digit-chars and st.last() in digit-chars }
            else {
              st = st.trim()
              if sf == source-symbol { st = variable-symbol-names.at(st, default: st) }
              let sl2 = st.len()
              if sl2 == 1 { st in digit-chars or st in ascii-letters }
              else if sl2 == 2 { st.first() in digit-chars and st.last() in digit-chars }
              else { ascii-sub-pattern() in st }
            }
          if not sok { return none }
          bname = bname + "_" + st
        }
        tokens.push(bname)
        if with-meta { names.push(bname) }
        continue
      }
    }
    if tf0 == math.frac {
      let n = top-node.num
      let d = top-node.denom
      let nf = n.func()
      let df = d.func()
      let ntok = if nf == source-symbol {
        let bt = n.text
        if bt.len() == 1 and bt in ascii-letters { bt } else { none }
      } else if nf == math.attach and not n.has("tr") and not n.has("tl") and not n.has("br") and not n.has("bl") and not n.has("t") and n.has("b") and n.base.func() == source-symbol {
        let bt = n.base.text
        if bt.len() == 1 and bt in ascii-letters and n.b.func() == text {
          let st = n.b.text
          let sl = st.len()
          if (sl == 1 and (st in digit-chars or st in ascii-letters)) or (sl == 2 and st.first() in digit-chars and st.last() in digit-chars) {
            bt + "_" + st
          } else { none }
        } else { none }
      } else { none }
      let dtok = if ntok != none {
        if df == source-symbol {
          let bt = d.text
          if bt.len() == 1 and bt in ascii-letters { bt } else { none }
        } else if df == math.attach and not d.has("tr") and not d.has("tl") and not d.has("br") and not d.has("bl") and not d.has("t") and d.has("b") and d.base.func() == source-symbol {
          let bt = d.base.text
          if bt.len() == 1 and bt in ascii-letters and d.b.func() == text {
            let st = d.b.text
            let sl = st.len()
            if (sl == 1 and (st in digit-chars or st in ascii-letters)) or (sl == 2 and st.first() in digit-chars and st.last() in digit-chars) {
              bt + "_" + st
            } else { none }
          } else { none }
        } else { none }
      } else { none }
      if ntok != none and dtok != none {
        tokens.push("(")
        tokens.push(ntok)
        tokens.push(")")
        tokens.push("/")
        tokens.push("(")
        tokens.push(dtok)
        tokens.push(")")
        if with-meta {
          names.push(ntok)
          names.push(dtok)
        }
        continue
      }
    }
    stack.push(top-node)
    while stack.len() > 0 {
      let node = stack.pop()
      if type(node) == str {
        tokens.push(node)
      } else {
        let f = node.func()
        if f == source-space {
        } else if f == source-symbol {
          let t = node.text
          if t.len() == 1 and t in ascii-letters {
            tokens.push(t)
            if with-meta { names.push(t) }
          } else {
            let mapped = direct-math-symbols.at(t, default: none)
            if mapped == none {
              t = t.trim()
              if t == "" { continue }
              if t.len() == 1 and t in ascii-letters {
                tokens.push(t)
                if with-meta { names.push(t) }
                continue
              }
              mapped = direct-math-symbols.at(t, default: none)
              if mapped == none { return none }
            }
            tokens.push(mapped)
            if with-meta {
              if mapped == "(" { paren-depth += 1 }
              else if mapped == ")" { paren-depth -= 1 }
              else if mapped == "=" { eq-count += 1 }
              else if mapped == "|" { has-bar = true }
              else if mapped == "°" or mapped.first() in ascii-letters { names.push(mapped) }
            }
          }
        } else if f == text {
          let t = node.text
          if t == "" { continue }
          let h = t.first()
          if h not in digit-chars and h not in ascii-letters {
            t = t.trim()
            if t == "" { continue }
            h = t.first()
          } else {
            let last = t.last()
            if last not in digit-chars and last not in ascii-letters and last != "." {
              t = t.trim()
            }
          }
          if h in digit-chars {
            let tl = t.len()
            let ok = if tl == 1 { true }
              else if tl == 2 { t.last() in digit-chars }
              else {
                let r1 = t.slice(1)
                let c1 = r1.first()
                if c1 == "." and r1.len() == 2 and t.last() in digit-chars { true }
                else if c1 in digit-chars and r1.len() == 3 and r1.slice(1).first() == "." and t.last() in digit-chars { true }
                else { native-number-pattern() in t }
              }
            if ok { tokens.push(t) } else { return none }
          } else if h in ascii-letters {
            let tl = t.len()
            let ok = if tl == 1 { true }
              else if tl == 2 { t.last() in ascii-letters }
              else { ascii-ident-pattern() in t }
            if not ok { return none }
            if t in source-functions {
              tokens.push(t)
              if with-meta {
                names.push(t)
                if t == "vec" or t == "mat" or t == "matrix" { has-struct = true }
              }
            } else if preserve-text == true {
              let q = "\"" + t + "\""
              tokens.push(q)
              if with-meta { names.push(q) }
            } else if preserve-text == false and (tl == 1 or "_" in t or t not in typst-symbol-catalog()) {
              tokens.push(t)
              if with-meta {
                names.push(t)
                if t == "to" { has-to = true }
              }
            } else {
              return none
            }
          } else {
            return none
          }
        } else if f == math.attach {
          if node.has("tr") or node.has("tl") or node.has("br") or node.has("bl") { return none }
          let base = node.base
          let bf = base.func()
          if node.has("b") and bf == math.op and base.text == source-log { return none }
          if bf == source-symbol {
            let bt = base.text
            let bname = if bt.len() == 1 and bt in ascii-letters { bt } else { variable-symbol-names.at(bt.trim(), default: none) }
            if bname == none { return none }
            if node.has("b") {
              let sub-node = node.b
              let sf = sub-node.func()
              if sf != text and sf != source-symbol { return none }
              let st = sub-node.text
              let sl = st.len()
              let sok = if sf == text and sl == 1 { st in digit-chars or st in ascii-letters }
                else if sf == text and sl == 2 { st.first() in digit-chars and st.last() in digit-chars }
                else {
                  st = st.trim()
                  if sf == source-symbol { st = variable-symbol-names.at(st, default: st) }
                  let sl2 = st.len()
                  if sl2 == 1 { st in digit-chars or st in ascii-letters }
                  else if sl2 == 2 { st.first() in digit-chars and st.last() in digit-chars }
                  else { ascii-sub-pattern() in st }
                }
              if not sok { return none }
              bname = bname + "_" + st
            }
            tokens.push(bname)
            if with-meta { names.push(bname) }
            if node.has("t") {
              tokens.push("^")
              tokens.push("(")
              let tn = node.t
              if tn.func() == text {
                let tt = tn.text
                let ttl = tt.len()
                let tok = if ttl == 1 { tt in digit-chars }
                  else if ttl == 2 { tt.first() in digit-chars and tt.last() in digit-chars }
                  else {
                    tt = tt.trim()
                    let ttl2 = tt.len()
                    if ttl2 == 1 { tt in digit-chars }
                    else if ttl2 == 2 { tt.first() in digit-chars and tt.last() in digit-chars }
                    else { ttl2 > 0 and tt.first() in digit-chars and native-number-pattern() in tt }
                  }
                if tok {
                  tokens.push(tt)
                  tokens.push(")")
                } else {
                  stack.push(")")
                  stack.push(tn)
                }
              } else {
                stack.push(")")
                stack.push(tn)
              }
            }
          } else if bf == text and not node.has("b") and node.has("t") {
            let bt = base.text
            let btl = bt.len()
            let bok = if btl == 1 { bt in digit-chars }
              else if btl == 2 { bt.first() in digit-chars and bt.last() in digit-chars }
              else {
                bt = bt.trim()
                let btl2 = bt.len()
                if btl2 == 1 { bt in digit-chars }
                else if btl2 == 2 { bt.first() in digit-chars and bt.last() in digit-chars }
                else { btl2 > 0 and bt.first() in digit-chars and native-number-pattern() in bt }
              }
            if not bok { return none }
            tokens.push(bt)
            tokens.push("^")
            tokens.push("(")
            let tn = node.t
            if tn.func() == text {
              let tt = tn.text
              let ttl = tt.len()
              let tok = if ttl == 1 { tt in digit-chars }
                else if ttl == 2 { tt.first() in digit-chars and tt.last() in digit-chars }
                else {
                  tt = tt.trim()
                  let ttl2 = tt.len()
                  if ttl2 == 1 { tt in digit-chars }
                  else if ttl2 == 2 { tt.first() in digit-chars and tt.last() in digit-chars }
                  else { ttl2 > 0 and tt.first() in digit-chars and native-number-pattern() in tt }
                }
              if tok {
                tokens.push(tt)
                tokens.push(")")
              } else {
                stack.push(")")
                stack.push(tn)
              }
            } else {
              stack.push(")")
              stack.push(tn)
            }
          } else if bf == math.lr and not node.has("b") and node.has("t") {
            stack.push(")")
            stack.push(node.t)
            stack.push("(")
            stack.push("^")
            stack.push(base)
          } else {
            return none
          }
        } else if f == source-sequence {
          let children = node.children
          let k = children.len() - 1
          while k >= 0 {
            let child = children.at(k)
            if child.func() != source-space { stack.push(child) }
            k -= 1
          }
        } else if f == math.frac {
          tokens.push("(")
          stack.push(")")
          stack.push(node.denom)
          stack.push("(")
          stack.push("/")
          stack.push(")")
          stack.push(node.num)
        } else if f == math.root {
          if node.has("index") {
            tokens.push("root")
            tokens.push("(")
            if with-meta { names.push("root") }
            stack.push(")")
            stack.push(node.radicand)
            stack.push(",")
            stack.push(node.index)
          } else {
            tokens.push("sqrt")
            tokens.push("(")
            if with-meta { names.push("sqrt") }
            stack.push(")")
            stack.push(node.radicand)
          }
        } else if f == math.lr {
          let inner = node.body
          if inner.func() == source-sequence {
            let parts = inner.children
            if parts.len() >= 3 {
              let left = parts.first()
              if left.has("text") {
                let lt = left.text.trim()
                if lt == "⌊" or lt == "⌈" { return none }
              }
            }
            let k = parts.len() - 1
            while k >= 0 {
              let child = parts.at(k)
              if child.func() != source-space { stack.push(child) }
              k -= 1
            }
          } else {
            stack.push(inner)
          }
        } else if f == math.op {
          if node.text.func() == text {
            let op-name = node.text.text.trim()
            if op-name in source-functions {
              tokens.push(op-name)
              if with-meta { names.push(op-name) }
            } else { return none }
          } else {
            return none
          }
        } else {
          return none
        }
      }
    }
  }
  if tokens.len() == 0 { return none }
  if with-meta { (tokens, names, has-bar, eq-count, has-to, has-struct, paren-depth) } else { tokens }
}

// Regexes are compiled once here; building one costs about 1.6 ms per call.
let tokenize-name = "[\\p{L}°℃℉ℏ₂☉][\\p{L}0-9°℃℉ℏ₂☉]*(?:_[\\p{L}0-9°℃℉ℏ₂☉]+)*"
let tokenize-symbolic = "⟦[^⟦⟧]+⟧"
let tokenize-math-symbol = math-symbol-prefix + "[^" + math-symbol-prefix + math-symbol-suffix + "]+" + math-symbol-suffix
let tokenize-dotted-name = "[A-Za-z][A-Za-z0-9]*(?:\\.[A-Za-z0-9]+)+"
let tokenize-raw-symbol = "[\\p{S}\\p{P}]\\p{M}*"
let tokenize-pattern() = regex("(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?|" + tokenize-symbolic + "|" + tokenize-math-symbol + "|\"" + tokenize-name + "\"|" + tokenize-dotted-name + "|" + tokenize-name + "|:=|[=(),;+*/^+\\-]|" + tokenize-raw-symbol)
let tokenize-raw-only() = regex("^" + tokenize-raw-symbol + "$")
// Cache symbol normalization by token rather than by the entire expression.
let normalized-token(token) = {
  if token in operator-tokens { return token }
  let head = token.first()
  if head in digit-chars { return token }
  if head == "\"" and token.len() >= 2 and token.ends-with("\"") { return token }
  if head == text-unit-prefix and token.len() >= 2 and token.ends-with(text-unit-suffix) { return token }
  if head == math-symbol-prefix and token.ends-with(math-symbol-suffix) { return token }
  if head in ascii-letters {
    if (token.len() == 1 or "_" in token or token in variable-symbols
      or token in source-functions or token in units) {
      return token
    }
    if resolve-unit(token) != none { return token }
    let entry = typst-symbol-catalog().at(token, default: none)
    return if entry != none { normalized-symbol(token, value: entry) } else { token }
  }
  if token in units or resolve-unit(token) != none { return token }
  if tokenize-raw-only() in token {
    normalized-symbol-value(token)
  } else {
    token
  }
}

// The ASCII subset avoids building the Unicode matcher's large scratch space
// for ordinary equations. Non-ASCII input keeps the complete tokenizer.
let non-ascii-pattern() = regex("[^\\x00-\\x7f]")
let ascii-token-name = "[A-Za-z][A-Za-z0-9]*(?:_[A-Za-z0-9]+)*"
let ascii-tokenize-pattern() = regex("(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)(?:[eE][+-]?[0-9]+)?|\"" + ascii-token-name + "\"|" + tokenize-dotted-name + "|" + ascii-token-name + "|:=|[[:punct:]]")

let token-matches(source) = source.matches(if non-ascii-pattern() in source { tokenize-pattern() } else { ascii-tokenize-pattern() })

let tokenize(source) = {
  let tokens = ()
  let cursor = 0
  for found in token-matches(source) {
    if source.slice(cursor, found.start).trim() != "" {
      panic("math-once calculate: unsupported syntax near `" + source.slice(cursor, found.start) + "`")
    }
    tokens.push(normalized-token(found.text))
    cursor = found.end
  }
  if source.slice(cursor).trim() != "" {
    panic("math-once calculate: unsupported syntax near `" + source.slice(cursor) + "`")
  }
  if tokens.len() == 0 { panic("math-once calculate: expression must not be empty") }
  tokens
}

let is-number(token) = if token.len() == 0 {
  false
} else {
  let head = token.first()
  if head in digit-chars { true } else if head == "." { token.len() > 1 and number-pattern() in token } else { false }
}
let is-whole-number(token) = token.len() > 0 and token.first() in digit-chars and "." not in token and "e" not in token and "E" not in token
let is-name(token) = if token.len() == 0 or token in operator-tokens {
  false
} else {
  let head = token.first()
  if head in ascii-letters {
    "." not in token
  } else if head in digit-chars or head == "\"" or head == text-unit-prefix or head == math-symbol-prefix or head == "." {
    false
  } else {
    name-pattern() in token
  }
}

// Count written decimal places, including trailing zeros and scientific notation.
let input-decimal-places(token) = {
  if "e" not in token and "E" not in token {
    let dot = token.position(".")
    return if dot == none { 0 } else { token.len() - dot - 1 }
  }
  let parts = token.replace("E", "e").split("e")
  let mantissa = parts.first()
  let dot = mantissa.position(".")
  let places = if dot == none { 0 } else { mantissa.len() - dot - 1 }
  let exponent = if parts.len() > 1 { int(parts.last()) } else { 0 }
  calc.max(0, places - exponent)
}

let multiplication-operators = ("*": true, "×": true, "/": true)
let unary-preceding-tokens = (
  "(": true, "+": true, "-": true, ",": true, ";": true, "=": true,
  "*": true, "×": true, "/": true,
)

let precision-is-unit-token(token, scope, aliases, unloaded) = (
  (token.len() >= 2 and token.starts-with("\"") and token.ends-with("\""))
  or (token.starts-with(text-unit-prefix) and token.ends-with(text-unit-suffix))
  or (is-name(token) and token not in scope and token not in unloaded
    and resolve-unit-with-aliases(token, aliases: aliases) != none)
)

let precision-exact-factor(tokens, index, scope, aliases, unloaded) = {
  let after = index + 1
  if after < tokens.len() and precision-is-unit-token(tokens.at(after), scope, aliases, unloaded) { return false }
  // Look through unary signs and parentheses around the literal alone, as
  // in `(1)/(3)`, `x / (-2)`, or `-(2) * v`.
  let before = index - 1
  while before >= 0 {
    let token = tokens.at(before)
    if (token == "+" or token == "-") and (before == 0 or tokens.at(before - 1) in unary-preceding-tokens) {
      before -= 1
    } else if token == "(" and after < tokens.len() and tokens.at(after) == ")" {
      // A function argument such as the `30` in `sin(30)` is an input.
      if before > 0 and is-name(tokens.at(before - 1)) { return false }
      before -= 1
      after += 1
    } else {
      break
    }
  }
  // A whole number times or per a unit is a measurement too: `(12) m`,
  // `( 3 ) * m` from a stored function body, `3 / s`, `12 * (m^2)`, or
  // `"kg" * 3`. A unit after another value belongs to that value, so the 12
  // in `1.5 m * 12` is a count.
  if after < tokens.len() and precision-is-unit-token(tokens.at(after), scope, aliases, unloaded) { return false }
  if after + 1 < tokens.len() and tokens.at(after) in multiplication-operators {
    let operand = after + 1
    while operand < tokens.len() and tokens.at(operand) == "(" { operand += 1 }
    if operand < tokens.len() and precision-is-unit-token(tokens.at(operand), scope, aliases, unloaded) { return false }
  }
  if before >= 1 and tokens.at(before) in multiplication-operators {
    let unit-index = before - 1
    while unit-index >= 0 and tokens.at(unit-index) == ")" { unit-index -= 1 }
    // Step over the unit's power, as in `m^2`, `m^(2)`, or `m^-2`.
    let probe = unit-index
    while probe >= 0 {
      let pt = tokens.at(probe)
      if is-number(pt) or pt == "(" or pt == "+" or pt == "-" { probe -= 1 } else { break }
    }
    if probe >= 1 and probe < unit-index and tokens.at(probe) == "^" {
      unit-index = probe - 1
      while unit-index >= 0 and tokens.at(unit-index) == ")" { unit-index -= 1 }
    }
    if unit-index >= 0 and precision-is-unit-token(tokens.at(unit-index), scope, aliases, unloaded) {
      let previous = unit-index - 1
      while previous >= 0 and tokens.at(previous) == "(" { previous -= 1 }
      let owned = (previous >= 0 and (is-number(tokens.at(previous)) or tokens.at(previous) == ")"
        or (is-name(tokens.at(previous)) and not precision-is-unit-token(tokens.at(previous), scope, aliases, unloaded))))
      if not owned { return false }
    }
  }
  if before >= 0 and tokens.at(before) in multiplication-operators { return true }
  if after >= tokens.len() { return false }
  let next = tokens.at(after)
  // Implicit multiplication: `2 x`, `3 (x + 1)`, or `1/(3 m)`.
  (next in multiplication-operators or next == "("
    or (is-name(next) and not precision-is-unit-token(next, scope, aliases, unloaded)))
}

// Leading zeros are placeholders; written trailing zeros express precision.
let input-significant-digits(token) = {
  if "e" not in token and "E" not in token and not token.starts-with("0") and not token.starts-with(".") {
    return if "." in token { token.len() - 1 } else { token.len() }
  }
  let mantissa = token.replace("E", "e").split("e").first().replace(".", "")
  let meaningful = mantissa.replace(leading-zeros-pattern(), "")
  calc.max(1, meaningful.len())
}

// Compute both automatic precision modes in a single pass, skipping numeric
// literals inside exponents and exact whole-number formula constants.
let calculate-input-precision(tokens, scope, aliases, unloaded, prepared-scope: none) = {
  let active-scope = if prepared-scope != none { prepared-scope } else { scope }
  let use-prepared = prepared-scope != none
  let min-places = none
  let min-sig = none
  let exponent-end = -1
  let index = 0
  let count = tokens.len()
  while index < count {
    let token = tokens.at(index)
    if token == "^" and index >= exponent-end {
      let next = index + 1
      while next < count and (tokens.at(next) == "+" or tokens.at(next) == "-") { next += 1 }
      // A function exponent such as `abs(2)` includes its argument list.
      if next + 1 < count and tokens.at(next + 1) == "(" and (tokens.at(next).first() in ascii-letters or leading-letter-pattern() in tokens.at(next)) {
        next += 1
      }
      if next < count and tokens.at(next) == "(" {
        let depth = 0
        while next < count {
          let t = tokens.at(next)
          if t == "(" { depth += 1 }
          else if t == ")" {
            depth -= 1
            if depth == 0 { break }
          }
          next += 1
        }
      }
      exponent-end = next + 1
      index += 1
      continue
    }
    let head = token.first()
    if head in digit-chars or (head == "." and token.len() > 1 and number-pattern() in token) {
      if index < exponent-end {
        index += 1
        continue
      }
      let has-dot = "." in token
      let has-exp = "e" in token or "E" in token
      if not has-dot and not has-exp {
        let prev-tok = if index > 0 { tokens.at(index - 1) } else { none }
        let next-tok = if index + 1 < count { tokens.at(index + 1) } else { none }
        let trivially-not-exact = (
          (index == 0
            or (prev-tok == "(" and next-tok != ")")
            or ((prev-tok == "+" or prev-tok == "-") and index >= 2 and tokens.at(index - 2) not in unary-preceding-tokens))
          and (next-tok == none or next-tok == "+" or next-tok == "-" or next-tok == "^" or next-tok == "," or next-tok == ")"))
        if not trivially-not-exact and precision-exact-factor(tokens, index, active-scope, aliases, unloaded) {
          index += 1
          continue
        }
      }
      let p = if not has-exp {
        if not has-dot { 0 } else { token.len() - token.position(".") - 1 }
      } else {
        input-decimal-places(token)
      }
      let s = if not has-exp and head != "0" and head != "." {
        if has-dot { token.len() - 1 } else { token.len() }
      } else {
        input-significant-digits(token)
      }
      if min-places == none or p < min-places { min-places = p }
      if min-sig == none or s < min-sig { min-sig = s }
    } else if token in active-scope {
      if use-prepared {
        let item = prepared-scope.at(token)
        let p = item.in-d
        let s = item.in-s
        if p != none and (min-places == none or p < min-places) { min-places = p }
        if s != none and (min-sig == none or s < min-sig) { min-sig = s }
      } else {
        let item = scope.at(token)
        if type(item) in (int, float, decimal) {
          let p = input-decimal-places(str(item))
          let s = input-significant-digits(str(calc.abs(item)))
          if min-places == none or p < min-places { min-places = p }
          if min-sig == none or s < min-sig { min-sig = s }
        } else if type(item) == dictionary and "exact" in item and not item.at("exact-constant", default: false) {
          let p = if "input-digits" in item { item.input-digits }
            else if "digits" in item { item.digits }
            else { input-decimal-places(str(item.exact)) }
          let s = if "input-significant-digits" in item { item.input-significant-digits }
            else { input-significant-digits(str(calc.abs(item.exact))) }
          if min-places == none or p < min-places { min-places = p }
          if min-sig == none or s < min-sig { min-sig = s }
        }
      }
    }
    index += 1
  }
  (if min-places == none { 4 } else { min-places },
    if min-sig == none { 4 } else { min-sig })
}

let valid-auto-digits(auto-digits) = auto-digits in ("decimal", "significant")
let auto-digits-message = "auto-digits must be decimal or significant"
// Typst's rounding only takes whole numbers of places; anything else would stop
// compilation with an internal type error.
let valid-digits(digits) = (digits == none or digits == auto or type(digits) == int
  or (type(digits) == dictionary and digits.keys() == ("significant",)
    and (digits.significant == auto or type(digits.significant) == int)))
let digits-message = "digits must be auto or a whole number"

// Unset digits (`none`) follow the rounding mode: significant mode rounds
// automatically, decimal mode keeps the long-standing default of 4 places.
let default-digits(digits, auto-digits) = if digits != none { digits } else if auto-digits == "significant" { auto } else { 4 }

// Carry the automatic mode through scalar, paired, and structure evaluation.
let automatic-precision(digits, auto-digits) = {
  if not valid-auto-digits(auto-digits) { panic("math-once: " + auto-digits-message) }
  if not valid-digits(digits) { panic("math-once: " + digits-message) }
  let digits = default-digits(digits, auto-digits)
  if digits == auto and auto-digits == "significant" { (significant: auto) } else { digits }
}

let is-quoted-unit(token) = token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2
let quoted-unit-name(token) = token.slice(1, token.len() - 1)
let is-text-unit(token) = token.starts-with(text-unit-prefix) and token.ends-with(text-unit-suffix) and token.len() >= 2
let text-unit-name(token) = token.slice(text-unit-prefix.len(), token.len() - text-unit-suffix.len())
// Spelled-out ohm units, including prefixed forms such as `kohm`, display as Ω.
let unit-display-name(name) = if name.ends-with("ohm") and resolve-unit(name) != none {
  name.slice(0, name.len() - 3) + "Ω"
} else {
  name
}
let multiplication-atom(token) = (
  is-number(token) or is-name(token)
  or (token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2)
  or (token.starts-with(text-unit-prefix) and token.ends-with(text-unit-suffix) and token.len() >= 2)
)
let can-end(token) = token == ")" or multiplication-atom(token)
let can-start(token) = token == "(" or multiplication-atom(token)

let add-implicit-multiplication(tokens) = {
  let result = ()
  let previous = none
  let previous-can-end = false
  for token in tokens {
    let atom = if token in operator-tokens {
      false
    } else {
      let head = token.first()
      if head in digit-chars {
        true
      } else if head in ascii-letters {
        "." not in token
      } else if head == "\"" {
        token.len() >= 2 and token.ends-with("\"")
      } else if head == text-unit-prefix {
        token.len() >= 2 and token.ends-with(text-unit-suffix)
      } else if head == "." {
        token.len() > 1 and number-pattern() in token
      } else if head == math-symbol-prefix {
        false
      } else {
        name-pattern() in token
      }
    }
    if (previous-can-end and (atom or token == "(")
      and not (token == "(" and previous in source-functions)) {
      result.push("*")
    }
    result.push(token)
    previous = token
    previous-can-end = atom or token == ")"
  }
  result
}

let degree-tokens = (
  deg: true, degree: true, degrees: true, "°": true,
  "\"deg\"": true, "\"degree\"": true, "\"degrees\"": true, "\"°\"": true,
)
let is-degree-token(token, scope: (:), aliases: (:)) = {
  if token not in degree-tokens { return false }
  let name = if token.starts-with("\"") { quoted-unit-name(token) } else { token }
  name not in scope and name not in aliases
}

let unit-gap(tokens, aliases: (:)) = {
  if tokens.len() > 0 and is-degree-token(tokens.first(), aliases: aliases) { h(0em) } else { h(0.2em) }
}

// Convert scalar absolute-value bars to the evaluator's abs(...) function.
// A bar can only open where an operand is expected, which leaves conditional,
// divisibility, determinant, and other infix bar notation display-only.
let absolute-value-tokens(tokens) = {
  if "|" not in tokens { return tokens }
  let result = ()
  let depth = 0
  let expects-operand = true
  for token in tokens {
    if token == "|" {
      if depth > 0 and not expects-operand {
        result.push(")")
        depth -= 1
        expects-operand = false
      } else if expects-operand {
        result.push("abs")
        result.push("(")
        depth += 1
        expects-operand = true
      } else {
        return none
      }
    } else {
      result.push(token)
      expects-operand = token in ("(", ",", "+", "-", "*", "×", "/", "^", "=", ":=")
    }
  }
  if depth == 0 { result } else { none }
}

let rendered-operator-names = cas-functions + inverse-trigonometric-names + (atan2: true)
let point-name-pattern() = regex("^[A-Z]{2,}$")
let plain-display-number-pattern() = regex("^[+-]?(?:[0-9]+(?:\\.[0-9]*)?|\\.[0-9]+)$")

// Rewrite `log(x, b)` as `log _ (b) (x)` so the base renders as a subscript.
let subscript-log-tokens(tokens) = {
  // Drop redundant outer parentheses, e.g. `((32))` from `log_4(32)`.
  let unwrap(part) = {
    while part.len() >= 2 and part.first() == "(" and part.last() == ")" {
      let depth = 0
      let whole = true
      for (position, token) in part.enumerate() {
        if token == "(" { depth += 1 }
        if token == ")" { depth -= 1 }
        if depth == 0 and position < part.len() - 1 { whole = false; break }
      }
      if not whole { break }
      part = part.slice(1, part.len() - 1)
    }
    part
  }
  let result = ()
  let index = 0
  while index < tokens.len() {
    if tokens.at(index) == "log" and tokens.at(index + 1, default: none) == "(" {
      let depth = 0
      let comma = none
      let close = none
      for position in range(index + 1, tokens.len()) {
        let token = tokens.at(position)
        if token == "(" { depth += 1 }
        else if token == ")" {
          depth -= 1
          if depth == 0 { close = position; break }
        } else if token == "," and depth == 1 and comma == none { comma = position }
      }
      if comma != none and close != none {
        let inner = subscript-log-tokens(tokens.slice(index + 2, comma))
        let base = subscript-log-tokens(tokens.slice(comma + 1, close))
        result += ("log", "_", "(") + unwrap(base) + (")", "(") + unwrap(inner) + (")",)
        index = close + 1
        continue
      }
    }
    result.push(tokens.at(index))
    index += 1
  }
  result
}

// Memoized unit tokenizer with an O(1) fast path for single catalog units.
let unit-tokens-of(unit) = {
  if unit in units { return (unit,) }
  if (" " not in unit and "/" not in unit and "*" not in unit and "^" not in unit
    and "(" not in unit and "\"" not in unit and text-unit-prefix not in unit
    and resolve-unit(unit) != none) {
    (unit,)
  } else {
    tokenize(unit)
  }
}

// Extract only the variable names from `scope` that appear in `tokens` so
// `render-tokens` never hashes full result dictionaries.
let render-scope-names(tokens, scope) = {
  if scope.len() == 0 { return (:) }
  let names = (:)
  for token in tokens {
    if token in scope and token not in names {
      names.insert(token, true)
    }
  }
  names
}

// Pre-allocated math content atoms shared across native rendering.
let sym-dot = source-symbol("⋅")
let sym-plus = source-symbol("+")
let sym-minus = source-symbol("−")
let sym-times = source-symbol("×")
let sym-eq = source-symbol("=")
let sym-lparen = source-symbol("(")
let sym-rparen = source-symbol(")")
let math-space = [ ]
let eq-sep = h(0.25em) + math.eq + h(0.25em)
let unit-space = h(0.2em)
let native-infix-ops = (
  "*": sym-dot,
  "+": sym-plus,
  "-": sym-minus,
  "×": sym-times,
  "=": sym-eq,
)

// These atoms have exactly the same content trees as their math source, so
// common equations do not need to invoke the math source compiler.
let is-native-number(token) = (
  token.len() > 0
  and token.first() in digit-chars
  and not token.ends-with(".")
  and "e" not in token
  and "E" not in token
)
let native-math-fns = (
  sqrt: none,
  sin: math.sin,
  cos: math.cos,
  tan: math.tan,
  ln: math.ln,
)
let native-variable-part(part) = if part in variable-symbols {
  source-symbol(variable-symbols.at(part))
} else if part.len() == 1 and part not in digit-chars {
  source-symbol(part)
} else { text(part) }
let native-variable(token) = {
  if "_" not in token {
    return if token in variable-symbols { source-symbol(variable-symbols.at(token)) } else { text(token) }
  }
  let parts = token.split("_")
  if parts.len() > 2 { return none }
  let p0 = parts.at(0)
  let p1 = parts.at(1)
  if ("e" in p0 or "E" in p0) and number-pattern() in p0 { return none }
  if ("e" in p1 or "E" in p1) and number-pattern() in p1 { return none }
  let c0 = if p0.len() == 1 and p0 not in digit-chars { source-symbol(p0) }
    else if p0 in variable-symbols { source-symbol(variable-symbols.at(p0)) }
    else { text(p0) }
  let c1 = if p1.len() == 1 and p1 not in digit-chars { source-symbol(p1) }
    else if p1 in variable-symbols { source-symbol(variable-symbols.at(p1)) }
    else { text(p1) }
  math.attach(c0, b: c1)
}
let native-atom(token, variable, alias) = {
  if is-native-number(token) { return text(token) }
  if token == "*" { return sym-dot }
  if token in degree-tokens or token in source-functions or token.starts-with("arrow_") { return none }
  if is-quoted-unit(token) {
    let name = quoted-unit-name(token)
    if name not in units and (name.len() < 2 or "_" in name or resolve-unit(name) == none) { return none }
    return math.upright(text(if name.ends-with("ohm") { name.slice(0, name.len() - 3) + "Ω" } else { name }))
  }
  if not is-name(token) { return none }
  if alias { return math.upright(text(token)) }
  if variable { return native-variable(token) }
  if token == "meter" or token == "metre" { return math.upright(text("m")) }
  if token in units or (token.len() >= 2 and "_" not in token and resolve-unit(token) != none) {
    return math.upright(text(if token.ends-with("ohm") { token.slice(0, token.len() - 3) + "Ω" } else { token }))
  }
  native-variable(token)
}

let native-power(base, exponent) = if base.func() == math.attach {
  math.attach(base.base, b: base.b, t: exponent)
} else { math.attach(base, t: exponent) }

// Compact item tags: 0=op, 1=atom, 2=group (lazy lr: content=none, extra=inner),
// 3=powed, 4=dived, 5=pow, 6=div.
let native-reduce-items(items, has-pow, has-div) = {
  let count = items.len()
  if count == 0 { return none }
  if count == 1 {
    let it = items.first()
    return if it.at(0) == 2 { math.lr(sym-lparen + it.at(2) + sym-rparen) } else { it.at(1) }
  }
  let current = items
  // Pass 1: bind powers `^`.
  if has-pow {
    let after-pow = ()
    let i = 0
    while i < count {
      let item = current.at(i)
      if item.at(0) == 5 {
        if after-pow.len() == 0 or i + 1 >= count { return none }
        if i + 2 < count and current.at(i + 2).at(0) == 5 { return none }
        let base-item = after-pow.pop()
        let exp-item = current.at(i + 1)
        let bk = base-item.at(0)
        let ek = exp-item.at(0)
        if bk != 1 and bk != 2 { return none }
        if ek != 2 and not (ek == 1 and not exp-item.at(2)) { return none }
        let base-content = if bk == 2 { math.lr(sym-lparen + base-item.at(2) + sym-rparen) } else { base-item.at(1) }
        let exp-content = if ek == 2 { exp-item.at(2) } else { exp-item.at(1) }
        after-pow.push((3, native-power(base-content, exp-content), false))
        i += 2
      } else {
        after-pow.push(item)
        i += 1
      }
    }
    current = after-pow
    count = current.len()
    if count == 1 {
      let it = current.first()
      return if it.at(0) == 2 { math.lr(sym-lparen + it.at(2) + sym-rparen) } else { it.at(1) }
    }
  }
  // Pass 2: bind fractions `/`.
  if has-div {
    let after-div = ()
    let i = 0
    while i < count {
      let item = current.at(i)
      if item.at(0) == 6 {
        if after-div.len() == 0 or i + 1 >= count { return none }
        if i + 2 < count and current.at(i + 2).at(0) == 6 { return none }
        let num-item = after-div.pop()
        let den-item = current.at(i + 1)
        let nk = num-item.at(0)
        let dk = den-item.at(0)
        if nk != 1 and nk != 2 and nk != 3 { return none }
        if dk != 1 and dk != 2 and dk != 3 { return none }
        let num-content = if nk == 2 { num-item.at(2) } else { num-item.at(1) }
        let den-content = if dk == 2 { den-item.at(2) } else { den-item.at(1) }
        after-div.push((4, math.frac(num-content, den-content), false))
        i += 2
      } else {
        after-div.push(item)
        i += 1
      }
    }
    current = after-div
    count = current.len()
    if count == 1 {
      let it = current.first()
      return if it.at(0) == 2 { math.lr(sym-lparen + it.at(2) + sym-rparen) } else { it.at(1) }
    }
  }
  // Pass 3: join sequence with math spaces except after glued prefixes.
  let first = current.first()
  let body = if first.at(0) == 2 { math.lr(sym-lparen + first.at(2) + sym-rparen) } else { first.at(1) }
  let prev-glued = first.at(0) == 0 and first.at(2) == true
  let j = 1
  while j < count {
    let cur = current.at(j)
    if not prev-glued { body += math-space }
    body += if cur.at(0) == 2 { math.lr(sym-lparen + cur.at(2) + sym-rparen) } else { cur.at(1) }
    prev-glued = cur.at(0) == 0 and cur.at(2) == true
    j += 1
  }
  body
}

let native-render-tokens(tokens, scope, aliases) = {
  let count = tokens.len()
  if count == 0 { return none }
  let has-aliases = aliases.len() > 0
  let has-scope = scope.len() > 0
  let items = ()
  let has-pow = false
  let has-div = false
  let stack = ()
  let index = 0
  while index < count {
    let token = tokens.at(index)
    let op = native-infix-ops.at(token, default: none)
    if op != none {
      items.push((0, op, false))
      index += 1
    } else if token == "(" {
      stack.push((none, items, has-pow, has-div))
      items = ()
      has-pow = false
      has-div = false
      index += 1
    } else if token == ")" {
      if stack.len() == 0 { return none }
      let ic = items.len()
      let inner = if ic == 1 {
        let only = items.first()
        if only.at(0) == 2 { math.lr(sym-lparen + only.at(2) + sym-rparen) } else { only.at(1) }
      } else if not has-pow and not has-div and ic > 1 {
        let first = items.first()
        let b = if first.at(0) == 2 { math.lr(sym-lparen + first.at(2) + sym-rparen) } else { first.at(1) }
        let prev-glued = first.at(0) == 0 and first.at(2) == true
        let j = 1
        while j < ic {
          let cur = items.at(j)
          if not prev-glued { b += math-space }
          b += if cur.at(0) == 2 { math.lr(sym-lparen + cur.at(2) + sym-rparen) } else { cur.at(1) }
          prev-glued = cur.at(0) == 0 and cur.at(2) == true
          j += 1
        }
        b
      } else {
        native-reduce-items(items, has-pow, has-div)
      }
      if inner == none { return none }
      let (fn-name, parent-items, parent-pow, parent-div) = stack.pop()
      if fn-name == none {
        parent-items.push((2, none, inner))
      } else if fn-name == "sqrt" {
        parent-items.push((1, math.sqrt(inner), false))
      } else {
        let wrapped = math.lr(sym-lparen + inner + sym-rparen)
        let fn-sym = native-math-fns.at(fn-name)
        if index + 1 < count and tokens.at(index + 1) == "^" {
          parent-items.push((0, fn-sym, true))
          parent-items.push((1, wrapped, false))
        } else {
          parent-items.push((1, fn-sym + wrapped, false))
        }
      }
      items = parent-items
      has-pow = parent-pow
      has-div = parent-div
      index += 1
    } else if token == "^" {
      let bound = false
      if items.len() > 0 {
        let bk = items.last().at(0)
        if bk == 1 or bk == 2 {
          if (index + 3 < count and tokens.at(index + 1) == "(" and tokens.at(index + 3) == ")"
            and not (index + 4 < count and tokens.at(index + 4) == "^")) {
            let et = tokens.at(index + 2)
            if et.first() in digit-chars and not et.ends-with(".") and "e" not in et and "E" not in et {
              let base-item = items.pop()
              let base-c = if bk == 2 { math.lr(sym-lparen + base-item.at(2) + sym-rparen) } else { base-item.at(1) }
              items.push((3, native-power(base-c, text(et)), false))
              index += 4
              bound = true
            }
          } else if (index + 1 < count and not (index + 2 < count and tokens.at(index + 2) == "^")) {
            let et = tokens.at(index + 1)
            if et.first() in digit-chars and not et.ends-with(".") and "e" not in et and "E" not in et {
              let base-item = items.pop()
              let base-c = if bk == 2 { math.lr(sym-lparen + base-item.at(2) + sym-rparen) } else { base-item.at(1) }
              items.push((3, native-power(base-c, text(et)), false))
              index += 2
              bound = true
            }
          }
        }
      }
      if not bound {
        items.push((5, none, false))
        has-pow = true
        index += 1
      }
    } else if token == "/" {
      items.push((6, none, false))
      has-div = true
      index += 1
    } else if token in native-math-fns and index + 1 < count and tokens.at(index + 1) == "(" {
      stack.push((token, items, has-pow, has-div))
      items = ()
      has-pow = false
      has-div = false
      index += 2
    } else {
      let head = token.first()
      if head in digit-chars {
        if not token.ends-with(".") and "e" not in token and "E" not in token {
          items.push((1, text(token), false))
          index += 1
        } else {
          return none
        }
      } else if head in ascii-letters {
        if ("." in token or token in degree-tokens or token in source-functions
          or token.starts-with("arrow_")) { return none }
        let has-sub = "_" in token
        let atom = if has-aliases and token in aliases {
          math.upright(text(token))
        } else if has-scope and token in scope {
          if not has-sub {
            if token in variable-symbols { source-symbol(variable-symbols.at(token)) } else { text(token) }
          } else if token.len() >= 3 and token.slice(1).first() == "_" {
            let sub = token.slice(2)
            if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
              math.attach(source-symbol(head), b: text(sub))
            } else { native-variable(token) }
          } else { native-variable(token) }
        } else if token == "meter" or token == "metre" {
          math.upright(text("m"))
        } else if token in units or (token.len() >= 2 and not has-sub and resolve-unit(token) != none) {
          math.upright(text(if token.ends-with("ohm") { token.slice(0, token.len() - 3) + "Ω" } else { token }))
        } else if not has-sub {
          if token in variable-symbols { source-symbol(variable-symbols.at(token)) } else { text(token) }
        } else if token.len() >= 3 and token.slice(1).first() == "_" {
          let sub = token.slice(2)
          if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
            math.attach(source-symbol(head), b: text(sub))
          } else { native-variable(token) }
        } else {
          native-variable(token)
        }
        if atom == none { return none }
        items.push((1, atom, has-sub))
        index += 1
      } else if head == "\"" and token.len() >= 2 and token.ends-with("\"") and token not in degree-tokens {
        let uname = token.slice(1, token.len() - 1)
        if uname in units or (uname.len() >= 2 and "_" not in uname and resolve-unit(uname) != none) {
          items.push((1, math.upright(text(if uname.ends-with("ohm") { uname.slice(0, uname.len() - 3) + "Ω" } else { uname })), false))
          index += 1
        } else {
          return none
        }
      } else if token.len() > 1 and (head == "-" or head == "\u{2212}") {
        let rest = if head == "-" { token.slice(1) } else { token.slice(3) }
        if rest.len() == 0 or rest.first() not in digit-chars or rest.ends-with(".") or "e" in rest or "E" in rest { return none }
        items.push((0, sym-minus, true))
        items.push((1, text(rest), false))
        index += 1
      } else {
        let atom = native-atom(token, has-scope and token in scope, has-aliases and token in aliases)
        if atom == none { return none }
        items.push((1, atom, "_" in token))
        index += 1
      }
    }
  }
  if stack.len() != 0 { return none }
  let ic = items.len()
  if not has-pow and not has-div and ic > 0 {
    let first = items.first()
    let body = if first.at(0) == 2 { math.lr(sym-lparen + first.at(2) + sym-rparen) } else { first.at(1) }
    if ic == 1 { return body }
    let prev-glued = first.at(0) == 0 and first.at(2) == true
    let j = 1
    while j < ic {
      let cur = items.at(j)
      if not prev-glued { body += math-space }
      body += if cur.at(0) == 2 { math.lr(sym-lparen + cur.at(2) + sym-rparen) } else { cur.at(1) }
      prev-glued = cur.at(0) == 0 and cur.at(2) == true
      j += 1
    }
    return body
  }
  native-reduce-items(items, has-pow, has-div)
}

let render-tokens(tokens, scope: (:), aliases: (:)) = {
  let count = tokens.len()
  if count > 0 {
    // Fast flat path: single pass without stack/tuple allocations for
    // expressions that contain no parentheses, powers, fractions, or functions.
    if "(" not in tokens and "/" not in tokens and "^" not in tokens {
      let has-aliases = aliases.len() > 0
      let has-scope = scope.len() > 0
      let body = none
      let flat = true
      let index = 0
      while index < count {
        let token = tokens.at(index)
        let piece = native-infix-ops.at(token, default: none)
        if piece == none {
          let head = token.first()
          if head in digit-chars {
            if not token.ends-with(".") and "e" not in token and "E" not in token {
              piece = text(token)
            } else {
              flat = false
              break
            }
          } else if head in ascii-letters {
            if ("." in token or token in degree-tokens or token in source-functions
              or token.starts-with("arrow_")) {
              flat = false
              break
            }
            let has-sub = "_" in token
            if has-aliases and token in aliases {
              piece = math.upright(text(token))
            } else if has-scope and token in scope {
              piece = if not has-sub {
                if token in variable-symbols { source-symbol(variable-symbols.at(token)) } else { text(token) }
              } else if token.len() >= 3 and token.slice(1).first() == "_" {
                let sub = token.slice(2)
                if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
                  math.attach(source-symbol(head), b: text(sub))
                } else { native-variable(token) }
              } else { native-variable(token) }
            } else if token == "meter" or token == "metre" {
              piece = math.upright(text("m"))
            } else if token in units or (token.len() >= 2 and not has-sub and resolve-unit(token) != none) {
              piece = math.upright(text(if token.ends-with("ohm") {
                token.slice(0, token.len() - 3) + "Ω"
              } else { token }))
            } else if not has-sub {
              piece = if token in variable-symbols { source-symbol(variable-symbols.at(token)) } else { text(token) }
            } else if token.len() >= 3 and token.slice(1).first() == "_" {
              let sub = token.slice(2)
              if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
                piece = math.attach(source-symbol(head), b: text(sub))
              } else { piece = native-variable(token) }
            } else {
              piece = native-variable(token)
            }
          } else if head == "\"" and token.len() >= 2 and token.ends-with("\"") and token not in degree-tokens {
            let uname = token.slice(1, token.len() - 1)
            if uname in units or (uname.len() >= 2 and "_" not in uname and resolve-unit(uname) != none) {
              piece = math.upright(text(if uname.ends-with("ohm") { uname.slice(0, uname.len() - 3) + "Ω" } else { uname }))
            } else {
              flat = false
              break
            }
          } else if token == ")" {
            flat = false
            break
          } else if token.len() > 1 and (head == "-" or head == "\u{2212}") {
            let rest = if head == "-" { token.slice(1) } else { token.slice(3) }
            if rest.len() > 0 and rest.first() in digit-chars and not rest.ends-with(".") and "e" not in rest and "E" not in rest {
              piece = sym-minus + text(rest)
            } else {
              flat = false
              break
            }
          } else {
            piece = native-atom(token, has-scope and token in scope, has-aliases and token in aliases)
          }
        }
        if piece == none {
          flat = false
          break
        }
        body = if body == none { piece } else { body + math-space + piece }
        index += 1
      }
      if flat and body != none { return body }
    }
    if count == 7 and aliases.len() == 0 and tokens.at(0) == "(" and tokens.at(2) == ")" and tokens.at(3) == "/" and tokens.at(4) == "(" and tokens.at(6) == ")" {
      let t1 = tokens.at(1)
      let t5 = tokens.at(5)
      let h1 = t1.first()
      let h5 = t5.first()
      if (h1 in ascii-letters and h5 in ascii-letters
        and "." not in t1 and "." not in t5
        and t1 not in degree-tokens and t5 not in degree-tokens
        and t1 not in source-functions and t5 not in source-functions
        and not t1.starts-with("arrow_") and not t5.starts-with("arrow_")) {
        let a1 = if t1.len() >= 3 and t1.slice(1).first() == "_" and t1 not in units {
          let sub = t1.slice(2)
          if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
            math.attach(source-symbol(h1), b: text(sub))
          } else { none }
        } else if "_" not in t1 and t1 in scope {
          if t1 in variable-symbols { source-symbol(variable-symbols.at(t1)) } else { text(t1) }
        } else { none }
        let a5 = if a1 != none {
          if t5.len() >= 3 and t5.slice(1).first() == "_" and t5 not in units {
            let sub = t5.slice(2)
            if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
              math.attach(source-symbol(h5), b: text(sub))
            } else { none }
          } else if "_" not in t5 and t5 in scope {
            if t5 in variable-symbols { source-symbol(variable-symbols.at(t5)) } else { text(t5) }
          } else { none }
        } else { none }
        if a1 != none and a5 != none { return math.frac(a1, a5) }
      }
    }
    if count == 1 and plain-display-number-pattern() in tokens.first() {
      return eval(tokens.first(), mode: "math").body
    }
    if count > 1 {
      let native = native-render-tokens(tokens, scope, aliases)
      if native != none { return native }
    }
  }
  // Give magnitudes real paired delimiters so they scale with column vectors.
  // Leave unpaired/infix bars (such as a conditional) untouched.
  let absolute = absolute-value-tokens(tokens)
  if absolute != none { tokens = absolute }
  if "log" in tokens { tokens = subscript-log-tokens(tokens) }
  let absolute-opens = ()
  let absolute-closes = ()
  let parentheses = ()
  for (index, token) in (if "abs" in tokens { tokens } else { () }).enumerate() {
    if token == "(" {
      let magnitude = tokens.at(index - 1, default: none) == "abs"
      parentheses.push(magnitude)
      if magnitude { absolute-opens.push(index) }
    } else if token == ")" and parentheses.len() > 0 {
      if parentheses.pop() { absolute-closes.push(index) }
    }
  }
  let render-variable(token) = if "_" in token {
    let parts = token.split("_")
    let render-part(part) = if part in variable-symbols {
      part
    } else if part.len() == 1 or (number-pattern() in part) {
      part
    } else {
      "\"" + part + "\""
    }
    render-part(parts.first()) + parts.slice(1).map(part => "_" + render-part(part)).join("")
  } else if token in variable-symbols {
    token
  } else {
    "\"" + token + "\""
  }

  let rendered = ()
  for (index, token) in tokens.enumerate() {
    rendered.push(if index in absolute-opens {
      "lr(|"
    } else if index in absolute-closes {
      "|)"
    } else if token == "abs" and index + 1 in absolute-opens {
      ""
    } else if (token.starts-with(math-symbol-prefix) and token.ends-with(math-symbol-suffix)) {
      let payload = math-symbol-payload(token)
      if payload.starts-with(":") {
        "class(\"normal\", " + repr(payload.slice(1)) + ")"
      } else {
        payload
      }
    } else if (token.starts-with(text-unit-prefix) and token.ends-with(text-unit-suffix) and token.len() >= 2) {
      "upright(\"" + text-unit-name(token) + "\")"
    } else if (token in degree-tokens and (if token.starts-with("\"") { token.slice(1, token.len() - 1) } else { token }) not in scope and (if token.starts-with("\"") { token.slice(1, token.len() - 1) } else { token }) not in aliases) {
      "degree"
    } else if (token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2) {
      let name = quoted-unit-name(token)
      let symbol-tokens = tokenize(name)
      if resolve-unit(name) == none and name in variable-symbols {
        name
      } else if (symbol-tokens.len() == 1 and is-math-symbol(symbol-tokens.first())) {
        render-tokens(symbol-tokens, scope: scope, aliases: aliases)
      } else {
        "upright(\"" + unit-display-name(name) + "\")"
      }
    } else if (name-pattern() in token) {
      if (token in rendered-operator-names
        and index + 1 < tokens.len()
        and tokens.at(index + 1) == "(") {
        "op(\"" + token + "\")"
      } else if token in math-functions {
        token
      } else if token == "vec" {
        "vec"
      } else if token in ("matrix", "mat") {
        "mat"
      } else if token.starts-with("arrow_") {
        let name = token.slice(6)
        let parts = name.split("_")
        // Draw point names such as `AB` as italic letters under one arrow.
        if point-name-pattern() in parts.first() and parts.first() not in variable-symbols {
          let points = parts.first().clusters().join(" ")
          let rest = parts.slice(1)
          "arrow(" + points + ")" + if rest.len() > 0 { "_" + render-variable(rest.join("_")) } else { "" }
        } else {
          "arrow(" + render-variable(parts.first()) + ")" + if parts.len() > 1 {
            "_" + render-variable(parts.slice(1).join("_"))
          } else { "" }
        }
      } else if token in aliases {
        "upright(\"" + token + "\")"
      } else if token in scope {
        render-variable(token)
      } else if token == "degree" {
        "degree"
      } else if token in ("meter", "metre") {
        "upright(\"m\")"
      } else if resolve-unit(token) != none {
        "upright(\"" + unit-display-name(token) + "\")"
      } else {
        render-variable(token)
      }
    } else if token == "*" {
      "dot"
    } else if token == "±" {
      "plus.minus"
    } else if token == "∓" {
      "minus.plus"
    } else if (number-pattern() in token) and ("e" in token or "E" in token) {
      // Written scientific notation renders as a coefficient times a power of ten.
      let (mantissa, exponent) = token.replace("E", "e").split("e")
      let power = mantissa + " dot 10^(" + str(int(exponent)) + ")"
      // Group it where Typst math would otherwise split the product.
      let neighbors = (tokens.at(index - 1, default: none), tokens.at(index + 1, default: none))
      if neighbors.any(item => item in ("/", "^")) { "(" + power + ")" } else { power }
    } else {
      token
    })
  }
  let source = ""
  for (index, item) in rendered.enumerate() {
    if item == "" { continue }
    if (source != "" and not source.ends-with("lr(|") and item != "|)" and item != "_" and not source.ends-with("_")
      and not (index > 0 and index not in absolute-opens and tokens.at(index - 1) in source-functions and tokens.at(index) == "(")) {
      source += " "
    }
    source += item
  }
  eval(source, mode: "math").body
}

let compact-unit-tokens(tokens) = {
  if "(" not in tokens { return tokens }
  let result = ()
  let index = 0
  while index < tokens.len() {
    if (index + 2 < tokens.len()
      and tokens.at(index) == "("
      and (is-name(tokens.at(index + 1)) or is-quoted-unit(tokens.at(index + 1)) or is-text-unit(tokens.at(index + 1)))
      and tokens.at(index + 2) == ")") {
      result.push(tokens.at(index + 1))
      index += 3
    } else {
      result.push(tokens.at(index))
      index += 1
    }
  }
  result
}

// Typst math fractions wrap their numerator, denominator, and exponents in
// grouping that is absent from the calculator's unit string. Remove only
// grouping that cannot change the value before comparing the two forms.
let comparable-unit-tokens(tokens) = {
  if "(" not in tokens { return tokens }
  let result = ()
  let index = 0
  while index < tokens.len() {
    if tokens.at(index) == "(" {
      let depth = 1
      let closing = index + 1
      while closing < tokens.len() and depth > 0 {
        if tokens.at(closing) == "(" { depth += 1 }
        if tokens.at(closing) == ")" { depth -= 1 }
        closing += 1
      }
      if depth != 0 {
        result.push(tokens.at(index))
        index += 1
        continue
      }
      let inner = comparable-unit-tokens(tokens.slice(index + 1, closing - 1))
      let atomic = inner.len() == 1 and (
        is-number(inner.first())
        or is-name(inner.first())
        or is-quoted-unit(inner.first())
        or is-text-unit(inner.first())
      )
      let atomic-power = (inner.len() == 3
        and (is-name(inner.first()) or is-quoted-unit(inner.first()) or is-text-unit(inner.first()))
        and inner.at(1) == "^"
        and is-number(inner.at(2)))
      if atomic or atomic-power {
        result += inner
      } else {
        result.push("(")
        result += inner
        result.push(")")
      }
      index = closing
    } else {
      result.push(tokens.at(index))
      index += 1
    }
  }
  result
}

let expression-tokens(source) = {
  let tokens = tokenize(source)
  let depth = 0
  for (index, token) in tokens.enumerate() {
    if token == "(" { depth += 1 }
    if token == ")" { depth -= 1 }
    if token in ("to", "=") and depth == 0 {
      return tokens.slice(0, index)
    }
  }
  tokens
}

// `bullet` is the dot product operator for vectors, not a display-only symbol.
let dot-product-token = math-symbol-prefix + "bullet" + math-symbol-suffix
let cross-product-message = "`times` (cross product) requires two vectors with three components"
let dot-product-message = "`bullet` (dot product) requires two vectors with the same number of components"
let is-display-only-token(token) = (token.starts-with(math-symbol-prefix) and token.ends-with(math-symbol-suffix) and token != dot-product-token) or token == "|"

let split-top-level(tokens, separator: ",") = {
  let parts = ()
  let part = ()
  let depth = 0
  for token in tokens {
    if token == "(" { depth += 1 }
    if token == ")" { depth -= 1 }
    if token == separator and depth == 0 {
      parts.push(part)
      part = ()
    } else {
      part.push(token)
    }
  }
  parts.push(part)
  parts
}

let function-definition(source) = {
  let matched = source.match(function-definition-pattern())
  if matched == none { return none }
  let parameters = matched.captures.at(1).split(",").map(item => item.trim())
  if parameters.len() == 0 or parameters.any(item => not (name-pattern() in item)) {
    return none
  }
  let body = matched.captures.at(2).trim()
  let body-tokens = tokenize(body)
  let vector = body-tokens.len() >= 3 and body-tokens.first() == "vec" and body-tokens.at(1) == "(" and body-tokens.last() == ")"
  let matrix = body-tokens.len() >= 3 and body-tokens.first() in ("matrix", "mat") and body-tokens.at(1) == "(" and body-tokens.last() == ")"
  (
    function: true,
    name: matched.captures.at(0),
    parameters: parameters,
    body: body,
    body-tokens: body-tokens,
    vector: vector,
    matrix: matrix,
  )
}

let substitute-function(definition, arguments) = {
  if arguments.len() != definition.parameters.len() {
    return calculation-failure(
      "function `" + definition.name + "` expects " + str(definition.parameters.len())
      + " argument" + if definition.parameters.len() == 1 { "" } else { "s" },
    )
  }
  let substitutions = (:)
  for (parameter, argument) in definition.parameters.zip(arguments) {
    substitutions.insert(parameter, argument)
  }
  let result = ()
  for token in definition.body-tokens {
    if token in substitutions {
      result.push("(")
      result += substitutions.at(token)
      result.push(")")
    } else {
      result.push(token)
    }
  }
  result
}

let expand-function-calls(tokens, scope, stack: (), depth: 0) = {
  if depth > 64 {
    return calculation-failure("stored function expansion exceeded 64 nested calls")
  }
  if "(" not in tokens { return (tokens, false) }
  let result = ()
  let changed = false
  let index = 0
  while index < tokens.len() {
    let token = tokens.at(index)
    let definition = scope.at(token, default: none)
    if (type(definition) == dictionary
      and definition.at("function", default: false)
      and index + 1 < tokens.len()
      and tokens.at(index + 1) == "(") {
      let paren-depth = 1
      let closing = index + 2
      while closing < tokens.len() and paren-depth > 0 {
        if tokens.at(closing) == "(" { paren-depth += 1 }
        if tokens.at(closing) == ")" { paren-depth -= 1 }
        closing += 1
      }
      if paren-depth != 0 { return calculation-failure("missing closing parenthesis in function call") }
      let arguments = split-top-level(tokens.slice(index + 2, closing - 1))
      if token in stack {
        return calculation-failure(
          "recursive stored function cycle: " + (stack + (token,)).join(" -> "),
        )
      }
      let expanded-arguments = ()
      for argument in arguments {
        let expanded-argument = expand-function-calls(
          argument,
          scope,
          stack: stack,
          depth: depth + 1,
        )
        if (type(expanded-argument) == dictionary and "error" in expanded-argument) { return expanded-argument }
        expanded-arguments.push(expanded-argument.first())
      }
      let expanded = substitute-function(definition, expanded-arguments)
      if (type(expanded) == dictionary and "error" in expanded) { return expanded }
      let nested = expand-function-calls(
        expanded,
        scope,
        stack: stack + (token,),
        depth: depth + 1,
      )
      if (type(nested) == dictionary and "error" in nested) { return nested }
      result.push("(")
      result += nested.first()
      result.push(")")
      changed = true
      index = closing
    } else {
      result.push(token)
      index += 1
    }
  }
  (result, changed)
}

let function-call-name(tokens, index) = {
  if index + 1 < tokens.len() and tokens.at(index + 1) == "(" {
    return (tokens.at(index), index + 1)
  }
  if (index + 2 < tokens.len()
    and tokens.at(index) == "arrow"
    and tokens.at(index + 1) == "_"
    and is-name(tokens.at(index + 2))) {
    return ("arrow_" + tokens.at(index + 2), index + 3)
  }
  none
}

let is-vector-result(result) = type(result) == dictionary and result.at("vector", default: false)
let is-matrix-result(result) = type(result) == dictionary and result.at("matrix", default: false)
let is-structure-result(result) = type(result) == dictionary and (result.at("vector", default: false) or result.at("matrix", default: false))

let numeric-scope(scope) = {
  let result = (:)
  for (name, value) in scope {
    let unloaded-marker = type(value) == dictionary and value.at("unloaded", default: false) and "si-value" not in value
    let unit-alias = type(value) == dictionary and value.at("unit-alias", default: false)
    let initial-state-marker = type(value) == dictionary and value.at("initial-state-marker", default: false)
    let stored-function = type(value) == dictionary and value.at("function", default: false)
    let symbolic-result = type(value) == dictionary and value.at("symbolic", default: false)
    let structure-result = (type(value) == dictionary and (value.at("vector", default: false) or value.at("matrix", default: false)))
    if (not unloaded-marker
      and not unit-alias
      and not initial-state-marker
      and not stored-function
      and not symbolic-result
      and not structure-result) {
      result.insert(name, value)
    }
  }
  result
}

let unwrap-tokens(tokens) = {
  while tokens.len() >= 2 and tokens.first() == "(" and tokens.last() == ")" {
    let depth = 0
    let closes-at-end = true
    for (index, token) in tokens.enumerate() {
      if token == "(" { depth += 1 }
      if token == ")" { depth -= 1 }
      if depth == 0 and index < tokens.len() - 1 { closes-at-end = false; break }
    }
    if not closes-at-end { break }
    tokens = tokens.slice(1, tokens.len() - 1)
  }
  tokens
}

let complete-structure-call(tokens) = {
  let depth = 0
  for (index, token) in tokens.slice(1).enumerate() {
    if token == "(" { depth += 1 }
    if token == ")" { depth -= 1 }
    if depth == 0 and index < tokens.len() - 2 { return false }
  }
  depth == 0
}

let vector-components(tokens) = {
  tokens = unwrap-tokens(tokens)
  if (tokens.len() >= 3
  and tokens.first() == "vec"
  and tokens.at(1) == "("
  and tokens.last() == ")"
  and complete-structure-call(tokens)) {
    split-top-level(tokens.slice(2, tokens.len() - 1))
  } else {
    none
  }
}

let matrix-rows(tokens) = {
  tokens = unwrap-tokens(tokens)
  if (tokens.len() >= 3
  and tokens.first() in ("matrix", "mat")
  and tokens.at(1) == "("
  and tokens.last() == ")"
  and complete-structure-call(tokens)) {
    split-top-level(tokens.slice(2, tokens.len() - 1), separator: ";")
      .map(row => split-top-level(row))
  } else {
    none
  }
}

let vector-result(components, source: none) = (
  vector: true,
  components: components,
  values: components.map(component => component.value),
  source: source,
)

let matrix-result(rows, source: none) = (
  matrix: true,
  rows: rows,
  values: rows.map(row => row.map(cell => cell.value)),
  shape: (rows.len(), if rows.len() == 0 { 0 } else { rows.first().len() }),
  source: source,
)

// Intermediate values have no requested unit. When their dimension has several
// names, such as J and Nm, store them in base SI units so later steps convert.
let intermediate-calculation(calculate-fn, source, ..args) = {
  let named = args.named()
  let result = calculate-fn(source, ..named)
  if ((type(result) == dictionary and "error" in result)
    and named.at("unit", default: none) == none
    and result.error.starts-with("ambiguous unit")) {
    for fallback in ("1/s", "m^2/s^2", "kg*m^2/s^2", "cd") {
      named.insert("unit", fallback)
      let retry = calculate-fn(source, ..named)
      if not (type(retry) == dictionary and "error" in retry) { return retry }
    }
  }
  result
}

// `unit` and `size` apply to the final result: a scalar, or each component or
// cell of a vector or matrix. Intermediate results use base SI units.
let structure-operation(calculate-fn, left, operator, right, digits, aliases, unit: none, size: none, final: true) = {
  let left-vector = (type(left) == dictionary and left.at("vector", default: false))
  let right-vector = (type(right) == dictionary and right.at("vector", default: false))
  let left-matrix = (type(left) == dictionary and left.at("matrix", default: false))
  let right-matrix = (type(right) == dictionary and right.at("matrix", default: false))
  let left-structure = left-vector or left-matrix
  let right-structure = right-vector or right-matrix

  let finish(source, scope) = {
    if final {
      calculate-fn(source, digits: digits, scope: scope, unit: unit, size: size, block: false, aliases: aliases, soft: true)
    } else {
      intermediate-calculation(calculate-fn, source, digits: digits, scope: scope, block: false, aliases: aliases, soft: true)
    }
  }
  let combine(a, op, b) = finish("mathonceleft " + op + " mathonceright", (mathonceleft: a, mathonceright: b))
  let structure(result) = {
    if final and (unit != none or size != none) { result.insert("unit-applied", true) }
    result
  }
  let sum-of-products(left-items, right-items) = {
    let scope = (:)
    let terms = ()
    for (index, (a, b)) in left-items.zip(right-items).enumerate() {
      scope.insert("mathoncel" + str(index), a)
      scope.insert("mathoncer" + str(index), b)
      terms.push("mathoncel" + str(index) + " * mathoncer" + str(index))
    }
    finish(terms.join(" + "), scope)
  }

  // `times` is the cross product only between two vectors.
  if operator == "×" and not (left-vector and right-vector) { operator = "*" }

  // A dot product yields a scalar that later operators may combine further.
  if not left-structure and not right-structure and operator in ("+", "-", "*", "/", "^") {
    return combine(left, operator, right)
  }
  if operator == "^" {
    return calculation-failure("vectors and matrices cannot be raised to a power")
  }

  if operator == dot-product-token {
    if not (left-vector and right-vector) or left.components.len() != right.components.len() {
      return calculation-failure(dot-product-message)
    }
    return sum-of-products(left.components, right.components)
  }

  if operator == "×" {
    if left.components.len() != 3 or right.components.len() != 3 {
      return calculation-failure(cross-product-message)
    }
    let scope = (:)
    for index in range(3) {
      scope.insert("mathoncel" + str(index), left.components.at(index))
      scope.insert("mathoncer" + str(index), right.components.at(index))
    }
    // Each component is one calculation so `unit:` can name its output unit.
    let components = ()
    for (i, j) in ((1, 2), (2, 0), (0, 1)) {
      let result = finish(
        "mathoncel" + str(i) + " * mathoncer" + str(j) + " - mathoncel" + str(j) + " * mathoncer" + str(i),
        scope,
      )
      if (type(result) == dictionary and "error" in result) { return result }
      components.push(result)
    }
    return structure(vector-result(components))
  }

  if operator in ("+", "-") {
    if left-vector and right-vector {
      if left.components.len() != right.components.len() {
        return calculation-failure("vectors must have the same number of components")
      }
      let components = ()
      for (a, b) in left.components.zip(right.components) {
        let result = combine(a, operator, b)
        if (type(result) == dictionary and "error" in result) { return result }
        components.push(result)
      }
      return structure(vector-result(components))
    }
    if left-matrix and right-matrix {
      if left.shape != right.shape {
        return calculation-failure("matrices must have the same shape")
      }
      let rows = ()
      for (left-row, right-row) in left.rows.zip(right.rows) {
        let row = ()
        for (a, b) in left-row.zip(right-row) {
          let result = combine(a, operator, b)
          if (type(result) == dictionary and "error" in result) { return result }
          row.push(result)
        }
        rows.push(row)
      }
      return structure(matrix-result(rows))
    }
    return calculation-failure("`" + operator + "` requires two vectors or two matrices of the same kind")
  }

  if operator == "/" {
    if not left-structure or right-structure {
      return calculation-failure("only a vector or matrix divided by a scalar is supported")
    }
    if left-vector {
      let components = ()
      for component in left.components {
        let result = combine(component, "/", right)
        if (type(result) == dictionary and "error" in result) { return result }
        components.push(result)
      }
      return structure(vector-result(components))
    }
    let rows = ()
    for source-row in left.rows {
      let row = ()
      for cell in source-row {
        let result = combine(cell, "/", right)
        if (type(result) == dictionary and "error" in result) { return result }
        row.push(result)
      }
      rows.push(row)
    }
    return structure(matrix-result(rows))
  }

  if operator != "*" {
    return calculation-failure("structural values support only `+`, `-`, `*`, and `/`")
  }

  if not left-structure and right-structure {
    if right-vector {
      let components = ()
      for component in right.components {
        let result = combine(left, "*", component)
        if (type(result) == dictionary and "error" in result) { return result }
        components.push(result)
      }
      return structure(vector-result(components))
    }
    let rows = ()
    for source-row in right.rows {
      let row = ()
      for cell in source-row {
        let result = combine(left, "*", cell)
        if (type(result) == dictionary and "error" in result) { return result }
        row.push(result)
      }
      rows.push(row)
    }
    return structure(matrix-result(rows))
  }

  if left-structure and not right-structure {
    if left-vector {
      let components = ()
      for component in left.components {
        let result = combine(component, "*", right)
        if (type(result) == dictionary and "error" in result) { return result }
        components.push(result)
      }
      return structure(vector-result(components))
    }
    let rows = ()
    for source-row in left.rows {
      let row = ()
      for cell in source-row {
        let result = combine(cell, "*", right)
        if (type(result) == dictionary and "error" in result) { return result }
        row.push(result)
      }
      rows.push(row)
    }
    return structure(matrix-result(rows))
  }

  if left-vector and right-vector {
    return calculation-failure("vector multiplication with `*` is ambiguous; use `bullet` for the dot product or `times` for the cross product")
  }

  if left-matrix and right-vector {
    if left.shape.last() != right.components.len() {
      return calculation-failure("matrix columns must match vector components")
    }
    let components = ()
    for row in left.rows {
      let result = sum-of-products(row, right.components)
      if (type(result) == dictionary and "error" in result) { return result }
      components.push(result)
    }
    return structure(vector-result(components))
  }

  if left-vector and right-matrix {
    if left.components.len() != right.shape.first() {
      return calculation-failure("vector components must match matrix rows")
    }
    let components = ()
    for column in range(right.shape.last()) {
      let result = sum-of-products(left.components, right.rows.map(row => row.at(column)))
      if (type(result) == dictionary and "error" in result) { return result }
      components.push(result)
    }
    return structure(vector-result(components))
  }

  if left.shape.last() != right.shape.first() {
    return calculation-failure("left matrix columns must match right matrix rows")
  }
  let rows = ()
  for left-row in left.rows {
    let row = ()
    for column in range(right.shape.last()) {
      let result = sum-of-products(left-row, right.rows.map(source-row => source-row.at(column)))
      if (type(result) == dictionary and "error" in result) { return result }
      row.push(result)
    }
    rows.push(row)
  }
  structure(matrix-result(rows))
}

let top-level-structure-operator(tokens) = {
  let depth = 0
  let best-precedence = 99
  let best-index = none
  for (index, token) in tokens.enumerate() {
    if token == "(" { depth += 1 }
    if token == ")" { depth -= 1 }
    let unary = index == 0 or tokens.at(index - 1) in ("(", ",", ";", "+", "-", "*", "×", "/", "^", dot-product-token)
    if depth == 0 and token in ("+", "-", "*", "×", "/", "^", dot-product-token) and not unary {
      let precedence = if token in ("+", "-") { 1 } else if token == "^" { 3 } else { 2 }
      // Powers are right-associative, so the first top-level `^` splits.
      if precedence < best-precedence or (precedence <= best-precedence and token != "^") {
        best-precedence = precedence
        best-index = index
      }
    }
  }
  best-index
}

let evaluate-structure(calculate-fn, tokens, digits, scope, aliases, unloaded, strict-units: false, unit: none, size: none, final: true, implicit: false) = {
  // A user-supplied scope can contain an entry named "*". When it does,
  // check inserted multiplication tokens for structures too.
  if implicit and "*" in scope {
    tokens = add-implicit-multiplication(tokens)
    implicit = false
  }
  let has-structure = dot-product-token in tokens
  if not has-structure {
    for token in tokens {
      if token in ("vec", "mat", "matrix") { has-structure = true; break }
      let item = scope.at(token, default: none)
      if type(item) == dictionary and (item.at("vector", default: false) or item.at("matrix", default: false)) {
        has-structure = true
        break
      }
    }
  }
  if not has-structure { return none }
  if implicit { tokens = add-implicit-multiplication(tokens) }
  tokens = unwrap-tokens(tokens)
  let scalar-scope = numeric-scope(scope)
  let components = vector-components(tokens)
  if components != none {
    if components.len() == 0 or components.any(component => component.len() == 0) {
      return calculation-failure("a vector must contain at least one component")
    }
    let results = ()
    for component in components {
      let result = calculate-fn(
        component.join(" "),
        digits: digits,
        scope: scalar-scope,
        block: false,
        unloaded: unloaded,
        aliases: aliases,
        strict-units: strict-units,
        soft: true,
      )
      if (type(result) == dictionary and "error" in result) { return result }
      if result.at("alternatives", default: false) {
        return calculation-failure("paired plus/minus results are not supported inside a vector")
      }
      results.push(result)
    }
    return vector-result(results, source: tokens.join(" "))
  }

  let rows = matrix-rows(tokens)
  if rows != none {
    if rows.len() == 0 or rows.any(row => row.len() == 0) {
      return calculation-failure("a matrix must contain at least one cell")
    }
    if rows.any(row => row.any(cell => cell.len() == 0)) {
      return calculation-failure("matrix cells must not be empty")
    }
    let columns = rows.first().len()
    if rows.any(row => row.len() != columns) {
      return calculation-failure("all matrix rows must have the same number of cells")
    }
    let result-rows = ()
    for source-row in rows {
      let result-row = ()
      for cell in source-row {
        let result = calculate-fn(
          cell.join(" "),
          digits: digits,
          scope: scalar-scope,
          block: false,
          unloaded: unloaded,
          aliases: aliases,
          strict-units: strict-units,
          soft: true,
        )
        if (type(result) == dictionary and "error" in result) { return result }
        if result.at("alternatives", default: false) {
          return calculation-failure("paired plus/minus results are not supported inside a matrix")
        }
        result-row.push(result)
      }
      result-rows.push(result-row)
    }
    return matrix-result(result-rows, source: tokens.join(" "))
  }

  if tokens.len() == 1 {
    let stored = scope.at(tokens.first(), default: none)
    if (type(stored) == dictionary and (stored.at("vector", default: false) or stored.at("matrix", default: false))) { return stored }
  }

  let operator-index = top-level-structure-operator(tokens)
  if operator-index != none {
    let left-tokens = tokens.slice(0, operator-index)
    let right-tokens = tokens.slice(operator-index + 1)
    let left = evaluate-structure(calculate-fn, left-tokens, digits, scope, aliases, unloaded, strict-units: strict-units, final: false)
    if (type(left) == dictionary and "error" in left) { return left }
    let right = evaluate-structure(calculate-fn, right-tokens, digits, scope, aliases, unloaded, strict-units: strict-units, final: false)
    if (type(right) == dictionary and "error" in right) { return right }
    if left == none and right == none { return none }
    if left == none {
      left = intermediate-calculation(
        calculate-fn, left-tokens.join(" "), digits: digits, scope: scalar-scope, block: false,
        unloaded: unloaded, aliases: aliases, strict-units: strict-units, soft: true,
      )
      if (type(left) == dictionary and "error" in left) { return left }
    }
    if right == none {
      right = intermediate-calculation(
        calculate-fn, right-tokens.join(" "), digits: digits, scope: scalar-scope, block: false,
        unloaded: unloaded, aliases: aliases, strict-units: strict-units, soft: true,
      )
      if (type(right) == dictionary and "error" in right) { return right }
    }
    // A bare whole number that scales a vector or matrix, as in `v * 2`, is an
    // exact constant just like the `2` in the scalar product `2 * x`.
    if tokens.at(operator-index) in multiplication-operators {
      let constant(side-tokens) = {
        let inner = side-tokens
        while inner.len() >= 2 {
          if inner.len() >= 3 and inner.first() == "(" and inner.last() == ")" {
            inner = inner.slice(1, -1)
          } else if inner.first() in ("+", "-") {
            inner = inner.slice(1)
          } else {
            break
          }
        }
        inner.len() == 1 and integer-pattern() in inner.first()
      }
      if type(left) == dictionary and "exact" in left and constant(left-tokens) { left.insert("exact-constant", true) }
      if type(right) == dictionary and "exact" in right and constant(right-tokens) { right.insert("exact-constant", true) }
    }
    return structure-operation(
      calculate-fn, left, tokens.at(operator-index), right, digits, aliases, unit: unit, size: size, final: final,
    )
  }

  // Evaluate vector-derived scalar arguments before applying scalar functions.
  if tokens.len() >= 4 and tokens.first() in math-functions and tokens.first() not in ("atan2", "root", "log") and tokens.at(1) == "(" and tokens.last() == ")" {
    let argument-tokens = unwrap-tokens(tokens.slice(1))
    if argument-tokens != tokens.slice(1) {
      let argument = evaluate-structure(calculate-fn, argument-tokens, digits, scope, aliases, unloaded, strict-units: strict-units, final: false)
      if (type(argument) == dictionary and "error" in argument) { return argument }
      if (type(argument) == dictionary and argument.at("matrix", default: false)) {
        return calculation-failure(tokens.first() + " requires a scalar" + if tokens.first() == "abs" { " or vector, not a matrix" } else { ", not a matrix" })
      }
      if (type(argument) == dictionary and argument.at("vector", default: false)) and tokens.first() == "abs" {
        let component-scope = (:)
        let terms = ()
        for (index, component) in argument.components.enumerate() {
          let name = "mathoncenorm" + str(index)
          component-scope.insert(name, component)
          terms.push(name + "^2")
        }
        let source = "sqrt(" + terms.join(" + ") + ")"
        return if final {
          calculate-fn(
            source, digits: digits, scope: component-scope, unit: unit, size: size,
            block: false, aliases: aliases, strict-units: strict-units, soft: true,
          )
        } else {
          intermediate-calculation(
            calculate-fn, source, digits: digits, scope: component-scope,
            block: false, aliases: aliases, strict-units: strict-units, soft: true,
          )
        }
      }
      if argument != none and not (type(argument) == dictionary and (argument.at("vector", default: false) or argument.at("matrix", default: false))) {
        let source = tokens.first() + "(mathonceargument)"
        return if final {
          calculate-fn(
            source, digits: digits, scope: (mathonceargument: argument), unit: unit, size: size,
            block: false, aliases: aliases, strict-units: strict-units, soft: true,
          )
        } else {
          intermediate-calculation(
            calculate-fn, source, digits: digits, scope: (mathonceargument: argument),
            block: false, aliases: aliases, strict-units: strict-units, soft: true,
          )
        }
      }
    }
  }

  if tokens.len() > 1 and tokens.first() == "-" {
    let inner = evaluate-structure(calculate-fn, tokens.slice(1), digits, scope, aliases, unloaded, strict-units: strict-units, final: false)
    if (type(inner) == dictionary and "error" in inner) { return inner }
    if inner != none {
      let minus-one = calculate-fn("-1", digits: digits, block: false, soft: true)
      return structure-operation(calculate-fn, minus-one, "*", inner, digits, aliases, unit: unit, size: size, final: final)
    }
  }

  if dot-product-token in tokens {
    return calculation-failure(dot-product-message)
  }
  if tokens.any(token => is-structure-result(scope.at(token, default: none))) {
    return calculation-failure("vectors and matrices support only `+`, `-`, `*`, `bullet`, `times`, and scalar division")
  }
  none
}

let paired-sign-branches(tokens) = (
  tokens.map(token => if token == "±" { "+" } else if token == "∓" { "-" } else { token }),
  tokens.map(token => if token == "±" { "-" } else if token == "∓" { "+" } else { token }),
)

let calculate-expanded(calculate-fn, tokens, digits, scope, unit, size, block, unloaded, aliases, strict-units: false, render: true) = {
  let result = evaluate-structure(
    calculate-fn,
    tokens,
    digits,
    scope,
    aliases,
    unloaded,
    strict-units: strict-units,
    unit: unit,
    size: size,
    implicit: true,
  )
  if result == none {
    return calculate-fn(
      tokens.join(" "),
      digits: digits,
      scope: numeric-scope(scope),
      unit: unit,
      size: size,
      block: block,
      unloaded: unloaded,
      aliases: aliases,
      strict-units: strict-units,
      soft: true,
      render: render,
      prepared-tokens: tokens,
    )
  }
  if (type(result) == dictionary and "error" in result) { return result }
  if ((type(result) == dictionary and (result.at("vector", default: false) or result.at("matrix", default: false))) and (unit != none or size != none)
    and not result.at("unit-applied", default: false)) {
    return calculation-failure("unit and size are not supported for a whole vector or matrix result")
  }
  if type(result) == dictionary and "unit-applied" in result { let _ = result.remove("unit-applied") }
  result
}

let equivalent-tokens(left, right) = {
  left = comparable-unit-tokens(left)
  right = comparable-unit-tokens(right)
  let count = left.len()
  if count != right.len() { return false }
  let index = 0
  while index < count {
    let left-token = left.at(index)
    let right-token = right.at(index)
    if left-token == right-token {
      index += 1
      continue
    }
    if is-number(left-token) and is-number(right-token) {
      if float(left-token) != float(right-token) { return false }
    } else if (left-token.starts-with("\"") and left-token.ends-with("\"") and left-token.len() >= 2) and quoted-unit-name(left-token) == right-token {
      index += 1
      continue
    } else if (right-token.starts-with("\"") and right-token.ends-with("\"") and right-token.len() >= 2) and quoted-unit-name(right-token) == left-token {
      index += 1
      continue
    } else {
      return false
    }
    index += 1
  }
  true
}

// Keep very large and very small displayed values readable. Calculations still
// retain and use their complete exact value; this only changes equation output.
let display-number-tokens(value, exact: none, digits: none, significant-digits: none) = {
  if exact == none { exact = value }
  let magnitude = calc.abs(float(exact))
  if significant-digits != none {
    // Use the rounded magnitude, including carry into the next decade.
    let rounded-magnitude = calc.abs(float(value))
    digits = if rounded-magnitude == 0 { significant-digits - 1 } else {
      significant-digits - 1 - int(calc.floor(calc.log(rounded-magnitude, base: 10)))
    }
  }
  if magnitude == 0 or (magnitude >= 0.0001 and magnitude < 1000000000) {
    let rendered = str(value)
    // Ignore a few floating-point ulps from unit conversion or arithmetic.
    // Only real rounding should force trailing decimal places.
    let rounding-noise = calc.max(calc.abs(value), magnitude) * 8.881784197001252e-16
    if digits != none and digits > 0 and (significant-digits != none or calc.abs(value - exact) > rounding-noise) {
      let dot = rendered.position(".")
      let decimal-places = if dot == none { 0 } else { rendered.len() - dot - 1 }
      if decimal-places < digits {
        rendered += if decimal-places == 0 { "." } else { "" }
        rendered += "0" * (digits - decimal-places)
      }
    }
    return (rendered,)
  }

  let normalized = magnitude
  let exponent = 0
  while normalized >= 10 {
    normalized /= 10
    exponent += 1
  }
  while normalized < 1 {
    normalized *= 10
    exponent -= 1
  }
  if exact < 0 { normalized = -normalized }

  // Scientific output applies display precision to the coefficient. Bare
  // values without a precision setting retain the ten-decimal noise guard.
  let coefficient-digits = if significant-digits != none { significant-digits - 1 } else if digits == none { 10 } else { digits }
  if significant-digits != none { digits = coefficient-digits }
  let coefficient = calc.round(normalized, digits: coefficient-digits)
  if calc.abs(coefficient) >= 10 {
    coefficient /= 10
    exponent += 1
  }
  // Keep the requested coefficient precision visible even for exact values.
  let rendered = str(coefficient)
  if digits != none and digits > 0 {
    let dot = rendered.position(".")
    let decimal-places = if dot == none { 0 } else { rendered.len() - dot - 1 }
    if decimal-places < digits {
      rendered += if decimal-places == 0 { "." } else { "" }
      rendered += "0" * (digits - decimal-places)
    }
  }
  let exponent-tokens = if exponent < 0 {
    ("-", str(-exponent))
  } else {
    (str(exponent),)
  }
  (rendered, "*", "10", "^", "(") + exponent-tokens + (")",)
}

let is-scientific-size-unit(unit) = unit != none and "10^(" in unit
let result-unit-source(result) = result.at("unit-source", default: result.unit)

let result-tokens(result) = {
  let tokens = display-number-tokens(
    result.value,
    exact: result.at("exact", default: result.value),
    digits: result.at("digits", default: none),
    significant-digits: result.at("significant-digits", default: none),
  )
  let unit = result.at("unit-source", default: result.unit)
  if unit != none {
    if is-scientific-size-unit(unit) { tokens.push("*") }
    tokens += unit-tokens-of(unit)
  }
  tokens
}

// Retokenize displayed components so negative values use the same separate
// minus and number tokens as the written expression.
let structure-equivalent(tokens, result) = {
  if (type(result) == dictionary and result.at("vector", default: false)) {
    let components = vector-components(tokens)
    return (components != none
      and components.len() == result.components.len()
      and components.zip(result.components).all(((tokens, component)) =>
        equivalent-tokens(tokens, tokenize(result-tokens(component).join(" ")))))
  }
  if (type(result) == dictionary and result.at("matrix", default: false)) {
    let rows = matrix-rows(tokens)
    return (rows != none
      and rows.len() == result.rows.len()
      and rows.zip(result.rows).all(((tokens-row, result-row)) =>
        tokens-row.len() == result-row.len()
        and tokens-row.zip(result-row).all(((tokens, cell)) =>
          equivalent-tokens(tokens, tokenize(result-tokens(cell).join(" "))))))
  }
  false
}

let render-scalar-parts(num-tokens, unit, unit-tokens, aliases: (:), show-unit: true) = {
  if show-unit and is-scientific-size-unit(unit) {
    render-tokens(num-tokens + ("*",) + unit-tokens, aliases: aliases)
  } else {
    let body = if num-tokens.len() == 1 {
      let num = num-tokens.first()
      let head = num.first()
      if head in digit-chars and not num.ends-with(".") and "e" not in num and "E" not in num {
        text(num)
      } else if num.len() > 1 and (head == "-" or head == "\u{2212}") {
        let rest = if head == "-" { num.slice(1) } else { num.slice(3) }
        if rest.len() > 0 and rest.first() in digit-chars and not rest.ends-with(".") and "e" not in rest and "E" not in rest {
          sym-minus + text(rest)
        } else {
          render-tokens(num-tokens)
        }
      } else {
        render-tokens(num-tokens)
      }
    } else {
      render-tokens(num-tokens)
    }
    if show-unit and unit != none {
      if (unit-tokens.len() == 1
        and unit not in degree-tokens
        and unit not in aliases
        and unit != "meter" and unit != "metre"
        and unit in units) {
        body += unit-space + math.upright(text(if unit.ends-with("ohm") {
          unit.slice(0, unit.len() - 3) + "Ω"
        } else { unit }))
      } else {
        body += unit-gap(unit-tokens, aliases: aliases) + render-tokens(unit-tokens, aliases: aliases)
      }
    }
    body
  }
}

let render-result(result, aliases: (:), show-unit: true) = {
  if result.at("alternatives", default: false) {
    return result.branches.map(branch => render-result(branch, aliases: aliases, show-unit: show-unit)).join(
      h(0.25em) + render-tokens((math-symbol-token("or"),)) + h(0.25em),
    )
  }
  if result.at("vector", default: false) {
    let children = result.components.map(component => render-result(component, aliases: aliases, show-unit: show-unit))
    return math.vec(..children)
  }
  if result.at("matrix", default: false) {
    let rows = result.rows.map(row => row.map(cell => render-result(cell, aliases: aliases, show-unit: show-unit)))
    return math.mat(..rows)
  }
  let num-tokens = display-number-tokens(
    result.value,
    exact: result.at("exact", default: result.value),
    digits: result.at("digits", default: none),
    significant-digits: result.at("significant-digits", default: none),
  )
  let unit = result.at("unit-source", default: result.unit)
  let unit-tokens = if show-unit and unit != none { unit-tokens-of(unit) } else { () }
  render-scalar-parts(num-tokens, unit, unit-tokens, aliases: aliases, show-unit: show-unit)
}

let built-in-constants = (e: calc.e, pi: calc.pi)
let is-built-in-constant(name) = name in built-in-constants

// A built-in constant still holding its standard value (not an unloaded and
// reassigned name) stays a symbol unless constants are substituted.
let kept-constant(token, scope, substitute-constants) = (
  not substitute-constants
  and token in built-in-constants
  and type(scope.at(token, default: none)) != dictionary
)

let expand-variables(tokens, scope, substitute-constants: false, subs: (:), subs-only: false) = {
  if subs-only {
    if subs.len() == 0 { return (tokens, false) }
    let expanded = ()
    let changed = false
    let count = tokens.len()
    let index = 0
    while index < count {
      let token = tokens.at(index)
      if token not in subs {
        expanded.push(token)
        index += 1
        continue
      }
      let previous = if index > 0 { tokens.at(index - 1) } else { none }
      let implicit-product = index > 0 and (previous == ")" or (previous not in operator-tokens and can-end(previous)))
      if implicit-product { expanded.push("*") }
      let substituted = subs.at(token)
      let first-sub = substituted.first()
      let negative = first-sub.starts-with("-") or first-sub.starts-with("\u{2212}")
      let compound = substituted.len() > 1
      let next-token = if index + 1 < count { tokens.at(index + 1) } else { none }
      let follows-operator = index > 0 and previous in ("+", "-", "*", "×", "/", "^")
      if ((negative or compound)
        and (next-token == "^"
          or (compound and next-token == "/")
          or (index > 0 and (previous == "/" or previous == "^"))
          or (negative and (follows-operator or implicit-product)))) {
        substituted = ("(",) + substituted + (")",)
      }
      expanded += substituted
      if next-token != none and (next-token == "(" or (next-token not in operator-tokens and can-start(next-token))) {
        if next-token not in subs { expanded.push("*") }
      }
      changed = true
      index += 1
    }
    return (expanded, changed)
  }
  if scope.len() == 0 { return (tokens, false) }
  let has-subs = subs.len() > 0
  let expanded = ()
  let changed = false
  let count = tokens.len()
  let index = 0
  while index < count {
    let token = tokens.at(index)
    if token not in scope {
      expanded.push(token)
      index += 1
      continue
    }
    let head = token.first()
    let is-tok-name = if token in operator-tokens { false }
      else if head in ascii-letters { "." not in token }
      else if head in digit-chars or head == "\"" or head == text-unit-prefix or head == math-symbol-prefix or head == "." { false }
      else { name-pattern() in token }
    if not is-tok-name {
      expanded.push(token)
      index += 1
      continue
    }
    let item = scope.at(token)
    let is-kept = not substitute-constants and token in built-in-constants and type(item) != dictionary
    if (not is-kept
      and not (type(item) == dictionary and (
        (item.at("unloaded", default: false) and "si-value" not in item)
        or item.at("unit-alias", default: false)
        or item.at("symbolic", default: false)
        or item.at("vector", default: false)
        or item.at("matrix", default: false)
        or item.at("function", default: false)
      ))) {
      let previous = if index > 0 { tokens.at(index - 1) } else { none }
      let implicit-product = index > 0 and (previous == ")" or (previous not in operator-tokens and can-end(previous)))
      if implicit-product {
        expanded.push("*")
      }
      let substituted = if has-subs and token in subs {
        subs.at(token)
      } else if type(item) == dictionary and "value" in item {
        let value-tokens = display-number-tokens(
          item.value,
          exact: item.at("exact", default: item.value),
          digits: item.at("digits", default: none),
          significant-digits: item.at("significant-digits", default: none),
        )
        let item-unit = item.at("unit-source", default: item.unit)
        if item-unit != none {
          if item-unit in units { value-tokens.push(item-unit) } else { value-tokens += unit-tokens-of(item-unit) }
        }
        value-tokens
      } else {
        (str(item),)
      }
      // Group a value where the written equation would otherwise read
      // differently: `x^2` with x = -3 is (-3)^2, not -3^2, and a value with
      // a unit or a power of ten is one base, exponent, or denominator.
      // Typst writes negative numbers with the Unicode minus sign.
      let first-sub = substituted.first()
      let negative = first-sub.starts-with("-") or first-sub.starts-with("\u{2212}")
      let compound = substituted.len() > 1
      let next-token = if index + 1 < count { tokens.at(index + 1) } else { none }
      let follows-operator = index > 0 and previous in ("+", "-", "*", "×", "/", "^")
      if ((negative or compound)
        and (next-token == "^"
          or (compound and next-token == "/")
          or (index > 0 and (previous == "/" or previous == "^"))
          or (negative and (follows-operator or implicit-product)))) {
        substituted = ("(",) + substituted + (")",)
      }
      expanded += substituted
      if next-token != none and (next-token == "(" or (next-token not in operator-tokens and can-start(next-token))) {
        let next-is-sub = next-token in scope and is-name(next-token) and not (
          not substitute-constants and next-token in built-in-constants and type(scope.at(next-token)) != dictionary
        )
        if not next-is-sub { expanded.push("*") }
      }
      changed = true
    } else {
      expanded.push(token)
    }
    index += 1
  }
  (expanded, changed)
}

let is-unloaded(item) = type(item) == dictionary and item.at("unloaded", default: false) == true
let is-unloaded-marker(item) = is-unloaded(item) and "si-value" not in item
let is-unit-alias(item) = type(item) == dictionary and item.at("unit-alias", default: false)
let is-stored-function(item) = type(item) == dictionary and item.at("function", default: false)
let is-symbolic-result(item) = type(item) == dictionary and item.at("symbolic", default: false)
let is-symbolic-expression(item) = is-symbolic-result(item) and item.at("symbolic-kind", default: none) == "expression"
let is-renamed-unit(item) = is-unloaded(item) and type(item) == dictionary and item.at("renamed-unit", default: false)
let initial-state-marker-name = "math-once--initial-state"
let is-initial-state-marker(item) = type(item) == dictionary and item.at("initial-state-marker", default: false)
let is-stored-variable(item) = (
  not is-unloaded-marker(item)
  and not (type(item) == dictionary and item.at("unit-alias", default: false))
  and not (type(item) == dictionary and item.at("function", default: false))
  and not is-initial-state-marker(item)
)

// Recognize the deliberately small, task-oriented CAS surface accepted by the
// builder. CAS expressions are dimensionless; unit-aware arithmetic continues
// to use the native evaluator below.
let symbolic-call(tokens) = {
  if (tokens.len() < 3
    or tokens.first() not in cas-functions
    or tokens.at(1) != "("
    or tokens.last() != ")") { return none }

  let depth = 0
  for (index, token) in tokens.slice(1).enumerate() {
    if token == "(" { depth += 1 }
    if token == ")" { depth -= 1 }
    if depth < 0 or (depth == 0 and index < tokens.len() - 2) { return none }
  }
  if depth != 0 { return none }

  (
    operation: tokens.first(),
    arguments: split-top-level(tokens.slice(2, tokens.len() - 1)),
    tokens: tokens,
  )
}

let symbolic-token-name(token) = if (token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2) {
  quoted-unit-name(token)
} else {
  token
}

let symbolic-source(tokens) = {
  let normalized = tokens.map(symbolic-token-name)
  let result = ()
  for (index, token) in normalized.enumerate() {
    if (index > 0
      and can-end(normalized.at(index - 1))
      and can-start(token)
      and not (is-name(normalized.at(index - 1)) and token == "(")) {
      result.push("*")
    }
    result.push(token)
  }
  result.join(" ")
}

let symbolic-name-argument(tokens, operation) = {
  if tokens.len() != 1 or not is-name(symbolic-token-name(tokens.first())) {
    return calculation-failure(operation + ": the variable must be a single name")
  }
  symbolic-token-name(tokens.first())
}

let load-cas() = {
  import "@preview/typcas:0.2.3": cas
  cas
}

let symbolic-expression(tokens, scope, cas) = {
  if tokens.len() == 0 {
    return calculation-failure("CAS arguments must not be empty")
  }

  let names = tokens.map(symbolic-token-name)
  let expression = cas.parse(symbolic-source(tokens))
  for (name, item) in scope {
    if name not in names { continue }

    let replacement = none
    if is-symbolic-expression(item) {
      replacement = item.expression
    } else if is-symbolic-result(item) {
      return calculation-failure(
        "`" + name + "` is a set of solutions and cannot be used as one expression",
      )
    } else if type(item) in (int, float) {
      replacement = item
    } else if type(item) == decimal {
      replacement = float(item)
    } else if type(item) == dictionary and "exact" in item {
      if (item.at("dimensions", default: zero-dim-dict) != zero-dim-dict
        or item.at("custom-units", default: (:)).len() > 0
        or item.at("unit", default: none) != none) {
        return calculation-failure(
          "`" + name + "` has a unit; CAS expressions must be dimensionless",
        )
      }
      replacement = float(item.exact)
    }

    if replacement != none {
      let substituted = cas.substitute(expression, name, replacement)
      if not cas.ok(substituted) {
        return calculation-failure("CAS substitution failed: " + cas.error-message(substituted))
      }
      expression = cas.expr-of(substituted)
    }
  }
  expression
}

let symbolic-result(call, scope) = {
  let cas = load-cas()
  let operation = call.operation
  let arguments = call.arguments
  let expected = if operation in ("simplify",) {
    "one expression"
  } else if operation in ("diff", "integrate") {
    "an expression and a variable"
  } else if operation == "solve" {
    "an expression and a variable, or a left side, right side, and variable"
  } else if operation == "factor" {
    "an expression and optionally a variable"
  } else if operation == "limit" {
    "an expression, a variable, and a target"
  } else {
    "an expression, a variable, a center, and a non-negative integer order"
  }
  let valid-arity = if operation == "simplify" { arguments.len() == 1 }
    else if operation in ("diff", "integrate") { arguments.len() == 2 }
    else if operation == "solve" { arguments.len() in (2, 3) }
    else if operation == "factor" { arguments.len() in (1, 2) }
    else if operation == "limit" { arguments.len() == 3 }
    else { arguments.len() == 4 }
  if not valid-arity or arguments.any(argument => argument.len() == 0) {
    return calculation-failure(operation + " expects " + expected)
  }

  let input = symbolic-expression(arguments.first(), scope, cas)
  if (type(input) == dictionary and "error" in input) { return input }

  let result = if operation == "simplify" {
    cas.simplify(input)
  } else if operation in ("diff", "integrate") {
    let variable = symbolic-name-argument(arguments.at(1), operation)
    if (type(variable) == dictionary and "error" in variable) { return variable }
    if operation == "diff" { cas.diff(input, variable) } else { cas.integrate(input, variable) }
  } else if operation == "solve" {
    let variable-tokens = arguments.last()
    let variable = symbolic-name-argument(variable-tokens, operation)
    if (type(variable) == dictionary and "error" in variable) { return variable }
    let right = if arguments.len() == 3 {
      symbolic-expression(arguments.at(1), scope, cas)
    } else {
      0
    }
    if (type(right) == dictionary and "error" in right) { return right }
    cas.solve(input, rhs: right, var: variable)
  } else if operation == "factor" {
    let variable = if arguments.len() == 2 {
      symbolic-name-argument(arguments.at(1), operation)
    } else {
      "x"
    }
    if (type(variable) == dictionary and "error" in variable) { return variable }
    cas.factor(input, variable)
  } else if operation == "limit" {
    let variable = symbolic-name-argument(arguments.at(1), operation)
    if (type(variable) == dictionary and "error" in variable) { return variable }
    let target = symbolic-expression(arguments.at(2), scope, cas)
    if (type(target) == dictionary and "error" in target) { return target }
    cas.limit(input, variable, target)
  } else {
    let variable = symbolic-name-argument(arguments.at(1), operation)
    if (type(variable) == dictionary and "error" in variable) { return variable }
    let center = symbolic-expression(arguments.at(2), scope, cas)
    if (type(center) == dictionary and "error" in center) { return center }
    let order-source = symbolic-source(arguments.at(3))
    if integer-pattern() not in order-source {
      return calculation-failure("taylor: the order must be a non-negative integer")
    }
    cas.taylor(input, variable, center, int(order-source))
  }

  if not cas.ok(result) {
    return calculation-failure("CAS " + operation + " failed: " + cas.error-message(result))
  }
  let roots = cas.roots-of(result)
  let expression = cas.expr-of(result)
  if operation != "solve" and expression == none {
    return calculation-failure("CAS " + operation + " returned no expression")
  }
  (
    symbolic: true,
    symbolic-kind: if operation == "solve" { "roots" } else { "expression" },
    expression: expression,
    roots: roots,
    operation: operation,
    source: symbolic-source(call.tokens),
    restrictions: result.at("restrictions", default: ()),
    warnings: result.at("warnings", default: ()),
  )
}

let render-symbolic-result(result) = {
  let cas = load-cas()
  if result.symbolic-kind == "expression" {
    return cas.display(result.expression)
  }
  if result.roots.len() == 0 { return math.emptyset }
  let body = []
  for (index, root) in result.roots.enumerate() {
    if index > 0 { body += math.comma + h(0.25em) }
    body += cas.display(root)
  }
  body
}

let state-initial-values(scope) = {
  let marker = scope.at(initial-state-marker-name, default: none)
  if marker != none and is-initial-state-marker(marker) { marker.values } else { (:) }
}

// Persistent 32-bucket metadata state so every variable update copies and
// hashes only one small bucket (~N/32 entries) and O(1) metadata instead of
// cloning and hashing the entire flat state dictionary.
let bucket-char-codes = (
  a: 1, b: 2, c: 3, d: 4, e: 5, f: 6, g: 7, h: 8, i: 9, j: 10,
  k: 11, l: 12, m: 13, n: 14, o: 15, p: 16, q: 17, r: 18, s: 19, t: 20,
  u: 21, v: 22, w: 23, x: 24, y: 25, z: 26,
  A: 27, B: 28, C: 29, D: 30, E: 31, F: 32, G: 33, H: 34, I: 35, J: 36,
  K: 37, L: 38, M: 39, N: 40, O: 41, P: 42, Q: 43, R: 44, S: 45, T: 46,
  U: 47, V: 48, W: 49, X: 50, Y: 51, Z: 52,
  "0": 53, "1": 54, "2": 55, "3": 56, "4": 57, "5": 58, "6": 59, "7": 60, "8": 61, "9": 62,
  "_": 63,
)
let bucket-index(name) = {
  let n = name.len()
  if n == 0 { return 0 }
  calc.rem(
    bucket-char-codes.at(name.first(), default: 7) * 13
      + bucket-char-codes.at(name.last(), default: 11) * 5
      + n,
    32,
  )
}
let built-in-const-qty = (
  e: (si-value: float(calc.e), dims: zero-dim, preferred: none, affine: none, affine-kind: none, opaque: (:), in-d: 15, in-s: 16),
  pi: (si-value: float(calc.pi), dims: zero-dim, preferred: none, affine: none, affine-kind: none, opaque: (:), in-d: 15, in-s: 16),
)

// One persistent state lets stable writers be emitted before layout begins.
// A full reset writes a constant initial value, so later equations can reuse
// their calculations even when an earlier section changes.
// Content caches its hash, unlike a nested dictionary passed repeatedly to
// state callbacks. Only library-created stored entries use this representation.
let _wasm-eng = plugin("engine.wasm")
let _wasm-eval-scope = (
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
let state-entry(item) = {
  if type(item) == content and item.func() == metadata {
    let payload = item.value
    if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
      let e = cbor(_wasm-eng.decode_entry_cbor(payload.at(2)))
      e.insert("display", math.equation(payload.at(3), block: payload.at(4)))
      e.insert("variable", payload.at(1))
      return e
    }
    if type(payload) == dictionary and payload.at("math-once--packed-entry", default: false) == true {
      return payload.entry
    }
  }
  item
}
let packed-entry(item, sub: none) = {
  if type(item) == dictionary and "display" in item and "variable" in item {
    let is-struct = item.at("vector", default: false) or item.at("matrix", default: false)
    let is-sym = item.at("symbolic", default: false)
    let qty = if not is-struct and not is-sym and "si-value" in item and "dimensions" in item {
      (
        si-value: item.si-value,
        dims: dict-to-dims(item.dimensions),
        preferred: item.at("unit-source", default: item.unit),
        affine: none,
        affine-kind: item.at("affine-kind", default: none),
        opaque: item.at("custom-units", default: (:)),
        in-d: item.at("input-digits", default: item.at("digits", default: none)),
        in-s: item.at("input-significant-digits", default: none),
      )
    } else { none }
    metadata((math-once--packed-entry: true, entry: item, qty: qty, sub: sub))
  } else { item }
}
let pack-state(scope) = {
  let buckets = ((:),) * 32
  let marker = scope.at(initial-state-marker-name, default: none)
  let initial = if type(marker) == dictionary and marker.at("initial-state-marker", default: false) {
    marker.values
  } else { built-in-constants }
  let custom-initial = ()
  for k in initial.keys() {
    if k not in built-in-constants { custom-initial.push(k) }
  }
  let has-functions = false
  let has-aliases = false
  let has-unloaded = false
  let has-structures = false
  let has-symbolic = false
  let seq = 0
  for (name, item) in scope {
    if name == initial-state-marker-name { continue }
    let raw = state-entry(item)
    if type(raw) == dictionary {
      if raw.at("function", default: false) { has-functions = true }
      if raw.at("unit-alias", default: false) { has-aliases = true }
      if raw.at("unloaded", default: false) == true { has-unloaded = true }
      if raw.at("vector", default: false) or raw.at("matrix", default: false) { has-structures = true }
      if raw.at("symbolic", default: false) { has-symbolic = true }
    }
    let packed = packed-entry(raw)
    let idx = bucket-index(name)
    let b = buckets.at(idx)
    b.insert(name, (seq, packed))
    buckets.at(idx) = b
    seq += 1
  }
  let wrapped = buckets.map(b => metadata(b))
  let last-write = if type(marker) == dictionary { marker.at("last-write", default: false) } else { false }
  let meta = metadata((
    initial: initial,
    custom-initial: custom-initial,
    has-functions: has-functions,
    has-aliases: has-aliases,
    has-unloaded: has-unloaded,
    has-structures: has-structures,
    has-symbolic: has-symbolic,
    last-write: last-write,
    last-display: none,
    seq: seq,
  ))
  metadata((math-once--state: true, buckets: wrapped, meta: meta))
}
let unpack-state(st) = {
  let st-val = st.value
  let buckets = st-val.buckets
  let m = st-val.meta.value
  let pairs = ()
  for b-meta in buckets {
    for (name, pair) in b-meta.value {
      pairs.push((pair.at(0), name, state-entry(pair.at(1))))
    }
  }
  let result = (:)
  for (_, name, val) in pairs.sorted(key: p => p.at(0)) {
    result.insert(name, val)
  }
  result.insert(initial-state-marker-name, (
    initial-state-marker: true,
    values: m.initial,
    last-write: st-val.at("lw", default: m.last-write),
  ))
  result
}
let builder-initial-state(initial) = {
  let flat = (:)
  for (name, value) in built-in-constants { flat.insert(name, value) }
  for (name, value) in initial { flat.insert(name, value) }
  flat.insert(initial-state-marker-name, (
    initial-state-marker: true,
    values: flat,
  ))
  pack-state(flat)
}
let default-initial-state = builder-initial-state((:))
let builder-state(key, initial: (:)) = state(
  "math-once-state:" + key,
  if initial.len() == 0 { default-initial-state } else { builder-initial-state(initial) },
)
let update-state(variables, update) = variables.update(old => pack-state(update(unpack-state(old))))

// Clear the write status only when an assignment fails.
let failed-store(old) = {
  let st-val = old.value
  let m = st-val.meta.value
  if not m.last-write and m.last-display == none and not st-val.at("lw", default: false) { return old }
  m.insert("last-write", false)
  m.insert("last-display", none)
  if "seq" in st-val { m.insert("seq", st-val.seq) }
  metadata((math-once--state: true, buckets: st-val.buckets, meta: metadata(m)))
}

let unit-aliases(scope) = {
  let aliases = (:)
  for (name, item) in scope {
    if (type(item) == dictionary and item.at("unit-alias", default: false)) { aliases.insert(name, item.original) }
  }
  aliases
}

// Memoize only the unit spelling, never the stored result or builder state.
let referenced-unit-tokens(unit) = token-matches(unit).map(found => found.text)

// Follow only names reachable from this equation. Function bodies are resolved
// against the current state at each call, not captured when defined. Visiting
// each name once also bounds cycles; expand-function-calls reports those later.
let scope-names(tokens) = {
  let names = ()
  for token in tokens {
    if token in operator-tokens { continue }
    let head = token.first()
    if head in ascii-letters {
      if "." not in token { names.push(token) }
    } else if head in digit-chars or head == "." or head == text-unit-prefix or head == math-symbol-prefix {
      continue
    } else if head == "\"" {
      if token.ends-with("\"") { names.push(token) }
    } else if name-pattern() in token {
      names.push(token)
    }
  }
  names
}

// Strip scalar layout data before following dependencies. Structures retain
// their display field because direct copies preserve the public key order.
// This helper is keyed by one entry so repeated references share the work.
let scope-entry(item) = {
  let item = state-entry(item)
  if type(item) != dictionary { return (item, ()) }
  if ("display" in item and not item.at("vector", default: false)
    and not item.at("matrix", default: false)) {
    let _ = item.remove("display")
  }
  let pending = ()
  if item.at("function", default: false) {
    pending = scope-names(item.body-tokens)
  } else if item.at("unit-alias", default: false) {
    pending = (item.original,)
  } else {
    let values = (item,)
    while values.len() > 0 {
      let value = values.pop()
      if type(value) == dictionary and value.at("vector", default: false) {
        values += value.components
      } else if type(value) == dictionary and value.at("matrix", default: false) {
        for row in value.rows { values += row }
      } else if "unit" in value {
        let unit = value.at("unit-source", default: value.unit)
        if type(unit) == str { pending += scope-names(referenced-unit-tokens(unit)) }
      }
    }
  }
  (item, pending)
}

let referenced-scope(tokens, st) = {
  let st-val = st.value
  let buckets = st-val.buckets
  let m = st-val.meta.value
  let selected = (:)
  let seen = (:)
  let pending = m.custom-initial + scope-names(tokens)
  let index = 0
  while index < pending.len() {
    let token = pending.at(index)
    index += 1
    let quoted = token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2
    let name = if quoted { token.slice(1, token.len() - 1) } else { token }
    if name in seen { continue }
    seen.insert(name, true)
    if quoted and name == "Omega" { pending.push("Ω") }
    let pair = buckets.at(bucket-index(name)).value.at(name, default: none)
    if pair == none { continue }
    let (item, dependencies) = scope-entry(pair.at(1))
    selected.insert(name, item)
    pending += dependencies
  }
  selected
}

let missing-variables(tokens, scope, unloaded, aliases: (:)) = {
  let missing = ()
  let has-aliases = aliases.len() > 0
  let has-unloaded = unloaded.len() > 0
  for token in tokens {
    if token in operator-tokens { continue }
    let head = token.first()
    let name = if head in ascii-letters {
      "." not in token
    } else if head in digit-chars or head == "\"" or head == text-unit-prefix or head == math-symbol-prefix or head == "." {
      false
    } else {
      name-pattern() in token
    }
    if not name or token in source-functions or token == "to" { continue }
    if token in scope {
      let item = scope.at(token)
      if not (type(item) == dictionary and item.at("unloaded", default: false) == true and "si-value" not in item) {
        continue
      }
    }
    let is-unloaded-tok = has-unloaded and token in unloaded
    if not is-unloaded-tok {
      if has-aliases and token in aliases { continue }
      if token in units { continue }
      if token.len() >= 2 and "_" not in token and resolve-unit(token) != none { continue }
    }
    if token not in missing { missing.push(token) }
  }
  missing
}

let normalize-scope(scope) = {
  let normalized = (:)
  for (name, item) in scope {
    if type(item) == dictionary and (
      (item.at("unloaded", default: false) == true and "si-value" not in item)
      or item.at("unit-alias", default: false)
      or item.at("initial-state-marker", default: false)
      or item.at("function", default: false)
      or item.at("symbolic", default: false)) { continue }
    if resolve-unit(name) != none and not (type(item) == dictionary and item.at("unloaded", default: false) == true) {
      panic(
        "math-once calculate: `" + name
        + "` is a unit name and cannot be used as a variable",
      )
    }
    if type(item) == dictionary and "si-value" in item and "dimensions" in item {
      normalized.insert(name, quantity(
        item.si-value,
        dims: dict-to-dims(item.dimensions),
        preferred: item.at("unit-source", default: item.unit),
        affine-kind: item.at("affine-kind", default: none),
        opaque: item.at("custom-units", default: (:)),
      ))
    } else if type(item) in (int, float, decimal) {
      normalized.insert(name, quantity(float(item)))
    } else {
      panic("math-once calculate: scope `" + name + "` must be a number or calculate result")
    }
  }
  normalized
}

let apply-op(op, left, right, soft: false) = {
  if op == "+" or op == "-" {
    if left.dims != right.dims or left.opaque != right.opaque {
      return calculation-fail(
        "cannot " + if op == "+" { "add " } else { "subtract " }
        + unit-kind-name(left) + " and " + unit-kind-name(right),
        soft: soft,
      )
    }
    let left-kind = left.affine-kind
    let right-kind = right.affine-kind
    // A plain Kelvin/Rankine quantity has no offset marker. In subtraction,
    // treat an unmarked temperature as an absolute value; stored differences
    // retain their explicit classification.
    if op == "-" and left.dims == dim-temperature-1 and left.opaque.len() == 0 {
      if left-kind == none { left-kind = "absolute" }
      if right-kind == none { right-kind = "absolute" }
    }
    let result-kind = none
    if left-kind == "absolute" and right-kind == "absolute" {
      if op == "+" {
        return calculation-fail("absolute affine temperatures cannot be added", soft: soft)
      }
      result-kind = "difference"
    } else if left-kind == "absolute" and right-kind == "difference" {
      result-kind = "absolute"
    } else if left-kind == "difference" and right-kind == "absolute" {
      if op == "-" {
        return calculation-fail("a temperature difference cannot subtract an absolute temperature", soft: soft)
      }
      result-kind = "absolute"
    } else if left-kind == "difference" or right-kind == "difference" {
      result-kind = "difference"
    } else if left-kind == "absolute" or right-kind == "absolute" {
      result-kind = "absolute"
    }
    return (
      si-value: if op == "+" { left.si-value + right.si-value } else { left.si-value - right.si-value },
      dims: left.dims,
      preferred: if left.preferred != none { left.preferred } else { right.preferred },
      affine: none,
      affine-kind: result-kind,
      opaque: left.opaque,
    )
  }
  if op == "*" {
    let l-dimless = left.dims == zero-dim and left.opaque.len() == 0
    let r-dimless = right.dims == zero-dim and right.opaque.len() == 0
    if right.affine != none and l-dimless and left.preferred == none {
      return (
        si-value: left.si-value * right.affine.scale + right.affine.offset,
        dims: right.dims,
        preferred: right.preferred,
        affine: none,
        affine-kind: "absolute",
        opaque: (:),
      )
    }
    if left.affine != none and r-dimless and right.preferred == none {
      return (
        si-value: right.si-value * left.affine.scale + left.affine.offset,
        dims: left.dims,
        preferred: left.preferred,
        affine: none,
        affine-kind: "absolute",
        opaque: (:),
      )
    }
    if left.affine != none or right.affine != none {
      return calculation-fail("affine units must be multiplied by a plain number", soft: soft)
    }
    return (
      si-value: left.si-value * right.si-value,
      dims: if left.dims == zero-dim { right.dims } else if right.dims == zero-dim { left.dims } else { dims-add(left.dims, right.dims) },
      preferred: if r-dimless and right.preferred == none {
        left.preferred
      } else if l-dimless and left.preferred == none {
        right.preferred
      } else {
        none
      },
      affine: none,
      affine-kind: if left.affine-kind != none and r-dimless {
        left.affine-kind
      } else if right.affine-kind != none and l-dimless {
        right.affine-kind
      } else {
        none
      },
      opaque: if left.opaque.len() == 0 and right.opaque.len() == 0 { (:) } else { opaque-add(left.opaque, right.opaque) },
    )
  }
  if op == "/" {
    if left.affine != none or right.affine != none {
      return calculation-fail("affine units cannot be divided", soft: soft)
    }
    if right.si-value == 0 {
      return calculation-fail("cannot divide by zero", soft: soft)
    }
    let r-dimless = right.dims == zero-dim and right.opaque.len() == 0
    return (
      si-value: left.si-value / right.si-value,
      dims: if right.dims == zero-dim { left.dims } else { dims-add(left.dims, right.dims, factor: -1) },
      preferred: if r-dimless and right.preferred == none { left.preferred } else { none },
      affine: none,
      affine-kind: if r-dimless and right.preferred == none { left.affine-kind } else { none },
      opaque: if left.opaque.len() == 0 and right.opaque.len() == 0 { (:) } else { opaque-add(left.opaque, right.opaque, factor: -1) },
    )
  }
  if op == "^" {
    if left.affine != none {
      return calculation-fail("affine units cannot be raised to a power", soft: soft)
    }
    if not is-dimensionless(right) {
      return calculation-fail("exponent must be dimensionless", soft: soft)
    }
    let exponent = right.si-value
    if not is-dimensionless(left) and exponent != calc.round(exponent) {
      return calculation-fail("a unit may only be raised to an integer power", soft: soft)
    }
    if left.si-value < 0 and exponent != calc.round(exponent) {
      return calculation-fail("a negative base requires an integer exponent; use root for real odd roots", soft: soft)
    }
    if left.si-value == 0 and exponent < 0 {
      return calculation-fail("cannot raise zero to a negative power", soft: soft)
    }
    if left.si-value == 0 and exponent == 0 {
      return calculation-fail("zero to the power of zero is undefined", soft: soft)
    }
    return quantity(
      calc.pow(left.si-value, exponent),
      dims: dims-scale(left.dims, exponent),
      opaque: opaque-scale(left.opaque, exponent),
    )
  }
  calculation-fail("unsupported operator `" + op + "`", soft: soft)
}

let special-angle-sines = (
  0.0,
  (calc.sqrt(6) - calc.sqrt(2)) / 4,
  0.5,
  calc.sqrt(2) / 2,
  calc.sqrt(3) / 2,
  (calc.sqrt(6) + calc.sqrt(2)) / 4,
  1.0,
  (calc.sqrt(6) + calc.sqrt(2)) / 4,
  calc.sqrt(3) / 2,
  calc.sqrt(2) / 2,
  0.5,
  (calc.sqrt(6) - calc.sqrt(2)) / 4,
  0.0,
  -(calc.sqrt(6) - calc.sqrt(2)) / 4,
  -0.5,
  -calc.sqrt(2) / 2,
  -calc.sqrt(3) / 2,
  -(calc.sqrt(6) + calc.sqrt(2)) / 4,
  -1.0,
  -(calc.sqrt(6) + calc.sqrt(2)) / 4,
  -calc.sqrt(3) / 2,
  -calc.sqrt(2) / 2,
  -0.5,
  -(calc.sqrt(6) - calc.sqrt(2)) / 4,
)

let special-angle-tangents = (
  0.0,
  2 - calc.sqrt(3),
  calc.sqrt(3) / 3,
  1.0,
  calc.sqrt(3),
  2 + calc.sqrt(3),
  0.0,
  -(2 + calc.sqrt(3)),
  -calc.sqrt(3),
  -1.0,
  -calc.sqrt(3) / 3,
  -(2 - calc.sqrt(3)),
  0.0,
  2 - calc.sqrt(3),
  calc.sqrt(3) / 3,
  1.0,
  calc.sqrt(3),
  2 + calc.sqrt(3),
  0.0,
  -(2 + calc.sqrt(3)),
  -calc.sqrt(3),
  -1.0,
  -calc.sqrt(3) / 3,
  -(2 - calc.sqrt(3)),
)

// Exact values for angles within 0.000000001 degrees of a multiple of 15
// degrees; the entry at index k is the value at a reduced angle of 15k
// degrees in [0, 360). Returns none for angles that are not special, so
// ordinary floating-point evaluation can take over.
let special-angle-value(name, angle, soft: false) = {
  let reduced = calc.rem(calc.rem(angle * 180 / calc.pi, 360) + 360, 360)
  let step = calc.round(reduced / 15)
  if not (calc.abs(step * 15 - reduced) <= 0.000000001) {
    return none
  }
  let index = int(calc.rem(step, 24))
  if name == "sin" {
    special-angle-sines.at(index)
  } else if name == "cos" {
    special-angle-sines.at(int(calc.rem(6 - index + 24, 24)))
  } else if name == "tan" {
    if index == 6 or index == 18 {
      calculation-fail("`tan` is undefined at odd multiples of 90 degrees", soft: soft)
    } else {
      special-angle-tangents.at(index)
    }
  }
}

let apply-logarithm(name, argument, base, soft: false) = {
  if not is-dimensionless(argument) {
    return calculation-fail("`" + name + "` requires a dimensionless number", soft: soft)
  }
  if argument.si-value <= 0 {
    return calculation-fail("`" + name + "` requires a positive number", soft: soft)
  }
  if not is-dimensionless(base) or base.si-value <= 0 or base.si-value == 1 {
    return calculation-fail("`log` requires a positive, dimensionless base other than 1", soft: soft)
  }
  quantity(calc.ln(argument.si-value) / calc.ln(base.si-value))
}

let apply-function(name, argument, soft: false) = {
  if name == "ln" {
    return apply-logarithm(name, argument, quantity(calc.e), soft: soft)
  }
  let canonical-name = if name == "arcsin" { "asin" }
    else if name == "arccos" { "acos" }
    else if name == "arctan" { "atan" }
    else { name }
  if not is-dimensionless(argument) {
    let requirement = if canonical-name in inverse-trigonometric-functions {
      "a dimensionless number"
    } else {
      "a dimensionless angle"
    }
    return calculation-fail("`" + name + "` requires " + requirement, soft: soft)
  }
  if canonical-name in ("asin", "acos") and calc.abs(argument.si-value) > 1 {
    return calculation-fail("`" + name + "` requires a value from -1 to 1", soft: soft)
  }
  if canonical-name in inverse-trigonometric-functions {
    let angle = if canonical-name == "asin" { calc.asin(argument.si-value) }
      else if canonical-name == "acos" { calc.acos(argument.si-value) }
      else { calc.atan(argument.si-value) }
    return quantity(angle.rad(), preferred: "degree")
  }
  let angle = if argument.preferred == none {
    argument.si-value * calc.pi / 180
  } else {
    argument.si-value
  }
  let special = special-angle-value(name, angle, soft: soft)
  if (type(special) == dictionary and "error" in special) {
    return special
  }
  quantity(
    if special != none { special }
    else if name == "sin" { calc.sin(angle) }
    else if name == "cos" { calc.cos(angle) }
    else if name == "tan" { calc.tan(angle) }
    else { calculation-fail("unsupported function `" + name + "`", soft: soft) },
  )
}

let apply-atan2(y, x, soft: false) = {
  if y.dims != x.dims or y.opaque != x.opaque {
    return calculation-fail("`atan2` requires compatible y and x values", soft: soft)
  }
  if y.si-value == 0 and x.si-value == 0 {
    return calculation-fail("`atan2` is undefined when y and x are both zero", soft: soft)
  }
  quantity(calc.atan2(x.si-value, y.si-value).rad(), preferred: "degree")
}

let apply-rounding(name, argument, preferred-unit: none, soft: false) = {
  let scale = if preferred-unit == none { 1.0 }
    else if preferred-unit.affine == none { preferred-unit.si-value }
    else { preferred-unit.affine.scale }
  let offset = if (preferred-unit == none or preferred-unit.affine == none
    or argument.affine-kind == "difference") { 0.0 }
    else { preferred-unit.affine.offset }
  let value = (argument.si-value - offset) / scale
  // Floats this large are already whole numbers and do not fit Typst's integers.
  let rounded = if calc.abs(value) >= 9007199254740992.0 { value }
    else if name == "floor" { calc.floor(value) }
    else if name == "ceil" { calc.ceil(value) }
    else if name == "round" { calc.round(value) }
    else { return calculation-fail("unsupported rounding function `" + name + "`", soft: soft) }
  quantity(
    rounded * scale + offset,
    dims: argument.dims,
    preferred: argument.preferred,
    affine-kind: argument.affine-kind,
    opaque: argument.opaque,
  )
}

let apply-absolute(argument) = quantity(
  calc.abs(argument.si-value),
  dims: argument.dims,
  preferred: argument.preferred,
  affine-kind: argument.affine-kind,
  opaque: argument.opaque,
)

let apply-root(index, radicand, soft: false) = {
  if not is-dimensionless(index) or index.preferred != none {
    return calculation-fail("root index must be dimensionless", soft: soft)
  }
  let degree = index.si-value
  if degree == 0 {
    return calculation-fail("root index must not be zero", soft: soft)
  }
  if degree != calc.round(degree) {
    return calculation-fail("root index must be an integer", soft: soft)
  }
  if radicand.si-value < 0 and calc.rem(calc.abs(degree), 2) == 0 {
    return calculation-fail("an even root of a negative number is not real", soft: soft)
  }
  for exponent in radicand.dims {
    if calc.rem(exponent, degree) != 0 {
      return calculation-fail("unit dimensions must be divisible by the root index", soft: soft)
    }
  }
  for (_, exponent) in radicand.opaque {
    if calc.rem(exponent, degree) != 0 {
      return calculation-fail("custom-unit dimensions must be divisible by the root index", soft: soft)
    }
  }
  if radicand.si-value == 0 and degree < 0 {
    return calculation-fail("cannot take a negative-index root of zero", soft: soft)
  }
  let magnitude = calc.pow(calc.abs(radicand.si-value), 1 / degree)
  quantity(
    if radicand.si-value < 0 { -magnitude } else { magnitude },
    dims: dims-scale(radicand.dims, 1 / degree),
    opaque: opaque-scale(radicand.opaque, 1 / degree),
  )
}

// Reuse literal atoms without capturing an expression's variable scope.
// Anything ambiguous stays with the complete parser below.
let simple-quantity(token, aliases, unloaded) = {
  let head = token.first()
  if head in digit-chars or (head == "." and token.len() > 1 and number-pattern() in token) {
    let value = float(token)
    return if is-finite-number(value) { quantity(value) } else { none }
  }
  if token in math-functions or (unloaded.len() > 0 and token in unloaded) { return none }
  let quoted = head == "\"" and token.len() >= 2 and token.ends-with("\"")
  if not quoted {
    let is-tok-name = if token in operator-tokens { false }
      else if head in ascii-letters { "." not in token }
      else if head == text-unit-prefix or head == math-symbol-prefix or head == "." { false }
      else { name-pattern() in token }
    if not is-tok-name { return none }
  }
  let name = if quoted { token.slice(1, token.len() - 1) } else { token }
  if quoted and name == "Omega" { name = "Ω" }
  let resolved-name = if aliases.len() > 0 { aliases.at(name, default: name) } else { name }
  let unit = units.at(resolved-name, default: none)
  if unit == none and resolved-name.len() >= 2 and "_" not in resolved-name {
    unit = resolve-unit(resolved-name)
  }
  if unit == none { return none }
  let offset = unit.at("offset", default: 0.0)
  quantity(unit.scale + offset, dims: unit.dims, preferred: name,
    affine: if offset == 0.0 { none } else { (scale: unit.scale, offset: offset) })
}

let op-precedence = ("+": 1, "-": 1, "*": 2, "/": 2, "^": 3)
let stack-precedence = ("+": 1, "-": 1, "*": 2, "/": 2, "u+": 2.5, "u-": 2.5, "^": 3)
let two-arg-math-functions = (root: true, atan2: true, log: true)

let parse(tokens, scope: (:), unloaded: (), aliases: (:), custom-units: false, override-opaque: false, strict-units: false, soft: false, prepared-scope: none) = {
  // `times` is the cross product only between two vectors.
  if "×" in tokens { tokens = tokens.map(token => if token == "×" { "*" } else { token }) }
  let scope = if prepared-scope != none { prepared-scope } else { normalize-scope(scope) }
  if override-opaque {
    for (name, item) in scope {
      if item.opaque.len() > 0 {
        scope.insert(name, quantity(item.si-value))
      }
    }
  }

  let count = tokens.len()
  // Flat scalar expressions need no stack state. Scope validation above still
  // runs, including unused user-supplied initial values.
  if count == 1 or (count == 3 and tokens.at(1) in op-precedence) {
    let first-tok = tokens.first()
    let left = if first-tok in scope {
      let fh = first-tok.first()
      let fn = if fh in ascii-letters { "." not in first-tok } else { is-name(first-tok) }
      if fn and first-tok not in math-functions { scope.at(first-tok) } else { none }
    } else {
      simple-quantity(first-tok, aliases, unloaded)
    }
    if left != none {
      if count == 1 { return left }
      let last-tok = tokens.last()
      let right = if last-tok in scope {
        let lh = last-tok.first()
        let ln = if lh in ascii-letters { "." not in last-tok } else { is-name(last-tok) }
        if ln and last-tok not in math-functions { scope.at(last-tok) } else { none }
      } else {
        simple-quantity(last-tok, aliases, unloaded)
      }
      if right != none {
        let result = apply-op(tokens.at(1), left, right, soft: soft)
        if type(result) == dictionary and "error" in result { return result }
        if not is-finite-number(result.si-value) { return calculation-fail(overflow-message, soft: soft) }
        return result
      }
    }
  }

  // Iterative operator-precedence evaluator (no per-call recursive closure).
  let values = ()
  let ops = ()
  let position = 0
  let expect-operand = true
  let has-aliases = aliases.len() > 0
  let has-unloaded = unloaded.len() > 0

  while position < count {
    let token = tokens.at(position)
    if expect-operand {
      let head = token.first()
      if head in digit-chars or (head == "." and token.len() > 1 and number-pattern() in token) {
        let val = float(token)
        if val.is-nan() or val.is-infinite() {
          return calculation-fail("the number `" + token + "` is too large to calculate", soft: soft)
        }
        values.push((si-value: val, dims: zero-dim, preferred: none, affine: none, affine-kind: none, opaque: (:)))
        position += 1
        expect-operand = false
      } else if token in math-functions {
        if position + 1 >= count or tokens.at(position + 1) != "(" {
          return calculation-fail("`" + token + "` must be followed by parentheses", soft: soft)
        }
        ops.push((token, 0))
        position += 2
      } else if token == "(" {
        ops.push("(")
        position += 1
      } else if token == "+" {
        ops.push("u+")
        position += 1
      } else if token == "-" {
        ops.push("u-")
        position += 1
      } else {
        let quoted = head == "\"" and token.len() >= 2 and token.ends-with("\"")
        let symbolic = not quoted and head == text-unit-prefix and token.len() >= 2 and token.ends-with(text-unit-suffix)
        let is-valid-name = if quoted or symbolic { false }
          else if token in operator-tokens { false }
          else if head in ascii-letters { "." not in token }
          else if head == "." or head == math-symbol-prefix { false }
          else { name-pattern() in token }
        if not quoted and not symbolic and not is-valid-name {
          return calculation-fail("unexpected token `" + token + "`", soft: soft)
        }
        let unit-name = if symbolic { text-unit-name(token) } else if quoted { quoted-unit-name(token) } else { token }
        if quoted and unit-name == "Omega" { unit-name = "Ω" }
        let atom = none
        if symbolic and custom-units {
          atom = quantity(1.0, preferred: token)
        } else if quoted and resolve-unit-with-aliases(unit-name, aliases: aliases) == none and unit-name in scope {
          // Typst represents both quoted units and multi-letter math variables
          // as text. An existing variable wins; otherwise the quoted name is a
          // known or opaque unit.
          atom = scope.at(unit-name)
        } else if token in scope {
          atom = scope.at(token)
        } else if has-unloaded and token in unloaded {
          return calculation-fail("`" + token + "` is not set", soft: soft)
        } else {
          let resolved-name = if has-aliases { aliases.at(unit-name, default: unit-name) } else { unit-name }
          let unit = units.at(resolved-name, default: none)
          if unit == none and resolved-name.len() >= 2 and "_" not in resolved-name {
            unit = resolve-unit(resolved-name)
          }
          if unit != none {
            let offset = unit.at("offset", default: 0.0)
            let affine = if offset == 0.0 { none } else {
              (scale: unit.scale, offset: offset)
            }
            atom = (
              si-value: unit.scale + offset,
              dims: unit.dims,
              preferred: unit-name,
              affine: affine,
              affine-kind: none,
              opaque: (:),
            )
          } else if quoted and custom-units and strict-units {
            return calculation-fail(
              "unknown unit `" + unit-name + "`; use text-unit for a display-only label",
              soft: soft,
            )
          } else if quoted and custom-units {
            // Preserve the legacy unit: behavior: an unknown quoted output name
            // is a dimensionless label. text-unit is the unambiguous form.
            atom = quantity(1.0, preferred: token)
          } else if quoted and override-opaque {
            // An explicit physical unit: overrides unknown input-unit labels.
            atom = quantity(1.0)
          } else if quoted and strict-units {
            return calculation-fail(
              "unknown unit `" + unit-name + "`; strict-units rejects opaque custom units",
              soft: soft,
            )
          } else if quoted {
            // Unknown quoted names are opaque user-defined units. They support
            // ordinary arithmetic, but only identical opaque dimensions are
            // compatible and they never convert to catalog units.
            let opaque = (:)
            opaque.insert(unit-name, 1)
            atom = quantity(1.0, preferred: unit-name, opaque: opaque)
          } else {
            return calculation-fail("unknown variable or unit `" + token + "`", soft: soft)
          }
        }
        values.push(atom)
        position += 1
        expect-operand = false
      }
    } else if token in op-precedence {
      let prec = op-precedence.at(token)
      let is-pow = token == "^"
      while ops.len() > 0 {
        let top = ops.last()
        if type(top) != str or top == "(" { break }
        let top-prec = stack-precedence.at(top)
        if top-prec < prec or (is-pow and top-prec == prec) { break }
        let _ = ops.pop()
        if top == "u-" {
          let operand = values.pop()
          values.push(quantity(
            -operand.si-value,
            dims: operand.dims,
            preferred: operand.preferred,
            affine-kind: operand.affine-kind,
            opaque: operand.opaque,
          ))
        } else if top != "u+" {
          let right = values.pop()
          let left = values.pop()
          let combined = apply-op(top, left, right, soft: soft)
          if type(combined) == dictionary and "error" in combined { return combined }
          let cval = float(combined.si-value)
          if cval.is-nan() or cval.is-infinite() {
            return calculation-fail(overflow-message, soft: soft)
          }
          values.push(combined)
        }
      }
      ops.push(token)
      position += 1
      expect-operand = true
    } else if token == "," or token == ")" {
      while ops.len() > 0 {
        let top = ops.last()
        if type(top) != str or top == "(" { break }
        let _ = ops.pop()
        if top == "u-" {
          let operand = values.pop()
          values.push(quantity(
            -operand.si-value,
            dims: operand.dims,
            preferred: operand.preferred,
            affine-kind: operand.affine-kind,
            opaque: operand.opaque,
          ))
        } else if top != "u+" {
          let right = values.pop()
          let left = values.pop()
          let combined = apply-op(top, left, right, soft: soft)
          if type(combined) == dictionary and "error" in combined { return combined }
          let cval = float(combined.si-value)
          if cval.is-nan() or cval.is-infinite() {
            return calculation-fail(overflow-message, soft: soft)
          }
          values.push(combined)
        }
      }
      if ops.len() == 0 {
        return calculation-fail("unexpected token `" + token + "`", soft: soft)
      }
      let frame = ops.pop()
      if frame == "(" {
        if token == "," {
          return calculation-fail("missing closing parenthesis", soft: soft)
        }
        position += 1
      } else {
        let (fn-name, argc) = frame
        if token == "," {
          if fn-name in two-arg-math-functions and argc == 0 {
            ops.push((fn-name, 1))
            position += 1
            expect-operand = true
          } else {
            return calculation-fail("missing closing parenthesis after `" + fn-name + "`", soft: soft)
          }
        } else {
          if fn-name == "log" and argc == 0 {
            // Like qalc, a bare `log(x)` is ambiguous between base e and base 10.
            return calculation-fail("`log(x)` without a base is ambiguous; use `ln(x)`, `log_10(x)`, or `log_b(x)`", soft: soft)
          }
          if fn-name in two-arg-math-functions and argc == 0 {
            let arguments = if fn-name == "root" { "an index and a radicand" } else { "y and x arguments" }
            return calculation-fail("`" + fn-name + "` requires " + arguments, soft: soft)
          }
          let computed = if argc == 1 {
            let second = values.pop()
            let first = values.pop()
            if fn-name == "root" {
              apply-root(first, second, soft: soft)
            } else if fn-name == "log" {
              apply-logarithm(fn-name, first, second, soft: soft)
            } else {
              apply-atan2(first, second, soft: soft)
            }
          } else {
            let first = values.pop()
            if fn-name == "sqrt" {
              if first.dims == zero-dim and first.opaque.len() == 0 and first.si-value >= 0 {
                (si-value: calc.pow(first.si-value, 0.5), dims: zero-dim, preferred: none, affine: none, affine-kind: none, opaque: (:))
              } else {
                apply-root(quantity(2.0), first, soft: soft)
              }
            } else if fn-name == "abs" {
              apply-absolute(first)
            } else if fn-name in rounding-functions {
              let preferred-unit = none
              if first.preferred != none and first.opaque.len() == 0 {
                preferred-unit = parse(
                  add-implicit-multiplication(tokenize(first.preferred)),
                  aliases: aliases, custom-units: true, strict-units: strict-units, soft: soft,
                )
                if type(preferred-unit) == dictionary and "error" in preferred-unit { return preferred-unit }
              }
              apply-rounding(fn-name, first, preferred-unit: preferred-unit, soft: soft)
            } else {
              apply-function(fn-name, first, soft: soft)
            }
          }
          if type(computed) == dictionary and "error" in computed { return computed }
          values.push(computed)
          position += 1
        }
      }
    } else {
      // Unexpected token where an operator or closing delimiter was expected.
      while ops.len() > 0 {
        let top = ops.pop()
        if top == "(" {
          return calculation-fail("missing closing parenthesis", soft: soft)
        } else if type(top) == array {
          let (fn-name, argc) = top
          if fn-name == "log" and argc == 0 {
            return calculation-fail("`log(x)` without a base is ambiguous; use `ln(x)`, `log_10(x)`, or `log_b(x)`", soft: soft)
          }
          if fn-name in two-arg-math-functions and argc == 0 {
            let arguments = if fn-name == "root" { "an index and a radicand" } else { "y and x arguments" }
            return calculation-fail("`" + fn-name + "` requires " + arguments, soft: soft)
          }
          return calculation-fail("missing closing parenthesis after `" + fn-name + "`", soft: soft)
        }
      }
      return calculation-fail("unexpected token `" + token + "`", soft: soft)
    }
  }

  if expect-operand {
    return calculation-fail("expected a number, variable, unit, or parenthesis", soft: soft)
  }

  while ops.len() > 0 {
    let top = ops.pop()
    if top == "(" {
      return calculation-fail("missing closing parenthesis", soft: soft)
    } else if type(top) == array {
      let (fn-name, argc) = top
      if fn-name == "log" and argc == 0 {
        return calculation-fail("`log(x)` without a base is ambiguous; use `ln(x)`, `log_10(x)`, or `log_b(x)`", soft: soft)
      }
      if fn-name in two-arg-math-functions and argc == 0 {
        let arguments = if fn-name == "root" { "an index and a radicand" } else { "y and x arguments" }
        return calculation-fail("`" + fn-name + "` requires " + arguments, soft: soft)
      }
      return calculation-fail("missing closing parenthesis after `" + fn-name + "`", soft: soft)
    } else if top == "u-" {
      let operand = values.pop()
      values.push(quantity(
        -operand.si-value,
        dims: operand.dims,
        preferred: operand.preferred,
        affine-kind: operand.affine-kind,
        opaque: operand.opaque,
      ))
    } else if top != "u+" {
      let right = values.pop()
      let left = values.pop()
      let combined = apply-op(top, left, right, soft: soft)
      if type(combined) == dictionary and "error" in combined { return combined }
      if not is-finite-number(combined.si-value) {
        return calculation-fail(overflow-message, soft: soft)
      }
      values.push(combined)
    }
  }
  values.first()
}

let parse-output-unit(tokens, aliases, strict-units, soft: false) = {
  if tokens.len() == 1 {
    let token = tokens.first()
    if token.len() >= 2 and token.starts-with(text-unit-prefix) and token.ends-with(text-unit-suffix) {
      return quantity(1.0, preferred: token)
    }
    let quoted = token.len() >= 2 and token.starts-with("\"") and token.ends-with("\"")
    if quoted or is-name(token) {
      let unit-name = if quoted { quoted-unit-name(token) } else { token }
      if quoted and unit-name == "Omega" { unit-name = "Ω" }
      let unit = resolve-unit(aliases.at(unit-name, default: unit-name))
      if unit != none {
        let offset = unit.at("offset", default: 0.0)
        return quantity(
          unit.scale + offset,
          dims: unit.dims,
          preferred: unit-name,
          affine: if offset == 0.0 { none } else { (scale: unit.scale, offset: offset) },
        )
      } else if quoted and not strict-units {
        return quantity(1.0, preferred: token)
      }
    }
  }
  parse(
    add-implicit-multiplication(tokens),
    aliases: aliases,
    custom-units: true,
    strict-units: strict-units,
    soft: soft,
  )
}

// Memoized preferred-unit resolver with an O(1) path for single catalog units.
let resolve-preferred-unit(output-unit, aliases, strict-units) = {
  let direct = resolve-unit(aliases.at(output-unit, default: output-unit))
  if direct != none {
    let offset = direct.at("offset", default: 0.0)
    return (scale: direct.scale, offset: offset)
  }
  let preferred = parse-output-unit(tokenize(output-unit), aliases, strict-units)
  if preferred.affine == none {
    (scale: preferred.si-value, offset: 0.0)
  } else {
    (scale: preferred.affine.scale, offset: preferred.affine.offset)
  }
}

let normalize-size(size, soft: false) = {
  if size == none { return none }
  let notation = none
  let value = if type(size) in (int, float, decimal) {
    float(size)
  } else if type(size) == str or (type(size) == content and size.func() in (raw, math.equation)) {
    let source = input-source(size)
    let parsed = parse(add-implicit-multiplication(tokenize(source)), soft: soft)
    if (type(parsed) == dictionary and "error" in parsed) { return parsed }
    if not is-dimensionless(parsed) {
      return calculation-fail("size must not contain a physical unit", soft: soft)
    }
    let compact = source.replace(whitespace-pattern(), "")
    let scientific = compact.match(scientific-pattern())
    if scientific != none {
      let coefficient = scientific.captures.at(0)
      let exponent = scientific.captures.at(1)
      notation = if coefficient == none or float(coefficient) == 1 {
        "10^(" + exponent + ")"
      } else {
        "(" + coefficient + "*10^(" + exponent + "))"
      }
    }
    parsed.si-value
  } else {
    return calculation-fail("size must be a positive number, a string, or a math expression, such as `size: $2 dot 10^3$`, not " + repr(size), soft: soft)
  }
  if value <= 0 {
    return calculation-fail("size must be greater than zero", soft: soft)
  }
  if not is-finite-number(value) {
    return calculation-fail("size is too large", soft: soft)
  }
  (value: value, notation: notation)
}

let normalize-math-unit-tokens(tokens) = {
  if "Omega" not in tokens and "°" not in tokens and "mu" not in tokens { return tokens }
  let tokens = tokens.map(token => if token == "Omega" { "Ω" } else { token })
  let normalized = ()
  let position = 0
  while position < tokens.len() {
    let token = tokens.at(position)
    let next = tokens.at(position + 1, default: none)
    let combined = if token == "°" and next in ("C", "F", "R") {
      token + next
    } else if token == "mu" and next != none {
      "µ" + next
    } else {
      none
    }
    if combined != none and resolve-unit(combined) != none {
      normalized.push(combined)
      position += 2
    } else {
      normalized.push(token)
      position += 1
    }
  }
  normalized
}

/// Evaluate a unit-aware expression containing numbers, units, variables,
/// `sin`, `cos`, `tan`, `asin`/`arcsin`, `acos`/`arccos`, `atan`/`arctan`,
/// `atan2`, `ln`, `log_b`, `abs`, `floor`, `ceil`, `round`, absolute-value bars,
/// and the operators `+`, `-`, `*`, `/`, `^`, `±`, and `∓`.
///
/// Use `to`, `=`, or the `unit` argument to request an output unit.
/// `render: false` leaves `display` empty for callers that render their own.
let calculate(source, digits: 4, scope: (:), unit: none, size: none, block: true, unloaded: (), aliases: (:), strict-units: false, soft: false, render: true, prepared-tokens: none, prepared-scope: none, checked: false) = {
  if type(strict-units) != bool {
    return calculation-fail("strict-units must be a boolean", soft: soft)
  }
  let normalized-size = if size == none { none } else { normalize-size(size, soft: soft) }
  if (type(normalized-size) == dictionary and "error" in normalized-size) { return normalized-size }
  let size = if normalized-size == none { none } else { normalized-size.value }
  let size-notation = if normalized-size == none { none } else { normalized-size.notation }
  // Preserve quoted Typst math text so `"m"` remains an explicit metre even
  // when the bare name `m` has been unloaded for use as a variable.
  let source-is-math = prepared-tokens == none and type(source) == content and source.func() == math.equation
  let source = if prepared-tokens == none { input-source(source, preserve-text: true) } else { source }
  let raw-tokens = if prepared-tokens == none { tokenize(source) } else { prepared-tokens }
  let conversion-index = none
  let has-paired = false
  if not checked {
    let absolute-tokens = absolute-value-tokens(raw-tokens)
    if absolute-tokens != none { raw-tokens = absolute-tokens }
    let depth = 0
    for (index, token) in raw-tokens.enumerate() {
      if token == dot-product-token {
        return calculation-fail(dot-product-message, soft: soft)
      }
      if token == "|" or (token.starts-with(math-symbol-prefix) and token.ends-with(math-symbol-suffix)) {
        return calculation-fail(
          "display-only mathematical symbols cannot be evaluated as one numeric value",
          soft: soft,
        )
      }
      if token == "(" { depth += 1 }
      else if token == ")" { depth -= 1 }
      else if (token == "to" or token == "=") and depth == 0 {
        if conversion-index != none { return calculation-fail("only one output-unit separator is allowed", soft: soft) }
        conversion-index = index
      } else if (token == "±" or token == "∓") and conversion-index == none {
        has-paired = true
      }
    }
    if depth != 0 { return calculation-fail("unbalanced parentheses", soft: soft) }
    if conversion-index != none and unit != none {
      return calculation-fail("use only one of `to`, `=`, or `unit`", soft: soft)
    }
    if size != none and conversion-index != none {
      return calculation-fail("use `size` with the `unit` parameter, not with `to` or `=`", soft: soft)
    }
  }
  let expression-tokens = if conversion-index == none { raw-tokens } else { raw-tokens.slice(0, conversion-index) }
  let target-tokens = if conversion-index != none {
    let tokens = raw-tokens.slice(conversion-index + 1)
    if source-is-math { normalize-math-unit-tokens(tokens) } else { tokens }
  } else if unit != none {
    if type(unit) == content and unit.func() == math.equation {
      let ub = unit.body
      if ub.func() == source-symbol {
        let ut = ub.text.trim()
        if ut.len() == 1 and ut in ascii-letters {
          (ut,)
        } else {
          let direct-unit = math-body-to-tokens(ub, true)
          normalize-math-unit-tokens(compact-unit-tokens(if direct-unit != none { direct-unit } else { tokenize(input-source(unit, preserve-text: true)) }))
        }
      } else {
        let direct-unit = math-body-to-tokens(ub, true)
        normalize-math-unit-tokens(compact-unit-tokens(if direct-unit != none { direct-unit } else { tokenize(input-source(unit, preserve-text: true)) }))
      }
    } else {
      let unit-str = if type(unit) == str { unit } else { input-source(unit, preserve-text: true) }
      if unit-str in units { (unit-str,) } else { compact-unit-tokens(tokenize(unit-str)) }
    }
  } else {
    none
  }
  if expression-tokens.len() == 0 { return calculation-fail("missing expression before output conversion", soft: soft) }
  if target-tokens != none and target-tokens.len() == 0 { return calculation-fail("missing output unit", soft: soft) }

  if has-paired {
    let branches = ()
    for branch-tokens in paired-sign-branches(raw-tokens) {
      let branch = calculate(
        branch-tokens.join(" "),
        digits: digits,
        scope: scope,
        unit: unit,
        size: size,
        block: false,
        unloaded: unloaded,
        aliases: aliases,
        strict-units: strict-units,
        soft: true,
      )
      if (type(branch) == dictionary and "error" in branch) {
        return calculation-fail(branch.error, soft: soft)
      }
      branches.push(branch)
    }
    let result = (
      alternatives: true,
      branches: branches,
      values: branches.map(branch => branch.value),
      exacts: branches.map(branch => branch.exact),
      si-values: branches.map(branch => branch.si-value),
      units: branches.map(branch => branch.unit),
      source: source,
    )
    let body = render-tokens(expression-tokens, scope: scope, aliases: aliases)
    body += eq-sep + render-result(result, aliases: aliases)
    result.insert("display", math.equation(body, block: block))
    return result
  }

  let result = parse(
    add-implicit-multiplication(expression-tokens),
    scope: scope,
    unloaded: unloaded,
    aliases: aliases,
    override-opaque: unit != none,
    strict-units: strict-units,
    soft: soft,
    prepared-scope: prepared-scope,
  )
  if (type(result) == dictionary and "error" in result) { return result }
  let output-unit = result.preferred
  let output-scale = 1.0
  let output-offset = 0.0
  if target-tokens != none {
    let target = parse-output-unit(target-tokens, aliases, strict-units, soft: soft)
    if (type(target) == dictionary and "error" in target) { return target }
    if target.dims != result.dims or target.opaque != result.opaque {
      if is-dimensionless(result) and not is-dimensionless(target) {
        // A requested unit on a plain number assigns that physical dimension.
        // For example, `902 / 3.6` with `unit: `m/s`` means 250.55... m/s.
        let assigned-value = if target.affine == none {
          result.si-value * target.si-value
        } else {
          result.si-value * target.affine.scale + target.affine.offset
        }
        result = quantity(
          assigned-value,
          dims: target.dims,
          preferred: target-tokens.join(""),
          affine-kind: if target.affine == none { none } else { "absolute" },
        )
      } else {
        let precedence-hint = if "/" in expression-tokens {
          "; check parentheses around compound denominators"
        } else {
          ""
        }
        return calculation-fail(
          "cannot convert " + unit-kind-name(result) + " to " + unit-kind-name(target)
          + precedence-hint,
          soft: soft,
        )
      }
    }
    // Keep quotes on custom labels so a stored preferred unit can be parsed again.
    output-unit = if target-tokens.len() == 1 {
      let tok = target-tokens.first()
      if tok.len() >= 2 and tok.starts-with("\"") and tok.ends-with("\"") and resolve-unit(tok.slice(1, tok.len() - 1)) != none {
        tok.slice(1, tok.len() - 1)
      } else { tok }
    } else {
      target-tokens.map(token => if (token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2) and resolve-unit(quoted-unit-name(token)) != none {
        quoted-unit-name(token)
      } else { token }).join("")
    }
    output-scale = if target.affine == none { target.si-value } else { target.affine.scale }
    output-offset = if target.affine == none or result.affine-kind == "difference" { 0.0 } else { target.affine.offset }
  } else if output-unit == none and result.opaque.len() > 0 {
    output-unit = canonical-opaque-unit(result.opaque, dims: result.dims)
  } else if output-unit == none and not is-dimensionless(result) {
    let ambiguity = ambiguous-unit(result.dims)
    if ambiguity != none {
      return calculation-fail(ambiguous-unit-message(ambiguity), soft: soft)
    }
    output-unit = canonical-unit(result.dims)
  } else if output-unit != none and result.opaque.len() == 0 {
    let direct = if aliases.len() == 0 { units.at(output-unit, default: none) } else { none }
    if direct != none {
      output-scale = direct.scale
      output-offset = if result.affine-kind == "difference" { 0.0 } else { direct.at("offset", default: 0.0) }
    } else {
      let preferred = resolve-preferred-unit(output-unit, aliases, strict-units)
      output-scale = preferred.scale
      output-offset = if result.affine-kind == "difference" { 0.0 } else { preferred.offset }
    }
  }

  if size != none {
    if is-dimensionless(result) {
      return calculation-fail("size requires a result with a physical unit", soft: soft)
    }
    if output-offset != 0 {
      return calculation-fail("size cannot scale an affine output unit", soft: soft)
    }
    if target-tokens == none {
      output-unit = sized-output-unit(
        result.dims,
        size,
        opaque: result.opaque,
        notation: size-notation,
      )
      output-scale = size
    } else {
      output-unit = sized-requested-unit(
        result.dims,
        output-unit,
        output-scale,
        size,
        opaque: result.opaque,
        notation: size-notation,
      )
      output-scale *= size
      target-tokens = none
    }
  } else if target-tokens == none and result.dims == dim-length-1 and output-unit not in aliases {
    let scaled-unit = auto-length-unit(result.si-value, output-unit)
    if scaled-unit != output-unit {
      output-unit = scaled-unit
      output-scale = resolve-unit(output-unit).scale
    }
  }

  let exact = (result.si-value - output-offset) / output-scale
  if not is-finite-number(exact) or not is-finite-number(result.si-value) {
    return calculation-fail(overflow-message, soft: soft)
  }
  let (input-digits, input-significant) = calculate-input-precision(expression-tokens, scope, aliases, unloaded, prepared-scope: prepared-scope)
  let significant = if type(digits) == dictionary { digits.significant } else { none }
  if significant == auto { significant = input-significant }
  if significant != none {
    digits = if exact == 0 { significant - 1 } else {
      significant - 1 - int(calc.floor(calc.log(calc.abs(float(exact)), base: 10)))
    }
  } else if digits == auto { digits = input-digits }
  let value = calc.round(exact, digits: digits)
  let display = if render {
    let num-tokens = display-number-tokens(value, exact: exact, digits: digits, significant-digits: significant)
    let display-body = render-tokens(expression-tokens, scope: render-scope-names(expression-tokens, scope), aliases: aliases) + h(0.25em) + math.eq + h(0.25em)
    if output-unit != none {
      let output-tokens = if target-tokens != none { target-tokens } else { unit-tokens-of(output-unit) }
      display-body += render-scalar-parts(num-tokens, output-unit, output-tokens, aliases: aliases)
    } else {
      display-body += render-tokens(num-tokens)
    }
    math.equation(display-body, block: block)
  }

  let public-unit = if output-unit == none {
    none
  } else if "\"" not in output-unit and text-unit-prefix not in output-unit {
    output-unit
  } else if text-unit-prefix not in output-unit {
    // Custom labels keep their quotes internally; expose the plain name.
    output-unit.replace(quoted-text-pattern(), found => found.captures.first())
  } else {
    tokenize(output-unit).map(token => if is-text-unit(token) { text-unit-name(token) } else if is-quoted-unit(token) {
      quoted-unit-name(token)
    } else { token }).join("")
  }
  (
    value: value,
    exact: exact,
    si-value: result.si-value,
    dimensions: dims-to-dict(result.dims),
    custom-units: result.opaque,
    affine-kind: result.affine-kind,
    unit: public-unit,
    unit-source: output-unit,
    size: size,
    digits: digits,
    input-digits: input-digits,
    // Keep significant-figure precision so later significant-mode calls can reuse it.
    input-significant-digits: if significant == none { input-significant } else { significant },
    ..if significant == none { (:) } else { (significant-digits: significant) },
    source: source,
    display: display,
  )
}

// Slim 5-argument memoized scalar evaluator for common stored assignments
// (no aliases, unloaded names, size, structures, or inline `to`/`=` conversions).
// Returns `(entry, qty, sub, res-tokens, rendered)` or `(error: ...)`.
let fast-calculate(tokens, digits, qty-scope, unit, strict-units) = {
  let count = tokens.len()
  if count == 0 { return calculation-failure("missing expression before output conversion") }
  let target-tokens = if unit == none {
    none
  } else if type(unit) == content and unit.func() == math.equation {
    let ub = unit.body
    if ub.func() == source-symbol {
      let ut = ub.text.trim()
      if ut.len() == 1 and ut in ascii-letters {
        (ut,)
      } else {
        let direct-unit = math-body-to-tokens(ub, true)
        normalize-math-unit-tokens(compact-unit-tokens(if direct-unit != none { direct-unit } else { tokenize(input-source(unit, preserve-text: true)) }))
      }
    } else {
      let direct-unit = math-body-to-tokens(ub, true)
      normalize-math-unit-tokens(compact-unit-tokens(if direct-unit != none { direct-unit } else { tokenize(input-source(unit, preserve-text: true)) }))
    }
  } else {
    let unit-str = if type(unit) == str { unit } else { input-source(unit, preserve-text: true) }
    if unit-str in units { (unit-str,) } else { compact-unit-tokens(tokenize(unit-str)) }
  }
  if target-tokens != none and target-tokens.len() == 0 {
    return calculation-failure("missing output unit")
  }

  let result = none
  let fast-scale = none
  let input-digits = 4
  let input-significant = 4

  if count == 1 {
    let t0 = tokens.first()
    let h0 = t0.first()
    if h0 in digit-chars {
      let tl = t0.len()
      let ok0 = if tl == 1 { true }
        else if tl == 2 { t0.last() in digit-chars }
        else if tl == 3 { let c1 = t0.slice(1).first(); (c1 == "." or c1 in digit-chars) and t0.last() in digit-chars }
        else if tl == 4 {
          let r1 = t0.slice(1)
          let c1 = r1.first()
          if c1 == "." { r1.slice(1).first() in digit-chars and t0.last() in digit-chars }
          else if c1 in digit-chars { let c2 = r1.slice(1).first(); (c2 == "." or c2 in digit-chars) and t0.last() in digit-chars }
          else { false }
        } else { native-number-pattern() in t0 }
      if ok0 {
        result = (si-value: float(t0), dims: zero-dim, preferred: none, affine: none, affine-kind: none, opaque: (:))
        fast-scale = 1.0
        let has-dot = "." in t0
        input-digits = if not has-dot { 0 } else { tl - t0.position(".") - 1 }
        input-significant = if h0 != "0" { if has-dot { tl - 1 } else { tl } } else { input-significant-digits(t0) }
      }
    }
  } else if count == 2 {
    let t0 = tokens.at(0)
    let t1 = tokens.at(1)
    let h0 = t0.first()
    if h0 in digit-chars {
      let tl = t0.len()
      let ok0 = if tl == 1 { true }
        else if tl == 2 { t0.last() in digit-chars }
        else if tl == 3 { let c1 = t0.slice(1).first(); (c1 == "." or c1 in digit-chars) and t0.last() in digit-chars }
        else if tl == 4 {
          let r1 = t0.slice(1)
          let c1 = r1.first()
          if c1 == "." { r1.slice(1).first() in digit-chars and t0.last() in digit-chars }
          else if c1 in digit-chars { let c2 = r1.slice(1).first(); (c2 == "." or c2 in digit-chars) and t0.last() in digit-chars }
          else { false }
        } else { native-number-pattern() in t0 }
      if ok0 {
        let q1 = t1.len() >= 2 and t1.starts-with("\"") and t1.ends-with("\"")
        let u1 = if q1 { t1.slice(1, t1.len() - 1) } else { t1 }
        if q1 and u1 == "Omega" { u1 = "Ω" }
        if u1 not in qty-scope {
          let udef = units.at(u1, default: none)
          if udef != none and udef.at("offset", default: 0.0) == 0.0 {
            result = (
              si-value: float(t0) * udef.scale,
              dims: udef.dims,
              preferred: u1,
              affine: none,
              affine-kind: none,
              opaque: (:),
            )
            fast-scale = udef.scale
            let has-dot = "." in t0
            input-digits = if not has-dot { 0 } else { tl - t0.position(".") - 1 }
            input-significant = if h0 != "0" { if has-dot { tl - 1 } else { tl } } else { input-significant-digits(t0) }
          }
        }
      }
    }
  } else if count == 3 {
    let op = tokens.at(1)
    if op == "*" or op == "/" or op == "+" or op == "-" {
      let t0 = tokens.at(0)
      let t2 = tokens.at(2)
      if t0 in qty-scope and t2 in qty-scope {
        let q0 = qty-scope.at(t0)
        let q2 = qty-scope.at(t2)
        if q0.opaque.len() == 0 and q2.opaque.len() == 0 {
          result = apply-op(op, q0, q2, soft: true)
          if type(result) == dictionary and "error" in result { return result }
          let p0 = q0.in-d
          let p2 = q2.in-d
          input-digits = if p0 != none and p2 != none { calc.min(p0, p2) } else if p0 != none { p0 } else if p2 != none { p2 } else { 4 }
          let s0 = q0.in-s
          let s2 = q2.in-s
          input-significant = if s0 != none and s2 != none { calc.min(s0, s2) } else if s0 != none { s0 } else if s2 != none { s2 } else { 4 }
        }
      }
    }
  } else if count == 7 and tokens.at(0) == "(" and tokens.at(2) == ")" and tokens.at(3) == "/" and tokens.at(4) == "(" and tokens.at(6) == ")" {
    let t1 = tokens.at(1)
    let t5 = tokens.at(5)
    if t1 in qty-scope and t5 in qty-scope {
      let q1 = qty-scope.at(t1)
      let q5 = qty-scope.at(t5)
      if q1.opaque.len() == 0 and q5.opaque.len() == 0 {
        result = apply-op("/", q1, q5, soft: true)
        if type(result) == dictionary and "error" in result { return result }
        let p1 = q1.in-d
        let p5 = q5.in-d
        input-digits = if p1 != none and p5 != none { calc.min(p1, p5) } else if p1 != none { p1 } else if p5 != none { p5 } else { 4 }
        let s1 = q1.in-s
        let s5 = q5.in-s
        input-significant = if s1 != none and s5 != none { calc.min(s1, s5) } else if s1 != none { s1 } else if s5 != none { s5 } else { 4 }
      }
    }
  }

  if result == none {
    result = parse(
      add-implicit-multiplication(tokens),
      override-opaque: unit != none,
      strict-units: strict-units,
      soft: true,
      prepared-scope: qty-scope,
    )
    if type(result) == dictionary and "error" in result { return result }
    let (id, isig) = calculate-input-precision(tokens, (:), (:), (), prepared-scope: qty-scope)
    input-digits = id
    input-significant = isig
  }

  let output-unit = result.preferred
  let output-scale = if fast-scale != none { fast-scale } else { 1.0 }
  let output-offset = 0.0
  if target-tokens != none {
    let direct-target = if target-tokens.len() == 1 { units.at(target-tokens.first(), default: none) } else { none }
    if direct-target != none and direct-target.dims == result.dims and result.opaque.len() == 0 {
      output-unit = target-tokens.first()
      output-scale = direct-target.scale
      let off = direct-target.at("offset", default: 0.0)
      output-offset = if off == 0.0 or result.affine-kind == "difference" { 0.0 } else { off }
    } else {
      let target = parse-output-unit(target-tokens, (:), strict-units, soft: true)
      if type(target) == dictionary and "error" in target { return target }
      if target.dims != result.dims or target.opaque != result.opaque {
        if is-dimensionless(result) and not is-dimensionless(target) {
          let assigned-value = if target.affine == none {
            result.si-value * target.si-value
          } else {
            result.si-value * target.affine.scale + target.affine.offset
          }
          result = (
            si-value: assigned-value,
            dims: target.dims,
            preferred: target-tokens.join(""),
            affine: none,
            affine-kind: if target.affine == none { none } else { "absolute" },
            opaque: (:),
          )
        } else {
          let precedence-hint = if "/" in tokens {
            "; check parentheses around compound denominators"
          } else {
            ""
          }
          return calculation-failure(
            "cannot convert " + unit-kind-name(result) + " to " + unit-kind-name(target)
            + precedence-hint,
          )
        }
      }
      output-unit = if target-tokens.len() == 1 {
        let tok = target-tokens.first()
        if tok.len() >= 2 and tok.starts-with("\"") and tok.ends-with("\"") and resolve-unit(tok.slice(1, tok.len() - 1)) != none {
          tok.slice(1, tok.len() - 1)
        } else { tok }
      } else {
        target-tokens.map(token => if (token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2) and resolve-unit(quoted-unit-name(token)) != none {
          quoted-unit-name(token)
        } else { token }).join("")
      }
      output-scale = if target.affine == none { target.si-value } else { target.affine.scale }
      output-offset = if target.affine == none or result.affine-kind == "difference" { 0.0 } else { target.affine.offset }
    }
  } else if output-unit == none and result.opaque.len() > 0 {
    output-unit = canonical-opaque-unit(result.opaque, dims: result.dims)
  } else if output-unit == none and result.dims != zero-dim {
    let ambiguity = ambiguous-unit(result.dims)
    if ambiguity != none {
      return calculation-failure(ambiguous-unit-message(ambiguity))
    }
    output-unit = canonical-unit(result.dims)
  } else if fast-scale == none and output-unit != none and result.opaque.len() == 0 {
    let direct = units.at(output-unit, default: none)
    if direct != none {
      output-scale = direct.scale
      output-offset = if result.affine-kind == "difference" { 0.0 } else { direct.at("offset", default: 0.0) }
    } else {
      let preferred = resolve-preferred-unit(output-unit, (:), strict-units)
      output-scale = preferred.scale
      output-offset = if result.affine-kind == "difference" { 0.0 } else { preferred.offset }
    }
  }

  if target-tokens == none and result.dims == dim-length-1 {
    let scaled-unit = auto-length-unit(result.si-value, output-unit)
    if scaled-unit != output-unit {
      output-unit = scaled-unit
      output-scale = resolve-unit(output-unit).scale
    }
  }

  let exact = (result.si-value - output-offset) / output-scale
  if not is-finite-number(exact) or not is-finite-number(result.si-value) {
    return calculation-failure(overflow-message)
  }
  let significant = if type(digits) == dictionary { digits.significant } else { none }
  if significant == auto { significant = input-significant }
  let out-digits = if significant != none {
    if exact == 0 { significant - 1 } else {
      significant - 1 - int(calc.floor(calc.log(calc.abs(float(exact)), base: 10)))
    }
  } else if digits == auto { input-digits } else { digits }
  let value = calc.round(exact, digits: out-digits)

  let public-unit = if output-unit == none {
    none
  } else if "\"" not in output-unit and text-unit-prefix not in output-unit {
    output-unit
  } else if text-unit-prefix not in output-unit {
    output-unit.replace(quoted-text-pattern(), found => found.captures.first())
  } else {
    tokenize(output-unit).map(token => if is-text-unit(token) { text-unit-name(token) } else if is-quoted-unit(token) {
      quoted-unit-name(token)
    } else { token }).join("")
  }
  let stored-sig = if significant == none { input-significant } else { significant }
  let entry = (
    value: value,
    exact: exact,
    si-value: result.si-value,
    dimensions: dims-to-dict(result.dims),
    custom-units: result.opaque,
    affine-kind: result.affine-kind,
    unit: public-unit,
    unit-source: output-unit,
    size: none,
    digits: out-digits,
    input-digits: input-digits,
    input-significant-digits: stored-sig,
    ..if significant == none { (:) } else { (significant-digits: significant) },
    source: tokens.join(" "),
    display: none,
  )
  let qty = (
    si-value: result.si-value,
    dims: result.dims,
    preferred: output-unit,
    affine: none,
    affine-kind: result.affine-kind,
    opaque: result.opaque,
    in-d: input-digits,
    in-s: stored-sig,
  )
  let num-tokens = display-number-tokens(value, exact: exact, digits: out-digits, significant-digits: significant)
  let unit-tokens = if output-unit == none { () } else if output-unit in units { (output-unit,) } else { unit-tokens-of(output-unit) }
  let sub = if output-unit == none { num-tokens } else { num-tokens + unit-tokens }
  let res-tokens = if output-unit == none {
    num-tokens
  } else if is-scientific-size-unit(output-unit) {
    num-tokens + ("*",) + unit-tokens
  } else {
    sub
  }
  let rendered = render-scalar-parts(num-tokens, output-unit, unit-tokens)
  (entry: entry, qty: qty, sub: sub, res-tokens: res-tokens, rendered: rendered)
}

/// Create a stateful equation runner with reusable variables.
///
/// Definitions such as `v := 10 m/s` are stored and automatically made
/// available to later calls. A simple `v = expression` is calculated and
/// displayed without storing `v`. Call the runner without an expression inside
/// a context block to retrieve its dictionary of results.
let calculation-builder(
  initial-state: (:),
  key: "math-once-calculation",
  digits: none,
  auto-digits: "decimal",
  block: auto,
  supplement: auto,
  strict: false,
  strict-units: false,
  substitute-constants: false,
  _internal: false,
) = {
  let initial-state-dict = _pairs-to-dict(initial-state)
  if initial-state-dict == none {
    panic("math-once calculation-builder: `initial-state:` must be a dictionary of starting values, such as `initial-state: (g: 9.82)`, not " + repr(initial-state))
  }
  let initial-state = initial-state-dict
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once calculation-builder: " + key-error) }
  let supplement-error = _supplement-option-error(supplement)
  if supplement-error != none { panic("math-once calculation-builder: " + supplement-error) }
  if not valid-auto-digits(auto-digits) {
    panic("math-once calculation-builder: " + auto-digits-message)
  }
  if not valid-digits(digits) {
    panic("math-once calculation-builder: " + digits-message)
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
  for (name, _) in initial-state {
    if name == initial-state-marker-name {
      panic("math-once calculation-builder: reserved initial-state key")
    }
    if resolve-unit(name) != none {
      panic(
        "math-once calculation-builder: `" + name
        + "` is a unit name and cannot be used as a variable",
      )
    }
    if is-built-in-constant(name) {
      panic(
        "math-once calculation-builder: `" + name
        + "` is a built-in constant; use unload before assigning it",
      )
    }
  }
  let builder-error(message) = if strict {
    panic("math-once calculation-builder: " + message)
  } else {
    text(fill: red, [math-once: #message.])
  }

  // The functions below are defined once per builder. Each runner call
  // describes its equation with a small `spec` dictionary instead of creating
  // its own closures over the runner's local variables.

  // Names used by the output unit. The unit is parsed only where evaluation
  // reads it, so a malformed unit on a call that never evaluates (a missing
  // variable, a function definition, display-only math) stays ignored.
  let unit-scope-tokens(unit) = {
    if type(unit) == content and unit.func() == math.equation {
      let ub = unit.body
      if ub.func() == source-symbol {
        let t = ub.text.trim()
        if t.len() == 1 and t in ascii-letters { return (t,) }
      }
      let direct-unit = math-body-to-tokens(ub, true)
      if direct-unit != none {
        if "Omega" in direct-unit or "°" in direct-unit or "mu" in direct-unit {
          return direct-unit + normalize-math-unit-tokens(direct-unit)
        }
        return direct-unit
      }
    } else if type(unit) == str and unit in units {
      return (unit,)
    }
    let unit-source = if type(unit) == str { unit } else if type(unit) == content and unit.func() == raw {
      unit.text
    } else if type(unit) == content and unit.func() == math.equation {
      input-source(unit, preserve-text: true)
    } else { "" }
    let candidates = token-matches(unit-source).map(found => found.text)
    if type(unit) == content and unit.func() == math.equation {
      candidates += normalize-math-unit-tokens(candidates)
    }
    candidates
  }

  // State names that unit tokens can select in referenced-scope. When none
  // of them is stored, adding the unit tokens leaves the scope unchanged.
  let unit-state-names(unit-tokens) = {
    let names = ()
    for token in unit-tokens {
      if is-quoted-unit(token) {
        let unit-name = quoted-unit-name(token)
        names.push(unit-name)
        if unit-name == "Omega" { names.push("Ω") }
      } else {
        names.push(token)
      }
    }
    names
  }

  // Share assignment rendering between context output and state updates.
  // Returns `(body, sub-tokens)` where `sub-tokens` caches scalar display
  // tokens for future variable substitution.
  let assignment-body-parts(spec, result, current, aliases, subs: (:), subs-only: false) = {
    if spec.result-only {
      return (render-result(result, aliases: aliases, show-unit: spec.show-unit), none)
    }
    let tokens = spec.tokens
    let lhs = if spec.lhs-content != none and (aliases.len() == 0 or spec.name not in aliases) {
      spec.lhs-content
    } else {
      let name-scope = (:)
      name-scope.insert(spec.name, true)
      render-tokens((spec.name,), scope: name-scope, aliases: aliases)
    }
    let rhs-scope = render-scope-names(tokens, current)
    let labelled-body = lhs + eq-sep + render-tokens(tokens, scope: rhs-scope, aliases: aliases)
    let sub-tokens = none
    if spec.show-result {
      let (expanded, has-variables) = if spec.show-substitution {
        if subs-only and subs.len() == 0 {
          (tokens, false)
        } else {
          expand-variables(tokens, current, substitute-constants: substitute-constants, subs: subs, subs-only: subs-only)
        }
      } else { (tokens, false) }
      if has-variables and spec.show-substitution {
        labelled-body += eq-sep + render-tokens(expanded, aliases: aliases)
      }
      let last-visible-tokens = if has-variables and spec.show-substitution { expanded } else { tokens }
      let structure-result = (type(result) == dictionary
        and (result.at("vector", default: false) or result.at("matrix", default: false)))
      if structure-result {
        if not structure-equivalent(last-visible-tokens, result) {
          labelled-body += eq-sep + render-result(result, aliases: aliases, show-unit: spec.show-unit)
        }
      } else if result.at("alternatives", default: false) {
        labelled-body += eq-sep + render-result(result, aliases: aliases, show-unit: spec.show-unit)
      } else {
        let num-tokens = display-number-tokens(
          result.value,
          exact: result.at("exact", default: result.value),
          digits: result.at("digits", default: none),
          significant-digits: result.at("significant-digits", default: none),
        )
        let unit = result.at("unit-source", default: result.unit)
        let unit-tokens = if unit == none { () } else if unit in units { (unit,) } else { unit-tokens-of(unit) }
        sub-tokens = if unit == none { num-tokens } else { num-tokens + unit-tokens }
        let res-tokens = if unit == none {
          num-tokens
        } else if is-scientific-size-unit(unit) {
          num-tokens + ("*",) + unit-tokens
        } else {
          sub-tokens
        }
        let is-equiv = if last-visible-tokens.len() != res-tokens.len() and "(" not in last-visible-tokens and "(" not in res-tokens {
          false
        } else {
          equivalent-tokens(last-visible-tokens, res-tokens)
        }
        if not is-equiv {
          labelled-body += eq-sep + render-scalar-parts(num-tokens, unit, unit-tokens, aliases: aliases, show-unit: spec.show-unit)
        }
      }
    }
    (labelled-body, sub-tokens)
  }

  let assignment-body(spec, result, current, aliases, subs: (:), subs-only: false) = assignment-body-parts(spec, result, current, aliases, subs: subs, subs-only: subs-only).first()

  // Evaluate a stored assignment into `(entry, sub)`. The update and context
  // fallback share these inner call sites so identical inputs reuse results.
  let stored-entry(
    spec, scope, aliases, unloaded, tokens,
    preserve-target: false,
    prepared-scope: none,
    subs: (:),
    subs-only: false,
    skip-structures: false,
    checked: false,
  ) = {
    // A completed assignment is in later state reads but not in its own
    // writer's input. It cannot affect an expression that never uses its name.
    if (spec.name not in tokens and ("\"" + spec.name + "\"") not in tokens
      and not preserve-target) {
      if spec.name in scope { let _ = scope.remove(spec.name) }
      if prepared-scope != none and spec.name in prepared-scope {
        let _ = prepared-scope.remove(spec.name)
      }
    }
    let result = if skip-structures {
      calculate(
        tokens.join(" "),
        digits: spec.precision,
        scope: if prepared-scope != none { (:) } else { numeric-scope(scope) },
        unit: spec.unit,
        size: spec.size,
        block: spec.block,
        unloaded: unloaded,
        aliases: aliases,
        strict-units: strict-units,
        soft: true,
        render: false,
        prepared-tokens: tokens,
        prepared-scope: prepared-scope,
        checked: checked,
      )
    } else {
      calculate-expanded(
        calculate,
        tokens,
        spec.precision,
        scope,
        spec.unit,
        spec.size,
        spec.block,
        unloaded,
        aliases,
        strict-units: strict-units,
        render: false,
      )
    }
    if type(result) == dictionary and "error" in result { return result }
    let render-scope = if prepared-scope != none { prepared-scope } else { scope }
    let (body, sub-tokens) = assignment-body-parts(spec, result, render-scope, aliases, subs: subs, subs-only: subs-only)
    result.insert("display", math.equation(body, block: spec.block))
    result.insert("variable", spec.name)
    if unloaded.len() > 0 and spec.name in unloaded { result.insert("unloaded", true) }
    (entry: result, sub: sub-tokens)
  }

  // Keep the update function identical when missing inputs become available.
  // Changing recovery writes to captured-result writes requires another layout pass.
  let store-assignment(spec, old) = {
    // Paired signs and display-only symbols never emit this update.
    if spec.has-paired-sign or spec.has-display-symbol {
      return failed-store(old)
    }
    let st-val = old.value
    let buckets = st-val.buckets
    let m = st-val.meta.value
    let name = spec.name
    let target-bucket-idx = calc.rem(
      bucket-char-codes.at(name.first(), default: 7) * 13
        + bucket-char-codes.at(name.last(), default: 11) * 5
        + name.len(),
      32,
    )
    let target-bucket = buckets.at(target-bucket-idx).value
    let target-pair = target-bucket.at(name, default: none)
    let target = if target-pair != none { state-entry(target-pair.at(1)) } else { none }
    let target-is-dictionary = type(target) == dictionary
    let name-is-unit = name in units or (name.len() >= 2 and "_" not in name and resolve-unit(name) != none)
    if ((name-is-unit or name in built-in-constants
        or (target-is-dictionary and target.at("unit-alias", default: false)))
      and not (target-is-dictionary and target.at("unloaded", default: false) == true)) {
      return failed-store(old)
    }
    let has-special-state = (m.custom-initial.len() > 0
      or m.has-aliases or m.has-unloaded or m.has-functions
      or m.has-structures or m.has-symbolic)
    if not has-special-state {
      // Fast scalar path: state holds only packed scalar results and e/pi.
      let qty-scope = (:)
      let sub-scope = (:)
      let s-names = spec.scope-names
      let scount = s-names.len()
      // Index 0 is lhs-scope-token (only needed for unloaded/alias checks).
      let index = 1
      while index < scount {
        let token = s-names.at(index)
        index += 1
        let sname = if token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2 {
          token.slice(1, token.len() - 1)
        } else { token }
        if sname in qty-scope or sname in units or sname in source-functions { continue }
        let pair = if sname == name {
          target-pair
        } else {
          let bidx = calc.rem(
            bucket-char-codes.at(sname.first(), default: 7) * 13
              + bucket-char-codes.at(sname.last(), default: 11) * 5
              + sname.len(),
            32,
          )
          buckets.at(bidx).value.at(sname, default: none)
        }
        if pair == none { continue }
        let raw = pair.at(1)
        if type(raw) == content and raw.func() == metadata {
          let payload = raw.value
          if type(payload) == dictionary and payload.at("math-once--packed-entry", default: false) == true and payload.qty != none {
            qty-scope.insert(sname, payload.qty)
            if payload.sub != none {
              sub-scope.insert(sname, payload.sub)
            } else {
              let e = payload.entry
              let nt = display-number-tokens(
                e.value,
                exact: e.at("exact", default: e.value),
                digits: e.at("digits", default: none),
                significant-digits: e.at("significant-digits", default: none),
              )
              let u = e.at("unit-source", default: e.unit)
              sub-scope.insert(sname, if u == none { nt } else if u in units { nt + (u,) } else { nt + unit-tokens-of(u) })
            }
            continue
          }
          if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
            let e = state-entry(raw)
            let p = packed-entry(e).value
            if p.qty != none {
              qty-scope.insert(sname, p.qty)
              let nt = display-number-tokens(
                e.value,
                exact: e.at("exact", default: e.value),
                digits: e.at("digits", default: none),
                significant-digits: e.at("significant-digits", default: none),
              )
              let u = e.at("unit-source", default: e.unit)
              sub-scope.insert(sname, if u == none { nt } else if u in units { nt + (u,) } else { nt + unit-tokens-of(u) })
              continue
            }
          }
        }
        if sname in built-in-const-qty {
          qty-scope.insert(sname, built-in-const-qty.at(sname))
          if substitute-constants { sub-scope.insert(sname, (str(raw),)) }
        }
      }
      if missing-variables(spec.tokens, qty-scope, (), aliases: (:)).len() > 0 {
        return failed-store(old)
      }
      let tokens-checked = (not spec.has-absolute-bars
        and not spec.has-paired-sign
        and not spec.has-display-symbol
        and not spec.has-structure-token
        and not spec.has-conversion
        and spec.paren-balanced)
      let stored = stored-entry(
        spec, (:), (:), (), spec.evaluation-tokens,
        preserve-target: false,
        prepared-scope: qty-scope,
        subs: sub-scope,
        subs-only: true,
        skip-structures: not spec.has-structure-token,
        checked: tokens-checked,
      )
      if type(stored) == dictionary and "error" in stored {
        return failed-store(old)
      }
      let entry = stored.entry
      let cur-seq = st-val.at("seq", default: m.seq)
      let entry-seq = if target-pair != none { target-pair.at(0) } else { cur-seq }
      let next-seq = if target-pair != none { cur-seq } else { cur-seq + 1 }
      target-bucket.insert(name, (entry-seq, packed-entry(entry, sub: stored.sub)))
      buckets.at(target-bucket-idx) = metadata(target-bucket)
      m.insert("last-write", true)
      m.insert("last-display", entry.display.body)
      m.insert("seq", next-seq)
      m.insert("wasm-only", false)
      if type(entry) == dictionary and (entry.at("vector", default: false) or entry.at("matrix", default: false)) {
        m.insert("has-structures", true)
      }
      return metadata((math-once--state: true, buckets: buckets, meta: metadata(m)))
    }
    let update-scope = (:)
    let sub-scope = (:)
    let seen = (:)
    let pending = if m.custom-initial.len() > 0 { m.custom-initial + spec.scope-names } else { spec.scope-names }
    let index = 0
    while index < pending.len() {
      let token = pending.at(index)
      index += 1
      let quoted = token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2
      let sname = if quoted { token.slice(1, token.len() - 1) } else { token }
      if sname in seen { continue }
      seen.insert(sname, true)
      if quoted and sname == "Omega" { pending.push("Ω") }
      let pair = if sname == name { target-pair } else { buckets.at(bucket-index(sname)).value.at(sname, default: none) }
      if pair == none { continue }
      let raw = pair.at(1)
      if type(raw) == content and raw.func() == metadata {
        let payload = raw.value
        if type(payload) == dictionary and payload.at("math-once--packed-entry", default: false) == true and payload.sub != none {
          sub-scope.insert(sname, payload.sub)
        }
      }
      let (item, dependencies) = scope-entry(raw)
      update-scope.insert(sname, item)
      if dependencies.len() > 0 { pending += dependencies }
    }
    let update-aliases = (:)
    let update-unloaded = ()
    if m.has-aliases or m.has-unloaded {
      for (stored-name, item) in update-scope {
        if type(item) == dictionary {
          if item.at("unit-alias", default: false) { update-aliases.insert(stored-name, item.original) }
          if item.at("unloaded", default: false) == true { update-unloaded.push(stored-name) }
        }
      }
    }
    let update-tokens = spec.evaluation-tokens
    let fn-expanded = false
    if m.has-functions {
      let update-expansion = expand-function-calls(spec.evaluation-tokens, update-scope)
      if type(update-expansion) == dictionary and "error" in update-expansion {
        return failed-store(old)
      }
      update-tokens = update-expansion.first()
      fn-expanded = update-expansion.last()
    }
    let update-missing = missing-variables(spec.tokens, update-scope, update-unloaded, aliases: update-aliases)
    if update-missing.len() > 0 {
      return failed-store(old)
    }
    if spec.unit != none and (m.has-aliases or m.has-unloaded) {
      let update-unit-tokens = unit-scope-tokens(spec.unit)
      let update-rescope = false
      if update-unit-tokens.len() > 0 {
        for unit-name in unit-state-names(update-unit-tokens) {
          if buckets.at(bucket-index(unit-name)).value.at(unit-name, default: none) != none {
            update-rescope = true
            break
          }
        }
      }
      if update-rescope {
        update-scope = referenced-scope(spec.scope-tokens + update-unit-tokens, old)
        update-aliases = (:)
        update-unloaded = ()
        for (stored-name, item) in update-scope {
          if type(item) == dictionary {
            if item.at("unit-alias", default: false) { update-aliases.insert(stored-name, item.original) }
            if item.at("unloaded", default: false) == true { update-unloaded.push(stored-name) }
          }
        }
      }
    }
    let skip-structures = not m.has-structures and not spec.has-structure-token and not fn-expanded
    let tokens-checked = (not fn-expanded
      and not spec.has-absolute-bars
      and not spec.has-paired-sign
      and not spec.has-display-symbol
      and not spec.has-structure-token
      and not spec.has-conversion
      and spec.paren-balanced)
    let stored = stored-entry(
      spec, update-scope, update-aliases, update-unloaded, update-tokens,
      preserve-target: name in m.initial,
      subs: sub-scope,
      skip-structures: skip-structures,
      checked: tokens-checked,
    )
    if type(stored) == dictionary and "error" in stored {
      return failed-store(old)
    }
    let entry = stored.entry
    let sub-tokens = stored.sub
    let cur-seq = st-val.at("seq", default: m.seq)
    let entry-seq = if target-pair != none { target-pair.at(0) } else { cur-seq }
    let next-seq = if target-pair != none { cur-seq } else { cur-seq + 1 }
    target-bucket.insert(name, (entry-seq, packed-entry(entry, sub: sub-tokens)))
    buckets.at(target-bucket-idx) = metadata(target-bucket)
    m.insert("last-write", true)
    m.insert("last-display", entry.display.body)
    m.insert("seq", next-seq)
    m.insert("wasm-only", false)
    if type(entry) == dictionary and (entry.at("vector", default: false) or entry.at("matrix", default: false)) {
      m.insert("has-structures", true)
    }
    metadata((math-once--state: true, buckets: buckets, meta: metadata(m)))
  }

  let expand-fast-spec(fast-spec) = {
    let (name, lhs-content, tokens, s-names, precision, unit, block) = fast-spec
    (
      source: none,
      source-tokens: none,
      name: name,
      lhs-content: lhs-content,
      stores-result: true,
      calculated-assignment: false,
      display-only: false,
      parsed-function: none,
      scope-tokens: (s-names.first(),) + tokens,
      scope-names: s-names,
      evaluation-tokens: tokens,
      tokens: tokens,
      full-symbolic-scope: false,
      cas-call: none,
      has-absolute-bars: false,
      has-paired-sign: false,
      has-display-symbol: false,
      has-structure-token: false,
      has-conversion: false,
      paren-balanced: true,
      precision: precision,
      unit: unit,
      size: none,
      block: block,
      show-result: true,
      show-substitution: true,
      show-unit: true,
      result-only: false,
    )
  }

  let store-fast-assignment(fast-spec, old) = {
    let st-val = old.value
    let m = st-val.meta.value
    if (m.custom-initial.len() > 0
      or m.has-aliases or m.has-unloaded or m.has-functions
      or m.has-structures or m.has-symbolic) {
      return store-assignment(expand-fast-spec(fast-spec), old)
    }
    let (name, lhs-content, tokens, s-names, precision, unit, block) = fast-spec
    if name in units or name in built-in-constants or (name.len() >= 2 and "_" not in name and resolve-unit(name) != none) {
      return failed-store(old)
    }
    let buckets = st-val.buckets
    let target-bucket-idx = calc.rem(
      bucket-char-codes.at(name.first(), default: 7) * 13
        + bucket-char-codes.at(name.last(), default: 11) * 5
        + name.len(),
      32,
    )
    let target-bucket = buckets.at(target-bucket-idx).value
    let target-pair = target-bucket.at(name, default: none)
    let qty-scope = (:)
    let sub-scope = (:)
    let rhs-scope = (:)
    let scount = s-names.len()
    let index = 1
    while index < scount {
      let token = s-names.at(index)
      index += 1
      let quoted = token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2
      let sname = if quoted { token.slice(1, token.len() - 1) } else { token }
      if sname in qty-scope {
        if not quoted and sname not in rhs-scope { rhs-scope.insert(sname, true) }
        continue
      }
      if sname in units or sname in source-functions { continue }
      let pair = if sname == name {
        target-pair
      } else {
        let bidx = calc.rem(
          bucket-char-codes.at(sname.first(), default: 7) * 13
            + bucket-char-codes.at(sname.last(), default: 11) * 5
            + sname.len(),
          32,
        )
        buckets.at(bidx).value.at(sname, default: none)
      }
      if pair == none {
        if not quoted and sname != "to" and not (sname.len() >= 2 and "_" not in sname and resolve-unit(sname) != none) {
          return failed-store(old)
        }
        continue
      }
      let raw = pair.at(1)
      if type(raw) == content and raw.func() == metadata {
        let payload = raw.value
        if type(payload) == dictionary and payload.at("math-once--packed-entry", default: false) == true and payload.qty != none {
          qty-scope.insert(sname, payload.qty)
          if not quoted { rhs-scope.insert(sname, true) }
          if payload.sub != none {
            sub-scope.insert(sname, payload.sub)
          } else {
            let e = payload.entry
            let nt = display-number-tokens(
              e.value,
              exact: e.at("exact", default: e.value),
              digits: e.at("digits", default: none),
              significant-digits: e.at("significant-digits", default: none),
            )
            let u = e.at("unit-source", default: e.unit)
            sub-scope.insert(sname, if u == none { nt } else if u in units { nt + (u,) } else { nt + unit-tokens-of(u) })
          }
          continue
        }
      }
      if sname in built-in-const-qty {
        qty-scope.insert(sname, built-in-const-qty.at(sname))
        if not quoted { rhs-scope.insert(sname, true) }
        if substitute-constants { sub-scope.insert(sname, (str(raw),)) }
      } else {
        return store-assignment(expand-fast-spec(fast-spec), old)
      }
    }
    let res = fast-calculate(tokens, precision, qty-scope, unit, strict-units)
    if type(res) == dictionary and "error" in res {
      return failed-store(old)
    }
    let labelled-body = lhs-content + eq-sep + render-tokens(tokens, scope: rhs-scope)
    let (expanded, has-variables) = if sub-scope.len() == 0 {
      (tokens, false)
    } else {
      expand-variables(tokens, (:), substitute-constants: substitute-constants, subs: sub-scope, subs-only: true)
    }
    if has-variables {
      labelled-body += eq-sep + render-tokens(expanded)
    }
    let last-visible-tokens = if has-variables { expanded } else { tokens }
    let res-tokens = res.res-tokens
    let is-equiv = if last-visible-tokens == res-tokens {
      true
    } else if last-visible-tokens.len() != res-tokens.len() and "(" not in last-visible-tokens and "(" not in res-tokens {
      false
    } else if (("/" in last-visible-tokens) != ("/" in res-tokens)
      or ("*" in last-visible-tokens) != ("*" in res-tokens)
      or ("+" in last-visible-tokens) != ("+" in res-tokens)
      or ("^" in last-visible-tokens) != ("^" in res-tokens)) {
      false
    } else if last-visible-tokens.len() == 2 and res-tokens.len() == 2 and last-visible-tokens.at(0) == res-tokens.at(0) and last-visible-tokens.at(1) == "\"" + res-tokens.at(1) + "\"" {
      true
    } else {
      equivalent-tokens(last-visible-tokens, res-tokens)
    }
    if not is-equiv {
      labelled-body += eq-sep + res.rendered
    }
    let entry = res.entry
    entry.insert("display", math.equation(labelled-body, block: block))
    entry.insert("variable", name)
    let cur-seq = st-val.at("seq", default: m.seq)
    let entry-seq = if target-pair != none { target-pair.at(0) } else { cur-seq }
    let next-seq = if target-pair != none { cur-seq } else { cur-seq + 1 }
    target-bucket.insert(name, (entry-seq, metadata((
      math-once--packed-entry: true,
      entry: entry,
      qty: res.qty,
      sub: res.sub,
      rendered: res.rendered,
    ))))
    buckets.at(target-bucket-idx) = metadata(target-bucket)
    m.insert("last-write", true)
    m.insert("last-display", labelled-body)
    m.insert("seq", next-seq)
    m.insert("wasm-only", false)
    metadata((math-once--state: true, buckets: buckets, meta: metadata(m)))
  }

  let store-function(spec, old) = {
    let parsed-function = spec.parsed-function
    let target = old.at(parsed-function.name, default: none)
    let target-is-dictionary = type(target) == dictionary
    if ((target-is-dictionary and target.at("unit-alias", default: false))
      or ((is-built-in-constant(parsed-function.name)
        or resolve-unit(parsed-function.name) != none)
        and not (target-is-dictionary and target.at("unloaded", default: false) == true))) {
      return old
    }
    old.insert(parsed-function.name, parsed-function)
    old
  }

  // Render the equation against the state at the caller's context. With
  // `update: none`, the caller emits the state update itself.
  let equation-content(spec, variables, update) = {
    let name = spec.name
    let source = spec.source
    let tokens = spec.tokens
    let evaluation-tokens = spec.evaluation-tokens
    let scope-tokens = spec.scope-tokens
    let parsed-function = spec.parsed-function
    let stores-result = spec.stores-result
    let calculated-assignment = spec.calculated-assignment
    let display-only = spec.display-only
    let full-symbolic-scope = spec.full-symbolic-scope
    let has-absolute-bars = spec.has-absolute-bars
    let has-paired-sign = spec.has-paired-sign
    let has-display-symbol = spec.has-display-symbol
    let result-only = spec.result-only
    let show-result = spec.show-result
    let show-substitution = spec.show-substitution
    let show-unit = spec.show-unit
    let unit = spec.unit
    let size = spec.size
    let block = spec.block
    let full-current = variables.get()
    let st-val = full-current.value
    let buckets = st-val.buckets
    let m = st-val.meta.value
    // Fast path: inline result-only lookup of a single stored scalar variable
    // whose precision and unit already match the request.
    if (result-only
      and name == none
      and parsed-function == none
      and not display-only
      and unit == none
      and size == none
      and not has-absolute-bars
      and not has-paired-sign
      and not has-display-symbol
      and tokens.len() == 1
      and evaluation-tokens.len() == 1
      and type(spec.precision) == int
      and m.custom-initial.len() == 0
      and not m.has-aliases
      and not m.has-unloaded) {
      let tok = tokens.first()
      let bidx = calc.rem(
        bucket-char-codes.at(tok.first(), default: 7) * 13
          + bucket-char-codes.at(tok.last(), default: 11) * 5
          + tok.len(),
        32,
      )
      let pair = buckets.at(bidx).value.at(tok, default: none)
      if pair != none {
        let raw = pair.at(1)
        if type(raw) == content and raw.func() == metadata {
          let payload = raw.value
          if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
            if show-unit and payload.at(6) == spec.precision {
              return eval(payload.at(5), mode: "math", scope: _wasm-eval-scope).body
            }
          }
          if (type(payload) == dictionary
            and payload.at("math-once--packed-entry", default: false) == true
            and payload.qty != none) {
            let entry = payload.entry
            if (entry.at("digits", default: none) == spec.precision
              and "significant-digits" not in entry
              and entry.at("size", default: none) == none
              and entry.at("affine-kind", default: none) == none
              and entry.at("custom-units", default: (:)).len() == 0
              and not (payload.qty.dims == dim-length-1 and calc.abs(entry.si-value) > 0 and calc.abs(entry.si-value) < 1)) {
              if show-unit and payload.at("rendered", default: none) != none {
                return payload.rendered
              }
              return render-result(entry, show-unit: show-unit)
            }
          }
        }
      }
    }
    let has-special-state = (m.custom-initial.len() > 0
      or m.has-aliases or m.has-unloaded or m.has-functions
      or m.has-structures or m.has-symbolic)
    let qty-scope = (:)
    let sub-scope = (:)
    let all-pre-normalized = not has-special-state and not full-symbolic-scope
    // As in store-assignment, select entries before calling memoized helpers.
    let current = if full-symbolic-scope { unpack-state(full-current) } else {
      let selected = (:)
      let seen = (:)
      let pending = if m.custom-initial.len() > 0 { m.custom-initial + spec.scope-names } else { spec.scope-names }
      let follow-deps = m.has-functions or m.has-aliases or m.has-unloaded or m.has-structures
      let index = 0
      while index < pending.len() {
        let token = pending.at(index)
        index += 1
        let quoted = token.starts-with("\"") and token.ends-with("\"") and token.len() >= 2
        let sname = if quoted { token.slice(1, token.len() - 1) } else { token }
        if sname in seen { continue }
        seen.insert(sname, true)
        if quoted and sname == "Omega" { pending.push("Ω") }
        let pair = buckets.at(bucket-index(sname)).value.at(sname, default: none)
        if pair == none { continue }
        let raw = pair.at(1)
        if type(raw) == content and raw.func() == metadata {
          let payload = raw.value
          if type(payload) == dictionary and payload.at("math-once--packed-entry", default: false) == true {
            if all-pre-normalized {
              if payload.qty != none { qty-scope.insert(sname, payload.qty) } else { all-pre-normalized = false }
            }
            if payload.sub != none { sub-scope.insert(sname, payload.sub) }
            let (item, deps) = scope-entry(raw)
            selected.insert(sname, item)
            if follow-deps and deps.len() > 0 { pending += deps }
            continue
          }
        }
        if type(raw) in (int, float, decimal) {
          selected.insert(sname, raw)
          if all-pre-normalized {
            if sname in built-in-const-qty { qty-scope.insert(sname, built-in-const-qty.at(sname)) }
            else { all-pre-normalized = false }
          }
          continue
        }
        all-pre-normalized = false
        let (item, dependencies) = scope-entry(raw)
        selected.insert(sname, item)
        if dependencies.len() > 0 { pending += dependencies }
      }
      selected
    }
    let aliases = (:)
    let unloaded = ()
    if m.has-aliases or m.has-unloaded {
      for (stored-name, item) in current {
        if type(item) == dictionary {
          if item.at("unit-alias", default: false) { aliases.insert(stored-name, item.original) }
          if item.at("unloaded", default: false) == true { unloaded.push(stored-name) }
        }
      }
    }
    if parsed-function != none {
      if result-only {
        builder-error("a function definition has no calculated result to show by itself")
        return
      }
      let function-name-is-unloaded = parsed-function.name in unloaded
      let reserved-function-name = (parsed-function.name in aliases
        or (is-built-in-constant(parsed-function.name) and not function-name-is-unloaded)
        or (resolve-unit(parsed-function.name) != none and not function-name-is-unloaded))
      update-state(variables, update)
      if reserved-function-name {
        builder-error("`" + parsed-function.name + "` is a reserved unit or constant name and cannot be used as a function")
        return
      }
      render-tokens(tokenize(source.replace(":=", "=")), scope: current, aliases: aliases)
      return
    }
    let assignment-is-unloaded = stores-result and name != none and name in unloaded
    let illegal-assignment = (stores-result
      and name != none
      and (resolve-unit(name) != none or name in aliases or is-built-in-constant(name))
      and not assignment-is-unloaded)
    let reserved-name-kind = if name != none and is-built-in-constant(name) {
      "a built-in constant"
    } else {
      "a unit name"
    }
    if has-paired-sign and stores-result and not illegal-assignment {
      builder-error("plus/minus expressions have two paired results and cannot be stored as one value")
      return
    }
    if has-display-symbol {
      if illegal-assignment {
        builder-error("`" + name + "` is " + reserved-name-kind + " and cannot be used as a variable")
      } else if stores-result {
        builder-error("display-only mathematical symbols cannot be stored as one numeric value")
      } else if result-only {
        builder-error("a display-only expression has no calculated result to show by itself")
      } else {
        let visible-tokens = if calculated-assignment {
          if spec.source-tokens != none { spec.source-tokens } else { tokenize(source) }
        } else {
          tokens
        }
        render-tokens(visible-tokens, scope: current, aliases: aliases)
      }
      return
    }
    let cas-call = spec.cas-call
    if cas-call != none and cas-call.operation in current {
      let operation = current.at(cas-call.operation)
      if type(operation) == dictionary and operation.at("function", default: false) {
        cas-call = none
      }
    }
    if cas-call != none {
      let illegal-symbolic-assignment = (stores-result
        and name != none
        and (name in aliases or is-built-in-constant(name)))
      if illegal-symbolic-assignment {
        builder-error("`" + name + "` is " + reserved-name-kind + " and cannot be used as a variable")
        return
      }
      if unit != none or size != none {
        builder-error("symbolic calculations do not accept unit or size")
        return
      }

      let result = symbolic-result(cas-call, current)
      if type(result) == dictionary and "error" in result {
        builder-error(result.error)
        return
      }

      let written = render-tokens(evaluation-tokens, scope: current, aliases: aliases)
      let labelled-body = if name != none {
        let name-scope = current
        name-scope.insert(name, 0)
        (render-tokens((name,), scope: name-scope, aliases: aliases)
          + h(0.25em) + math.eq + h(0.25em) + written)
      } else {
        written
      }
      if (name == none or not stores-result or show-result) {
        labelled-body += h(0.25em) + math.eq + h(0.25em) + render-symbolic-result(result)
      }
      if result-only {
        labelled-body = render-symbolic-result(result)
      }

      if stores-result {
        result.insert("display", math.equation(labelled-body, block: block))
        result.insert("variable", name)
        update-state(variables, old => {
          old.insert(name, result)
          old
        })
        result.display.body
      } else {
        labelled-body
      }
      return
    }
    let function-expansion = if display-only or not m.has-functions { (evaluation-tokens, false) } else { expand-function-calls(evaluation-tokens, current) }
    let function-error = if type(function-expansion) == dictionary and "error" in function-expansion { function-expansion.error } else { none }
    let calculation-tokens = if function-error == none { function-expansion.first() } else { tokens }
    let fn-expanded = function-error == none and function-expansion.last()
    let missing = if display-only { () } else { missing-variables(tokens, current, unloaded, aliases: aliases) }
    let evaluates = not (illegal-assignment or display-only or missing.len() > 0 or function-error != none)
    if evaluates and unit != none and not full-symbolic-scope and (m.has-aliases or m.has-unloaded) {
      let unit-tokens = unit-scope-tokens(unit)
      let rescope = false
      for unit-name in unit-state-names(unit-tokens) {
        if buckets.at(bucket-index(unit-name)).value.at(unit-name, default: none) != none { rescope = true; break }
      }
      if rescope {
        all-pre-normalized = false
        current = referenced-scope(scope-tokens + unit-tokens, full-current)
        aliases = (:)
        unloaded = ()
        for (stored-name, item) in current {
          if type(item) == dictionary {
            if item.at("unit-alias", default: false) { aliases.insert(stored-name, item.original) }
            if item.at("unloaded", default: false) == true { unloaded.push(stored-name) }
          }
        }
      }
    }
    let skip-structures = not m.has-structures and not spec.has-structure-token and not fn-expanded
    let tokens-checked = (not fn-expanded
      and not has-absolute-bars
      and not has-paired-sign
      and not has-display-symbol
      and not spec.has-structure-token
      and not spec.has-conversion
      and spec.paren-balanced)
    let result = if not evaluates { none } else if stores-result {
      let stored = stored-entry(
        spec, current, aliases, unloaded, calculation-tokens,
        preserve-target: name in m.initial,
        prepared-scope: if all-pre-normalized { qty-scope } else { none },
        subs: sub-scope,
        skip-structures: skip-structures,
        checked: tokens-checked,
      )
      if type(stored) == dictionary and "error" in stored { stored } else { stored.entry }
    } else if skip-structures {
      calculate(
        calculation-tokens.join(" "),
        digits: spec.precision,
        scope: if all-pre-normalized { current } else { numeric-scope(current) },
        unit: unit,
        size: size,
        block: block,
        unloaded: unloaded,
        aliases: aliases,
        strict-units: strict-units,
        soft: true,
        render: false,
        prepared-tokens: calculation-tokens,
        prepared-scope: if all-pre-normalized { qty-scope } else { none },
        checked: tokens-checked,
      )
    } else {
      calculate-expanded(
        calculate,
        calculation-tokens,
        spec.precision,
        current,
        unit,
        size,
        block,
        unloaded,
        aliases,
        strict-units: strict-units,
        render: false,
      )
    }
    let calculation-error = if type(result) == dictionary and "error" in result { result.error } else { none }
    let unresolved-absolute = (has-absolute-bars
      and (missing.len() > 0 or function-error != none or calculation-error != none))

    if illegal-assignment {
      if update != none and not has-paired-sign { variables.update(update) }
      builder-error("`" + name + "` is " + reserved-name-kind + " and cannot be used as a variable")
    } else if unresolved-absolute and stores-result {
      if update != none { variables.update(update) }
      builder-error("a non-numeric absolute-value expression cannot be stored as one value")
    } else if unresolved-absolute {
      let visible-tokens = if calculated-assignment {
        if spec.source-tokens != none { spec.source-tokens } else { tokenize(source) }
      } else { tokens }
      render-tokens(visible-tokens, scope: current, aliases: aliases)
    } else if missing.len() > 0 and stores-result {
      // Contextual state reads lag behind updates during layout. Queue a
      // second evaluation against the state seen by the update itself so a
      // chain of stored assignments can advance without one layout pass per
      // dependency.
      if update != none { variables.update(update) }
      builder-error("`" + missing.first() + "` is not set")
    } else if missing.len() > 0 and result-only {
      builder-error("`" + missing.first() + "` is not set, so there is no result to show")
    } else if missing.len() > 0 and (calculated-assignment or has-paired-sign) {
      // Preserve ordinary symbolic equations when their right-hand side
      // cannot be evaluated from known variables, numbers, and units.
      let visible-tokens = if spec.source-tokens != none { spec.source-tokens } else { tokenize(source) }
      render-tokens(visible-tokens, scope: current, aliases: aliases)
    } else if missing.len() > 0 {
      builder-error("`" + missing.first() + "` is not set")
    } else if function-error != none {
      if update != none and stores-result { variables.update(update) }
      builder-error(function-error)
    } else if calculation-error != none {
      if update != none and stores-result { variables.update(update) }
      builder-error(calculation-error)
    } else if display-only {
      if result-only {
        builder-error("a display-only equation has no calculated result to show by itself")
      } else {
        render-tokens(tokens, scope: current, aliases: aliases)
      }
    } else if name != none {
      if stores-result {
        // stored-entry already rendered the display and marked an unloaded name.
        if update != none { variables.update(update) }
        result.display.body
      } else {
        assignment-body(spec, result, current, aliases, subs: sub-scope)
      }
    } else {
      if result-only {
        return render-result(result, aliases: aliases, show-unit: show-unit)
      }
      let labelled-body = render-tokens(tokens, scope: render-scope-names(tokens, current), aliases: aliases)
      if (show-substitution
        and fn-expanded
        and vector-components(calculation-tokens) == none
        and matrix-rows(calculation-tokens) == none) {
        labelled-body += eq-sep + render-tokens(calculation-tokens, scope: render-scope-names(calculation-tokens, numeric-scope(current)), aliases: aliases)
      }
      let (expanded, has-variables) = if spec.show-substitution {
        expand-variables(tokens, current, substitute-constants: substitute-constants, subs: sub-scope)
      } else { (tokens, false) }
      if has-variables and show-substitution {
        labelled-body += eq-sep + render-tokens(expanded, aliases: aliases)
      }
      let last-visible-tokens = if has-variables and show-substitution { expanded } else { tokens }
      if is-structure-result(result) {
        if not structure-equivalent(last-visible-tokens, result) {
          labelled-body += eq-sep + render-result(result, aliases: aliases, show-unit: show-unit)
        }
      } else if result.at("alternatives", default: false) {
        labelled-body += eq-sep + render-result(result, aliases: aliases, show-unit: show-unit)
      } else {
        let num-tokens = display-number-tokens(
          result.value,
          exact: result.at("exact", default: result.value),
          digits: result.at("digits", default: none),
          significant-digits: result.at("significant-digits", default: none),
        )
        let unit = result.at("unit-source", default: result.unit)
        let unit-tokens = if unit == none { () } else if unit in units { (unit,) } else { unit-tokens-of(unit) }
        let res-tokens = if unit == none {
          num-tokens
        } else if is-scientific-size-unit(unit) {
          num-tokens + ("*",) + unit-tokens
        } else {
          num-tokens + unit-tokens
        }
        if not equivalent-tokens(last-visible-tokens, res-tokens) {
          labelled-body += eq-sep + render-scalar-parts(num-tokens, unit, unit-tokens, aliases: aliases, show-unit: show-unit)
        }
      }
      labelled-body
    }
  }

  let default-digits = digits
  let default-auto-digits = auto-digits
  let default-block = block
  let default-supplement = supplement
  let default-precision = automatic-precision(digits, auto-digits)
  let variables = builder-state(key, initial: initial-state)
  let fast-store-body(fast-spec) = {
    let update = store-fast-assignment.with(fast-spec)
    [#variables.update(update)#context {
      if query(here()).len() == 0 { return [] }
      let m = variables.get().value.meta.value
      if m.last-write {
        m.last-display
      } else {
        equation-content(expand-fast-spec(fast-spec), variables, none)
      }
    }]
  }
  let fast-result-only-content(tok, block) = {
    let st-val = variables.get().value
    let m = st-val.meta.value
    if m.custom-initial.len() == 0 and not m.has-aliases and not m.has-unloaded {
      let bidx = calc.rem(
        bucket-char-codes.at(tok.first(), default: 7) * 13
          + bucket-char-codes.at(tok.last(), default: 11) * 5
          + tok.len(),
        32,
      )
      let pair = st-val.buckets.at(bidx).value.at(tok, default: none)
      if pair != none {
        let raw = pair.at(1)
        if type(raw) == content and raw.func() == metadata {
          let payload = raw.value
          if type(payload) == array and payload.at(0, default: none) == "__mo_we" {
            if show-unit and payload.at(6) == spec.precision {
              return eval(payload.at(5), mode: "math", scope: _wasm-eval-scope).body
            }
          }
          if (type(payload) == dictionary
            and payload.at("math-once--packed-entry", default: false) == true
            and payload.qty != none) {
            let entry = payload.entry
            if (entry.at("digits", default: none) == default-precision
              and "significant-digits" not in entry
              and entry.at("size", default: none) == none
              and entry.at("affine-kind", default: none) == none
              and entry.at("custom-units", default: (:)).len() == 0
              and not (payload.qty.dims == dim-length-1 and calc.abs(entry.si-value) > 0 and calc.abs(entry.si-value) < 1)) {
              if payload.at("rendered", default: none) != none {
                return payload.rendered
              }
              return render-result(entry)
            }
          }
        }
      }
    }
    let spec = (
      source: none,
      source-tokens: (tok,),
      name: none,
      lhs-content: none,
      stores-result: false,
      calculated-assignment: false,
      display-only: false,
      parsed-function: none,
      scope-tokens: (tok,),
      scope-names: (tok,),
      evaluation-tokens: (tok,),
      tokens: (tok,),
      full-symbolic-scope: false,
      cas-call: none,
      has-absolute-bars: false,
      has-paired-sign: false,
      has-display-symbol: false,
      has-structure-token: false,
      has-conversion: false,
      paren-balanced: true,
      precision: default-precision,
      unit: none,
      size: none,
      block: block,
      show-result: true,
      show-substitution: true,
      show-unit: true,
      result-only: true,
    )
    equation-content(spec, variables, none)
  }
  let runner-options = (
    "digits", "auto-digits", "unit", "size", "show-result", "show-substitution",
    "show-unit", "result-only", "hidden", "block", "label", "caption", "gap", "supplement",
  )
  let runner-options-map = (
    digits: true, auto-digits: true, unit: true, size: true,
    show-result: true, show-substitution: true, show-unit: true,
    result-only: true, hidden: true, block: true, label: true,
    caption: true, gap: true, supplement: true,
  )
  (..args) => {
    let pos = args.pos()
    if pos.len() > 1 {
      panic("math-once calculate: the runner accepts at most one expression")
    }
    let named = args.named()
    let internal-mode = none
    let internal-old = none
    if _internal {
      if "_mo_store_old" in named {
        internal-mode = "store"
        internal-old = named.remove("_mo_store_old")
      } else if "_mo_eq_body" in named {
        internal-mode = "body"
        let _ = named.remove("_mo_eq_body")
      }
    }
    let nlen = named.len()
    let pre-direct-pack = none
    if internal-mode == none and pos.len() == 1 {
      let raw-source = pos.first()
      if type(raw-source) == content and raw-source.func() == math.equation {
        if nlen == 0 or (nlen == 1 and "unit" in named) {
          let unit = if nlen == 1 { named.at("unit") } else { none }
          if unit != none {
            let unit-error = _unit-option-error(unit)
            if unit-error != none { panic("math-once calculation-builder: " + unit-error) }
          }
          pre-direct-pack = math-body-to-tokens(raw-source.body, true, with-meta: true)
          if pre-direct-pack != none {
            let (direct-tokens, direct-names, d-bar, d-eq-count, d-has-to, d-struct, d-pdepth) = pre-direct-pack
            if (direct-tokens.len() >= 3
              and direct-tokens.at(1) == ":="
              and not d-bar
              and not d-struct
              and d-eq-count == 0
              and not d-has-to
              and d-pdepth == 0) {
              let lhs-tok = direct-tokens.first()
              let lhs-quoted = lhs-tok.len() >= 2 and lhs-tok.starts-with("\"") and lhs-tok.ends-with("\"")
              let lhs-name = if lhs-quoted { lhs-tok.slice(1, lhs-tok.len() - 1) } else { lhs-tok }
              if lhs-name.len() > 0 and lhs-name.first() in ascii-letters {
                let eval-tokens = direct-tokens.slice(2)
                if eval-tokens.len() < 3 or eval-tokens.first() not in cas-functions {
                  let lhs-content = if lhs-name.len() >= 3 and lhs-name.slice(1).first() == "_" {
                    let sub = lhs-name.slice(2)
                    if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
                      math.attach(source-symbol(lhs-name.first()), b: text(sub))
                    } else if not lhs-name.starts-with("arrow_") and lhs-name not in degree-tokens and lhs-name not in source-functions {
                      native-variable(lhs-name)
                    } else { none }
                  } else if not lhs-name.starts-with("arrow_") and lhs-name not in degree-tokens and lhs-name not in source-functions {
                    if "_" not in lhs-name {
                      if lhs-name in variable-symbols { source-symbol(variable-symbols.at(lhs-name)) } else { text(lhs-name) }
                    } else { native-variable(lhs-name) }
                  } else { none }
                  if lhs-content != none {
                    let block = if default-block == auto { raw-source.block } else { default-block }
                    let body = fast-store-body((lhs-name, lhs-content, eval-tokens, direct-names, default-precision, unit, block))
                    return if default-supplement == auto {
                      math.equation(body, block: block)
                    } else {
                      math.equation(body, block: block, supplement: default-supplement)
                    }
                  }
                }
              }
            }
          }
        } else if nlen == 1 and "result-only" in named {
          let ro = named.at("result-only")
          if type(ro) != bool {
            panic("math-once calculation-builder: result-only must be a boolean")
          }
          if ro and type(default-precision) == int {
            let b = raw-source.body
            let bf = b.func()
            let tok = if bf == source-symbol {
              let t = b.text
              if t.len() == 1 and t in ascii-letters { t } else { none }
            } else if bf == math.attach and not b.has("tr") and not b.has("tl") and not b.has("br") and not b.has("bl") and not b.has("t") and b.has("b") and b.base.func() == source-symbol {
              let bt = b.base.text
              if bt.len() == 1 and bt in ascii-letters and b.b.func() == text {
                let st = b.b.text
                let sl = st.len()
                if (sl == 1 and (st in digit-chars or st in ascii-letters)) or (sl == 2 and st.first() in digit-chars and st.last() in digit-chars) {
                  bt + "_" + st
                } else { none }
              } else { none }
            } else { none }
            if tok != none {
              let block = if default-block == auto { false } else { default-block }
              let body = context fast-result-only-content(tok, block)
              return if default-supplement == auto {
                math.equation(body, block: block)
              } else {
                math.equation(body, block: block, supplement: default-supplement)
              }
            }
          }
        }
      }
    }
    let call-digits = default-digits
    let call-auto-digits = default-auto-digits
    let unit = none
    let size = none
    let show-result = true
    let show-substitution = true
    let show-unit = true
    let result-only = false
    let hidden = false
    let call-block = default-block
    let label = none
    let caption = none
    let gap = 0.65em
    let call-supplement = default-supplement
    if nlen == 1 and "unit" in named {
      unit = named.at("unit")
      if unit != none {
        let unit-error = _unit-option-error(unit)
        if unit-error != none { panic("math-once calculation-builder: " + unit-error) }
      }
    } else if nlen == 1 and "result-only" in named {
      result-only = named.at("result-only")
      if type(result-only) != bool {
        panic("math-once calculation-builder: result-only must be a boolean")
      }
    } else if nlen > 0 {
      if "result-only" in named {
        result-only = named.at("result-only")
        if type(result-only) != bool {
          panic("math-once calculation-builder: result-only must be a boolean")
        }
      }
      if "digits" in named {
        call-digits = named.at("digits")
        if call-digits != default-digits and not valid-digits(call-digits) {
          panic("math-once calculation-builder: " + digits-message)
        }
      }
      if "show-substitution" in named {
        show-substitution = named.at("show-substitution")
        if type(show-substitution) != bool {
          panic("math-once calculation-builder: show-substitution must be a boolean")
        }
      }
      if "show-unit" in named {
        show-unit = named.at("show-unit")
        if type(show-unit) != bool {
          panic("math-once calculation-builder: show-unit must be a boolean")
        }
      }
      for k in named.keys() {
        if k not in runner-options-map {
          panic(
            "math-once calculation-builder: unknown option `" + k + ":`; the options are "
            + runner-options.map(option => "`" + option + ":`").join(", "),
          )
        }
      }
      if "unit" in named {
        unit = named.at("unit")
        if unit != none {
          let unit-error = _unit-option-error(unit)
          if unit-error != none { panic("math-once calculation-builder: " + unit-error) }
        }
      }
      if "size" in named { size = named.at("size") }
      if "show-result" in named {
        show-result = named.at("show-result")
        if type(show-result) != bool {
          panic("math-once calculation-builder: show-result must be a boolean")
        }
      }
      if "label" in named {
        label = named.at("label")
        if label != none {
          let error = _label-option-error(label)
          if error != none { panic("math-once calculation-builder: " + error) }
        }
      }
      if "gap" in named {
        gap = named.at("gap")
        if gap != 0.65em {
          let error = _gap-option-error(gap)
          if error != none { panic("math-once calculation-builder: " + error) }
        }
      }
      if "supplement" in named {
        call-supplement = named.at("supplement")
        if call-supplement != default-supplement {
          let error = _supplement-option-error(call-supplement)
          if error != none { panic("math-once calculation-builder: " + error) }
        }
      }
      if "hidden" in named {
        hidden = named.at("hidden")
        if type(hidden) != bool {
          panic("math-once calculation-builder: hidden must be a boolean")
        }
      }
      if "auto-digits" in named {
        call-auto-digits = named.at("auto-digits")
        if call-auto-digits != default-auto-digits and not valid-auto-digits(call-auto-digits) {
          return builder-error(auto-digits-message)
        }
      }
      if "block" in named {
        call-block = named.at("block")
        if call-block != default-block and call-block != auto and type(call-block) != bool {
          panic("math-once calculation-builder: block must be auto or a boolean")
        }
      }
      if "caption" in named { caption = named.at("caption") }
    }
    if pos.len() == 0 {
      let visible = (:)
      for (name, value) in unpack-state(variables.get()) {
        if (not is-unloaded-marker(value)
          and not is-unit-alias(value)
          and not is-initial-state-marker(value)
          and not is-built-in-constant(name)) {
          visible.insert(name, value)
        }
      }
      return visible
    }
    let raw-source = pos.first()
    let is-math-source = type(raw-source) == content and raw-source.func() == math.equation
    let source-block = if is-math-source { raw-source.block } else { none }
    let block = if call-block == auto {
      if result-only { false } else if source-block == none { true } else { source-block }
    } else {
      call-block
    }

    let source = none
    let source-tokens = none
    let is-assignment = false
    let stores-result = false
    let parsed-function = none
    let name = none
    let display-only = false
    let evaluation-tokens = none
    let scope-tokens = none
    let lhs-scope-token = none
    let s-names = none
    let has-absolute-bars = false
    let has-paired-sign = false
    let has-math-sym = false
    let has-structure-token = false
    let conversion-index = none
    let paren-balanced = true

    let direct-pack = if pre-direct-pack != none { pre-direct-pack } else if is-math-source { math-body-to-tokens(raw-source.body, true, with-meta: true) } else { none }
    if direct-pack != none {
      let (direct-tokens, direct-names, d-bar, d-eq-count, d-has-to, d-struct, d-pdepth) = direct-pack
      let dlen = direct-tokens.len()
      if dlen >= 3 and (direct-tokens.at(1) == ":=" or direct-tokens.at(1) == "=") {
        let lhs-tok = direct-tokens.first()
        let lhs-quoted = lhs-tok.len() >= 2 and lhs-tok.starts-with("\"") and lhs-tok.ends-with("\"")
        let lhs-name = if lhs-quoted { lhs-tok.slice(1, lhs-tok.len() - 1) } else { lhs-tok }
        let lhs-ok = lhs-name.len() > 0 and lhs-name.first() in ascii-letters
        if lhs-ok {
          is-assignment = true
          stores-result = direct-tokens.at(1) == ":="
          name = lhs-name
          evaluation-tokens = direct-tokens.slice(2)
          lhs-scope-token = lhs-tok
          if not stores-result { source-tokens = direct-tokens }
          s-names = direct-names
          has-absolute-bars = d-bar
          has-structure-token = d-struct
          paren-balanced = d-pdepth == 0
          let rhs-has-eq = if stores-result { d-eq-count > 0 } else { d-eq-count > 1 }
          if d-has-to or rhs-has-eq {
            let depth = 0
            let idx = 0
            let ec = evaluation-tokens.len()
            while idx < ec {
              let tok = evaluation-tokens.at(idx)
              if tok == "(" { depth += 1 }
              else if tok == ")" { depth -= 1 }
              else if (tok == "to" or tok == "=") and depth == 0 {
                conversion-index = idx
                break
              }
              idx += 1
            }
          }
        }
      }
      if not is-assignment {
        if ":=" in direct-tokens {
          // Function definition or malformed `:=`: use full source parser.
          direct-pack = none
        } else {
          display-only = d-eq-count > 0
          evaluation-tokens = direct-tokens
          scope-tokens = direct-tokens
          source-tokens = direct-tokens
          s-names = direct-names
          has-absolute-bars = d-bar
          has-structure-token = d-struct
          paren-balanced = d-pdepth == 0
          if not display-only and d-has-to {
            let depth = 0
            let idx = 0
            let ec = evaluation-tokens.len()
            while idx < ec {
              let tok = evaluation-tokens.at(idx)
              if tok == "(" { depth += 1 }
              else if tok == ")" { depth -= 1 }
              else if tok == "to" and depth == 0 {
                conversion-index = idx
                break
              }
              idx += 1
            }
          }
        }
      }
    }

    if direct-pack == none {
      source = input-source(raw-source, preserve-text: true)
      let assignment = source.match(assignment-pattern())
      is-assignment = assignment != none
      stores-result = is-assignment and assignment.captures.at(2) == ":="
      parsed-function = if not is-assignment { function-definition(source) } else { none }
      name = if not is-assignment {
        none
      } else if assignment.captures.at(0) != none {
        assignment.captures.at(0)
      } else {
        assignment.captures.at(1)
      }
      let expression = if not is-assignment { source } else { assignment.captures.at(3) }
      let display-tokens = if not is-assignment { tokenize(source) } else { none }
      display-only = display-tokens != none and "=" in display-tokens
      evaluation-tokens = if not is-assignment { display-tokens } else { tokenize(expression) }
      if is-assignment {
        let name-token = if assignment.captures.at(0) != none { "\"" + name + "\"" } else { name }
        lhs-scope-token = normalized-token(name-token)
        scope-tokens = (lhs-scope-token,) + evaluation-tokens
      } else {
        scope-tokens = display-tokens
      }
      s-names = if lhs-scope-token != none { (lhs-scope-token,) } else { () }
      let depth = 0
      let eval-count = evaluation-tokens.len()
      let idx = 0
      while idx < eval-count {
        let tok = evaluation-tokens.at(idx)
        if tok == "(" {
          depth += 1
        } else if tok == ")" {
          depth -= 1
        } else if tok == "|" {
          has-absolute-bars = true
        } else if tok == "±" or tok == "∓" {
          has-paired-sign = true
        } else if tok == "=" {
          if not display-only and conversion-index == none and depth == 0 { conversion-index = idx }
        } else if tok not in operator-tokens {
          if tok == "to" and not display-only and conversion-index == none and depth == 0 {
            conversion-index = idx
          }
          let head = tok.first()
          if head in ascii-letters {
            if "." not in tok {
              s-names.push(tok)
              if tok == "vec" or tok == "mat" or tok == "matrix" { has-structure-token = true }
            }
          } else if head == "\"" {
            if tok.ends-with("\"") { s-names.push(tok) }
          } else if head == math-symbol-prefix {
            if tok == dot-product-token {
              has-structure-token = true
            } else if tok.ends-with(math-symbol-suffix) {
              has-math-sym = true
            }
          } else if head not in digit-chars and head != "." and head != text-unit-prefix {
            if name-pattern() in tok { s-names.push(tok) }
          }
        }
        idx += 1
      }
      paren-balanced = depth == 0
    }

    if hidden and (not stores-result or parsed-function != none) {
      panic("math-once calculation-builder: hidden requires a stored scalar, vector, or matrix assignment")
    }
    if hidden and (caption != none or label != none) {
      panic("math-once calculation-builder: hidden cannot be combined with caption or label")
    }
    if caption != none and not block {
      panic("math-once calculation-builder: captions require block: true")
    }
    if caption != none and type(caption) not in (content, str) {
      panic("math-once calculation-builder: caption must be content, a string, or none")
    }

    let eval-count = evaluation-tokens.len()
    let tokens = if display-only or conversion-index == none {
      evaluation-tokens
    } else {
      evaluation-tokens.slice(0, conversion-index)
    }
    let symbolic = if eval-count >= 3 and evaluation-tokens.first() in cas-functions {
      symbolic-call(evaluation-tokens)
    } else { none }
    let full-symbolic-scope = symbolic != none
    let has-display-symbol = has-math-sym
    let cas-call = if display-only { none } else { symbolic }
    if has-absolute-bars {
      let absolute-evaluation-tokens = absolute-value-tokens(evaluation-tokens)
      if absolute-evaluation-tokens != none {
        evaluation-tokens = absolute-evaluation-tokens
        if not display-only {
          cas-call = if evaluation-tokens.len() >= 3 and evaluation-tokens.first() in cas-functions {
            symbolic-call(evaluation-tokens)
          } else { none }
        }
      } else {
        has-display-symbol = true
      }
    }
    let precision = if call-digits == default-digits and call-auto-digits == default-auto-digits {
      default-precision
    } else {
      automatic-precision(call-digits, call-auto-digits)
    }
    let lhs-content = if name == none {
      none
    } else if name.len() >= 3 and name.first() in ascii-letters and name.slice(1).first() == "_" {
      let sub = name.slice(2)
      if "_" not in sub and sub.first() in digit-chars and "e" not in sub and "E" not in sub {
        math.attach(source-symbol(name.first()), b: text(sub))
      } else if not name.starts-with("arrow_") and name not in degree-tokens and name not in source-functions {
        native-variable(name)
      } else { none }
    } else if not name.starts-with("arrow_") and name not in degree-tokens and name not in source-functions {
      if "_" not in name {
        if name in variable-symbols { source-symbol(variable-symbols.at(name)) } else { text(name) }
      } else { native-variable(name) }
    } else { none }
    // A stored numeric assignment always emits an update. Once the update has
    // run, the state after it holds the finished display, so the equation reads
    // that instead of evaluating and rendering it again.
    let reads-stored-display = (stores-result
      and parsed-function == none
      and not full-symbolic-scope
      and cas-call == none
      and not has-paired-sign
      and not has-display-symbol)
    let is-fast-store = (internal-mode == none
      and reads-stored-display
      and not has-absolute-bars
      and not has-structure-token
      and conversion-index == none
      and paren-balanced
      and size == none
      and show-result
      and show-substitution
      and show-unit
      and not result-only
      and lhs-content != none)
    let equation-body = if is-fast-store {
      fast-store-body((name, lhs-content, evaluation-tokens, s-names, precision, unit, block))
    } else {
      let full-scope-tokens = if scope-tokens != none {
        scope-tokens
      } else if lhs-scope-token != none {
        (lhs-scope-token,) + evaluation-tokens
      } else {
        evaluation-tokens
      }
      let spec = (
        source: source,
        source-tokens: source-tokens,
        name: name,
        lhs-content: lhs-content,
        stores-result: stores-result,
        calculated-assignment: is-assignment and not stores-result,
        display-only: display-only,
        parsed-function: parsed-function,
        scope-tokens: full-scope-tokens,
        scope-names: s-names,
        evaluation-tokens: evaluation-tokens,
        tokens: tokens,
        full-symbolic-scope: full-symbolic-scope,
        cas-call: cas-call,
        has-absolute-bars: has-absolute-bars,
        has-paired-sign: has-paired-sign,
        has-display-symbol: has-display-symbol,
        has-structure-token: has-structure-token,
        has-conversion: conversion-index != none,
        paren-balanced: paren-balanced,
        precision: precision,
        unit: unit,
        size: size,
        block: block,
        show-result: show-result,
        show-substitution: show-substitution,
        show-unit: show-unit,
        result-only: result-only,
      )
      if internal-mode == "store" {
        return store-assignment(spec, internal-old)
      }
      if internal-mode == "body" {
        return equation-content(spec, variables, none)
      }
      // Created once here, the update stays identical in every layout pass.
      let update = if parsed-function != none {
        store-function.with(spec)
      } else if stores-result {
        store-assignment.with(spec)
      } else {
        none
      }
      if reads-stored-display {
        [#variables.update(update)#context {
          // A new context initially reads the final state. Wait for its own
          // location before reading the status of the immediately preceding write.
          if query(here()).len() == 0 { return [] }
          let m = variables.get().value.meta.value
          if m.last-write {
            m.last-display
          } else {
            equation-content(spec, variables, none)
          }
        }]
      } else {
        context equation-content(spec, variables, update)
      }
    }
    // Avoid memoizing helpers over a context that captures the runner scope.
    let body = if caption == none { equation-body } else { _captioned-body(equation-body, caption, gap) }
    let output = if call-supplement == auto {
      math.equation(body, block: block)
    } else {
      math.equation(body, block: block, supplement: call-supplement)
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

// Normalize a reset or unload argument to a builder state name.
let state-name(value, action) = {
  if not (type(value) == str or (type(value) == content and value.func() in (raw, math.equation))) {
    panic("math-once " + action + ": names must be strings or math, such as `$m$`, not " + repr(value))
  }
  let name = input-source(value).trim()
  if ascii-ident-pattern() not in name {
    panic(
      "math-once " + action
      + ": names must contain letters and optional letter or number subscripts",
    )
  }
  name
}

/// Clear the complete calculation-builder state.
let reset(key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset: " + key-error) }
  builder-state(key).update(default-initial-state)
}

/// Clear selected or all stored values while preserving builder configuration.
let reset-variables(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset-variables: " + key-error) }
  let selected = names.pos().map(value => state-name(value, "reset-variables"))
  context {
    let variables = builder-state(key)
    update-state(variables, old => {
      let initial = state-initial-values(old)
      let kept = old
      let targets = if selected.len() == 0 { old.keys() } else { selected }
      for name in targets {
        let item = kept.at(name, default: none)
        if item == none or is-stored-variable(item) {
          if item != none and is-unloaded(item) {
            let marker = (unloaded: true)
            if name in unit-aliases(old).values() { marker.insert("renamed-unit", true) }
            kept.insert(name, marker)
          } else if item != none {
            let _ = kept.remove(name)
          }
          if name in initial and name not in kept {
            kept.insert(name, initial.at(name))
          }
        }
      }
      if selected.len() == 0 {
        for (name, value) in initial {
          if name not in kept { kept.insert(name, value) }
        }
      }
      kept
    })
  }
}

/// Clear selected or all stored function definitions.
let reset-functions(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset-functions: " + key-error) }
  let selected = names.pos().map(value => state-name(value, "reset-functions"))
  context {
    let variables = builder-state(key)
    update-state(variables, old => {
      let initial = state-initial-values(old)
      let kept = old
      for (name, value) in old {
        if is-stored-function(value) and (selected.len() == 0 or name in selected) {
          let _ = kept.remove(name)
          if name in initial { kept.insert(name, initial.at(name)) }
        }
      }
      kept
    })
  }
}

/// Restore selected or all unit names made available with unload.
let restore-units(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once restore-units: " + key-error) }
  let selected = names.pos().map(value => state-name(value, "restore-units"))
  context {
    let variables = builder-state(key)
    update-state(variables, old => {
      let kept = old
      for (name, value) in old {
        if (is-unloaded(value)
          and name not in unit-aliases(old).values()
          and (selected.len() == 0 or name in selected)) {
          if is-built-in-constant(name) {
            kept.insert(name, built-in-constants.at(name))
          } else {
            let _ = kept.remove(name)
          }
        }
      }
      kept
    })
  }
}

/// Remove selected or all rename-unit relationships.
let reset-unit-aliases(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once reset-unit-aliases: " + key-error) }
  let selected = names.pos().map(value => state-name(value, "reset-unit-aliases"))
  context {
    let variables = builder-state(key)
    update-state(variables, old => {
      let originals = ()
      if selected.len() == 0 {
        for (_, value) in old {
          if is-unit-alias(value) and value.original not in originals {
            originals.push(value.original)
          }
        }
      } else {
        for name in selected {
          let item = old.at(name, default: none)
          let original = if item != none and is-unit-alias(item) {
            item.original
          } else if name in unit-aliases(old).values() {
            name
          } else {
            none
          }
          if original != none and original not in originals { originals.push(original) }
        }
      }
      let kept = (:)
      for (name, value) in old {
        let belongs-to-reset-alias = is-unit-alias(value) and value.original in originals
        if name not in originals and not belongs-to-reset-alias {
          kept.insert(name, value)
        }
      }
      kept
    })
  }
}

/// Temporarily make unit names available as builder variable names.
let unload(..names, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once unload: " + key-error) }
  let selected = names.pos().map(value => state-name(value, "unload"))
  if selected.len() == 0 {
    panic("math-once unload: pass at least one unit name")
  }
  context {
    let variables = builder-state(key)
    update-state(variables, old => {
      for name in selected {
        if is-built-in-constant(name) {
          old.insert(name, (unloaded: true))
        } else if resolve-unit(name) == none {
          continue
        } else if name in old and type(old.at(name)) == dictionary and "si-value" in old.at(name) {
          let value = old.at(name)
          value.insert("unloaded", true)
          old.insert(name, value)
        } else {
          old.insert(name, (unloaded: true))
        }
      }
      old
    })
  }
}

/// Move an active unit spelling to a new alias until reset.
let rename-unit(from, to, key: "math-once-calculation") = {
  let key-error = _key-option-error(key)
  if key-error != none { panic("math-once rename-unit: " + key-error) }
  let from = state-name(from, "rename-unit")
  let to = state-name(to, "rename-unit")
  let rename-info(old) = {
    let aliases = unit-aliases(old)
    let original = aliases.at(from, default: from)
    let source-is-unloaded = from in old and is-unloaded(old.at(from)) and from not in aliases
    let destination-is-unloaded = to in old and is-unloaded-marker(old.at(to))
    let error = if from == to {
      "source and destination must differ"
    } else if resolve-unit(original) == none or source-is-unloaded {
      "`" + from + "` is not an active unit or alias"
    } else if (resolve-unit(to) != none or to in aliases) and not destination-is-unloaded {
      "destination `" + to + "` is already a unit or alias"
    } else if to in old and not is-unloaded-marker(old.at(to)) and not is-unit-alias(old.at(to)) {
      "destination `" + to + "` is already a stored variable"
    } else {
      none
    }

    (aliases, original, error)
  }
  let rename(old) = {
    let (aliases, original, error) = rename-info(old)
    if error != none { return old }
    if from in aliases { let _ = old.remove(from) }
    if original in old and type(old.at(original)) == dictionary and "si-value" in old.at(original) {
      let value = old.at(original)
      value.insert("unloaded", true)
      value.insert("renamed-unit", true)
      old.insert(original, value)
    } else {
      old.insert(original, (unloaded: true, renamed-unit: true))
    }
    old.insert(to, (unit-alias: true, original: original))
    old
  }
  context {
    let variables = builder-state(key)
    let (_, _, error) = rename-info(unpack-state(variables.get()))
    update-state(variables, rename)

    if error != none {
      align(center, text(fill: red, [math-once: #error.]))
    }
  }
}

(
  calculate: calculate,
  automatic-precision: automatic-precision,
  calculation-builder: calculation-builder,
  reset: reset,
  reset-variables: reset-variables,
  reset-functions: reset-functions,
  restore-units: restore-units,
  reset-unit-aliases: reset-unit-aliases,
  unload: unload,
  rename-unit: rename-unit,
  text-unit: text-unit,
)
}

/// Create a literal, dimensionless label for a requested output unit.
///
/// - `label`: Non-empty text to display upright in the unit.
///
/// Use it inside unit math, such as
/// `unit: $#text-unit("lines") / m$`. A known quoted name such as `"cm"`
/// remains centimetres; `text-unit("cm")` is literal text instead.
#let text-unit(label) = (_engine.text-unit)(label)

/// Evaluate a dimensional, unit-aware expression.
///
/// - `source`: A trusted string, raw block, or Typst math equation containing
///   numbers, units, variables, parentheses, `sin`, `cos`, `tan`,
///   `asin`/`arcsin`, `acos`/`arccos`, `atan`/`arctan`, `atan2`, `ln`, `log_b`, `abs`,
///   `floor`, `ceil`, `round`, absolute-value bars, `+`, `-`, `*`, `/`, `^`,
///   `±`, `∓`, and optionally `to` or `=` for output conversion.
/// - `digits`: Decimal places, or `auto` for automatic input precision.
///   Default: `4`, or `auto` when `auto-digits` is "significant".
/// - `auto-digits`: How `digits: auto` counts input precision: "decimal"
///   for decimal places or "significant" for significant figures.
///   Default: "decimal".
/// - `scope`: Numbers or earlier calculate results available as variables.
///   Unit names are reserved and cannot be used as variable names. Stateful
///   calculation builders also reserve their built-in `e` and `pi` constants.
/// - `unit`: Optional requested output unit as a string, raw block, or Typst
///   math equation. This is an alternative to `to` or `=` in `source`.
/// - `size`: Optional positive SI scale for the displayed result. For example,
///   `$10^(-6)$` displays a length in micrometres. It may be combined with the
///   named `unit` argument, but not with `to` or `=` inside the source.
/// - `block`: Whether the rendered equation is centered. Default: `true`.
/// - `strict-units`: Reject unknown quoted units instead of treating them as
///   opaque custom units. Default: `false`.
///
/// Returns a dictionary with `display`, `value`, `exact`, `si-value`,
/// `dimensions`, `unit`, `size`, and `source`.
/// A paired-sign expression instead returns `alternatives: true`, `display`,
/// and tuples named `branches`, `values`, `exacts`, `si-values`, and `units`.
#let calculate(source, digits: none, auto-digits: "decimal", scope: (:), unit: none, size: none, block: true, strict-units: false) = {
  let unit-error = _unit-option-error(unit)
  if unit-error != none { panic("math-once calculate: " + unit-error) }
  let scope-dict = _pairs-to-dict(scope)
  if scope-dict == none {
    panic("math-once calculate: `scope:` must be a dictionary of values, such as `scope: (v: 12)`, not " + repr(scope))
  }
  let scope = scope-dict
  if type(block) != bool {
    panic("math-once calculate: block must be a boolean")
  }
  (_engine.calculate)(
    source,
    digits: (_engine.automatic-precision)(digits, auto-digits),
    scope: scope,
    unit: unit,
    size: size,
    block: block,
    strict-units: strict-units,
  )
}

/// Create a stateful calculator for sequences of equations.
///
/// - `initial-state`: Initial numeric values or calculate results. Unit names
///   are reserved and cannot be used as keys. Default: empty.
/// - `key`: Typst state key. Give independent runners different keys.
/// - `digits`: Default decimal places for runner calls, or `auto`. Default:
///   `4`, or `auto` when `auto-digits` is "significant".
/// - `auto-digits`: How `digits: auto` counts input precision: "decimal"
///   for decimal places or "significant" for significant figures. Fixed
///   integer `digits` settings are unchanged. Default: "decimal".
/// - `block`: `auto` follows Typst math input (`$x$` inline, `$ x $` block)
///   and keeps raw/string input centered. A boolean forces the layout.
///   Default: `auto`.
/// - `supplement`: Optional reference and caption name. Default: `auto`.
/// - `strict`: Panic on calculation errors instead of rendering them in red.
///   Default: `false`.
/// - `strict-units`: Reject unknown quoted units instead of treating them as
///   opaque custom units. Default: `false`.
/// - `substitute-constants`: Show the numeric values of the built-in constants
///   `pi` and `e` in the substituted step instead of their symbols.
///   Default: `false`.
///
/// The returned runner accepts zero or one string, raw block, or Typst math
/// equation plus the named `digits`, `auto-digits`, `unit`, `size`, `show-result`,
/// `show-substitution`, `show-unit`, `result-only`, `hidden`, `block`, `label`, `caption`,
/// `gap`, and `supplement` overrides.
/// Set `show-result: false` on a `:=` definition to store the exact calculated
/// value while showing only the written definition.
/// Scalar, vector, and matrix functions can also be stored with `:=`, such as
/// `$f(x) := x + 1$`, `$arrow(s)(t) := vec(t, t^2)$`, and
/// `$M(t) := mat(t, 0; 0, t)$`, then evaluated by calling them.
/// Stored vectors and matrices support matching-shape addition and subtraction,
/// scalar multiplication and division, matrix multiplication, and matrix-vector
/// products. Use Typst's built-in `mat` for matrices.
/// A definition like `$v := 10 m/s$` stores `v`; `$v = 10 m/s$` calculates and
/// displays the result without storing `v`. Other equations that do not have a
/// simple variable on the left remain display-only. Later expressions show an
/// extra step with stored variable values substituted. A label can be written after
/// the call as `#runner(...) <name>` or passed with `label: <name>`. Calling
/// the runner without an expression returns its result dictionary and must
/// happen in a `context` block. `caption` adds text below a block equation;
/// `gap` controls the space above that caption. Assigning to a reserved unit
/// name prints a red message and does not update the state.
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
) = (_engine.calculation-builder)(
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

/// Reset all builder state, or explicitly select categories and names.
/// `true` selects a whole category; an array selects names; `false` and empty
/// arrays do nothing. With all options `auto`, clear the complete state.
/// Units include unloaded built-in constants e and pi. Focused resets preserve
/// initial-state. Combined operations run variables, functions, units, aliases.
#let reset(
  key: "math-once-calculation",
  variables: auto,
  functions: auto,
  units: auto,
  aliases: auto,
) = {
  let selections = (variables, functions, units, aliases)
  let categories = ("variables", "functions", "units", "aliases")
  // Validate every selection before emitting any state updates.
  for (category, selection) in categories.zip(selections) {
    if selection != auto and type(selection) != bool and type(selection) != array {
      panic("math-once reset: " + category + " must be auto, a boolean, or an array of names")
    }
  }
  if selections.all(value => value == auto) {
    (_engine.reset)(key: key)
  } else {
    let operations = (
      _engine.reset-variables, _engine.reset-functions,
      _engine.restore-units, _engine.reset-unit-aliases,
    )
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
///
/// - `names`: One or more known unit names as strings, raw text, or Typst math.
/// - `key`: The state key of the matching calculation builder. Default:
///   `"math-once-calculation"`.
///
/// The unload lasts until `reset(units: (name,))` restores that catalog spelling
/// or the complete state is cleared with `reset()`.
#let unload(..names, key: "math-once-calculation") = (_engine.unload)(
  ..names,
  key: key,
)

/// Move a unit name to a new alias until the matching reset.
///
/// - `from`: Active catalog unit name or alias.
/// - `to`: New alias. It must not already be an active unit or stored variable.
///   A catalog spelling made available with `unload` may be reused.
/// - `key`: State key of the matching calculation builder.
///
/// For example, `rename-unit($m$, $v$)` makes bare `m` available as a
/// variable and makes `v` mean metres. A later `rename-unit($v$, $"vme"$)`
/// moves that alias again. `reset(aliases: true)` restores catalog spellings
/// without clearing unrelated values.
#let rename-unit(from, to, key: "math-once-calculation") = (_engine.rename-unit)(
  from,
  to,
  key: key,
)

/// Add a per-equation caption using an interface similar to `figure`.
///
/// - `body`: A Typst math equation, such as `$ E = m c^2 $`.
/// - `caption`: Optional caption shown below the equation. Default: `none`.
/// - `gap`: Space between the equation and caption. Default: `0.65em`.
/// - `supplement`: Optional reference and caption name. Default: `auto`.
///
/// The result remains a real `math.equation`, so a postfix label can be added
/// as `#equation($ ... $, caption: [...]) <label>` and referenced with `@label`.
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
///
/// - `title`: Heading above the list. Default: `[List of Equations]`.
/// - `indent`: Outline indentation. Default: `auto`.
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
///
/// Use this as a document show rule: `#show: number-labelled-equations`.
///
/// - `body`: Document content supplied automatically by the show rule.
/// - `numbering`: Numbering pattern or function for labelled equations.
///   Default: `"(1)"`.
/// - `supplement`: Name placed before equation references. Default: `auto`.
/// - `captions`: Dictionary mapping label names to caption content.
///   Default: empty.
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

// Compatibility helpers retained for existing documents.
#let matrix = math.mat

/// Clear selected or all stored values while preserving functions and unit
/// configuration. Values from `initial-state` are restored instead of removed.
#let reset-variables(..names, key: "math-once-calculation") = (_engine.reset-variables)(
  ..names,
  key: key,
)

/// Clear selected or all stored scalar, vector, and matrix function definitions.
#let reset-functions(..names, key: "math-once-calculation") = (_engine.reset-functions)(
  ..names,
  key: key,
)

/// Restore selected or all catalog unit names made available with `unload`.
/// Any stored variable using a restored unit name is removed.
#let restore-units(..names, key: "math-once-calculation") = (_engine.restore-units)(
  ..names,
  key: key,
)

/// Remove selected or all `rename-unit` relationships and restore their
/// original catalog unit spellings.
#let reset-unit-aliases(..names, key: "math-once-calculation") = (_engine.reset-unit-aliases)(
  ..names,
  key: key,
)

#let _internal-builder(
  initial-state: (:),
  key: "math-once-calculation",
  digits: none,
  auto-digits: "decimal",
  block: auto,
  supplement: auto,
  strict: false,
  strict-units: false,
  substitute-constants: false,
) = (_engine.calculation-builder)(
  initial-state: initial-state,
  key: key,
  digits: digits,
  auto-digits: auto-digits,
  block: block,
  supplement: supplement,
  strict: strict,
  strict-units: strict-units,
  substitute-constants: substitute-constants,
  _internal: true,
)

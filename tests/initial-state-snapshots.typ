#import "../math-once.typ": calculate, calculation-builder, reset-variables, unload

// Reading the state returns unchanged initial values as they were passed in,
// including `display` and fields math-once does not use.
#let source = calculation-builder(key: "source")
#source($v := vec(1 "m", 2 "m")$)
#source($p := mat(1, 2; 3, 4)$)

#context {
  let stored = source()
  let length = calculate(`2 m`)
  let start = (
    xx: length,
    big: decimal("1.20"),
    v: stored.v,
    p: stored.p,
    noted: (..length, note: "mine", exact: decimal("2.0")),
  )
  let eq = calculation-builder(key: "copy", initial-state: start)
  eq(`yy := xx + 1 m`)
  eq($w := v$)
  context {
    let now = eq()
    for (name, value) in start { assert.eq(repr(now.at(name)), repr(value)) }
    now.xx.display
    now.v.display
    now.p.display
    now.w.display
    let _ = now.remove("w")
    raw(repr(now), block: true)
  }
  eq(`xx := 3`)
  context assert.eq(eq().xx.value, 3)
  reset-variables(key: "copy")
  context assert.eq(repr(eq()), repr(start))
}

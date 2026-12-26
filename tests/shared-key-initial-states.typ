#import "../math-once.typ": calculation-builder, reset, reset-variables

// Builders that share a key share stored values, but each one keeps its own
// `initial-state`, as with Typst's `state(key, init)`.
#let a = calculation-builder(initial-state: (x: 4))
#let b = calculation-builder(initial-state: (x: 7, y: 1))
#let c = calculation-builder()

#a($x + 1$)
#b($x + 1$)
#c($z := 2$)
#c($x + z$)
#a($x + z$)
#b($q := x + y + z$)
#a($q + 1$)
#context {
  assert.eq(a().x, 4)
  assert.eq(b().x, 7)
  assert.eq(b().q.value, 10)
  assert("q" not in a())
  assert.eq(c().keys(), ("z",))
}

// A stored value is visible to every builder until it is reset.
#b($x := 9$)
#a($x + 1$)
#reset-variables()
#a($x + 1$)
#b($x + 1$)

// After a full reset no builder has initial values.
#reset()
#a($x + 1$)
#context assert.eq(b(), (:))

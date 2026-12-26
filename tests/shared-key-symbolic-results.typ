#import "../math-once.typ": *
#set document(date: none)

// A symbolic result is calculated by the builder that writes it. Another builder
// with the same key and a different `initial-state` reads that result.
#let one = calculation-builder(initial-state: (x: 1))
#let six = calculation-builder(initial-state: (x: 6))
#let plain = calculation-builder()

#one(`S := simplify(x + 2)`)
#six(`P := simplify(S + x)`)
#plain(`Q := simplify(P + x + y)`)
#context [
  #repr(one().S.expression) #repr(six().S.expression)
  #one().P.display
  #six().Q.display
  #repr(plain().keys())
]

// After a full reset no builder has initial values.
#reset()
#six(`S := simplify(x + 2)`)
#context one().S.display

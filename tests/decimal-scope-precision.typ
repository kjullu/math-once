#import "../math-once.typ": calculate, calculation-builder

// A decimal in a scope keeps its written digits for `digits: auto`, as in
// 0.54.0: decimal("1.20") counts two decimal places.
#let r = calculate(`x * 3.000 m`, scope: (x: decimal("1.20")), digits: auto)
#r.display
#let long = calculate(`x`, scope: (x: decimal("1.23456789012345678901")), digits: auto)
#assert.eq(long.input-digits, 20)
#assert.eq(long.input-significant-digits, 21)
#assert.eq(calculate(`x`, scope: (x: decimal("-0.00")), digits: auto).input-digits, 2)

#let eq = calculation-builder(initial-state: (x: decimal("1.20"), y: decimal("-0.050")), digits: auto)
#eq($x * 3.000 m$)
#eq($y + 1$)

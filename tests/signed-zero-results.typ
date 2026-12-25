#import "../math-once.typ": calculate

// Rounding keeps the sign of zero like Typst's `calc.round`.
#assert.eq(repr(calculate(`-0.4`, digits: 0).value), "-0.0")
#assert.eq(repr(calculate(`0 * -1`).value), "-0.0")
#calculate(`-0.4`, digits: 0).display
#calculate(`0 * -1`).display

// Negative numbers, zero and signed results in display, substitution and units.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 300pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "negative-and-zero", digits: 2, block: true)
#eq($q := -3$)
#eq($w := -2.5 m$)
#eq($z := 0$)
#eq($q - q$)
#eq($q dot w$)
#eq($-q$)
#eq($-(-q)$)
#eq($q^2$)
#eq($(-2)^3$)
#eq($-2^2$)
#eq($w / q$)
#eq($z dot w$)
#eq($w - w$)
#eq($0 m + 0 "cm"$)
#eq($-0.004$)
#eq($-0.0000123$)
#eq($q + -1$)
#eq($q - -1$)
#eq($|w|$)
#eq($-|q|$)
#context {
  let v = eq()
  assert(v.q.exact == -3)
  assert(v.w.si-value == -2.5)
}
#assert(calculate(`-3 m * -2`).exact == 6)
#calculate(`-5 celsius - 3 celsius`, digits: 1).display

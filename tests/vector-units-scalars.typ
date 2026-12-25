// Vector arithmetic with units: scaling, division, sums and dot products with units.
#import "../math-once.typ": calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "vector-units-scalars", digits: 2, block: true)
#eq($arrow(F) := vec(3 "N", -4 "N", 12 "N")$)
#eq($arrow(d) := vec(2 m, 1 m, 0 m)$)
#eq($2 arrow(F)$)
#eq($arrow(F) / 2$)
#eq($-arrow(F)$)
#eq($arrow(F) + arrow(F)$)
#eq($arrow(F) - 2 arrow(F)$)
#eq($arrow(F) bullet arrow(d)$, unit: $J$)
#eq($|arrow(F)|$)
#eq($arrow(d) / (2 s)$)
#eq($vec(1 "km", 200 m)$, unit: $m$)
#eq($vec(1, 2) + vec(0.5, -0.5)$)
#eq($3 vec(1, 0, 0) times vec(0, 1, 0)$)
#context {
  let v = eq()
  assert(v.arrow_F.values == (3.0, -4.0, 12.0))
}

// floor, ceil, round and abs applied to values with units and conversions.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "rounding-with-units", digits: 2, block: true)
#eq($L_r := 2.75 m$)
#eq($floor(L_r)$)
#eq($ceil(L_r)$)
#eq($round(L_r)$)
#eq($round(-2.5)$)
#eq($round(2.5)$)
#eq($floor(-0.5)$)
#eq($ceil(-0.5)$)
#eq($floor(L_r)$, unit: $"cm"$)
#eq($abs(-3 "kg") + 2 "kg"$)
#eq($round(1234.5678 "mm")$, unit: $m$)
#assert(calculate(`floor(2.75 m)`).exact == 2)
#assert(calculate(`ceil(-0.5)`).exact == 0)

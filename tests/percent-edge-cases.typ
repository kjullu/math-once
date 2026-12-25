// Percent and permille in builders: storage, conversion and mixing with units.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "percent-edge-cases", digits: 2, block: true)
#eq($r := 7.5 %$)
#eq($P_0 := 2000 "kg"$)
#eq($P_0 dot r$)
#eq($P_0 (1 + r)^3$)
#eq($r$, unit: $‰$)
#eq($r / 3$)
#eq($100 % - r$)
#eq($0 %$)
#eq($-12 %$)
#eq($150 % dot 2 m$)
#eq($1/3$, unit: $%$)
#eq($2.5 ‰ + 1 %$)
#eq($r := r + 0.5 %$)
#eq($r$, result-only: true)
#context assert(calc.abs(eq().r.si-value - 0.08) < 1e-12)
#calculate(`0 to %`).display

#calculate(`12.5 % to ‰`, digits: 1).display

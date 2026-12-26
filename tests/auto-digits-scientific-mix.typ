// digits: auto with scientific inputs, trailing zeros and decimal mode.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "auto-digits-scientific-mix", digits: auto, block: true)
#eq($a_1 := 1.20 dot 10^5 "Pa"$)
#eq($b_1 := 3.0 dot 10^(-3) m^2$)
#eq($a_1 b_1$, unit: $N$)
#eq($a_1 / 7$)
#eq($2.000 + 0.1$)
#eq($2.000 + 0.1$, auto-digits: "decimal")
#eq($100 dot 3.14159$)
#eq($0.00500 dot 2$)
#eq($9.99 + 0.01$)
#eq($1 / 3.0000$)
#eq($123456789 dot 10$)
#assert(calculate(`1.20 * 3.0`, digits: auto).digits != none)

// Rounding at half-way points, notation thresholds and negative zero.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "rounding-boundaries", digits: 2, block: true)
#eq($2.675$)
#eq($1.005$)
#eq($-1.005$)
#eq($0.125$, digits: 2)
#eq($-0.001$)
#eq($-0.004 dot 1$)
#eq($0.0001 dot 1$)
#eq($0.000099999 dot 1$)
#eq($999999999.5 dot 1$)
#eq($999999999.4 dot 1$)
#eq($123456.789$, digits: 0)
#eq($1/3$, digits: 10)
#eq($2/3$, digits: auto)
#eq($9.995 dot 1$)
#eq($9.995 dot 10^12$)
#eq($9.9999 dot 10^(-5)$)
#calculate(`0.1 + 0.2`, digits: 17).display

#calculate(`1 / 3`, digits: 0).display

#calculate(`-0.4`, digits: 0).display

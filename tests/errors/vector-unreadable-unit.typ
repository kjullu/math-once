#import "../../math-once.typ": *

#let eq = calculation-builder()
#eq("v := vec(1, 2)", hidden: true)
#eq("v := vec(3, 4)", unit: $upright(m)$, hidden: true)
#eq("get(v, 1)")

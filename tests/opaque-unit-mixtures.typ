// Opaque custom units mixed with physical units, powers, ratios and text-unit outputs.
#import "../math-once.typ": calculate, calculation-builder, text-unit
#set page(width: 330pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "opaque-unit-mixtures", digits: 2, block: true)
#eq($p_e := 2.35 "DKK"/"kWh"$)
#eq($E_u := 350 "kWh"$)
#eq($p_e E_u$)
#eq($n_a := 12 "apples"$)
#eq($n_a / (3 "boxes")$)
#eq($(2 "tiles")^2$)
#eq($n_a / (4 s)$)
#eq($10 "cars" - 3 "cars"$)
#eq($1 / (0.25 "mm")$, unit: $#text-unit("lines") / "cm"$)
#eq($300 / (1 "min")$, unit: $#text-unit("beats") / "min"$)
#eq($5 "alpha" + 2 "alpha"$)
#assert(calculate(`3 "widget" * 2 "widget"`).unit != none)
#calculate(`4 "EUR" / 2 h`, digits: 2).display

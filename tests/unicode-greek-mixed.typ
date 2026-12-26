// Unicode Greek letters, subscripts and symbol-named variables in builders.
#import "../math-once.typ": calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "unicode-greek-mixed", digits: 3, block: true)
#eq($α := 2$)
#eq($β := 3 m$)
#eq($γ := α β$)
#eq($alpha + 1$)
#eq($θ_1 := 30 degree$)
#eq($sin(θ_1)$)
#eq($ω := 2 pi dot 50 "Hz"$)
#eq($ω / (2 pi)$, unit: $"Hz"$)
#eq($λ_"max" := 500 "nm"$)
#eq($λ_"max" dot 2$, unit: $mu m$)
#eq($Δ := 5$)
#eq($Delta + Δ$)
#eq($ρ_2 := 1000 "kg"/m^3$)
#eq($ρ_2 dot 2 "L"$, unit: $"kg"$)

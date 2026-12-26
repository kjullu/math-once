// Combined per-call and builder options: approx, substitute-constants, show-unit, hidden.
#import "../math-once.typ": calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "builder-option-combos", digits: 3, approx: auto, substitute-constants: true, block: true)
#eq($r := 1.5 "cm"$)
#eq($A_c := pi r^2$)
#eq($A_c$, unit: $"mm"^2$, digits: 1)
#eq($A_c$, show-unit: false)
#eq($A_c$, show-substitution: false, approx: false)
#eq($10 / 4$, approx: true)
#eq($e^2$, digits: 6)
Inline: #eq($A_c / 2$, block: false) and result only #eq($A_c$, result-only: true, digits: 0).

#eq($h_r := r / 3$, hidden: true)
After hidden: #eq($h_r$, result-only: true, unit: $"mm"$).

#let plain = calculation-builder(key: "builder-option-combos-plain", digits: 0, block: true)
#plain($x := 2.5$)
#plain($x dot 2$)
#plain($x / 3$, digits: 5)
#plain($x$, digits: auto)

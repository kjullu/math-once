// rename-unit chains, freeing several unit names and resetting aliases.
#import "../math-once.typ": calculation-builder, rename-unit, reset
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "rename-unit-chains", digits: 2, block: true)
#rename-unit($s$, $"sek"$, key: "rename-unit-chains")
#rename-unit($g$, $"grm"$, key: "rename-unit-chains")
#eq($s := 4$)
#eq($g := 9.82 m/"sek"^2$)
#eq($s dot g$)
#eq($t_1 := 3 "sek"$)
#eq($1/2 g t_1^2$)
#eq($w := 500 "grm"$, unit: $"kg"$)
#rename-unit($"sek"$, $"tid"$, key: "rename-unit-chains")
#eq($2 "tid"$, unit: $"min"$)
#context {
  let v = eq()
  assert(v.s.exact == 4)
  assert(v.w.si-value == 0.5)
}
#reset(aliases: true, key: "rename-unit-chains")
#let eq2 = calculation-builder(key: "rename-unit-chains", digits: 2, block: true)
#eq2($5 s + 1 "min"$)
#eq2($3 g$, unit: $"mg"$)

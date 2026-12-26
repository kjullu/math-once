// calculate scopes from builder state, initial-state values and the same input as raw, string and math.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let seed = calculate(`2.5 kg`)
#let eq = calculation-builder(key: "scope-and-initial-state", digits: 3, block: true, initial-state: (m_0: seed, k_0: calculate(`4 N/m`)))
#eq($m_0$)
#eq($omega_0 := sqrt(k_0 / m_0)$, unit: $1/s$)
#eq($T_0 := 2 pi / omega_0$, unit: $s$)
#context {
  let state = eq()
  let viaraw = calculate(`2 * T_0`, scope: state)
  let viastr = calculate("2 * T_0", scope: state)
  let viamath = calculate($2 T_0$, scope: state)
  assert(viaraw.si-value == viastr.si-value)
  assert(calc.abs(viaraw.si-value - viamath.si-value) < 1e-12)
  viaraw.display
  viastr.display
  viamath.display
}
#calculate($x + y$, scope: (x: calculate(`1 m`), y: calculate(`20 cm`)), digits: 2).display

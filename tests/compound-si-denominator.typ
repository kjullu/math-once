#import "../math-once.typ": calculate, calculation-builder, unload, rename-unit

// An automatic SI unit keeps every negative exponent in the denominator.
#let eq = calculation-builder(key: "compound-si-denominator")
#unload("R", key: "compound-si-denominator")
#eq($ T_1 := 300 K $)
#eq($ n := 1 "mol" $)
#eq($ R := 8.314 J/("mol" dot K) $)
#eq($ c_V := (3/2) * R $, unit: $J/("mol" * K)$)
#eq($ Q_1 := n * c_V * T_1 $, unit: $J$)

#context {
  let variables = eq()
  assert.eq(variables.R.unit, "m^2 kg/(s^2 K mol)")
  assert.eq(variables.R.dimensions.temperature, -1.0)
  assert.eq(variables.R.dimensions.amount, -1.0)
  assert(calc.abs(variables.Q_1.value - 3741.3) < 0.01)
  assert.eq(variables.Q_1.unit, "J")
}

// Reusing an automatic SI unit as `unit:` keeps its factors apart, so
// `1/(m s)` does not become reciprocal milliseconds.
#let a = calculate("1/(m*s)")
#let b = calculate("1/(m*s)", unit: a.unit)
#let c = calculate("2*x", scope: (x: b))
#assert.eq(a.unit, "1/(m s)")
#assert.eq(b.unit, "1/(m s)")
#assert.eq(c.exact, 2.0)

#let g = calculate("6.6726 * 10^(-11) * m^3 / (kg * s^2)")
#let g2 = calculate("6.6726 * 10^(-11) * m^3 / (kg * s^2)", unit: g.unit)
#assert.eq(g.unit, "m^3/(kg s^2)")
#assert.eq(g2.unit, g.unit)
#assert(calc.abs(g2.exact - 6.6726e-11) < 1e-15)

// `N m` is still stored as `Nm`, but never next to a power, after a
// division, or when one of the names is a renamed unit.
#assert.eq(calculate("3 N * 2 m", unit: "N m").unit, "Nm")
#let p = calculate("1/(s*kN*m^2)", unit: "1/(s kN m^2)")
#assert.eq(p.unit, "1/(s kN m^2)")
#assert.eq(calculate("2*x", scope: (x: p)).exact, 2.0)
#let h = calculate("kg*s/W*h", unit: "kg s/W h")
#assert.eq(h.unit, "kg s/W h")
#assert.eq(calculate("2*x", scope: (x: h)).exact, 2.0)

#let renamed = calculation-builder(key: "compound-si-renamed", strict: true)
#unload("m", key: "compound-si-renamed")
#rename-unit("cm", "m", key: "compound-si-renamed")
#renamed("x := 1/(s*N*m)", unit: "1/(s N m)")
#renamed("y := 2*x")
#context assert.eq(renamed().y.exact, 2.0)

// A rename of the joined name also keeps the factors apart.
#let joined = calculation-builder(key: "compound-si-joined-rename", strict: true)
#unload("Nm", key: "compound-si-joined-rename")
#rename-unit("kNm", "Nm", key: "compound-si-joined-rename")
#joined("x := 1*N*m*s", unit: "N m s")
#joined("y := 2*x")
#context assert.eq(joined().y.exact, 2.0)

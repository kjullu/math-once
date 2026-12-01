#import "../math-once.typ": calculate, calculation-builder

#let has-approx(result) = repr(result.display).contains("≈")

// calculate: false (default) keeps `=`, true always shows `≈`, and auto shows
// `≈` only when the shown result is rounded.
#let plain = calculate(`10 / 3`, digits: 2)
#let forced = calculate(`10 / 3`, digits: 2, approx: true)
#let rounded = calculate(`10 / 3`, digits: 2, approx: auto)
#let exact = calculate(`2 * 1.25`, digits: 2, approx: auto)
#let float-noise = calculate(`0.1 + 0.2`, digits: 4, approx: auto)
#let scientific = calculate(`123456789012 m`, digits: 2, approx: auto)
#let scientific-exact = calculate(`120000000000 m`, digits: 2, approx: auto)
#let negative = calculate(`-10 / 3`, digits: 1, approx: auto)
#let significant = calculate(`2 / 3`, digits: auto, auto-digits: "significant", approx: auto)
#let huge = calculate(`1.797 * 10^308`, digits: 2, approx: auto)
#let tiny = calculate(`1.23 * 10^(-310)`, digits: 2, approx: auto)
#let carry = calculate(`9.996 * 10^12`, digits: 2, approx: auto)
#huge.display
#tiny.display
#carry.display
#assert(has-approx(huge))
#assert(not has-approx(tiny))
#assert(has-approx(carry))
#let paired = calculate(`1 ± 1/3`, digits: 2, approx: auto)
#let paired-exact = calculate(`1 ± 0.5`, digits: 2, approx: auto)
#plain.display
#forced.display
#rounded.display
#exact.display
#float-noise.display
#scientific.display
#scientific-exact.display
#negative.display
#significant.display
#paired.display
#paired-exact.display

#assert(not has-approx(plain))
#assert(has-approx(forced))
#assert(has-approx(rounded))
#assert(not has-approx(exact))
#assert(not has-approx(float-noise))
#assert(has-approx(scientific))
#assert(not has-approx(scientific-exact))
#assert(has-approx(negative))
#assert(has-approx(significant))
#assert(has-approx(paired))
#assert(not has-approx(paired-exact))
// The returned numbers are unchanged.
#assert(forced.value == plain.value and forced.exact == plain.exact)

// Builders take a default and accept a per-call override.
#let eq = calculation-builder(key: "approx-sign", digits: 2, approx: auto)
#eq($ m_1 := 1.5 "kg" $)
#eq($ g_1 := 9.821 "m"/"s"^2 $)
#eq($ F_1 := m_1 g_1 $)
#eq($ F_2 := 2 m_1 $)
#eq($ F_3 := m_1 g_1 $, approx: false)
#eq($ m_1 g_1 $)
#eq($ m_1 g_1 $, approx: true)
#eq($ 2 m_1 $, approx: true)
#eq($ v_1 := vec(1/3, 1) $)
#eq($ v_2 := vec(1, 2) $)

// Reusing a stored value: the substitution is the last step, so it takes the sign.
#eq($ x_1 := 1/3 $)
#eq($ x_1 $)
#eq($ y_1 := x_1 $)

#let off = calculation-builder(key: "approx-sign-off", digits: 1, approx: true)
#off($ x := 1/3 $)
#off($ y := 1/3 $, approx: false)

#context {
  assert(has-approx(eq().F_1))
  assert(not has-approx(eq().F_2))
  assert(not has-approx(eq().F_3))
  assert(has-approx(eq().v_1))
  assert(has-approx(eq().y_1))
  assert(not has-approx(eq().v_2))
  assert(has-approx(off().x))
  assert(not has-approx(off().y))
}

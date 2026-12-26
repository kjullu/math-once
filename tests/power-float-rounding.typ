#import "../math-once.typ": calculate, calculation-builder

// `^` must round like Typst's `calc.pow` with a float exponent, not repeated
// multiplication: 0.15^3 is 0.0033749999999999995, so 5 digits give 0.00337.
#let cube = calculate(`0.15^3`, digits: 5)
#assert.eq(cube.exact, 0.0033749999999999995)
#assert.eq(cube.value, 0.00337)
#cube.display

#assert.eq(calculate(`6.45^3`, digits: 5).value, 268.33613)
#assert.eq(calculate(`2^1.5`).exact, 2.8284271247461903)
#calculate(`(0.15 m)^3`, digits: 7).display
#calculate(`0.95^4`, digits: 7).display

// Exact decimal ties, where one wrong bit changes the last shown digit.
#for (source, value) in (
  ("1.45^3", 3.04863), ("3.65^3", 48.62713), ("7.05^3", 350.40263),
  ("7.55^3", 430.36887), ("(-1.45)^3", -3.04863),
) {
  let r = calculate(source, digits: 5)
  assert.eq(r.value, value)
  r.display
}

#let eq = calculation-builder()
#eq($y := 0.15^3$, digits: 5)
#eq($z := 1.1^2$, digits: 16)

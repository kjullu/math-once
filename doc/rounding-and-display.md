# Rounding, precision, and display

Control how `calculate` and `calculation-builder` round displayed numbers, format result signs, scale SI outputs, and parenthesize substituted values. Stored values always keep their exact unrounded precision for later calculations.

```typ
#let eq = calculation-builder(digits: 2, approx: auto)
#eq($ x := 1 / 3 $)

#eq($ 3 x $)
```

![Rendered equations where x = 1/3 ≈ 0.33 uses the approximate sign and 3 x = 1 uses an equals sign](images/rounding-approx.png)

## Fixed decimal places (`digits`)

By default, `digits` is `4` (or `auto` when `auto-digits: "significant"` is set). A fixed integer always means decimal places, even when `auto-digits` is set to `"significant"`.

- In ordinary decimal notation, trailing zeros are kept when rounding changed the value (so `1.999` at `digits: 2` shows `2.00`), while exact values are not padded (`2.5` stays `2.5`).
- In scientific notation, `digits` controls decimal places in the displayed coefficient and always pads it (`1.28e-6` with `digits: 1` displays `1.3 ⋅ 10⁻⁶`; with `digits: 8` it displays `1.28000000 ⋅ 10⁻⁶`). The returned `.value` field still rounds the number itself (so `calculate(\`1.28e-6\`, digits: 1).value` is `0.0`); read `.exact` when you need the unrounded value.
- `digits` must be `auto` or a whole number. Passing a float or string such as `2.5` or `"2"` fails with an error.

```typ
#calculate(`10 m / 3`, digits: 2).display
// 10 m / 3 = 3.33 m

#calculate(`1.28e-6`, digits: 1).display
// 1.28 ⋅ 10⁻⁶ = 1.3 ⋅ 10⁻⁶

#calculate(`1.28e-6`, digits: 8).display
// 1.28 ⋅ 10⁻⁶ = 1.28000000 ⋅ 10⁻⁶
```

## Automatic input precision (`auto-digits`)

When `digits: auto` is active, precision follows the numbers written in the expression and in referenced stored results. The `auto-digits` parameter selects how input precision is counted:

| `auto-digits` value | Default when `digits` is omitted | Counting rule for `digits: auto` |
| --- | --- | --- |
| `auto` (default) | `4` decimal places | Fewest significant figures among inputs, preserved across unit conversions. |
| `"significant"` | `digits: auto` | Fewest significant figures among inputs, preserved across unit conversions. |
| `"decimal"` | `4` decimal places | Fewest decimal places among inputs, applied in the chosen output unit. |

```typ
#calculate(`1.5 mol * 20.8 J/(mol*K) * 300 K to kJ`, digits: auto).display
// 1.5 mol ⋅ 20.8 J/(mol ⋅ K) ⋅ 300 K = 9.4 kJ

#calculate(`1.5 mol * 20.8 J/(mol*K) * 300 K to kJ`, digits: auto, auto-digits: "decimal").display
// 1.5 mol ⋅ 20.8 J/(mol ⋅ K) ⋅ 300 K = 9 kJ

#let eq = calculation-builder(auto-digits: "significant")
#eq(`torque := 4.00 cm * 8.00 N to N*m`)
// torque = 4.00 cm ⋅ 8.00 N = 0.320 N ⋅ m

#eq(`1 / 3`, digits: 3)
// 1/3 = 0.333 (fixed integer still means decimal places)
```

### Precision counting rules

| Input | Counts toward `digits: auto`? | Rule |
| --- | --- | --- |
| Trailing zeros (`1.20`, `1.20e-2`) | Yes | Written trailing zeros count (`1.20` has 2 decimal places and 3 significant figures; `1.20e-2` has 4 decimal places). Leading zeros do not count as significant figures. |
| Whole numbers (`1200`) | Yes | Counts all written digits (`1200` has 4 significant figures and 0 decimal places). Whole-number outputs use ordinary notation. |
| Numeric exponents (`9.82 m/s^2`, `2.5^2`) | No | Numeric exponents are exact. Bases and variable exponents still count. |
| Whole-number multiplying/dividing constants (`1/3 * m * L^2`, `2 * v`, `x / (-2)`) | No | Exact formula constants (including with signs, parentheses, or scaling vectors/matrices) do not reduce precision. |
| Whole numbers with units, in `+`/`-`, in function args, or in `scope` (`12 m`, `1 + 3.456`, `sin(30)`, `scope: (n: 2)`) | Yes | Measured values, added/subtracted whole numbers, function arguments, and `scope` numbers count. |
| Stored calculation results | Yes | Retain their input precision across chained calculations. Plain numeric `scope` values use Typst's string form, which cannot recover dropped trailing zeros. |
| Unused `scope` values, conversion factors, output units | No | Ignored. |
| No numeric inputs | Default | Uses 4 decimal places. |

This option does not implement separate uncertainty propagation rules for addition versus multiplication.

```typ
#let eq = calculation-builder(digits: auto)
#eq($ m_1 := 0.60 "kg" $)
#eq($ L_1 := 1.64 "m" $)
#eq($ I_0 := 1/3 dot m_1 dot L_1^2 $)
// I_0 = 1/3 ⋅ m_1 ⋅ L_1² = 1/3 ⋅ 0.60 kg ⋅ (1.64 m)² = 0.54 m² kg

#eq($ 1.2 + 3.456 $, auto-digits: "decimal")
// 1.2 + 3.456 = 4.7
```

## Result sign (`approx`)

`approx` chooses the sign in front of the displayed numeric result without changing returned numbers:

| `approx` value | Sign shown |
| --- | --- |
| `false` (default) | Always `=`. |
| `true` | Always `≈`. |
| `auto` | `≈` only when the shown result was rounded; otherwise `=`. |

With `approx: auto`:
- Floating-point noise such as `0.1 + 0.2` does not trigger `≈`.
- Substitution steps always keep `=`. When a stored variable is displayed on its own (like `#eq($x$)`), that step is the result and takes the `approx` sign.
- Vectors, matrices, and `±`/`∓` results show `≈` if any shown number was rounded.
- Symbolic CAS results always use `=`.

```typ
#let eq = calculation-builder(digits: 2, approx: auto)
#eq($ x := 10 / 3 $)
// x = 10/3 ≈ 3.33

#eq($ 2 dot 1.25 $)
// 2 ⋅ 1.25 = 2.5

#eq($ 10 / 4 $, approx: true)
// 10/4 ≈ 2.5
```

## Display scale (`size`)

`size` displays a physical result in multiples of a positive SI scale without changing its stored `si-value`. Pass a number, Typst math `$10^(-6)$`, raw `` `10^(-6)` ``, string `"10^(-6)"`, or `calc.pow(10, -6)`. Bare `10^(-6)` is invalid Typst code.

- Familiar length scales render with their normal SI prefix (`$10^(-6)$` becomes `µm`, `0.01` becomes `cm`).
- Power-of-ten scales display in scientific notation for both automatic and requested output units.
- Compound scales such as `$2 * 10^3$` preserve their written factor.
- Combine `size:` with the named `unit:` parameter, never with `to` or `=` inside the expression.
- `size:` requires a physical unit and cannot scale affine units such as Celsius. Infinite scale values fail with an error.

```typ
#calculate(`2047.762752 nm`, size: $10^(-6)$, digits: 9).display

#calculate(`1 cm + 2 cm`, unit: $m$, size: 0.01, digits: 2).display

#calculate(`1 cm + 2 cm`, unit: $m$, size: 1, digits: 2).display

#calculate($ 1 / (2.05 * 10^(-6)) $, unit: $#text-unit("linjer") / m$, size: $10^5$, digits: 2).display

#calculate(`6000 N`, size: $2 * 10^3$, digits: 2).display
```

![Five rendered results at different display scales, in µm, cm, m, linjer/m, and N](images/rounding-size.png)

## Scientific notation and substitution formatting

`math-once` formats extreme values in scientific notation and adds parentheses in substitution steps:

- Values `>= 10^9` and nonzero values `< 10^(-4)` render in scientific notation in both results and substitutions.
- Microscopic SI lengths automatically pick an engineering prefix, so `2047.76 nm` renders as `2.04776 µm`.
- Substituted values get parentheses wherever precedence requires them, including negative bases (`(-3)^2`), subtracted negatives (`2 - (-3)`), and dimensioned or scientific values before `^` and `/` (`(4 cm)^2`, `(1.5 ⋅ 10^12)^2`).
- Built-in constants `pi` and `e` remain as symbols in the substitution step unless `substitute-constants: true` is set on [`calculation-builder`](calculation-builder.md#substitute-constants).

```typ
#let eq = calculation-builder(digits: 4)
#eq($ x := -3 $)
#eq($ x^2 $)
// x² = (-3)² = 9

#eq($ 2 - x $)
// 2 - x = 2 - (-3) = 5

#eq($ l_1 := 4 "cm" $)
#eq($ l_1^2 $)
// l_1² = (4 cm)² = 0.0016 m²

#eq($ M := 1.989 * 10^30 "kg" $)
#eq($ M * 2 $)
// M ⋅ 2 = 1.9890 ⋅ 10³⁰ kg ⋅ 2 = 3.9780 ⋅ 10³⁰ kg
```

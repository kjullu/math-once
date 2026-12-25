# Syntax, operators, and functions

Both `calculate` and `calculation-builder` share the same expression syntax, arithmetic operators, and built-in functions. Built-in `pi` and `e`, vectors and matrices, user-defined functions, symbolic CAS, and display-only math symbols are only available in `calculation-builder`.

```typ
#let eq = calculation-builder(digits: 4)
#eq($ lambda := 530 "nm" $)
#eq($ theta := 15 degree $)
#eq($ x := lambda / sin(theta) $)
```

![Rendered equations for lambda, theta, and x, where x works out to 2.0478 µm](images/syntax-diffraction.png)

## Input forms

Expressions can be written as Typst math `$...$`, raw backticks `` `...` ``, or strings `"..."`. In Typst math, quote multi-letter variable names and multi-letter units such as `"km"` or `"speed"`. Raw backticks need no extra quotes and are convenient for unit-heavy or symbolic expressions.

```typ
#calculate($ 1 m + 25 "cm" $).display
// 1 m + 25 cm = 1.25 m

#calculate(`1 m + 25 cm`).display
// 1 m + 25 cm = 1.25 m

#calculate("1 m + 25 cm").display
// 1 m + 25 cm = 1.25 m
```

## Variable names

Variable names support Latin letters, Greek letters, subscripts, and `arrow(...)` vector names.

| Style | Written form | State key | Notes |
| --- | --- | --- | --- |
| Plain name | `$v$`, `` `speed` ``, `$"speed"$` | `v`, `speed` | Quote multi-letter names in `$...$`. |
| Greek letter | `$lambda$`, `$theta$`, `$Delta$` | `lambda`, `theta`, `Delta` | Common lowercase and distinct uppercase Greek names map to readable ASCII keys. |
| Subscript | `$theta_m$`, `$lambda_0$`, `` `speed_max` `` | `theta_m`, `lambda_0`, `speed_max` | Subscripts allow letters and digits only. |
| Upright text subscript | `$n_"maks"$` | `n_maks` | Quotes keep multi-letter subscripts upright in math while storing a plain key. |
| Compound name | `$Delta_T$` | `Delta_T` | Use an underscore. Quoted text with spaces like `"Delta T"` is treated as a custom unit. |
| Vector arrow | `$arrow(v)$` | `arrow_v` | See [Vectors, matrices, and `get`](vectors-and-matrices.md). |

Accents other than `arrow` (such as `hat(x)`) and primes or corner attachments (such as `x'`) fail with an error. Use a subscripted name such as `x_1` instead.

Common one-letter names such as `m` (metre), `d` (day), `s` (second), `t` (tonne), `a` (are), and `b` (barn) are reserved unit names, as are the builder constants `e` and `pi`. Assigning to a reserved name such as `#eq($ m := 1 $)` shows a red error until you pick another name or free it with [`unload`](units.md#freeing-reserved-names-unload).

```typ
#let eq = calculation-builder()
#unload("d") // d is the day unit until unloaded
#eq($ d := 10 "mm" $)
#eq($ lambda_0 := 2 "mm" $)
#eq($ n_"maks" := d / lambda_0 $)
// n_maks = d / λ_0 = 1 cm / 2 mm = 5

#eq($ Delta_T := 15 K $)
// Δ_T = 15 K

#context {
  let vars = eq()
  assert(vars.at("n_maks").exact == 5)
  assert(vars.at("lambda_0").exact == 2)
  assert(vars.at("Delta_T").exact == 15)
}
```

## Arithmetic operators

| Operator | Meaning | Notes |
| --- | --- | --- |
| `+`, `-` | Addition, subtraction, unary sign | Compatible units convert automatically. |
| `*`, `dot`, `times`, adjacency | Multiplication | `*` renders as `⋅`; `times` between plain numbers renders as `×`. Adjacent tokens like `2 N` or `2 x` imply multiplication. |
| `/` | Division | Parenthesize compound denominators and `%` divisors. |
| `^` | Exponentiation | Right-associative. Dimensioned values allow integer powers only. |
| `(...)` | Grouping | Standard precedence. |
| `1.2e3` | Scientific literal | Accepted in raw and string input. |

`0^0` fails with an undefined error. Overflowing values such as `10^400`, `1e400`, or `sin(1e400)` show a calculation error instead of crashing Typst.

## Paired plus and minus signs

`plus.minus` (`±`) and `minus.plus` (`∓`) evaluate two correlated branches and separate the results with `∨`. The upper branch takes the top sign of every operator; the lower branch takes the bottom sign. Units, conversions, precedence, and stored scalar variables apply to both branches.

A paired result cannot be stored with `:=` because a builder variable holds one value. Use a plain `=` in `calculation-builder` or read the tuple fields from [`calculate`](calculate.md#return-value). Expressions with unknown operands stay display-only in `calculation-builder`.

```typ
#let eq = calculation-builder()
#eq($ x := 10 $)
#eq($ y = x plus.minus 3 minus.plus 1 $)
// y = x ± 3 ∓ 1 = 10 ± 3 ∓ 1 = 12 ∨ 8

#eq(`10 cm ± 2 cm to mm`)
// 10 cm ± 2 cm = 120 mm ∨ 80 mm
```

## Built-in functions

| Group | Functions | Key rule |
| --- | --- | --- |
| Trigonometry | `sin`, `cos`, `tan`, `asin`/`arcsin`, `acos`/`arccos`, `atan`/`arctan`, `atan2(y, x)` | Bare numbers are degrees; inverse functions return degrees. |
| Logarithms | `ln(x)`, `log_b(x)`, `log_b x`, `log(x, b)` | Bare `log(x)` fails as ambiguous. Arguments and base must be dimensionless. |
| Roots | `sqrt(x)`, `root(n, x)` | Index first in `root(n, x)`. Preserves units when exponents divide by `n`. |
| Absolute value | `abs(x)`, `\|x\|` | Preserves units. Also computes vector length. |
| Rounding | `floor(x)`, `ceil(x)`, `round(x)` | Rounds in the input's preferred unit along the number line. |

### Trigonometry

`sin`, `cos`, and `tan` treat bare numbers as degrees. Pass `rad`, `deg`, `degree`, or `°` for an explicit angle unit. The inverse functions `asin`, `acos`, `atan`, and `atan2(y, x)` return degrees by default; use `to rad` or `unit: $rad$` for radians. In Typst math, `arcsin`, `arccos`, and `arctan` work without quotes. `atan2(y, x)` accepts compatible unit-bearing values.

```typ
#calculate(`sin(30)`).display
// sin(30) = 0.5

#calculate(`cos(60 degree)`).display
// cos(60°) = 0.5

#calculate(`tan(0.7853981634 rad)`, digits: 6).display
// tan(0.7853981634 rad) = 1

#calculate($ arccos(0.5) $).display
// arccos(0.5) = 60°

#calculate(`atan2(1 m, -1 m) to rad`, digits: 6).display
// atan2(1 m, -1 m) = 2.356194 rad
```

### Logarithms

`ln(x)` computes the natural logarithm. Base `b` logarithms accept `log_b(x)`, `log_b x`, and `log(x, b)` (which renders with the base as a subscript). A bare `log(x)` fails as ambiguous instead of guessing base `e` or `10`.

Arguments must be positive and dimensionless; compatible unit ratios such as `ln(6 mm / (1 mm))` cancel to a dimensionless number and work. Bases must be positive, dimensionless, and not equal to `1`.

```typ
#let eq = calculation-builder(digits: 4)
#eq($ a_1 := ln(6 "mm" / (1 "mm")) $)
// a_1 = ln(6 mm / (1 mm)) = 1.7918

#eq($ x := log_10(100) $)
// x = log_10(100) = 2

#eq($ y := log_4 32 $)
// y = log_4(32) = 2.5

#eq($ z := log(9, 3) $)
// z = log_3(9) = 2
```

### Roots

`sqrt(x)` computes the square root and `root(n, x)` computes the `n`th root, matching Typst's index-first math order. Roots preserve units whenever every unit exponent divides evenly by `n`. A zero or non-integer index, an even root of a negative number, or incompatible unit exponents produce an error. Odd integer roots of negative numbers work through `root(3, -8)`, while fractional powers of negatives such as `(-1)^0.5` fail.

```typ
#calculate($ sqrt(9 m^2) $).display

#calculate($ root(5, 3) $, digits: 6).display

#calculate($ root(3, -8) $).display
```

![Three rendered roots. The square root of 9 m² is 3 m, the fifth root of 3 is 1.245731, and the cube root of -8 is -2](images/syntax-roots.png)

### Absolute values

`abs(x)` and balanced bars `|x|` compute the absolute value and preserve units. Multiple and nested bars are supported. In `calculation-builder`, infix bars such as `$a | b$`, unbalanced bars, and non-numeric bar notation stay display-only.

```typ
#let eq = calculation-builder()
#eq($ T_0 := 286.15 K $)
#eq($ T_1 := 316.15 K $)
#eq($ Delta_T := |T_0 - T_1| $)
// Δ_T = |T_0 - T_1| = |286.15 K - 316.15 K| = 30 K

#eq(`abs(-3 cm)`)
// |-3 cm| = 3 cm
```

### Rounding functions

`floor(x)` rounds down, `ceil(x)` rounds up, and `round(x)` rounds to the nearest integer. They work in both raw text and Typst math (`floor(...)` renders `⌊...⌋`, `ceil(...)` renders `⌈...⌉`, `round(...)` renders `⌊...⌉`). Down and up follow the number line, so `floor(-3.2)` is `-4` and `ceil(-3.2)` is `-3`. Very large values such as `round(1e30)` return the number unchanged instead of failing.

Rounding preserves units and runs in the value's preferred unit. For a compound unit such as `km/h`, pass `unit: "km/h"` when storing the value so rounding uses `km/h` rather than canonical SI `m/s`.

```typ
#calculate($ floor(-3.2) $).display
// ⌊-3.2⌋ = -4

#calculate($ ceil(-3.2) $).display
// ⌈-3.2⌉ = -3

#calculate($ round(3.5) $).display
// ⌊3.5⌉ = 4

#let speed = calculate(`3.7 km/h`, unit: `km/h`)
#calculate(`floor(speed)`, scope: (speed: speed)).display
// ⌊speed⌋ = 3 km/h
```

## User-defined functions

In `calculation-builder`, define reusable functions with `:=`. A plain `=` displays the definition without storing it. Arguments are substituted before unit-aware evaluation, and function bodies can return scalars, vectors, or matrices (see [Functions returning vectors and matrices](vectors-and-matrices.md#functions-returning-vectors-and-matrices)).

Calling a stored function with the wrong number of arguments or defining a direct or indirect recursion cycle renders a red error. Unit names, active aliases, and `e`/`pi` are reserved as function names unless freed with [`unload`](units.md#freeing-reserved-names-unload).

```typ
#let eq = calculation-builder(digits: 2)

#eq($ f(x) := x + 1 $)
#eq($ f(2) $)
// f(2) = ((2) + 1) = 3

#eq($ f_2(x, y) := x * y + 1 $)
#eq($ f_2(3, 4) $)
// f_2(3, 4) = ((3) ⋅ (4) + 1) = 13

#eq($ f_3(x) := x * 2 m $)
#eq($ f_3(3) $)
// f_3(3) = ((3) ⋅ 2 m) = 6 m
```

## Display-only mathematical symbols

`calculation-builder` preserves Typst's relations, set operators, arrows, logic symbols, and calculus symbols in display-only equations. They cannot be stored with `:=`.

Because Typst resolves `$...$` symbols to glyphs before `math-once` receives them, `ast.op` and `convolve` both arrive as `∗`, which `math-once` reads as multiplication in `$...$`. Use raw or string input when you want the display-only `convolve` operator.

```typ
#let eq = calculation-builder()
#eq($ A subset.eq B $)
#eq($ f: A arrow.r B $)
#eq(`x eq.not infinity`)
#eq(`f = a convolve b`)
```

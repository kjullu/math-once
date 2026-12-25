# Units and prefixes

`calculate` and `calculation-builder` track the seven SI base dimensions plus information and logarithmic-ratio dimensions. Compatible units convert automatically before addition or subtraction, while incompatible operations such as `10 m + 2 s` fail with an error.

```typ
#calculate(`10 m/s + 1 km/h`).display
// 10 m/s + 1 km/h = 10.2778 m/s

#calculate(`2 N * 3 m`, unit: `J`).display
// 2 N ⋅ 3 m = 6 J

#calculate(`(2 m + 30 cm)^2`).display
// (2 m + 30 cm)² = 5.29 m²
```

Unit symbols render upright. Compound SI denominators with multiple factors are automatically parenthesized (for example `m^2 kg/(s^2 K mol)`), and spaces are preserved between factors whenever joining them would name a different unit (such as `1/(m s)` versus `1/ms`).

## Output conversion

Choose an output unit with `to`, `=`, or the named `unit:` parameter. Use only one of the three in a single call. The target unit must match the result's dimensions. On a plain number, `unit:` assigns that physical unit to the value. In `calculate` (and in `:=`, `unit:`, `size:`, or `result-only` builder calls), typing a numeric result after `=` such as `5 kg = 5000 g` fails with an error; write only the target unit (`5 kg = g`).

Typst evaluates arguments before calling functions, so wrap `unit:` in `$...$`, `` `...` ``, or `"..."`. Bare `unit: m/s` is invalid Typst code.

```typ
#calculate(`10 m/s to km/h`, digits: 1).display
// 10 m/s = 36 km/h

#calculate(`10 m/s = km/h`, digits: 1).display
// 10 m/s = 36 km/h

#calculate(`10 m/s`, unit: `km/h`, digits: 1).display
// 10 m/s = 36 km/h

#calculate($ 902 / 3.6 $, unit: $m/s$, digits: 2).display
// 902/3.6 = 250.56 m/s
```

## Ambiguous derived units

When newly combined dimensions have more than one standard physical meaning, `math-once` asks you to pick one explicitly with `unit:` (or `to`/`=`):

| Dimension | Ambiguous choices |
| --- | --- |
| Inverse time | `Hz`, `Bq`, `1/s` |
| Energy or torque | `J`, `Nm`, `kg*m^2/s^2` |
| Absorbed or equivalent dose | `Gy`, `Sv`, `m^2/s^2` |
| Luminous intensity or flux | `cd`, `lm` |

A value that already names its unit (such as `1 J` or `1 lm`) keeps that unit without requiring `unit:`.

```typ
#calculate(`1 / (2 s)`, unit: `Hz`).display
// 1/(2 s) = 0.5 Hz

#calculate(`2 N * 3 m`, unit: `Nm`).display
// 2 N ⋅ 3 m = 6 Nm

#calculate(`1 J / (1 kg)`, unit: `Gy`).display
// 1 J / (1 kg) = 1 Gy

#calculate(`1 cd * 1 sr`, unit: `lm`).display
// 1 cd ⋅ 1 sr = 1 lm
```

## Percentages (`%` and `‰`)

`%` (`0.01`) and `‰` (`0.001`) are real dimensionless units. Use `unit: $%$` or `unit: "%"` to display a ratio as a percentage without multiplying by `100`. In Typst math, `"%"` also works as a quoted unit.

In calculations, a percentage acts as its dimensionless value. The output stays in `%` only when you add or subtract percentages, divide a percentage by a number, multiply by a written `100 %`, or explicitly request `unit: $%$`.

| Input | Result |
| --- | --- |
| `799 * (1 + 25 %)` | `998.75` |
| `5 * 12 %` | `0.6` (or `60 %` with `unit: $%$`) |
| `0.1/2.9 dot 100 %` | `3.4483 %` |
| `12 % + 14 %` | `26 %` |
| `(12 % + 14 %) / 2` | `13 %` |
| `200 "J" / (50 %)` | `400 J` |

Important rules for `%` and `‰`:
- Always parenthesize a percentage divisor. Without parentheses, `200 "J" / 50 %` means `(200 "J" / 50) * %`.
- Write a relative tolerance as `100 * (1 ± 5 %)`. Bare `100 ± 5 %` is rejected in `calculate` because it is ambiguous between `5 %` of `100` and `0.05`.
- Do not mix `%` with the older `unit: $#text-unit("%")$` pattern. `text-unit("%")` is only a label, so `5/20 * 100` with it stores `25`, not `0.25`.
- Trigonometric functions treat `%` as a plain number (degrees), so `sin(50 %)` equals `sin(0.5)`.
- `%` and `‰` cannot be unloaded, renamed, used as `scope`/`initial-state` keys, or passed to CAS operations.

```typ
#let eq = calculation-builder(digits: 1)
#eq($ tau_"op" := 3 $)
#eq($ tau_"teo" := 2.9 $)
#eq($ delta_"op" := abs(tau_"op" - tau_"teo") / tau_"teo" $, unit: $%$)

#eq($ r := 12 % $)
#eq($ M := r * 200 "kg" $)

#eq($ 200 "g" * (1 plus.minus 5 %) $)
```

![Rendered percentage equations with the results 3.4 %, 24 kg, and 210 g or 190 g](images/units-percent.png)

## Prefixes and case sensitivity

SI prefixes work with any unit that accepts them, and bits and bytes also accept binary prefixes. Micro accepts `µ`, `μ`, and ASCII `u`.

Unit names are case-sensitive. For example, `nm` is a nanometre (`10^-9 m`), `Nm` is a newton metre (`J`), `mN` is a millinewton (`10^-3 N`), and `Nmm` is a newton millimetre (`10^-3 Nm`).

See [Supported units](supported-units.md) for the complete prefix lists, `t` and hour spellings, and all 244 Qalculate unit groups.

```typ
#calculate(`530 nm to µm`).display
// 530 nm = 0.53 µm

#calculate(`1 KiB to bit`).display
// 1 KiB = 8192 bit

#calculate(`1 MJ to kWh`, digits: 4).display
// 1 MJ = 0.2778 kWh
```

## Temperatures and limitations

- Celsius, Fahrenheit, Kelvin, and Rankine are supported. Multiply affine names by a plain number (`20 celsius`).
- Subtracting two absolute temperatures yields a temperature difference, even across mixed scales (`303.15 K - 20 celsius`). Converting a temperature difference skips the absolute offset (`10` in Celsius, `18` in Fahrenheit). In subtraction, unmarked Kelvin or Rankine values are treated as absolute; a stored difference keeps its difference type.
- `dBW` and `dBm` are not supported because they are logarithmic power-level transforms.
- Currencies and context-dependent conversions are not supported.
- Dimensioned values can only be raised to integer powers.
- Catalog unit names are reserved and take precedence over variables of the same name unless unloaded or renamed.

```typ
#calculate(`68 °F to °C`, digits: 1).display
// 68 °F = 20.0 °C

#calculate(`303.15 K - 20 °C to °F`).display
// 303.15 K - 20 °C = 18 °F
```

## Custom units

An unknown quoted name in an expression becomes an opaque custom unit. Matching custom units support addition, subtraction, multiplication, division, and integer powers, and can mix with physical units. Mixed units are stored and displayed in SI form (for example, `2.35 "DKK"/kWh` displays as `6.5278 ⋅ 10⁻⁷ DKK/J`), and multiplying by an energy cancels the physical part and leaves `DKK`. Different custom units cannot be added or converted to catalog units.

If an opaque name matches a Typst symbol (like `"alpha"`), it displays as that symbol (`α`). Known catalog spellings stay physical units even when quoted, so `"cm"` is centimetres and `"Omega"`/`"ohm"` are physical resistance (`Ω`/`ohm`).

An explicit `unit:` overrides opaque custom units in that calculation, treating them as scale-1 labels while keeping real physical units intact. Set `strict-units: true` on `calculate` or `calculation-builder` to reject unknown quoted names everywhere (including vector components, matrix cells, and stored functions) and catch typos like `"celcius"`.

```typ
#let eq = calculation-builder()
#unload($d$)

#eq($ d := 1 "micrometer" $)
#eq($ x := d * 2 $)
// x = d ⋅ 2 = 1 micrometer ⋅ 2 = 2 micrometer

#eq($ d + 3 "micrometer" $)
// d + 3 micrometer = 1 micrometer + 3 micrometer = 4 micrometer

#eq($ y := 1 "micrometer" + 1 $, unit: $m$)
// y = 1 micrometer + 1 = 2 m
```

## Display-only output labels (`text-unit`)

Use `text-unit("name")` inside a Typst math `unit:` argument to attach a dimensionless label with scale `1`. Known parts of the unit expression are still checked and converted.

`text-unit("cm")` renders the literal text `cm` instead of centimetres, while `"cm"` remains the catalog unit. An unquoted unknown name in `unit:` (such as `` unit: `linjer/m` ``) fails with an error, which catches misspelled units. Stored results preserve `text-unit` labels for `result-only` and later reuse. `text-unit` is for output units only and is not accepted as an input unit.

```typ
#let eq = calculation-builder(digits: 0)
#unload($d$)

#eq($ d := 0.5 "mm" $)
#eq($ 1 / d $, unit: $#text-unit("linjer") / m$)
```

![Rendered equations for d = 0.5 mm and 1/d = 2000 linjer/m](images/units-text-unit.png)

## Freeing reserved names (`unload`)

`unload` temporarily frees catalog unit names and the built-in constants `e` and `pi` so a `calculation-builder` can use them as variables or function names.

```text
unload(..names, key: "math-once-calculation") -> content
```

- Pass one or more names as strings (`"a"`), raw text (`` `a` ``), or Typst math (`$a$`). Bare `#unload(a)` is invalid Typst code.
- While unloaded, longer aliases (`are`) and explicit output requests (`unit: "a"`) still work.
- Passing a name that is not a unit or built-in constant is a harmless no-op. Calling `unload()` with no names fails with an error.
- Unloaded names stay free until restored with [`reset(units: ...)` or `reset()`](state-and-resets.md#resetting-state-reset).

```typ
#let eq = calculation-builder()
#unload($a$, $b$, "pi")

#eq($ a := 2 $)
#eq($ b := 3 $)
#eq($ pi := 4 $)
#eq($ x := a + b + pi $)
// x = a + b + π = 2 + 3 + 4 = 9
```

## Renaming units (`rename-unit`)

`rename-unit` moves an active catalog unit or alias to a new name inside one `calculation-builder`, keeping its dimensions and conversion factor and freeing the old name for variables.

```text
rename-unit(from, to, key: "math-once-calculation") -> content
```

- `from` must be an active catalog unit or existing alias (string, raw, or math).
- `to` must not collide with an active unit, alias, or stored variable. Names consist of letters with an optional single `_` subscript of letters or digits.
- You can chain renames (`m` to `v`, then `v` to `"vme"`).
- You can reuse a catalog spelling as `to` after freeing it with `unload` (for example, freeing `t` from metric tonnes to use it for Danish hours).
- Invalid calls show a red error and leave the builder state unchanged.
- Undo renames with [`reset(aliases: ...)` or `reset()`](state-and-resets.md#resetting-state-reset).

```typ
#let eq = calculation-builder()
#unload("T", "t")
#rename-unit($h$, $t$)

#eq($ T := 8 t + 30 "min" $)
// T = 8 t + 30 min = 8.5 t
```

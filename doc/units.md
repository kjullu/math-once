# Units and prefixes

`calculate` and `calculation-builder` track the seven SI base dimensions plus
information and logarithmic-ratio dimensions. Compatible units
are converted before addition or subtraction, while multiplication, division,
and integer powers combine dimensions.

```typ
#calculate(`10 m/s + 1 km/h`).display
#calculate(`2 N * 3 m`, unit: `J`).display
#calculate(`(2 m + 30 cm)^2`).display
```

## Output conversion

Select an output unit with `to`, `=`, or the `unit` parameter:

```typ
#calculate(`10 m/s to km/h`).display
#calculate(`10 m/s = km/h`).display
#calculate(`10 m/s`, unit: `km/h`).display
```

Use only one conversion form in each call. The target must have the same
dimensions as the result. On a plain number, `unit` assigns the requested
physical unit:

```typ
#calculate($902 / 3.6$, unit: $m/s$, digits: 2).display
// 902/3.6 = 250.56 m/s
```

Unit symbols are rendered upright, following normal mathematical typography.

## Ambiguous derived units

When newly combined dimensions have more than one standard meaning,
math-once does not guess the intended unit. Specify one of the units suggested
by the error, for example:

```typ
#calculate(`1 / (2 s)`, unit: `Hz`).display
#calculate(`2 N * 3 m`, unit: `J`).display
#calculate(`1 J / 1 kg`, unit: `Gy`).display
#calculate(`1 cd * 1 sr`, unit: `lm`).display
```

This applies to inverse time (`Hz`, `Bq`, or `1/s`), energy/torque (`J`, `Nm`,
or `kg*m^2/s^2`), absorbed/equivalent dose (`Gy`, `Sv`, or `m^2/s^2`), and
luminous intensity/flux (`cd` or `lm`). A value that already names its unit,
such as `1 J` or `1 lm`, keeps that preferred unit without requiring `unit:`.

## Custom units

An unknown quoted name in an input expression becomes an opaque custom unit:

```typ
#let eq = calculation-builder(key: "custom-unit-example")
#unload($d$, key: "custom-unit-example")

#eq($d := 1 "micrometer"$)
#eq($x := d * 2$)
// x = d ⋅ 2 = 1 micrometer ⋅ 2 = 2 micrometer

#eq($d + 3 "micrometer"$)
// d + 3 micrometer = 1 micrometer + 3 micrometer = 4 micrometer
```

If a custom name matches Typst's symbol catalog, math-once uses that symbol on
both sides of a displayed calculation. For example, `"alpha"` is stored as an
opaque custom unit and displayed as `α`. The quoted spellings `"Omega"` and
`"ohm"` are physical resistance units, displayed as `Ω` and upright `ohm`.

Normal arithmetic works when the custom dimensions match. Different custom
units cannot be added or subtracted, and opaque units cannot be converted to
physical catalog units. Products, quotients, and integer powers retain their
custom dimensions.

Mixed custom and physical units retain both parts. For example, `2.35 "DKK"/kWh` is stored in SI form and displayed as `DKK/J`; multiplying it by an energy cancels the physical dimensions and leaves `DKK`.

Known quoted names still use the catalog, so `"cm"` is centimetres and can be
converted to metres. Consequently, a misspelled quoted unit becomes a custom
unit instead of immediately producing an unknown-unit error.

An explicit `unit:` overrides opaque units in that calculation. The opaque
labels are treated as scale-one annotations, ordinary arithmetic still runs,
and the result receives the requested physical unit:

```typ
#unload($d$)
#eq($d := 1 "micrometer" + 1$, unit: $m$)
// d = 1 micrometer + 1 = 2 m
```

This override applies only to opaque user-defined units. Known physical input
units keep their real dimensions and conversion factors.

`text-unit("name")` has a different purpose: it adds a dimensionless label to
an output unit and is not accepted as a custom unit in the input calculation.

## Custom output labels

Import `text-unit` and use it inside a Typst math unit to create a symbolic
count label. This is useful for results such as lines per metre:

```typ
#import "math-once.typ": calculation-builder, unload, text-unit

#let eq = calculation-builder(key: "line-density", digits: 0)
#unload($d$, key: "line-density")
#eq($d := 0.5 "mm"$)
#eq($1 / d$, unit: $#text-unit("linjer") / m$)
// 1/d = 1/(0.5 mm) = 2000 linjer/m
```

The custom part has scale one and is dimensionless, while known parts
of the unit expression are still checked and converted. Consequently,
`$#text-unit("linjer")/m$` is compatible with inverse length, but not with an ordinary
length.

Use `text-unit` inside math syntax to make a custom name explicit:
`unit: $#text-unit("linjer")/m$`. A known quoted name retains its catalog meaning,
so `unit: $"cm"/h$` still means centimetres per hour, whereas
`unit: $#text-unit("cm")/h$` uses the literal text `cm`. An unquoted unknown name is
an error, which helps catch misspelled units.

In this example, `d` is first passed to `unload` because it is also a catalog
spelling for the day unit. This lets the builder use it as a variable until the
next complete reset.

Stored results keep the internal `text-unit` marker, so both plain labels and compound labels such as `text-unit("lines") / m` remain reusable through `result-only` and later calculations.

## SI prefixes

Prefixes are resolved generically for supported SI units. Micro accepts `µ`,
`μ`, and ASCII `u`.

| Range | Symbols |
| --- | --- |
| yotta through kilo | `Y`, `Z`, `E`, `P`, `T`, `G`, `M`, `k` |
| hecto through deci | `h`, `da`, `d` |
| centi through yocto | `c`, `m`, `µ`/`μ`/`u`, `n`, `p`, `f`, `a`, `z`, `y` |
| 2022 SI extensions | `Q`, `R`, `r`, `q` |
| Binary prefixes | `Ki`, `Mi`, `Gi`, `Ti`, `Pi`, `Ei`, `Zi`, `Yi`, `Ri`, `Qi` |

```typ
#calculate(`1 µm to nm`).display
#calculate(`1 MHz to Hz`).display
#calculate(`1 mV * 1 A`, unit: `mW`).display
```

## Supported units

| Dimension or group | Units |
| --- | --- |
| SI bases | `m`/`meter`/`metre`, `g`/`kg`, `s`, `A`, `K`, `mol`, `cd` |
| Length | `km`, `dm`, `cm`, `mm`, `µm`/`μm`/`um`, `nm`, `pm` |
| Time | `s`/`sec`, `min`, `h`/`hr`, `day`, `week` |
| Volume | `L`/`l` and derived `m^3` |
| Angles | `rad`, `sr`, `deg`, `degree`, `°` |
| Ratios | `%` (0.01), `‰` (0.001) |
| Mechanical SI | `Hz`, `N`, `Nm`, `Ncm`, `Nmm`, `Pa`, `J`, `W` |
| Electrical SI | `C`, `V`, `F`, `ohm`/`Ω`, `S`, `Wb`, `T`, `H` |
| Other derived SI | `lm`, `lx`, `Bq`, `Gy`, `Sv`, `kat` |
| Energy and pressure | `Wh`, `eV`, `cal`, `bar`, `atm` |
| Imperial and common | `inch`, `ft`, `yd`, `mi`, `mph`, `kn`, `ton` |

`%` and `‰` are dimensionless units, so `unit: $%$` turns a ratio into a
percentage without writing `* 100`:

```typ
#eq($ delta := abs(x - y) / y $, digits: 1, unit: $%$)  // x = 3, y = 2.9 → 3.4 %
#eq($ M := 12 % * 200 "kg" $)                           // 24 kg
```

In a calculation, a percentage acts as a number, and the result is only shown
in `%` when that is what you wrote or asked for:

| Input | Result |
| --- | --- |
| `799 * (1 + 25 %)` | `998.75` |
| `5 * 12 %` | `0.6`, or `60 %` with `unit: $%$` |
| `0.1/2.9 dot 100 %` | `3.4483 %` |
| `12 % + 14 %` | `26 %` |
| `(12 % + 14 %) / 2` | `13 %` |
| `200 "J" / (50 %)` | `400 J` |

Put parentheses around a percentage you divide by. Without them,
`200 "J" / 50 %` means `(200 "J" / 50) * %`.

`100 ± 5 %` can mean 5 % of 100 or 0.05, so it is not calculated. Write a
relative tolerance as `100 * (1 ± 5 %)`.

Do not combine `%` with the older `unit: $#text-unit("%")$` form. That label is
only text: `5/20 * 100` with it is the number 25, so adding `1 %` gives 25.01.
Use `5/20` with `unit: $%$` instead.

`%` and `‰` cannot be unloaded or renamed, and CAS functions do not accept them.

The built-in catalog mirrors 244 of the 246 named unit groups shipped by
Qalculate 5.10, including their listed aliases. This adds astronomical and
Planck units, CGS/electromagnetic units, US and Imperial volume, area, mass,
force and pressure units, photometric units, typography units, data units,
calendar durations, temperature scales, and historical/scientific units.
For example:

```typ
#calculate(`1 pc to ly`).display
#calculate(`1 acre to m^2`).display
#calculate(`1 hp to W`).display
#calculate(`1 KiB to bit`).display
#calculate(`32 fahrenheit to celsius`).display
#calculate(`30 celsius - 20 celsius`).display
// 30 celsius - 20 celsius = 10 celsius
```

The complete machine-checked spelling list is in `tests/qalc-units.typ`.
`tools/audit-qalc-units.py` records how the static catalog is checked against
the installed qalc data; qalc is not a runtime dependency.

`t` follows Qalculate and means a metric tonne (`1000 kg`). Use `h`, `hr`,
`hrs`, or `hour` for hours. The built-in catalog uses English names. Other
languages can introduce their preferred spelling inside a builder with
[`rename-unit`](rename-unit.md), for example `rename-unit($h$, $"timer"$)`.

Arbitrary products, quotients, and integer powers can be built from supported
units.

Unit symbols are case-sensitive. In particular:

- `nm` is a nanometre (`10^-9 m`).
- `Nm` is a newton metre, used for torque and dimensionally equivalent to `J`.
- `mN` is a millinewton (`10^-3 N`).
- `Nmm` is a newton millimetre (`10^-3 Nm`).

```typ
#calculate(`530 nm to µm`).display
#calculate(`2 N * 3 m`, unit: `Nm`).display
#calculate(`1 kNm to Nm`).display
```

```typ
#calculate(`1 MJ to kWh`).display
#calculate(`1 mph to km/h`).display
#calculate(`1 s^-1 to Hz`).display
```

## Limitations

- Unit names are reserved and take precedence over variables with the same
  name.
- Celsius, Fahrenheit, Kelvin, and Rankine are supported. Affine temperature names must be multiplied by a plain number, for example `20 celsius`. Subtracting two absolute temperatures produces a temperature difference, including mixed scales such as `303.15 K - 20 celsius`. Converting that difference to Celsius gives `10`, or `18` in Fahrenheit, without applying an absolute offset. For subtraction, an unmarked Kelvin or Rankine quantity is treated as absolute; a stored difference retains its difference classification.
- Qalculate's `dBW` and `dBm` are not supported because they are logarithmic
  power-level transforms rather than fixed linear or affine units.
- Currencies and context-dependent conversions are not supported.
- A dimensioned value can only be raised to an integer power.

Incompatible operations fail instead of silently mixing dimensions. For
example, `10 m + 2 s` cannot add length and time, and `10 m to s` cannot
convert length to time.

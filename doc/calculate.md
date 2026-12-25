# Single calculations (`calculate`)

`calculate` evaluates one unit-aware expression and returns a dictionary containing both the rendered equation and the exact reusable value. Unlike [`calculation-builder`](calculation-builder.md), it panics on calculation errors so broken programmatic calculations fail immediately.

```typ
#let speed = calculate(`10 m/s + 1 km/h`)
#speed.display

#let distance = calculate(`v * 2 s`, scope: (v: speed), digits: 3)
#distance.display
```

![Rendered equations with the results 10.2778 m/s and 20.556 m](images/calculate-overview.png)

## Parameters

```text
calculate(
  source,
  digits: none,
  auto-digits: auto,
  scope: (:),
  unit: none,
  size: none,
  block: true,
  strict-units: false,
  approx: false,
) -> dictionary
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `source` | `str`, `raw`, or math `content` | required | Expression to evaluate. See [Syntax, operators, and functions](syntax.md). |
| `digits` | `int`, `auto`, or `none` | `4` (or `auto` when `auto-digits: "significant"`) | Decimal places or automatic input precision. See [Fixed decimal places](rounding-and-display.md#fixed-decimal-places-digits). |
| `auto-digits` | `auto`, `"decimal"`, or `"significant"` | `auto` | How `digits: auto` counts input precision. See [Automatic input precision](rounding-and-display.md#automatic-input-precision-auto-digits). |
| `scope` | `dictionary` or `(name, value)` pairs | `(:)` | Numbers or earlier `calculate` results exposed as variables. Stored vectors and matrices from a builder can also be passed here for `get(...)` lookups only. Unit names and `%`/`‰` take precedence and cannot be overridden here. |
| `unit` | `str`, `raw`, math `content`, or `none` | `none` | Requested output unit. Alternative to `to` or `=` in `source`. See [Output conversion](units.md#output-conversion). |
| `size` | number, `str`, `raw`, math `content`, or `none` | `none` | Positive SI display scale. See [Display scale](rounding-and-display.md#display-scale-size). |
| `block` | `bool` | `true` | Whether `result.display` is a centered block equation. Set `false` for inline math. |
| `strict-units` | `bool` | `false` | Reject unknown quoted unit names instead of treating them as custom units with no conversion. See [Custom units](units.md#custom-units). |
| `approx` | `bool` or `auto` | `false` | Result sign (`=`, `≈`, or `≈` only when rounded). See [Result sign](rounding-and-display.md#result-sign-approx). |

`scope` accepts either a dictionary like `(v: speed)` or an array of pairs like `(("v", speed),)`. Reused `calculate` results keep their exact SI value, physical dimensions, and input precision.

Built-in `pi` and `e`, `vec`/`mat` arithmetic, user-defined functions, display-only equations, and symbolic CAS are not available in `calculate`. Use [`calculation-builder`](calculation-builder.md) for those.

```typ
#let speed = calculate(`10 m/s`)
#calculate(`factor * v * 2 s`, scope: (("factor", 2), ("v", speed))).display
// factor ⋅ v ⋅ 2 s = 40 m

Inline result: #calculate(`100 cm to m`, block: false).display.
// Inline result: 100 cm = 1 m.
```

## Return value

A scalar calculation returns a dictionary with these fields:

| Field | Type | Meaning |
| --- | --- | --- |
| `display` | math `content` | Rendered expression and result. |
| `value` | number | Rounded value in `unit`. For tiny scientific-notation values, `value` rounds the number itself and can be `0.0` even when `display` shows a nonzero coefficient; read `exact` when you need the unrounded number. |
| `exact` | number | Unrounded value in `unit`. |
| `digits` | `int` | Decimal places used for rounding, including the resolved value of `auto`. |
| `input-digits` | `int` | Fewest input decimal places, retained for reuse with `digits: auto`. |
| `si-value` | `float` | Unrounded value in SI base units. |
| `dimensions` | `dictionary` | Exponents for the seven SI base dimensions. |
| `unit` | `str` or `none` | Displayed output unit. |
| `size` | number or `none` | Requested SI display scale. |
| `source` | `str` | Normalized source expression. |

A paired `±`/`∓` calculation returns `alternatives: true`, `display`, and tuple fields instead of a singular `value`:

| Field | Type | Meaning |
| --- | --- | --- |
| `alternatives` | `bool` | Always `true` for paired-sign results. |
| `display` | math `content` | Rendered expression with `∨` between the two results. |
| `branches` | array of 2 dictionaries | The two full scalar calculation results. |
| `values` | array of 2 numbers | Rounded values of the upper and lower branches. |
| `exacts` | array of 2 numbers | Unrounded values in their output units. |
| `si-values` | array of 2 floats | Unrounded SI values. |
| `units` | array of 2 items | Displayed unit of each branch. |

Read `values.first()`, `values.last()`, or one of the dictionaries in `branches` explicitly.

```typ
#let range = calculate(`10 plus.minus 3 minus.plus 1`)
#range.display
// 10 ± 3 ∓ 1 = 12 ∨ 8

#assert(range.alternatives)
#assert(range.values == (12.0, 8.0))
```

## Evaluating Typst code (`evaluate-code`)

`evaluate-code` evaluates a trusted Typst code expression and optionally attaches a display-only unit label. Use `calculate` instead whenever units should participate in the math.

> **Security warning.** `evaluate-code` calls unrestricted Typst `eval`. Only pass source strings that you trust.

```text
evaluate-code(
  source,
  digits: 0,
  scope: (:),
  unit: none,
  block: false,
) -> dictionary
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `source` | `str` or `raw` | required | Trusted Typst code expression evaluating to an `int`, `float`, or `decimal`. |
| `digits` | `int` | `0` | Decimal places for `value` and `display`. Does not change `exact`. |
| `scope` | `dictionary` or `(name, value)` pairs | `(:)` | Variables passed to `eval`. Earlier `evaluate-code` results unwrap automatically to their `exact` value. |
| `unit` | `str`, `raw`, math `content`, `content`, or `none` | `none` | Display-only label appended to the rendered result. Not parsed or converted. |
| `block` | `bool` | `false` | Whether `display` is a centered block equation. |

| Return field | Type | Meaning |
| --- | --- | --- |
| `display` | math `content` | Rendered expression and rounded result. |
| `value` | number | Rounded result. |
| `exact` | number | Unrounded result reused when passed through `scope`. |
| `source` | `str` | Normalized Typst source expression. |
| `unit` | original `unit` value | Display-only unit label passed to the call. |

```typ
#let speed = evaluate-code(`902 / 3.6`, digits: 2, unit: $m/s$)
#speed.display
// 902/3.6 = 250.56 m/s

#let doubled = evaluate-code(`v * 2`, scope: (v: speed), digits: 2, unit: `m/s`, block: true)
#doubled.display
// v * 2 = 501.11 m/s
```

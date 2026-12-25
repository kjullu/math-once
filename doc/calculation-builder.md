# Stateful equations (`calculation-builder`)

`calculation-builder` creates a runner function that evaluates a sequence of equations, stores variables with `:=`, and shows substituted values in later steps.

```typ
#let eq = calculation-builder(digits: 2)

#eq($ v := 902 / 3.6 $)

#eq($ x := v * 2 $)

#eq($ v = 10 m/s $)
// Shown only, does not overwrite stored v

#eq($ y := v * 3 $)
// Still uses v = 250.56
```

![Rendered equations showing v = 250.56, x = 501.11, v = 10 m/s, and y = 751.67 calculated from the stored v](images/builder-overview.png)

Later calculations reuse the exact unrounded value (`250.5555...`), even though the substitution step displays `250.56`.

## Equation forms

| Form | Behavior |
| --- | --- |
| `$ v := 10 m/s $` | Calculates and stores `v`. A direct value is not repeated when the right side already equals the result. |
| `$ x := v * 2 s $` | Substitutes stored values, calculates, displays, and stores `x`. |
| `$ y = 1 + 1 $` | Calculates and displays `y = 1 + 1 = 2` without storing `y`. |
| `$ 1 + 1 $` | Calculates and displays `1 + 1 = 2` without creating a variable. |
| `$ f(x) = x + 1 $` | Display-only. General equations without a simple variable on the left, or with unset names on the right, are shown as written. |
| `$ x = 5000 "g" = "kg" $` | Second `=` selects an output unit and displays `x = 5000 g = 5 kg`. |
| `$ x = 5000 "g" = 5 "kg" $` | A typed result after a second `=` is shown as written without checking it. With `:=`, `unit:`, `size:`, `result-only`, or `calculate`, a typed result is an error. |
| `$ R = 100 "ohm" ± 5 % $` | An equation with `%` or `‰` that cannot be calculated is shown as written unless it uses `:=`, `unit:`, or `result-only`. |

```typ
#let eq = calculation-builder()

#eq($ v := 10 m/s $)
// v = 10 m/s

#eq($ x := v * 2 s $)
// x = v ⋅ 2 s = 10 m/s ⋅ 2 s = 20 m

#eq($ y = 1 + 1 $)
// y = 1 + 1 = 2 (y is not stored)

#eq($ x = 5000 "g" = "kg" $)
// x = 5000 g = 5 kg

#eq($ x = 5000 "g" = 5 "kg" $)
// x = 5000 g = 5 kg (as written)
```

## Builder options

```text
calculation-builder(
  initial-state: (:),
  key: "math-once-calculation",
  digits: none,
  auto-digits: auto,
  block: auto,
  supplement: auto,
  strict: false,
  strict-units: false,
  substitute-constants: false,
  approx: false,
) -> function
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `initial-state` | `dictionary` or `(name, value)` pairs | `(:)` | Numbers or earlier `calculate` results available before the first equation. Reserved unit names and `%`/`‰` cannot be keys. |
| `key` | `str` | `"math-once-calculation"` | State key for this builder. See [Multiple builders](state-and-resets.md#multiple-builders-key). |
| `digits` | `int`, `auto`, or `none` | `4` (or `auto` when `auto-digits: "significant"`) | Default decimal places or automatic precision. See [Fixed decimal places](rounding-and-display.md#fixed-decimal-places-digits). |
| `auto-digits` | `auto`, `"decimal"`, or `"significant"` | `auto` | How `digits: auto` counts input precision. See [Automatic input precision](rounding-and-display.md#automatic-input-precision-auto-digits). |
| `block` | `auto` or `bool` | `auto` | `auto` matches Typst math layout (`$1+1$` inline, `$ 1+1 $` centered) and centers raw/string input. A boolean forces one layout. |
| `supplement` | `auto`, `content`, `str`, `function`, or `none` | `auto` | Reference and caption name for equations from this builder. See [Numbering, captions, and outlines](numbering-and-captions.md). |
| `strict` | `bool` | `false` | Panic on calculation errors instead of showing red inline messages. |
| `strict-units` | `bool` | `false` | Reject unknown quoted unit names instead of treating them as custom units with no conversion. See [Custom units](units.md#custom-units). |
| `substitute-constants` | `bool` | `false` | Show numeric values of `pi` and `e` in the substitution step instead of their symbols. See [Scientific notation and substitution formatting](rounding-and-display.md#scientific-notation-and-substitution-formatting). |
| `approx` | `bool` or `auto` | `false` | Result sign (`=`, `≈`, or `≈` only when rounded). See [Result sign](rounding-and-display.md#result-sign-approx). |

### `initial-state`

```typ
#let eq = calculation-builder(initial-state: (factor: 2))
#eq(`x := factor * 3`)
// x = factor ⋅ 3 = 2 ⋅ 3 = 6
```

### `block`

With `block: auto`, compact `$...$` is inline while spaced `$ ... $` and raw/string input are centered. Content in other arguments such as `unit:` does not change that choice.

```typ
#let eq = calculation-builder()

Inline math: #eq($1 + 1$).
// 1 + 1 = 2 (inline)

#eq($ 1 + 1 $)
// 1 + 1 = 2 (centered block)

Inline raw: #eq(`1 + 1`, block: false).
// 1 + 1 = 2 (inline)
```

### `strict`

With `strict: true`, any calculation error stops compilation. Use it in CI when broken calculations must fail the build. Invalid real powers such as `(-1)^0.5`, negative powers of zero, and negative-index roots of zero follow this setting too. Display-only symbolic equations still compile because they are not errors.

```text
// Does not compile: panics on division by zero
#let checked = calculation-builder(strict: true)
#checked(`x := 1 / 0`)
```

### `substitute-constants`

By default, `pi` and `e` stay as symbols in the substituted step. Set `substitute-constants: true` to display their numeric values. Reassigned names (after `unload("pi")`) are ordinary variables and are always substituted.

```typ
#let eq = calculation-builder(digits: 4, substitute-constants: true)
#eq($ r := 2 "cm" $)
#eq($ A_1 := pi r^2 $)
// A_1 = π r² = 3.141592653589793 ⋅ (2 cm)² = 0.0013 m²
```

## Runner options

Calling the returned runner with an expression evaluates and renders it. Calling it with no arguments inside `context` returns the stored state dictionary (see [Reading stored state](state-and-resets.md#reading-stored-state)). Unknown named options are rejected.

```text
runner(
  [source],
  digits: builder-digits,
  auto-digits: builder-auto-digits,
  unit: none,
  size: none,
  show-result: true,
  show-substitution: true,
  show-unit: true,
  result-only: false,
  hidden: false,
  block: builder-block,
  label: none,
  caption: none,
  gap: 0.65em,
  supplement: builder-supplement,
  approx: builder-approx,
) -> content or dictionary
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `source` | `str`, `raw`, or math `content` | omitted | Expression, definition (`:=`), display equation, or CAS call. Omit inside `context` to read state. |
| `show-result` | `bool` | `true` | With `false` on a `:=` definition, calculates and stores the exact value while showing only the written definition. |
| `show-substitution` | `bool` | `true` | With `false`, omits the substituted middle step and shows the expression and final result. |
| `show-unit` | `bool` | `true` | With `false`, hides the unit in displayed output while keeping it in stored state. |
| `result-only` | `bool` | `false` | Displays only the final calculated value. Defaults to inline layout (`block: false`); pass `block: true` to center. |
| `hidden` | `bool` | `false` | Updates state on a `:=` assignment with no visible output or layout space. Cannot be combined with `caption:` or `label:`. |
| `block` | `auto` or `bool` | builder default | Overrides the builder's `block` setting for this call. |
| `digits` | `int` or `auto` | builder default | Overrides `digits`. See [Fixed decimal places](rounding-and-display.md#fixed-decimal-places-digits). |
| `auto-digits` | `auto`, `"decimal"`, or `"significant"` | builder default | Overrides `auto-digits`. See [Automatic input precision](rounding-and-display.md#automatic-input-precision-auto-digits). |
| `unit` | `str`, `raw`, math `content`, or `none` | `none` | Requested output unit. See [Output conversion](units.md#output-conversion). |
| `size` | number, `str`, `raw`, math `content`, or `none` | `none` | Positive SI display scale. See [Display scale](rounding-and-display.md#display-scale-size). |
| `approx` | `bool` or `auto` | builder default | Overrides `approx`. See [Result sign](rounding-and-display.md#result-sign-approx). |
| `label` | `label` or `none` | `none` | Programmatic label, equivalent to postfix `<name>`. See [Captions and labels on `calculation-builder`](numbering-and-captions.md#captions-and-labels-on-calculation-builder). |
| `caption` | `content`, `str`, or `none` | `none` | Caption below a block equation. See [Captions and labels on `calculation-builder`](numbering-and-captions.md#captions-and-labels-on-calculation-builder). |
| `gap` | `length`, `ratio`, `relative`, `fraction`, or `none` | `0.65em` | Space between the equation and its caption. |
| `supplement` | `auto`, `content`, `str`, `function`, or `none` | builder default | Overrides `supplement` for this equation. |

### `show-result: false`

```typ
#let eq = calculation-builder(digits: 2)
#eq($ lambda := 530 * 10^(-9) $, show-result: false)
// λ = 530 ⋅ 10⁻⁹

#eq($ lambda * 2 $)
// λ ⋅ 2 = 5.30 ⋅ 10⁻⁷ ⋅ 2 = 1.06 ⋅ 10⁻⁶
```

### `show-substitution: false`

```typ
#let eq = calculation-builder()
#eq(`x := 3`)
#eq(`y := x * 2`, show-substitution: false)
// y = x ⋅ 2 = 6
```

### `show-unit: false` and `result-only: true`

`result-only: true` works on stored variables, expressions, and paired `±`/`∓` results. It fails with a red inline error on unset or display-only symbolic expressions because they have no calculated value.

```typ
#let eq = calculation-builder(digits: 3)
#eq($ t_1 := 1.394 s $)

It takes #eq($t_1$, result-only: true, show-unit: false) seconds.

Double time is #eq($t_1 * 2$, result-only: true).

Tolerance range: #eq($10 plus.minus 2$, result-only: true).
```

![Rendered t_1 equation above three sentences with inline results for seconds, double time, and tolerance range](images/builder-inline-results.png)

### `hidden: true`

```typ
#let eq = calculation-builder()
#eq(`x := 3 * 2`, hidden: true)
The stored value is #eq(`x`, result-only: true).
// The stored value is 6.
```

## Built-in constants

Euler's number `e` (`calc.e`) and `pi` (`calc.pi`) are available by default in every builder. Both names are reserved so they cannot be overwritten by accident, and they are omitted from the dictionary returned by `eq()`.

```typ
#let eq = calculation-builder(digits: 4)
#eq($ r := 2 "m" $)
#eq($ "circumference" := 2 pi r $)
// circumference = 2π r = 2π ⋅ 2 m = 12.5664 m
```

To reuse `e` or `pi` as an ordinary variable, free the name first with [`unload`](units.md#freeing-reserved-names-unload).

## Error feedback

With the default `strict: false`, calculation errors render as centered red messages without stopping compilation. This covers unset variables, reserved names, incompatible units, division by zero, domain errors, invalid `size:`, conflicting output options, and unbalanced parentheses. Invalid option types or misused options (such as `digits: 2.5`, unknown named options, `hidden: true` on a non-assignment, or `caption:` on an inline equation) always panic.

```typ
#let eq = calculation-builder()

#eq(`1 m + 2 s`)

#eq(`1 / 0`)
```

![Two red error messages, one for adding length and time and one for dividing by zero](images/builder-errors.png)

A failed `:=` definition is not stored, so any later expression that references its name reports that the variable is not set.

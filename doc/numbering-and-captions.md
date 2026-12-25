# Numbering, captions, and outlines

Number only the block equations you label, attach per-equation captions to both native and calculated equations, and generate a referenceable list of captioned equations with page numbers.

```typ
#show: number-labelled-equations.with(supplement: [Ligning])

#equation-outline(title: [Ligningsoversigt])

// Unlabelled block equation: no number, counter does not advance.
$ 1 + 1 = 2 $

#equation(
  $ E = m c^2 $,
  caption: [Sammenhængen mellem masse og energi],
) <energy>

#let eq = calculation-builder(digits: 2)
#eq(
  $ v := 902 / 3.6 $,
  unit: $m/s$,
  caption: [Den beregnede hastighed],
) <speed>

Se @energy og @speed.
```

![Rendered equation list with page numbers, one unnumbered equation, two numbered equations with captions, and a sentence that references both](images/numbering-overview.png)

## Numbering labelled equations (`number-labelled-equations`)

Apply `number-labelled-equations` as a document show rule. Labelled block equations receive numbers and stay referenceable with `@label`; unlabelled block equations and inline equations stay unnumbered without advancing the equation counter. The rule styles the original `math.equation` elements rather than replacing them, which keeps Typst reference targets intact.

```text
number-labelled-equations(
  body,
  numbering: "(1)",
  supplement: auto,
  captions: (:),
) -> content
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `body` | `content` | required | Document content supplied automatically by `#show:`. |
| `numbering` | `str`, `function`, or `none` | `"(1)"` | Numbering pattern or function for labelled block equations. |
| `supplement` | `auto`, `content`, `str`, `function`, or `none` | `auto` | Name placed before references and captions (`auto` uses Typst's localized default). |
| `captions` | `dictionary` | `(:)` | Compatibility map of label names (without angle brackets) to caption content. Prefer per-equation `caption:` in new documents. |

```typ
#show: number-labelled-equations.with(
  numbering: "1.1",
  supplement: [Equation],
)

$ a^2 + b^2 = c^2 $ <pythagoras>
See @pythagoras.
```

Compatibility `captions:` dictionary example:

```typ
#show: number-labelled-equations.with(
  supplement: [Ligning],
  captions: (
    energy: [Sammenhængen mellem masse og energi],
  ),
)

$ E = m c^2 $ <energy>
```

## Captioned equations (`equation`)

`equation` wraps a native Typst block equation with an optional caption below it, using the same call shape as Typst's `figure`. It returns a real `math.equation`, so native and calculated equations share the same equation counter.

```text
equation(
  body,
  caption: none,
  gap: 0.65em,
  supplement: auto,
) -> content
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `body` | math `content` | required | Native Typst equation (`$ ... $`). Captions require a block equation. |
| `caption` | `content`, `str`, or `none` | `none` | Caption centered below the equation in normal text style. |
| `gap` | `length`, `ratio`, `relative`, `fraction`, or `none` | `0.65em` | Vertical space between the equation and its caption. |
| `supplement` | `auto`, `content`, `str`, `function`, or `none` | `auto` | Overrides the reference and caption prefix for this equation. |

Under `number-labelled-equations`, attaching a postfix `<label>` automatically prefixes the caption with the reference name and number (for example `Ligning 1: ...`). Without a label, the caption still renders with no number.

```typ
#show: number-labelled-equations.with(supplement: [Ligning])

#equation(
  $ E_k = 1/2 m v^2 $,
  caption: [Kinetisk energi],
  gap: 0.4em,
) <kinetic>

#equation(
  $ E = m c^2 $,
  caption: [Mass-energy equivalence],
  supplement: [Equation],
) <energy>

Se @kinetic og @energy.
```

## Captions and labels on `calculation-builder`

A `calculation-builder` runner accepts the same `caption:`, `gap:`, and `supplement:` arguments directly on block equations, plus a postfix `<label>` or programmatic `label: <name>`. `hidden: true` cannot be combined with `caption:` or `label:`.

```typ
#show: number-labelled-equations.with(supplement: [Equation])

#let eq = calculation-builder(digits: 2)

#eq(
  $ v := 10 m/s $,
  caption: [Initial velocity],
  gap: 0.3em,
) <speed>

#eq(
  $ x := v * 2 s $,
  caption: [Distance travelled],
  supplement: [Formula],
  label: <distance>,
)

See @speed and @distance.
```

## Listing equations (`equation-outline`)

`equation-outline` builds a list of labelled equations that have a per-equation `caption:`, formatted with each equation's own `supplement`, its caption, dot leaders, and page number. It uses Typst's `ref` and `outline.entry.page()`, so normal outline styling and unnumbered pages work without extra configuration. Unlabelled equations and equations without captions are omitted.

```text
equation-outline(
  title: [List of Equations],
  indent: auto,
) -> content
```

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `title` | `auto`, `content`, or `none` | `[List of Equations]` | Heading above the list. Pass `none` to omit the heading. |
| `indent` | `auto`, `length`, `ratio`, `relative`, or `function` | `auto` | Entry indentation following Typst's `outline` rules. |

```typ
#show: number-labelled-equations.with(supplement: [Ligning])

#equation-outline(title: [Ligningsoversigt], indent: 1em)

#let eq = calculation-builder(supplement: [Formula])

#equation(
  $ F = m a $,
  caption: [Newtons anden lov],
) <newton>

#eq(
  $ p := 2 "kg" * 3 m/s $,
  caption: [Momentum example],
) <momentum>
```

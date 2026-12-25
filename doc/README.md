# math-once documentation

`math-once` evaluates unit-aware calculations in Typst, shows the equation and result, and stores the exact value for later steps. Values with units are stored in SI base units, so compatible units convert and combine safely.

## Imports

Import everything from a copied file (including in the Typst web app):

```typ
#import "math-once.typ": *
```

Or from a local package installation:

```typ
#import "@local/math-once:0.54.0": *
```

If you prefer selective imports, list the functions you use. Include `get` or `text-unit` when you write them inside `$...$` math:

```typ
#import "math-once.typ": calculate, calculation-builder, get, text-unit
```

Every Typst code example in these docs works on its own in a new document once `math-once` is imported with `#import "math-once.typ": *`. If you paste several builder examples into the same file, put `#reset()` between them so they do not share state.

## Choosing a calculator

| Function | Use it for | Units |
| --- | --- | --- |
| [`calculation-builder`](calculation-builder.md) | A sequence of equations with stored variables, visible substitution, functions, vectors, matrices, and CAS. | Physical dimensions and conversions. |
| [`calculate`](calculate.md) | One standalone calculation returning rendered content and a result dictionary. | Physical dimensions and conversions. |
| [`evaluate-code`](calculate.md#evaluating-typst-code-evaluate-code) | Evaluating trusted Typst code expressions directly. | Display label only. |

## Pages

| Looking for | Page |
| --- | --- |
| Stateful equations, `:=`, substitution, and display options | [`calculation-builder`](calculation-builder.md) |
| Single calculations, return fields, and `evaluate-code` | [`calculate`](calculate.md) |
| Input forms, variable names, operators, `±`, built-in and user functions | [Syntax, operators, and functions](syntax.md) |
| `digits`, `auto-digits`, `approx`, `size`, and scientific notation | [Rounding, precision, and display](rounding-and-display.md) |
| Physical units, `%`/`‰`, prefixes, custom units, `text-unit`, `unload`, `rename-unit` | [Units and prefixes](units.md) |
| Complete list of all 244 Qalculate unit groups and prefixes | [Supported units](supported-units.md) |
| `vec`, `mat`, `arrow(...)`, dot and cross products, and `get` | [Vectors, matrices, and `get`](vectors-and-matrices.md) |
| Simplifying, differentiating, integrating, solving, and typCAS ASTs | [Symbolic calculations](symbolic.md) |
| Reading state in `context`, `key`, `reset`, checkpoints, and legacy resets | [Builder state, keys, and resets](state-and-resets.md) |
| `number-labelled-equations`, `equation`, captions, labels, and `equation-outline` | [Numbering, captions, and outlines](numbering-and-captions.md) |

# Symbolic calculations

`calculation-builder` simplifies, differentiates, integrates, solves, factors, takes limits, and builds Taylor polynomials using `@preview/typcas:0.2.3`. Typst downloads and caches the package locally on first use; no external tool or web service is needed.

```typ
#let eq = calculation-builder()

#eq(`f := simplify(x^2 + 2*x + 1)`)
// f = simplify(x² + 2x + 1) = x² + 2x + 1

#eq(`df := diff(f, x)`)
// df = diff(f, x) = 2x + 2

#eq(`roots := solve(x^2 - 4, x)`)
// roots = solve(x² - 4, x) = 2, -2
```

`f` stores a typCAS expression tree, so `diff(f, x)` passes the AST directly to typCAS instead of reparsing rendered text.

## Input forms

Write CAS calls with raw backticks (recommended), strings, or quoted Typst math:

```typ
#let eq = calculation-builder()

#eq(`identity := simplify(sin(x)^2 + cos(x)^2)`)
// identity = simplify(sin(x)² + cos(x)²) = 1

#eq("identity_str := simplify(sin(x)^2 + cos(x)^2)")
// identity_str = simplify(sin(x)² + cos(x)²) = 1

#eq($ "identity"_"math" := "simplify"(sin(x)^2 + cos(x)^2) $)
// identity_math = simplify(sin(x)² + cos(x)²) = 1
```

Unquoted `$...$` CAS calls do not compile because Typst evaluates multi-letter words such as `identity` and `simplify` as Typst identifiers before `calculation-builder` sees them:

```text
// Does not compile: Typst reports unknown variables `identity` and `simplify`
#eq($ identity := simplify(sin(x)^2 + cos(x)^2) $)
```

Single-letter variables like `x` and native math operators like `sin` can stay unquoted inside quoted Typst math.

## Supported operations

The CAS operation must be the top-level call on the right-hand side.

| Operation | Meaning |
| --- | --- |
| `simplify(expression)` | Simplify an expression. |
| `diff(expression, variable)` | Differentiate with respect to `variable`. |
| `integrate(expression, variable)` | Compute an indefinite integral. |
| `solve(expression, variable)` | Solve `expression = 0`. |
| `solve(left, right, variable)` | Solve `left = right`. |
| `factor(expression)` | Factor with respect to `x`. |
| `factor(expression, variable)` | Factor with respect to `variable`. |
| `limit(expression, variable, target)` | Limit as `variable` approaches `target`. |
| `taylor(expression, variable, center, order)` | Taylor polynomial of non-negative integer `order`. |

```typ
#let eq = calculation-builder()

#eq(`factored := factor(x^2 - 1, x)`)
// factored = factor(x² - 1, x) = (x - 1)(x + 1)

#eq(`area := integrate(2*x, x)`)
// area = integrate(2 ⋅ x, x) = x² + C

#eq(`approach := limit(sin(x) / x, x, 0)`)
// approach = limit(sin(x)/x, x, 0) = 1

#eq(`series := taylor(sin(x), x, 0, 3)`)
// series = taylor(sin(x), x, 0, 3) = (-1/6) ⋅ x³ + x
```

## Storing and displaying

Symbolic calls follow the same assignment rules as numeric builder equations:

| Form | Behavior |
| --- | --- |
| `f := simplify(...)` | Evaluates, displays, and stores `f`. |
| `f = simplify(...)` | Evaluates and displays without storing `f`. |
| `simplify(...)` | Evaluates and displays without naming a variable. |

`show-result: false` stores the symbolic result while showing only the written definition. Symbolic results are stored as variables and cleared by `reset(variables: true)` or `reset()`.

CAS assignments can reuse names that exist in the unit catalog (such as `a`) without calling `unload`. Active unit aliases and the built-in constants `e` and `pi` remain reserved.

```typ
#let eq = calculation-builder()

#eq(`a := diff(x^2, x)`)
// a = diff(x², x) = 2x

#eq(`antiderivative := integrate(2*x, x)`, show-result: false)
// antiderivative = integrate(2x, x)

#eq(`slope := diff(antiderivative, x)`)
// slope = diff(antiderivative, x) = 2x
```

## Reusing stored numbers

Dimensionless numbers stored in the builder are substituted at their exact unrounded values before the CAS operation runs. Unknown names such as `x` stay symbolic instead of triggering an unset-variable error.

Stored symbolic trees do not feed back into the numeric, unit-aware evaluator. Continue working with them through another CAS call or through typCAS directly.

```typ
#let eq = calculation-builder()
#eq(`k := 3`)
#eq(`scaled := simplify(k*x + k*x)`)
// scaled = simplify(k ⋅ x + k ⋅ x) = 6x
```

## Expressions and solution sets

Most CAS operations return a single expression (`symbolic-kind: "expression"`) that can be passed into later CAS calls. `solve` returns a solution set (`symbolic-kind: "roots"`). Passing a root set where a single expression is expected produces a red inline error instead of silently picking one root.

## Inspecting results and calling typCAS directly

Call the builder with no arguments inside `context` to read stored symbolic entries. Each entry includes the usual `display`, `variable`, and `source` fields plus:

| Field | Contents |
| --- | --- |
| `symbolic` | `true` for a symbolic result. |
| `symbolic-kind` | `"expression"` or `"roots"`. |
| `expression` | typCAS AST for an expression result, or `none` for roots. |
| `roots` | Array of typCAS AST roots for a `solve` result. |
| `operation` | Name of the operation that created the result. |

Import `@preview/typcas:0.2.3` directly to evaluate or inspect stored ASTs:

```typ
#import "@preview/typcas:0.2.3": cas

#let eq = calculation-builder()
#eq(`f := simplify(x^2 + 2*x + 1)`)
#eq(`df := diff(f, x)`)
#eq(`roots := solve(x^2 - 4, x)`)

#context {
  let stored = eq()
  assert(stored.df.symbolic and stored.df.symbolic-kind == "expression")
  assert(stored.roots.symbolic-kind == "roots")

  let evaluated = cas.eval(stored.df.expression, bindings: (x: 2))
  assert(cas.ok(evaluated) and cas.value-of(evaluated) == 6)
}
```

## Limitations

- CAS expressions must be dimensionless. Referencing a variable with a physical unit, custom unit, or `%`/`‰` produces a red inline error.
- `unit:` and `size:` are not accepted on symbolic calls.
- Invalid calls (such as wrong argument counts, non-name differentiation variables, or using a root set as one expression) render as red inline errors.
- Available algebra is bounded by typCAS `0.2.3`. Some inputs may remain unsimplified or report that no closed-form solution was found.

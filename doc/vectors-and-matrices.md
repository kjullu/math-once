# Vectors, matrices, and `get`

`calculation-builder` evaluates vectors (`vec(...)`) and matrices (`mat(...)`) with matching-shape arithmetic, dot and cross products, units, and component lookups via `get`.

```typ
#let eq = calculation-builder()

#eq($ arrow(v) := vec(1, 2) $)
#eq($ arrow(w) := vec(3, 4) $)
#eq($ arrow(q) := arrow(v) + arrow(w) $)

#eq($ X := mat(1, 2; 3, 4) $)
#eq($ X arrow(v) $)
```

![Rendered vectors v, w, and their sum q = (4, 6), then the matrix X and the product of X and v = (5, 11)](images/vectors-overview.png)

`arrow(v)` renders an arrow above the variable name and stores it under the state key `arrow_v`. Matrix rows are separated by semicolons and cells by commas, matching Typst's native `mat(...)`. `math-once` also exports `matrix` as a compatibility alias for `math.mat`.

## Operations

| Operation | Syntax | Rule |
| --- | --- | --- |
| Add, subtract | `arrow(v) + arrow(w)`, `X - Y` | Shapes must match. Literals work directly (`vec(1, 2) + vec(3, 4)`). |
| Unary minus | `-arrow(v)`, `-(arrow(v) + arrow(w))` | Binds before addition and subtraction. |
| Scalar multiply, divide | `2 arrow(v)`, `X / 2` | Scales every component or cell. `times` between a scalar and a vector or matrix is ordinary multiplication. |
| Matrix multiply | `X Y`, `X arrow(v)`, `row * X` | Inner dimensions must match. Supports matrix-matrix, matrix-vector, and row-vector-matrix products. |
| Dot product | `arrow(a) bullet arrow(b)` | Equal-length vectors; returns a scalar. |
| Cross product | `arrow(a) times arrow(b)` | 3D vectors only; returns a vector. |

`vector * vector` is rejected as ambiguous. Write `bullet` (`•`) for the dot product or `times` (`×`) for the cross product.

```typ
#let eq = calculation-builder()

#eq($ arrow(a) := vec(1, 2, 3) $)
#eq($ arrow(b) := vec(4, 5, 6) $)

#eq($ c := arrow(a) bullet arrow(b) $)
// c = a⃗ • b⃗ = 32

#eq($ arrow(c) := arrow(a) times arrow(b) $)
// c⃗ = a⃗ × b⃗ = vec(-3, 6, -3)

#eq(`vec(1, 2) + vec(3, 4)`)
// vec(1, 2) + vec(3, 4) = vec(4, 6)

#eq(`mat(1, 2; 3, 4) * mat(5, 6; 7, 8)`)
// mat(1, 2; 3, 4) ⋅ mat(5, 6; 7, 8) = mat(19, 22; 43, 50)
```

## Lengths and angles

Use `abs(...)` or balanced bars `|...|` to compute a vector's length. Because lengths and dot products are scalars, you can square them (`abs(arrow(a))^2`) or pass them to scalar functions.

To find the angle between two nonzero vectors, use the dot product with `arccos`. Unlike `arcsin` with the cross-product length (which returns only `0°` to `90°`), `arccos` distinguishes acute and obtuse angles.

```typ
#let eq = calculation-builder(digits: 2)
#eq($ arrow(a) := vec(3, 4) $)
#eq($ arrow(b) := vec(-1, 2) $)

#eq($ |arrow(a)| $)
// |a⃗| = 5

#eq($ abs(arrow(a))^2 $)
// |a⃗|² = 25

#eq($ theta := arccos((arrow(a) bullet arrow(b)) / (abs(arrow(a)) dot abs(arrow(b)))) $)
// θ = arccos((a⃗ • b⃗) / (|a⃗| ⋅ |b⃗|)) = 63.43°
```

## Units and display scales

Components and matrix cells are evaluated independently and can carry physical or custom units.

- Put units inside the individual components or cells of a `vec(...)` or `mat(...)` literal.
- A standalone literal (`vec(1, 2)`) or bare stored structure (`arrow(v)`) cannot take `unit:` or `size:`.
- An operation result (such as `2 arrow(v)` or `arrow(r) times arrow(F)`) applies `unit:` and `size:` to every component or cell.
- A dot product produces a scalar, so `unit:` and `size:` apply to it directly.

```typ
#let eq = calculation-builder()
#eq($ arrow(F) := vec(2 "N", 3 "N") $)
#eq($ arrow(s) := vec(4 "m", 1 "m") $)
#eq($ w_F := arrow(F) bullet arrow(s) $, unit: "J")
// w_F = F⃗ • s⃗ = 11 J

#eq($ arrow(r) := vec(0 "m", 2 "m", 0 "m") $)
#eq($ arrow(F_3) := vec(3 "N", 0 "N", 0 "N") $)
#eq($ arrow(tau) := arrow(r) times arrow(F_3) $, unit: "N m")
// τ⃗ = r⃗ × F_3⃗ = vec(0 Nm, 0 Nm, -6 Nm)
```

## Reading components and cells (`get`)

`get` reads a single component from a vector or a single cell from a matrix. All numeric indices start at `1`, and matrix lookups take the row first.

| Call | Reads |
| --- | --- |
| `get(v, x)`, `get(v, y)`, `get(v, z)` | 1st, 2nd, or 3rd vector component (`x`, `y`, `z` are literal axis names). |
| `get(v, 1)` | 1-indexed vector component. |
| `get(M, row, col)` | 1-indexed matrix cell (row first, then column). |

Key details for `get`:
- If you use selective imports instead of `*`, import `get` so it works inside `$...$` math.
- Works in both `calculation-builder` and `calculate` (pass stored vectors or matrices through `scope:`).
- Preserves units and automatic input precision.
- In `calculation-builder`, the substitution step shows the picked number for stored structures (`k + get(D, x)` displays `3 + 5 = 8`), while `get` on an expression (`get(r_v × F_v, z)`) keeps its written expression form.
- Ambiguous unit results (such as `J` vs `Nm` in `get(r_v × F_v, z)`) require `unit:` just like the full vector operation.
- If a vector or matrix uses a catalog unit name such as `D` (debye), call `#unload($D$)` first.
- Defining your own variable or function named `get` overrides the built-in lookup.

```typ
#let eq = calculation-builder()
#unload($D$)

#eq($ D := vec(5, 2, 0) $)
#eq($ X := mat(1, 2; 3, 4) $)
#eq($ k := 3 $)
#eq($ R_1 := k + get(D, x) + get(X, 2, 1) $)

#eq($ arrow(v) := vec(1.25 "m", 2 "m") $)
#eq($ Q := 2 get(arrow(v), 1) $, digits: auto)

#context {
  let state = eq()
  calculate($ get(v, x) $, scope: (v: state.arrow_v), unit: "cm").display
}
```

![Rendered get lookups with the results R_1 = 11, Q = 2.50 m, and get(v, x) = 125 cm](images/vectors-get.png)

## Functions returning vectors and matrices

Stored functions in `calculation-builder` can return vectors or matrices and evaluate them at given arguments:

```typ
#let eq = calculation-builder()

#eq($ arrow(s)(t) := vec(t^3 - 3 t^2 - 4 t + 12, t^2 - 4) $)
#eq($ arrow(s)(2) $)
// s⃗(2) = vec(0, 0)

#eq($ M(t) := mat(t, 0; 0, t) $)
#eq($ M(3) $)
// M(3) = mat(3, 0; 0, 3)
```

# Builder state, keys, and resets

Read stored values in `context`, isolate multiple calculators with `key:`, and clear or restore state at any point in a document with `reset`.

```typ
#let eq = calculation-builder(digits: 2)
#eq($ v := 902 / 3.6 $)
// v = 902/3.6 = 250.56

#context {
  let vars = eq()
  [Rounded: #vars.v.value, exact: #calc.round(vars.v.exact, digits: 4)]
}
// Rounded: 250.56, exact: 250.5556
```

## Reading stored state

Call a builder runner with no arguments inside a `context` block to get its state dictionary.

- Each scalar entry is a full [`calculate`](calculate.md#return-value) dictionary with an extra `variable` field.
- Keys match the ASCII state keys described under [Variable names](syntax.md#variable-names).
- Built-in constants `e` and `pi` are omitted so the dictionary holds only user-defined results.

```typ
#let eq = calculation-builder(digits: 2)
#eq($ v := 10 m/s $)

#context {
  let vars = eq()
  assert(vars.v.unit == "m/s")
  assert("pi" not in vars)
}
```

## Multiple builders (`key`)

Every `calculation-builder` defaults to `key: "math-once-calculation"`. Give independent builders distinct `key:` strings, and pass the same `key:` to `reset`, `unload`, and `rename-unit`.

```typ
#let physics = calculation-builder(key: "physics")
#let geometry = calculation-builder(key: "geometry")

#unload("m", key: "physics")
#physics($ m := 5 "kg" $)
#geometry($ r := 2 "m" $)

#reset(variables: ("r",), key: "geometry")
// m is still stored in physics; r is removed from geometry
```

## Resetting state (`reset`)

`reset` updates a builder's state at the current document position without rendering visible output.

```text
reset(
  key: "math-once-calculation",
  variables: auto,
  functions: auto,
  units: auto,
  aliases: auto,
) -> content
```

| Selection | Effect of `true` |
| --- | --- |
| `variables` | Clears stored values (including symbolic results) and restores `initial-state`. Keeps functions, unloaded names, and aliases. |
| `functions` | Removes stored functions. Restores an `initial-state` value if a function replaced it. |
| `units` | Undoes `unload` for catalog units and `e`/`pi`. Removes variables using those restored names. Keeps aliases. |
| `aliases` | Undoes `rename-unit`, restoring original spellings and removing their aliases and any variables using the original spellings. |

Rules for `reset`:
- Leaving all four options as `auto` (`#reset()`) clears variables, `initial-state`, functions, unloaded names, and aliases, and restores `e` and `pi`.
- Setting any option explicitly runs only the explicit selections, in the fixed order `variables`, `functions`, `units`, `aliases`. Restoring a unit removes any variable sharing that name.
- Pass `true` for a whole category, an array of names for specific items, or `false`/`()` to do nothing. Focused resets keep `initial-state` intact for later variable resets.
- For a single-item array in Typst, include the trailing comma. `("x",)` is a one-item array, while `("x")` is a string.
- Names accept strings (`"v_max"`), raw text (`` `v_max` ``), or Typst math (`$v_"max"$`). For `aliases`, pass either the original spelling or its current alias. Unknown names are harmless no-ops.
- Positional arguments such as `reset("x")` are rejected; always name the category.

```typ
#let eq = calculation-builder(initial-state: (k: 2))
#unload("a", "pi")
#rename-unit($m$, $v$)

#eq($ v_"max" := k * 15 v / s $)
#eq($ k := 9 $)
#eq($ f(x) := x + 1 $)
#eq($ a := 3 $)

#reset(variables: ($v_"max"$,))
// v_max is removed; k is still 9

#reset(variables: true)
// k returns to 2; functions, unloaded a/pi, and alias v remain

#reset(functions: ("f",), units: ("a", "pi"), aliases: ($v$,))
// f removed; a, pi, and m restored; v alias removed

#reset()
// complete reset, also discarding initial-state
```

## Compilation checkpoints

A full `#reset()` (including with a custom `key:`) starts a fresh calculation state sequence. Place it between independent exercises or sections so editing one section lets Typst reuse cached calculations in later sections.

Focused resets (such as `reset(variables: true)`) preserve part of the earlier state and do not create independent checkpoints. A checkpoint isolates calculation state only; page breaks, equation numbering, cross-references, adding or removing resets, or inserting equations can still require Typst to re-lay out later pages.

```typ
#let eq = calculation-builder()
#eq(`distance := 100 m`)
#eq(`speed := distance / (5 s)`)
// speed = 20 m/s

#reset()

#eq(`mass := 2 kg`)
#eq(`force := mass * (3 m/s^2)`)
// force = 6 N
```

## Legacy reset functions

Earlier focused reset helpers remain exported with signature `(..names, key: "math-once-calculation") -> content`. In new documents, prefer `reset(...)`.

An empty legacy call resets its entire category, so map it to `true` rather than `()`. Despite its name, `restore-units` also restores unloaded `e` and `pi`.

| Legacy call | Equivalent `reset` call |
| --- | --- |
| `reset-variables()` | `reset(variables: true)` |
| `reset-variables("x", "y")` | `reset(variables: ("x", "y"))` |
| `reset-functions()` | `reset(functions: true)` |
| `reset-functions("f")` | `reset(functions: ("f",))` |
| `restore-units()` | `reset(units: true)` |
| `restore-units("m", "pi")` | `reset(units: ("m", "pi"))` |
| `reset-unit-aliases()` | `reset(aliases: true)` |
| `reset-unit-aliases($v$)` | `reset(aliases: ($v$,))` |

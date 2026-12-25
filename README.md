# math-once

Write a calculation once in Typst, show the equation, and reuse its exact result in later steps. math-once handles physical units, unit conversion, stored variables, vectors, matrices, and symbolic algebra through [typCAS](https://github.com/sihooleebd/typCAS).

Copy [`math-once.typ`](math-once.typ) into your project or upload it to the Typst web app, then compile this example. Typst downloads and caches `@preview/typcas:0.2.3` on first use. See [third-party notices](THIRD-PARTY.md).

```typ
#import "math-once.typ": calculation-builder

#let eq = calculation-builder(digits: 2)

#eq($ v := (100 "km") / (3 "h") $)

#eq($ x := v * 3 "h" $, unit: "km")

Total distance: #eq($x$, result-only: true).
```

![Rendered equations for v and x, followed by the sentence Total distance: 100 km](doc/images/readme-example.png)

Typing the displayed `9.26 m/s` back in would give `100.01 km`. Storing `v` keeps the unrounded value and its unit for every later equation.

## Install

From a copied `math-once.typ` file:

```typ
#import "math-once.typ": *
```

From a local Typst package installation:

```typ
#import "@local/math-once:0.54.0": *
```

`*` imports every public function. You can import only the names you need instead, for example `#import "math-once.typ": calculation-builder`.

## Documentation

Start with [`calculation-builder`](doc/calculation-builder.md) to store variables across equations, or [`calculate`](doc/calculate.md) for a single unit-aware expression.

- [Full documentation index](doc/README.md) for all guides (syntax, rounding, units, vectors and matrices, symbolic CAS, resets, and numbering)
- [Supported units](doc/supported-units.md) for the full 244-group unit catalog
- [`examples/all-functions.typ`](examples/all-functions.typ) for a compilable tour of the public API
- [`CHANGELOG.md`](CHANGELOG.md) for version changes when upgrading

## Acknowledgements and alternatives

- [Qalculate!](https://github.com/Qalculate/libqalculate) is a terminal and GUI calculator whose unit handling inspired math-once.
- [eqrun](https://github.com/snlxnet/eqrun) is a Typst calculator plugin and the original inspiration for this project.
- [typCAS](https://github.com/sihooleebd/typCAS) is the Typst package that handles symbolic algebra in math-once.

## Why is it called `math-once`?

The project started as `typst-math`, which is still the name of my local folder. Codex later used `math-once` as the heading in an early README. The name probably came from my original request to make something like [eqrun](https://github.com/snlxnet/eqrun) where I can save variables and only do each calculation once. The name stuck, partly because `github.com/kjullu/math-once` is now in my browser autocomplete and I still do not have a better one.

## License

[MIT](LICENSE)

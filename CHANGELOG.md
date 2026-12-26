# Changelog

## WebAssembly calculation engine demo (based on 0.54.0)

- **Breaking**: `math-once.typ` no longer re-exports `cas`, because `@preview/typcas:0.2.3` is now loaded only when a document runs a symbolic CAS call. A document that imported `cas` from `math-once.typ` must import it from typCAS instead: `#import "@preview/typcas:0.2.3": cas`.
- Calculations now run in a Rust engine compiled to WebAssembly (`engine/`) instead of in Typst code. The engine is embedded in `math-once.typ`, so it is still one file to copy, with no separate `.wasm` file. Edit `engine/` and run `nix-shell engine/shell.nix --run 'python3 tools/build-wasm.py'` to regenerate `math-once.typ`; do not edit `math-once.typ` by hand.
- Builder equations between two `#reset()` calls are evaluated in one WebAssembly call. All PDF outputs are byte-identical to 0.54.0. A generated document with 1000 calculations needs about 2.9x fewer CPU instructions to compile (3.1 instead of 9.1 billion), and math-once's own share drops about 4.5x. Importing math-once costs about 2.4x less.
- Reading values back with `eq()` replays each section once and shares the result between all reads, so a document that reads a value after each of 180 equations compiles faster than with 0.54.0.
- Math input is read by the engine from Typst's own `cbor.encode` of the equation instead of being walked element by element in Typst code, which roughly halves that step. Equations the engine does not handle this way, such as ones that cause an error, still go through the Typst code, so error messages are unchanged.
- The engine uses a per-call bump allocator: memory is handed out by moving a pointer and released all at once when the next call starts.
- `^` now rounds like 0.54.0. The engine used repeated multiplication for whole-number exponents, so ``calculate(`0.15^3`, digits: 5)`` showed `0.00338` instead of `0.00337`; it now uses the same branches as Typst's `calc.pow`, and rounds whole-number powers to the nearest value, so `1.45^3` with 5 digits shows `3.04863`.
- Builders that share a `key` but have different `initial-state` values each use their own values again, as in 0.54.0. The engine gave every builder the first one's values. An assignment that fails with one builder's `initial-state` stops the document when that builder is used, also when the assignment is written as math or comes later.
- A builder that stores a function with a vector or matrix body, such as `f(t) := vec(t, 2)`, can be passed on again with `scope: eq()` or `initial-state: eq()`. The engine failed with "dictionary does not contain key".
- A symbolic result such as `S := simplify(x + 2)` is calculated once, by the builder that writes it. Another builder with the same `key` and a different `initial-state` now reads that result, as in 0.54.0. The engine calculated it again with the reader's values and functions.
- An unreadable `unit:` or `size:`, such as `unit: ""`, and a stored unit whose alias has been renamed again stop the document again instead of showing the error in red. Both options are only read when the equation is calculated, so `eq("f(x) := 2*x", size: [bad])` still defines `f`.
- Using `unload` or `rename-unit` again on a unit name that holds a function with a vector or matrix body keeps the function, as in 0.54.0.
- A `±` result stored through a function, such as `y := f(3)` with `f(x) := x ± 1`, has its `variable` field again, and can be overwritten when it is stored under an unloaded unit name.
- An assignment in a string with a line break inside it, such as `"x := 2 +\n 3"`, is an error again instead of storing a value.
- A `decimal` in `scope` or `initial-state` keeps its written digits again, so `decimal("1.20")` with `digits: auto` shows `1.20` and counts two decimal places, as in 0.54.0. Reading the state with `eq()` returns every unchanged `initial-state` value exactly as it was passed in, including `display` and extra fields.
- A result that rounds to zero keeps its sign, as with Typst's `calc.round`: ``calculate(`-0.4`, digits: 0).value`` is `-0.0` again.
- A `log` operator whose text has a label, such as `$#math.op([#[log]<l>])_2 8$`, is read as `log` again.
- Very deeply nested input, such as 2000 nested parentheses or a sum of 2000 vectors, now gives "the expression is nested too deeply" instead of crashing the WebAssembly engine. 0.54.0 stopped at much smaller depths with Typst's "maximum function call depth exceeded". Math input nested between about 40 and 150 levels now works where 0.54.0 failed.
- Dividing a custom unit by itself, as in `2 "apples" / (1 "apples")`, now gives a plain number. 0.54.0 failed with "cannot join integer with dictionary".
- Known differences from 0.54.0 that do not change any test PDF: `sin`, `cos`, `ln`, `root` and non-integer powers can differ in the last bit of `.exact`, because the engine has its own math library instead of the system one; about one in a thousand whole-number powers also differs in the last bit, because the system library does not always round to the nearest value, which can change a result that ends exactly on a tie (``calculate(`497.65^2`, digits: 3)`` shows `247655.523`, where 0.54.0 showed `247655.522`); `.dimensions` holds integers where 0.54.0 sometimes held floats (`1` instead of `1.0`); `.display` of a function call has one more nested `sequence`; copying a vector or matrix from `initial-state` (`w := v`) gives components with `display: none`; every builder equation adds a labelled `metadata` element, so a document that uses `query(metadata)` without a label also finds those and should label its own metadata, as in `query(<points>)`; and a zero in the output unit (`unit: $0/s$`) gives "the result is too large to calculate" instead of Typst's "cannot divide by zero".
- Added 34 test fixtures and 18 error fixtures. Each PDF fixture was checked to be byte-identical to the 0.54.0 output.
- The engine includes everything from 0.52.1 to 0.54.0: compound SI denominators, `%` and `‰` units, typed results, `get()` lookups, unloaded vectors and matrices, and `digits: auto` counting significant figures by default.
- Added `tools/build-wasm.py`, whose `--check` option verifies that `math-once.typ` matches a fresh build. `engine/shell.nix` pins the Rust and binaryen versions so the build is byte-for-byte reproducible, and CI now runs `--check` with it, so an edit to `engine/` without a rebuild fails CI. `tools/generate-symbol-catalog.py` now also writes `engine/src/symbols_data.rs`. Added Rust unit tests and single-file tests in `tools/tests/test_single_file_wasm.py`.

## 0.54.0

- **Breaking**: `calculation-builder` now calculates equations that contain `%` or `‰`. Before, it always showed them as written. `delta = 0.1/2.9 dot 100 %` now ends in `= 3.4483 %`, `95 % "CI"` ends in `= 0.95 "CI"`, and CAS calls such as `simplify(25 % + x)` give an error. An equation that cannot be calculated, such as `R = 100 "ohm" ± 5 %` or one with an unset variable, is still shown as written unless it stores a value or asks for a unit or `result-only`. To show any other equation as written, use plain `$ ... $` or `#equation($ ... $)` instead of the builder. A `scope` or `initial-state` key can no longer be named `%` or `‰`.
- **Breaking**: A result typed after a second `=` is no longer read as an output unit. `x = 5 "kg" = 5000 "g"` used to show `x = 5 kg = 1 5000 g`; it is now shown as written, and so are `eta = 80/100 = 80 %` and equations with several typed steps. With `:=`, `unit:`, `size:`, `result-only`, or `calculate`, a typed result is an error: remove it, or keep only the unit, as in `x := 5 "kg" = "g"`. Units such as `= 1/m`, `= m^2`, and `= 10^3 "J"` work as before.
- `%` and `‰` are now real dimensionless units (0.01 and 0.001). `unit: $%$` shows a ratio as a percentage, so `abs(x - y) / y` with `unit: $%$` shows `3.4 %` without `* 100` or `text-unit("%")`. In Typst math, `"%"` works as a quoted unit too.
- In a calculation, a percentage acts as a number: `12 % * 200 "J"` gives `24 J`, `799 * (1 + 25 %)` gives `998.75`, and `sin(50 %)` equals `sin(0.5)`, in degrees. The result stays a percentage when only percentages are added or subtracted, when a percentage is divided by a number, and when a number is multiplied by a written `100 %`. Use `unit: $%$` to ask for one in other cases.
- `100 ± 5 %` is an error in `calculate`, because it can mean 5 % of 100 or 0.05. Write `100 * (1 ± 5 %)` for a relative tolerance.
- Code that multiplies by 100 and uses `unit: $#text-unit("%")$` keeps working. That label is only text, so such a value is the number 25, not 0.25, and should not be combined with `%` values.
- Added `get(D, x)`, `get(D, y)`, `get(D, z)` and `get(D, 1)` for vector components, and `get(M, 2, 1)` for matrix cells (row first). Indices start at 1. Lookups preserve units and precision. Import `get` for Typst math syntax if using selective imports.
- Fixed vectors and matrices stored under an unloaded unit name being reported as not set. After `#unload($D$)` and `D := vec(5, 2, 0)`, using `D` (for example in `D - G`) failed with "`D` is not set", because only scalar values were told apart from the bare unload marker. Scalars were not affected.
- Repeating `unload` or moving a unit alias again with `rename-unit` now preserves vectors and matrices stored under the original unit name.
- Fixed `get()` in `calculate` when `scope` contains stored vectors or matrices.
- Fixed `restore-units()` deleting ordinary variables that held copies of vectors or matrices from unloaded names.
- The substitution step shows the picked number: `k + get(D, x)` shows `= 3 + 5 = 8` instead of repeating `get(D, x)`. A `get` on an expression such as `get(r_v × F_v, z)` is still shown as written.
- A function or variable you name `get` replaces the built-in lookup, so `get(a_1, b_1) := a_1 * b_1` followed by `f(t) := get(2, t)` gives `f(5) = 10`, and a variable `get` multiplies a bracket after it, as in `get (2 + 1)`.
- `get` on a J/Nm-type result such as `get(r_v × F_v, z)` now reports the same "ambiguous unit" error as `r_v × F_v`, instead of picking `kg*m^2/s^2`. Give `unit:` to choose one.
- `get(D, x)` when `D` is still a unit name now says to use `#unload($D$)` first, instead of "get expects a vector or matrix".
- Added a regression fixture for percent and per-mille units and for typed results.
- Added the `tests/unload-structures.typ` regression fixture and `get` regression tests.

## 0.53.0

- **Breaking**: `digits: auto` now counts significant figures by default instead of decimal places. Before, `1.5 mol * 20.8 J/(mol*K) * 300 K to kJ` with `digits: auto` rounded to the fewest decimal places (0, from `300 K`) in the output unit and showed `9 kJ`; it now keeps the 2 significant figures of `1.5 mol` and shows `9.4 kJ`. The new default is `auto-digits: auto`. Leaving out `digits` still means 4 decimal places, so calculations without `digits: auto` are unchanged, and an explicit `auto-digits: "significant"` still makes `digits: auto` the default. To keep counting decimal places, add `auto-digits: "decimal"` to `calculation-builder` or `calculate`. An invalid `auto-digits` now reports "auto-digits must be auto, decimal or significant".
- Added a regression fixture for the default significant-figure counting.
- Documented `auto-digits` on the `calculate` reference page.

## 0.52.1

- Automatic SI units now put a denominator with several factors in parentheses. A molar heat capacity such as `R := 8.314 J/("mol" dot K)` used to show its SI form as `m^2 kg/s^2 K mol`, which reads as `K mol` in the numerator. It now shows `m^2 kg/(s^2 K mol)`, and conversion error messages use the same form.
- A requested `unit:` keeps a space between factors when writing them together would name a different unit. Before, `unit: "1/(m s)"` was stored as `1/(ms)`, so reusing the value read it as reciprocal milliseconds and was off by a factor of 1000, and `m^3/(kg s^2)` failed on the unknown unit `kgs`. Factors whose joined name means the same product, such as `N m` as `Nm`, are still written together, except next to a power (`kN m^2`), after a division (`/W h`), or when one of the names is a renamed unit.
- Added a regression fixture for compound SI denominators and for reusing an automatic unit as `unit:`.
||||||| e1df111

## 0.52.0

- Added `approx:` to `calculate`, `calculation-builder`, and each runner call. `false` (the default) keeps `=` in front of the result, `true` shows `≈`, and `auto` shows `≈` only when the shown result was rounded, so `10/3` with `digits: 2` shows `≈ 3.33` while `2 ⋅ 1.25` still shows `= 2.5`. Substitution steps keep `=`, symbolic results always use `=`, and vectors, matrices, and `±` results use `≈` when any shown number was rounded. When a stored value is shown on its own, such as `x_1` after `x_1 := 1/3`, the substitution step is the result and takes the sign. Values other than `true`, `false`, or `auto` fail with "approx must be true, false, or auto".
- Added a regression fixture for the result sign in `calculate` and builders.

## 0.51.0

- Preserve public result key order when copying stored vectors and matrices, including results supplied through initial-state.
- Reduce calculation overhead with state updates prepared before layout, cached hashes for stored results, a faster ASCII tokenizer, reused token streams, smaller scope lookups, fast scalar arithmetic, and native rendering of common equations. Public calculation results and equation output are preserved.
- Reduce compile time further by converting Typst math without recursive closures, reusing builder state and scope lookups, and calculating both input precision modes in one pass.
- Alternate before and after compiles in the speed test so changing machine load is less likely to skew the comparison.
- Add regression checks for quoted and repeated assignments, failed overwrites, shared initial values, hidden equations, resets, and subscripted powers.

## 0.50.0

- **Breaking**: Builder `label:` now requires a Typst label instead of accepting a string printed after the equation. Replace `label: "speed"` with `label: <speed>` for a referenceable label, or use `caption: [speed]` for visible text.
- **Breaking**: The built-in constants `pi` and `e` now stay as symbols in the substituted step, so `2 pi dot epsilon_0` shows `2π ⋅ 8.854 ⋅ 10^(-12) …` instead of `2 ⋅ 3.141592653589793 ⋅ …`. Results are unchanged. Pass `substitute-constants: true` to `calculation-builder` to show their numeric values as before. Reassigned names (after `unload("pi")`) are still substituted.
- **Breaking**: `digits: auto` no longer counts whole-number formula constants that multiply or divide, in both decimal and significant mode. Before, the `1` and `3` in `I_0 := 1/3 dot m dot L^2` with `m := 0.60 "kg"` and `L := 1.64 "m"` rounded the result to `1 kg m^2` (decimal) or `0.5 kg m^2` (significant); both now show `0.54 kg m^2`. Signs and parentheses around the constant do not matter (`x / (-2)`), and a whole number that scales a vector or matrix is exact too: `2 * v` with `v := vec(1.20, 3.456)` keeps 2 and 3 decimal places instead of rounding to whole numbers. Whole numbers with their own unit (`12 m`, `12 * m^2`, `3 / s`, `"kg" * 3`), whole numbers that are added or subtracted (`1 + 3.456`), and function arguments (`sin(30)`) still count. This changes documented behavior: `calculate(`2 * 1.25`, digits: auto)` gives `2.5` instead of `3`. If a whole number is a measured value that should limit the precision, give it a unit, pass it through `scope` (for example `calculate(`n * 1.25`, scope: (n: 2), digits: auto)`), or set `digits` explicitly.
- **Breaking**: Builder equations now reject unknown named options that were previously ignored. Fix misspelled options such as `show-units:` to `show-unit:`; pass builder settings such as `strict: true` to `calculation-builder`, rather than to each equation.
- `digits: auto` in the default decimal mode no longer counts numeric exponents as inputs. Before, the `2` in `9.82 m/s^2` counted as a number with no decimal places, so `calculate(`9.82 m/s^2`, digits: auto)` rounded to 0 places instead of 2. A stored value such as `a := 9.82 m/s^2` passed that wrong precision on, so `m := F/a` with `F := 11.5 "N"` showed `1 kg` instead of `1.2 kg`. Exponents on numbers and variables are treated as exact too, as `auto-digits: "significant"` already did: `2.5^2` now keeps one decimal place instead of none. The base of a power and variables used as exponents still count.
- Added a regression fixture for unit powers, numeric exponents, exact formula constants, and stored-variable chains with `digits: auto`.
- Passing a boolean to `unit:` in a builder or `calculate` now explains that it selects an output unit and points to `show-unit: false` for hiding the unit, instead of reporting an invalid expression. Other wrong `unit:` values name the option and the value.
- Wrong types for `show-result:`, `label:`, `gap:`, `supplement:`, `initial-state:`, `key:`, `scope:`, `block:` in `calculate`, `indent:` in `equation-outline` and `numbering:` in `number-labelled-equations` now fail with a message that names the option, shows an example, and includes the value passed.
- Non-name arguments to `unload`, `rename-unit` and the reset helpers now say that names must be strings or math, instead of reporting an invalid expression.
- Content other than raw text or math in `size:`, such as `size: [2]`, now reports a `size:` error instead of saying the expression is invalid. A wrong `scope:` in `evaluate-code` now names the option instead of failing with "cannot loop over boolean".
- `initial-state:` and `scope:` still accept an array of name/value pairs, such as `(("g", 9.82),)`, and `gap: none` still works.

## 0.49.0

- Added logarithms to calculations and builder equations, following qalc: `ln(x)` is the natural logarithm, and `log_b(x)` (also `log_b x`, or `log(x, b)` in text) uses base `b`, so `log_10(100)` is 2 and `log_4 32` is 2.5. `log(x, b)` renders with the base as a subscript. A bare `log(x)` fails as ambiguous instead of guessing base e or 10. Arguments must be positive and dimensionless, and the base must be positive, dimensionless and not 1; compatible unit ratios such as `ln(6 mm / (1 mm))` are supported.

## 0.48.0

- **Breaking**: Variable names with an accent other than `arrow`, such as `hat(x)`, or with primes and corner attachments, such as `x'`, now fail with an error. Before, `hat(x) := 2` silently stored `arrow(x)`, and `x' := 2` silently overwrote `x`. Use a plain or subscripted name instead, for example `x_1 := 2`.
- A vector or matrix written on its own, such as `vec(1, 2)`, is now read as one value. Before, its entries were multiplied together, so `vec(1, 2)` gave `2` and `vec(1, 2) / vec(1, 2)` gave `1` instead of an error.
- Substituted values are put in parentheses where the equation would otherwise read differently: `x^2` with `x := -3` now shows `(−3)^2 = 9`, `2 - x` shows `2 − (−3)`, and values with units or powers of ten are grouped before `^` and `/`, as in `(4 cm)^2` and `(1.5 ⋅ 10^12)^2`.
- Results that overflow, such as `10^400`, `1e400`, or `sin(1e400)`, now show an error instead of stopping compilation. `size:` with an infinite value fails the same way.
- `0^0` now fails with "zero to the power of zero is undefined" instead of stopping compilation.
- `round`, `floor`, and `ceil` on very large numbers, such as `round(1e30)`, return the number instead of stopping compilation.
- `digits` values that are not `auto` or a whole number, such as `digits: 2.5` or `digits: "2"`, now fail with "digits must be auto or a whole number" instead of an internal Typst type error. This applies to `calculate`, `calculation-builder`, and each builder call.
- An empty equation, such as `eq($ $)`, now fails with "expression must not be empty" instead of an internal Typst error.
- Added regression fixtures for overflowing results, standalone vectors and matrices, grouping of substituted values, and the new error messages.

## 0.47.1

- Real documents compile faster. A 21-page physics document with 135 calculations, 22 resets, and 12 unloads went from about 2.3 s to about 1.5 s, and a generated 500-calculation document from about 8.1 s to about 4.2 s. Output is unchanged.
- An assignment to an unloaded unit name, such as `m := 5 "kg"` after `unload($m$)`, no longer costs an extra layout pass. The same applies to function definitions after `unload`, chained `rename-unit` calls, and stored absolute values. The document above settles in three layout passes instead of five.
- A stored assignment shows the result that its state update already calculated, instead of calculating and rendering it a second time.
- Each builder call creates much smaller closures, and the token work that does not depend on stored values runs once instead of in every layout pass.
- Helpers that are called thousands of times no longer receive the complete stored state or whole result dictionaries. Typst hashes every argument of every function call, so this removes most of the time spent outside the calculations themselves.
- Added regression fixtures for assignments after `unload`, function definitions and renames that depend on earlier state, and stored results shown with every display option.
- Lowered the pull request compile-speed limit from 7.5 s to 5 s per document. The 500-calculation document takes about 2.5 s on the GitHub runner.

## 0.47.0

- Added regression assertions for output-unit aliases in string, raw, and math input, nested vector and matrix values, and redefined stored-function dependencies.

- Lowered the pull request compile-speed limit from 30 s to 7.5 s per document.
- Documents with many calculations compile much faster. A generated 500-calculation document went from about 57 s to about 5 s, and the time per calculation no longer grows with the length of the document. Output is unchanged.
- Regular expressions are built once instead of on every call.
- Each builder calculation now evaluates against only the variables, stored functions, and unit aliases its expression refers to, instead of copying every stored value. Symbolic calculations still use the complete state.
- Assignments that depend on earlier results settle in three layout passes instead of four, which also speeds up edits in `typst watch`.
- Added `tools/speed-test.py`, which times full compiles of generated documents of several lengths. Each document is compiled once with math-once and once as plain Typst math showing the same equations, so the output shows how much compile time math-once adds. `--baseline` times an earlier `math-once.typ` as a before column, and `--max-seconds` fails the run when a document is too slow.
- Added a `Speed test` GitHub Actions workflow that runs the speed test on pull requests against the target branch, posts the before and after table as a pull request comment, and fails when a document exceeds the time limit.
- Added regression fixtures for ignored malformed units, stored-function dependencies, renamed units inside stored vectors and matrices, long dependency chains across resets, and the order of invalid initial values.

## 0.46.0

- Magnitude bars now fit their contents, including column vectors, and sit tightly around the expression. Arrows on subscripted vector names now cover the name alone.

- `unit:` and `size:` now apply to each component or cell of a vector or matrix result. Intermediate results inside a longer expression, such as `arrow(F) bullet arrow(s) + 1 "J"`, no longer require their own unit.
- Fixed `times` with a matrix: `M times arrow(v)` and `M times 2` are ordinary multiplication again.
- Vector lengths and dot products can be raised to a power, for example `abs(arrow(a))^2`.

- Fixed vectors between points: `arrow(A B)` is now one vector named `AB` with one arrow over both letters, instead of `arrow(A)` times `B`.

- Scalar functions such as `arcsin`, `arccos`, and `sqrt` can now calculate arguments containing vector lengths and dot products.

- Added vector lengths with `abs(vector)` or absolute-value bars, including vector expressions and units.

- Fixed duplicate results when defining vectors or matrices containing negative numbers.

- Added the dot product for vectors with `bullet` (•), for example `arrow(a) bullet arrow(b)`. The result is a scalar with units, and `unit:` and `size:` apply to it. Vectors must have the same number of components.
- Added the cross product for vectors with three components with `times` (×), for example `arrow(a) times arrow(b)`. `unit:` and `size:` apply to each component. Between numbers, or a number and a vector, `times` is still ordinary multiplication.
- `times` now renders as × instead of ⋅, so equations show what was written.
- The error for `vector * vector` now points to `bullet` for the dot product and `times` for the cross product.

## 0.45.1

- Spelled-out ohm units such as `"ohm"`, `ohm`, and `kohm` now render as `Ω` and `kΩ` in inputs and results. Stored unit names are unchanged, so `result.unit` still reads `"ohm"`.

## 0.45.0

- `auto-digits: "significant"` now rounds automatically by itself. Builders and `calculate` without an explicit `digits` use `digits: auto` in significant mode and keep 4 decimal places in decimal mode.
- Added `auto-digits` to `calculate`.
- An invalid `auto-digits` on a single builder call renders a red error in non-strict builders instead of stopping compilation. An invalid builder setting reports a clear message.
- Literals anywhere inside an exponent, such as `1.234^(1+2)` or `1.234^abs(2)`, no longer limit significant figures.
- Results now always store their input significant figures, so a value stored in decimal mode keeps its precision when a later call uses significant mode.
- Written scientific notation such as `1.5e3` and `1.5e-3` renders as `1.5 · 10³` instead of failing or showing `1.5e − 3`, and stays grouped in fractions and exponents.
- Reusing a value with a quoted custom output label, such as `unit: "\"widget\""`, no longer fails in later calculations.

## 0.44.0

- Added `auto-digits: "significant"` to calculation builders and individual calls so `digits: auto` follows the fewest input significant figures across unit conversions, scientific notation, and stored substitutions. The default `auto-digits: "decimal"` preserves existing automatic decimal rounding. Fixed integer `digits` settings and exact stored values are unchanged.

## 0.43.0

- **Breaking**: Internal builder storage now uses checkpoint state. Code reading `state(key)` directly must use the supported no-argument builder call, such as `eq()`.
- Full resets start independent compilation checkpoints while preserving custom keys, focused resets, initial-state clearing, unloads, and aliases.
- Added category and name selections to `reset`, preserving all existing reset helpers, the `matrix` helper, and equation caption options.
- Fixed selective resets of renamed unit spellings after stored assignments.
- Render `deg`, `degree`, `degrees`, and `°` directly beside numbers, including results and substitutions.
- Ignore floating-point conversion noise in decimal padding. Reusing `56 cm` displays `56 cm`, while real rounding and scientific precision still follow `digits`.
- Added coverage combining full checkpoints, selective reset options, and legacy helpers.

## 0.42.0

- Added `digits: auto` to `calculate` and calculation builders. Results use the fewest decimal places among the numeric inputs actually used, including stored input precision and scientific notation. Exact values remain available for later calculations.
- Preserved scientific coefficient rounding and trailing zeros alongside automatic input precision.

## 0.41.1

- Fixed `digits` being ignored for scientific notation. It now controls decimal places in the coefficient, including result-only output and stored-value substitutions, while calculations retain their exact values.
- Scientific coefficients always show the requested decimal places, including trailing zeros for exact values. Normalized results that round up to the next power of ten.

## 0.41.0

- Fixed trigonometric functions at special angles: `sin(180 deg)` now returns
  exactly `0` instead of `1.2246467991 · 10⁻¹⁶`, and `cos(90 deg)` returns `0`
  instead of `6.12 · 10⁻¹⁷`.
- Angles within a nanodegree of a multiple of 15 degrees evaluate to the exact
  special value (0, ±1, ±0.5, ±√2/2, ±√3/2, and the corresponding tangents),
  regardless of whether the angle was written as a bare number or with a unit.
- `tan(90 deg)` and `tan(270 deg)` now report that tangent is undefined instead
  of returning an enormous floating-point value.

## PDF hash regression tests (based on 0.40.1)

- Added reproducible PDF SHA-256 baselines for test fixtures and examples, with a fixed creation timestamp and embedded fonts only.
- Changed PDF output now fails the test run with a review report and retained PDFs. Hashes are accepted separately after inspection; compilation and expected-diagnostic failures cannot be accepted.
- Added a compilation-only mode for checking other compiler versions without updating PDF baselines.

## 0.40.1

- Added the Typst-native `arcsin`, `arccos`, and `arctan` aliases so inverse
  trigonometric functions can be used in math equations without quotes.

## 0.40.0

- Added `asin`, `acos`, `atan`, and `atan2`; inverse trigonometric results use
  degrees by default and support explicit conversion to radians.
- Allowed `atan2(y, x)` to compare compatible quantities with matching units.

## 0.39.1

- Fixed unary minus precedence and arithmetic between vector and matrix literals.
- Applied strict unit checking to vector components, matrix cells, and expanded functions.
- Rounded stored compound units in their preferred scale instead of SI base units.
- Classified subtraction of Kelvin, Rankine, Celsius, and Fahrenheit absolute temperatures as temperature differences.
- Reported non-real fractional powers, negative powers of zero, and negative-index roots of zero through the normal calculation error handling.
- Corrected the reserved `D` function example and vector fixture, and added arithmetic regressions and a temporary-output test runner with expected diagnostic checks.

## 0.39.0

- Required an explicit output unit when newly derived dimensions are inherently ambiguous, with direct suggestions for frequency/activity, energy/torque, absorbed/equivalent dose, and luminous intensity/flux.
- Preserved directly named units and explicit `unit:` selections while preventing a dimensionless semantic unit such as `sr` from incorrectly preserving another operand's preferred symbol.

## 0.38.3

- Preserved trailing zeros needed to show the requested decimal precision when rounding changes a rendered result, including `result-only: true` overrides such as `0.0599` with `digits: 3` rendering as `0.060`.

## 0.38.2

- Chose `Ω` automatically for resistance results such as `V/A` instead of expanding them to SI base units.
- Used the unambiguous coherent SI symbols `C`, `V`, `F`, `S`, `Wb`, `T`, `H`, `lx`, and `kat` for automatically derived results.
- Accepted Typst math `Omega` and `Ω` as explicit output-unit spellings, rendering either as `Ω`.
- Treated Typst math spellings such as `$degree C$`, `$degree F$`, and `$mu m$` as the single output units `°C`, `°F`, and `µm` in both named output units and math `=` conversions.
- Treated quoted `"Omega"` as the physical resistance unit, so derived calculations such as `A^2 * "Omega"` reduce to watts.
- Preserved custom and mixed units when `size` uses scientific notation instead of replacing them with the dimensionless unit `1`.

## 0.38.1

- Avoided repeating an unchanged direct value in stored equations whose Typst math input uses fraction-style units, so `$G := 9.81 m/s^2$` renders once as `G = 9.81 m/s²`.

## 0.38.0

- Added `show-unit: false` to calculation-builder calls, allowing result values to be placed before a prose unit without rendering the calculated unit twice.

## 0.37.2

- Stored long calculation chains even when later assignments depend on ordinary variables, fixing result-only lookups such as `I` after `A_l -> A -> M -> I`.
- Extended the state regression through area, mass, moment of inertia, unit conversion, and a final result-only lookup.

## 0.37.1

- Stored dependent calculation chains in one layout pass, preventing later assignments and lookups from disappearing when several variables are derived in sequence.
- Added regression coverage for unloaded unit names used as variables in the chain `d -> R -> r -> A_l`.

## 0.37.0
- Rendered quoted custom units that match Typst symbol names consistently on both sides of calculated equations, so `"Omega"` now appears as `Ω` in both the input and result while known units such as `"ohm"` remain upright text.
- Distinguished absolute affine temperatures from temperature differences, so Celsius and Fahrenheit subtraction keeps the correct scale without reapplying an absolute offset.
- Preserved physical dimensions when custom units and catalog units are combined, including cancellation from `DKK/kWh` to `DKK` after multiplication by energy.
- Preserved `text-unit` markers in stored results so plain and compound symbolic output labels remain reusable.
- Applied reserved-name rules to stored functions, expanded nested stored calls to a bounded practical depth, and reported direct or indirect recursive cycles.
- Added concrete source and target units to incompatible-dimension errors, with a parentheses hint for expressions containing division.
- Added opt-in `strict` builder errors and `strict-units` lookup for `calculate` and `calculation-builder`.
- Added `hidden` stored assignments and `show-substitution` control to builder calls.
- Chose underscore names such as `Delta_T` for compound mathematical variables while leaving quoted text unambiguously available for units.
- Corrected calculation and rename examples, documented release-package contents, and copy edited the README acknowledgements and project-name history.
- Added value, failure, package, and rendered-output regression coverage for the external review findings.

## 0.36.1

- Allowed stored CAS expressions to use names that also exist in the unit catalog, so assignments such as `a := diff(x^2, x)` work without `unload`.
- Kept symbolic results visible through the builder state and reusable in later CAS operations.
- Added regression coverage for symbolic unit-name overlap and Typst value interpolation such as `#eq($ #characters/2400 $)`.

## 0.36.0

- Made `arrow(name)` usable for stored vector variables, not only vector-returning functions.
- Added stored and reusable `vec(...)` values with component-wise addition and subtraction, scalar multiplication, scalar division, and unit-aware components.
- Added matrix values through Typst's native `mat(...)` and the exported `matrix(...)` alias, with reusable storage, matching-shape addition and subtraction, scalar operations, matrix multiplication, matrix-vector multiplication, and row-vector–matrix multiplication.
- Rejected ambiguous vector-by-vector multiplication instead of silently choosing a dot, outer, or component-wise product.
- Added focused shape and whole-structure unit errors, state assertions, local-package coverage, documentation, and rendered regression coverage.

## 0.35.0

- Added `abs(expression)` to the unit-aware evaluator.
- Evaluated balanced scalar `|expression|` notation as absolute value in raw
  and Typst math input.
- Preserved physical and custom units through absolute-value calculations.
- Left infix, unbalanced, determinant-like, and otherwise non-numeric bar
  notation display-only.
- Added coverage for stored values, variables, units, multiple and nested
  absolute values, package imports, and rendered output.

## 0.34.2

- Made `floor`, `ceil`, and `round` calculate inside Typst `$...$` math, where
  Typst converts the names to floor and ceiling delimiters before math-once
  receives the expression.
- Added value assertions for math-mode rounding instead of relying on compile
  success alone.
- Replaced the literal NBSP reverse-symbol key with `"\u{a0}"` to prevent a
  duplicate-key error while keeping `space.nobreak` available.
- Updated the symbol-catalog generator so regeneration preserves the escaped
  NBSP key.

## 0.34.1

- Accepted quoted Typst text in variable subscripts, so names such as
  `$n_"maks"$` can be stored and reused.
- Normalized the state key to `n_maks`, matching existing raw and ordinary
  letter-subscript variables.
- Kept rejecting spaces, operators, and other ambiguous subscript content.
- Added direct, reuse, rendered, and local-package regression coverage.

## 0.34.0

- Added `floor(x)`, `ceil(x)`, and `round(x)` to `calculate` and
  `calculation-builder` expressions.
- Preserved dimensions, custom units, and the input's preferred unit while
  rounding, so `floor(3.7 cm)` returns and stores exactly `3 cm`.
- Used Typst's `calc.floor`, `calc.ceil`, and `calc.round` behavior for positive
  and negative values.
- Added package-import, storage, reuse, unit, negative-value, and rendered
  regression tests.

## 0.33.0

- Added Euler's number `e` and the circle constant `pi` as built-in
  `calculation-builder` variables using Typst's exact runtime constants.
- Reserved both names by default and allowed deliberate reuse after
  `unload("e", "pi")`.
- Made `restore-units` and a complete `reset` restore unloaded built-in
  constants alongside catalog units.
- Kept built-in constants out of the user-facing variable dictionary returned
  by calling a builder without an expression.

## 0.32.1

- Fixed the README's spaced-math example so an output unit containing
  `text-unit(...)` no longer appears to change the source equation's layout.
- Documented and tested that only the source expression controls automatic
  inline/block layout; content in `unit:` does not affect it.
- Made `result-only: true` inline by default, including for raw/CAS input, with
  `block: true` still available for explicitly centered result-only output.
- Documented `block: false` as the inline override for ordinary raw/CAS input,
  which cannot carry Typst's `$...$` spacing metadata.

## 0.32.0

- Added `result-only: true` to calculation-builder calls for rendering only
  the final calculated value, without repeating the variable or expression.
- Kept exact stored values, units, requested conversions, rounding, scientific
  notation, paired alternatives, and automatic inline/block layout when using
  result-only output.
- Added focused inline feedback for unset and display-only expressions that do
  not have a calculated result to print by itself.

## 0.31.0

- Made `calculation-builder` use `block: auto` by default, following Typst's
  own math layout: `$1 + 1$` stays inline, while `$ 1 + 1 $` and multiline
  math input become centered block equations.
- Kept raw and string builder input centered by default because those forms do
  not contain Typst equation-layout metadata.
- Preserved explicit `block: true` and `block: false` overrides at both builder
  and individual-call level.

## 0.30.0

- Evaluated numeric `plus.minus` (`±`) and `minus.plus` (`∓`) expressions as
  two correlated branches, displayed with the logical-or symbol `∨` between
  their results.
- Added paired-result dictionaries with `branches`, `values`, `exacts`,
  `si-values`, and `units`, including unit-aware calculations and conversions.
- Kept `:=` restricted to one scalar value; paired results can be calculated
  directly or labelled with plain `=` but cannot be stored as one variable.

## 0.29.0

- Added general pass-through support for Typst's mathematical symbols in
  builder equations, including named, Unicode, and `$...$` input forms.
- Kept ordinary arithmetic symbols evaluatable while treating relations, set
  operators, calculus marks, logic signs, geometry signs, and other
  non-scalar symbols as display-only instead of reporting parser errors.
- Added a generated catalog pinned to Typst 0.14.2's codex 0.2.0 symbol data
  and exhaustive coverage of its 312 warning-free concrete mathematical
  symbol paths. The generator verifies catalog counts and variation selectors.
- Rejected attempts to store a display-only symbol expression with `:=`, since
  it does not represent one numeric result.

## 0.28.0

- Added display support for Typst's paired `plus.minus` (`±`) and `minus.plus`
  (`∓`) signs in math, raw, and string input, with focused errors when a
  two-result expression is used as one numeric or stored value.
- Clarified why unquoted `$...$` math content cannot contain CAS operations
  and documented raw, string, and quoted-math input alternatives, including
  guidance directly beside the copyable README and symbolic-guide examples.

## 0.27.1

- Added a dedicated symbolic-calculations guide covering CAS syntax, storage,
  result reuse, roots, units, input forms, and direct typCAS API access.
- Added typCAS to the README acknowledgements.

## 0.27.0

- Added symbolic algebra to `calculation-builder` through the pinned
  MIT-licensed `@preview/typcas:0.2.3` dependency. Top-level `simplify`,
  `diff`, `integrate`, `solve`, `factor`, `limit`, and `taylor` calls can now
  be displayed and stored with the existing `:=` syntax.
- Stored reusable symbolic expression trees in the same builder state as
  numeric variables, so later CAS calls can consume earlier results. Existing
  stored dimensionless numbers are substituted into symbolic input.
- Kept CAS expressions dimensionless and separate from the unit-aware
  evaluator. Unit-bearing inputs, `unit:`, `size:`, and attempts to use a
  solution set as one scalar expression now produce focused inline errors.
- Documented typCAS attribution, its separate API, and the shape of stored
  symbolic results in `THIRD-PARTY.md` and the builder reference.

## 0.26.0

- Changed `reset` into an unambiguous complete-state operation with only the
  optional named `key:` parameter. Older selective calls must use
  `reset-variables`, `reset-functions`, `restore-units`, or
  `reset-unit-aliases` according to the state being changed.
- Removed the Danish `timer` alias for hours from the built-in unit catalog.
  The catalog now keeps English unit names; translated builder spellings can
  be introduced explicitly with `rename-unit`, such as renaming `h` to
  `timer`.

## 0.25.0

- Added `reset-variables` for clearing selected or all stored values while
  preserving functions, unloaded unit names, and unit aliases. Values supplied
  through `initial-state` are restored to their configured defaults.
- Added `reset-functions` for independently clearing stored scalar and vector
  function definitions.
- Added `restore-units` for undoing selected or all `unload` settings without
  resetting unrelated builder state.
- Added `reset-unit-aliases` for undoing selected or all `rename-unit`
  relationships without resetting unrelated values or functions.
- Kept `reset()` as the backward-compatible complete reset and documented the
  focused alternatives directly at the top of its reference page.

## 0.24.1

- Allowed `rename-unit` to use an explicitly unloaded catalog spelling as its
  destination, enabling workflows such as unloading tonne `t` and renaming
  hour `h` to `t`.

## 0.24.0

- Made simple `name = expression` builder equations calculate and display
  substituted values and their result without storing `name`.
- Kept `name := expression` as the explicit storing form and kept non-simple
  equations or equations with unknown symbolic names display-only.

## 0.23.1

- Fixed scientific `size:` rendering without an explicit `unit:`, so
  `size: $10^22$` displays `3.5439 · 10^22 N` instead of
  `3.5439 (10000000000000000000000) N`.
- Preserved compound scientific scale notation such as `size: $2 * 10^3$`
  and `size: $3 * 10^(-4)$` while continuing to evaluate the numerical scale.

## 0.23.0

- Displayed very large and very small calculation values in compact scientific
  notation, including stored-variable substitutions. Exact stored values and
  calculation precision remain unchanged.
- Kept long substituted calculation chains within ordinary page widths by
  avoiding expanded decimal forms such as `1989000000000000200000000000000`.
- Fixed the Qalculate audit generator so `t` remains the metric-tonne alias,
  `timer` remains the hour alias, and generated unit tests cover `t`.

## 0.22.0

- Added `sqrt(x)` and indexed `root(n, x)` calculations to `calculate` and
  `calculation-builder`, including native Typst radical rendering.
- Added dimension-aware roots for compatible units and red inline errors for
  invalid indices, non-real even roots, and indivisible unit dimensions.

## 0.21.0

- Changed `t` from the Danish hour abbreviation to the Qalculate-compatible
  metric tonne (`1000 kg`). `timer` remains available for hours.
- Changed common `rename-unit` configuration failures into centered red
  document messages. A failed rename leaves the builder state unchanged.

## 0.20.0

- Added `rename-unit(from, to)` for moving an active catalog unit spelling to
  a custom alias within one calculation-builder state.
- Renamed units retain their dimensions and conversion factor; the original
  spelling becomes available as a variable until reset.
- Added chained renames, collision checks, custom builder keys, and selective
  reset of a complete rename relationship.

## 0.19.0

- Added stored scalar functions to `calculation-builder`, using definitions
  such as `f(x) := x + 1` and later calls such as `f(2)`.
- Added multiple function parameters, unit-aware component calculations, arrow
  function names, and vector functions written with `vec(...)`.
- Kept ordinary `f(x) = ...` equations display-only, consistent with scalar
  variable assignment semantics.
- Added friendly inline errors for incorrect function argument counts.

## 0.18.4

- Fixed the multiplication dot between the coefficient and power of ten in
  scientific `size:` output.

## 0.18.3
- Rendered power-of-ten `size:` values as scientific notation. For example,
  `size: $10^5$` now displays `4.88 · 10^5 linjer/m` instead of
  `4.88 (100000) linjer/m`.

## 0.18.2

- Allowed an explicit `unit:` to override opaque custom units in the input.
  Their labels are ignored for that calculation, normal arithmetic continues,
  and the result is assigned the requested physical unit.

## 0.18.1

- Changed `equation-outline` entries to use equation references and Typst's
  standard outline page rendering instead of custom explicit links. This
  matches normal outline styling and also works without page numbering.

## 0.18.0

- Added opaque user-defined units for unknown quoted names such as
  `1 "micrometer"`. Normal arithmetic works with matching custom units, but
  they cannot be mixed with different custom units or converted to catalog
  units.
- Known quoted names such as `"cm"` retain their physical conversion rules.

## 0.17.1

- Added `show-result: false` to `calculation-builder` calls. A `:=`
  definition still stores its exact calculated value, but only the written
  definition is displayed.

## 0.17.0

- Added `text-unit("label")` for explicit symbolic output-unit labels. Quoted
  known names such as `"cm"` retain their physical meaning, while
  `text-unit("cm")` is literal text with no conversion factor or dimension.

## 0.16.1

- Restored visible substitution and final results for calculated `:=`
  definitions while still avoiding redundant output for direct values such as
  `v := 10 m/s`.

## 0.16.0

- Allowed `unit:` and `size:` to be used together. `unit:` chooses the output
  unit and `size:` scales it, so `unit: $m$, size: 0.01` displays centimetres.
- Familiar scaled length units use their normal SI symbols; other scaled units
  display the scale explicitly.
- Kept `size:` incompatible with inline `to` and output-`=` conversions; use
  the named `unit:` parameter when both controls are needed.
- Rejected additional scaling of affine output units such as Celsius.

## 0.15.0

- Changed `calculation-builder` to render common calculation failures as
  centered red messages instead of stopping Typst compilation.
- Added friendly feedback for incompatible dimensions and conversions,
  division by zero, invalid trigonometric arguments and unit powers, common
  `size` mistakes, output-unit conflicts, and malformed parentheses.
- Failed definitions are not stored, so later use produces the existing
  `is not set` feedback.
- Improved inverse-dimension names so errors can distinguish inverse time from
  inverse length.
- Kept direct `calculate` calls strict: they continue to panic on invalid input
  for programmatic error detection.

## 0.14.0

- Added quoted symbolic count labels in output-unit expressions. For example,
  `unit: $"linjer"/m$` displays an inverse length as lines per metre while
  retaining dimensional validation of `m`.
- Quoted names that already exist in the unit catalog, such as `"cm"`, keep
  their normal physical meaning.

## 0.13.0

- Changed calculation-builder storage to the explicit `name := expression`
  syntax. The definition is rendered with an ordinary equals sign.
- Plain `name = expression` calls are now display-only and do not update
  builder state.
- Expressions containing unset variables now render a red `is not set`
  message instead of stopping Typst compilation.
- Non-assignment expressions now visibly substitute stored values before the
  final calculated result.

## 0.12.0

- Added `unload` for temporarily allowing known unit names to be assigned and
  reused as calculation-builder variables.
- `reset(name)` restores that individual unit, while `reset()` restores every
  unloaded unit together with clearing the builder state.

## 0.11.0

- Added `reset()` for clearing all variables stored by the default
  `calculation-builder` state.
- Added selective reset through string, raw, or math names, such as
  `reset("height", "width")`, plus `key:` for custom builders.

## 0.10.0

- Expanded the static unit catalog to 244 of Qalculate 5.10's 246 named unit
  groups, including aliases, affine temperature scales, information units,
  astronomical and Planck units, CGS, Imperial/US, photometric, typographic,
  historical, and scientific units.
- Added the 2022 SI prefixes (`Q`, `R`, `r`, `q`) and binary prefixes from
  `Ki` through `Qi` for bits and bytes.
- Added a generated smoke test for every accepted qalc spelling and a local
  audit helper. `dBW` and `dBm` remain excluded because their conversion is
  logarithmic rather than linear or affine.

## 0.9.0

- Added `size` to `calculate` and calculation-builder calls. It accepts a
  positive number or wrapped expression such as `$10^(-6)$` and displays the
  result in that SI scale while preserving its exact SI value.
- Familiar length scales use their normal unit symbol, so `size: $10^(-6)$`
  displays metres as micrometres (`µm`).

## 0.8.0

- Unit names are now reserved and cannot be assigned as builder variables or
  supplied as `calculate` scope variables. This prevents a variable such as
  `m` from silently changing the metre unit into a dimensionless value.
- Builder assignments such as `m = 1` now print a red message in the document
  without storing the variable. Use another name such as `n` instead.

## 0.7.0

- Added explicit common metric length units: `dm`, `µm`/`μm`/`um`, `nm`, and
  `pm`.
- Added newton-metre units `Nm`, `Ncm`, and `Nmm`; SI prefixes also produce
  forms such as `kNm`.
- Documented and tested case-sensitive unit symbols: `nm` is nanometres, `Nm`
  is newton metres, and `mN` is millinewtons.

## 0.6.0

- Added `sin`, `cos`, and `tan`; bare numeric angles use degrees, while explicit
  degree and radian units remain supported.
- Stored variables now take precedence over colliding unit symbols, allowing
  conventional variables such as `m`; `meter` and `metre` disambiguate the unit.
- Microscopic SI length results automatically choose a readable engineering
  prefix, such as converting `2047.762752 nm` to `2.047762752 µm`.
- Typst math operators and parenthesized expressions are parsed without adding
  duplicate parentheses.

## 0.5.0

- Variable names can contain letter or number subscripts, so equations such as
  `theta_m = 15` retain the mathematical form `θ_m` and use the state key
  `theta_m`.
- Added `degree` as an input alias for `°` in raw and string expressions.
- Angle units are preserved through multiplication and division by plain
  scalars, so `theta_m * 2` remains expressed in degrees.

## 0.4.0

- Greek mathematical variable names such as `lambda`, `theta`, and `omega`
  now work in builder equations, retain their symbols, and use readable state
  keys such as `variables.lambda`.
- Implicit multiplication around expanded variables is now shown explicitly,
  for example `2 lambda = 2 ⋅ 530 m = 1060 m`.

## 0.3.1

- Direct assignments no longer repeat an identical value and unit. For
  example, `v = 10 m/s = 10 m/s` is now displayed as `v = 10 m/s`.
- Variable aliases also omit a duplicate final step, while arithmetic,
  conversions, and rounded results remain visible.

## 0.3.0

- Captioned, labelled equations now display their reference prefix before the
  caption, for example `Ligning 1: Mass-energy equivalence`.
- `equation` and `calculation-builder` now accept `supplement` overrides, so
  individual equation families can use names such as `Equation` or `Formula`.
- Added `equation-outline`, which creates a linked list of labelled, captioned
  equations with dot leaders and page numbers.

## 0.2.2

- Added the figure-like `equation(body, caption: ...)` wrapper for captions
  placed directly beside native equations in the source.
- Added per-call `caption:` and `gap:` parameters to `calculation-builder`
  runners.
- Captioned equations remain native `math.equation` elements, so postfix
  labels, selective numbering, and references keep using one equation counter.

## 0.2.1

- Labels written after `calculation-builder` output now attach directly to the
  generated equation: `#eq(...) <label>`.
- `number-labelled-equations` can add captions to labelled native and
  calculated equations through its `captions` dictionary.
- Labelled equations receive numbers; unlabelled equations remain unnumbered
  and do not advance the equation counter.

## 0.2.0

Breaking API rename:

| 0.1.x | 0.2.0 |
| --- | --- |
| `qalc` | `calculate` |
| `qalc-builder` | `calculation-builder` |
| `calculate` | `evaluate-code` |

The names now describe the functions without referring to another calculator
project. `calculate` is the unit-aware default; `evaluate-code` is the
unrestricted evaluator for trusted Typst expressions.

## 0.1.0

Initial release.

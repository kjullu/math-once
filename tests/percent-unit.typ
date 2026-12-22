#import "../math-once.typ": calculate, calculation-builder, text-unit

// `%` and `‰` are dimensionless units, so ratios convert without `* 100`.
#assert(calculate(`0.25 to %`).value == 25.0)
#assert(calculate($1/8$, unit: $%$).value == 12.5)
#assert(calculate($1/8$, unit: $"%"$).value == 12.5)
#assert(calculate(`12 %`).si-value == 0.12)
#assert(calculate($3.5 ‰$, unit: $%$).value == 0.35)
#assert(calculate(`0.25`, unit: `‰`).value == 250.0)
#assert(calculate($12 % * 200 "kg"$, unit: $"kg"$).value == 24.0)

// Next to another unit, a ratio acts as a number instead of making the result
// unit ambiguous.
#assert(calculate($12 % * 200 "J"$).unit == "J")
#assert(calculate($200 "J" * 12 %$).value == 24.0)
#assert(calculate($5 ‰ * 3 "Hz"$).unit == "Hz")

// Next to a plain number, a ratio acts as a number too.
#let shows(source, value, unit, ..options) = {
  let result = calculate(source, ..options)
  assert.eq((result.value, result.unit), (value, unit))
}
#shows($5 * 12 %$, 0.6, none)
#shows($5 * 12 %$, 60.0, "%", unit: $%$)
#shows($25 % * 799$, 199.75, none)
#shows($799 * (1 + 25 %)$, 998.75, none)
#shows($799 + 25 % * 799$, 998.75, none)
#shows($(1 + 5 %)^2$, 1.1025, none)
#shows($1 - 5 %$, 0.95, none)
#shows($5 / (50 %)$, 10.0, none)
#shows($12 % * 50 %$, 0.06, none)
// Only percentages, an average, or a written `100 %` keep the percentage.
#shows($100 % - 5 %$, 95.0, "%")
#shows($(12 % + 14 %) / 2$, 13.0, "%")
#shows($25 % / 2$, 12.5, "%")
#shows($0.1/2.9 dot 100 %$, 3.4483, "%")
#shows($100 % dot 0.1/2.9$, 3.4483, "%")
#shows($5 ‰ * 100 %$, 0.5, "%")
#shows($0.005 dot 1000 ‰$, 5.0, "‰")
#shows($5 dot 10^(-2) %$, 0.05, "%")
#shows($-5 %$, -5.0, "%")
#shows(`200 J / 50 %`, 0.04, "J")
// A relative tolerance is a factor.
#assert.eq(calculate($200 "g" * (1 ± 5 %)$).values, (210.0, 190.0))
#assert.eq(calculate($20 % ± 5 %$).values, (25.0, 15.0))

#let eq = calculation-builder(key: "percent-unit")
#eq($ tau_"op" := 3 $)
#eq($ tau_"teo" := 2.9 $)
#let relative = eq($ delta_"op" := abs(tau_"op" - tau_"teo") / tau_"teo" $, digits: 1, unit: $%$)
#relative

// A stored percentage keeps its dimensionless SI value.
#eq($ r := 12 % $)
#eq($ M := r * 200 "kg" $)

// The older text-unit form keeps working.
#eq($ delta_"af" := abs(tau_"op" - tau_"teo") / tau_"teo" * 100 $, digits: 1, unit: $#text-unit("%")$)

// CAS functions reject ratio units instead of reading `%` as a variable.
#eq($ "simplify"(25 % + x) $)
#eq($ "integrate"(z^2, %) $)

// A percentage is a plain number, so trigonometry reads it in degrees like 0.5.
#eq($ p := 0.5 $)
#eq($ q := p $, unit: $%$)
#assert(calculate($sin(50 %)$).value == calculate($sin(0.5)$).value)
#eq($ sin(q) $)
// Operand order does not change the angle convention.
#assert(calculate($sin(1 "rad" + 50 %)$).value == calculate($sin(50 % + 1 "rad")$).value)

// A typed result is shown as written, not read as an output unit.
#eq($ eta = 80/100 = 80 % $)
#eq($ eta = (5 "g")/(100 "g") = 5 % $)
#eq($ x = 5 "kg" = 5000 "g" $)
#eq($ x = 0.1/2.9 = 0.034 = 3.4 % $)
#eq($ x = 5 % dot 200 "g" = 10 "g" $)
// A unit after `=` still converts.
#eq($ x = 80/100 = % $)
#eq($ x = 5000 "g" = "kg" $)
#eq($ x = 2/(4 m) = 1/m $)
#eq($ x = 5 m^2 = "cm"^2 $)
#eq($ x = 5000 "J" = 10^3 "J" $)
// A stored value must not have a typed result.
#eq($ x := 80/100 = 80 % $)

// Percent equations that cannot be calculated are shown as written.
#eq($ R = 100 "ohm" ± 5 % $)
#eq($ x = 5 ± 1 % $)
#eq($ (x_1 - x_2)/x_2 dot 100 % $)
#eq($ x = 5,3 % $)
#eq($ 0.1/2.9 dot 100 % $)
// Asking for a result still reports the problem.
#eq($ 5 "J" + 5 % $, unit: $"J"$)
#eq($ x_1 * 5 % $, result-only: true)

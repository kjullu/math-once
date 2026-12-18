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
// A plain number keeps the percentage.
#assert(calculate($5 * 12 %$).unit == "%")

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

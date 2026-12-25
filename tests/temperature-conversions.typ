// Absolute temperature conversions between kelvin, celsius, fahrenheit and rankine.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#calculate(`0 celsius to kelvin`, digits: 2).display

#calculate(`-40 celsius to fahrenheit`, digits: 2).display

#calculate(`212 fahrenheit to celsius`, digits: 2).display

#calculate(`0 kelvin to celsius`, digits: 2).display

#calculate(`300 K to fahrenheit`, digits: 3).display

#calculate(`20 celsius + 5 K`, digits: 2).display

#calculate(`25 celsius - 10 K`, digits: 2).display

#calculate(`10 K * 2`, digits: 2).display

#let eq = calculation-builder(key: "temperature-conversions", digits: 2, block: true)
#eq($T_a := 21.5 "celsius"$)
#eq($T_k := T_a$, unit: $K$)
#eq($T_f := T_a$, unit: $"fahrenheit"$)
#eq($T_a - 0 "celsius"$, unit: $K$)
#eq($T_a + 3 K$)
#eq($T_a = "fahrenheit"$)
#assert(calc.abs(calculate(`-40 celsius to fahrenheit`).exact + 40) < 1e-9)
#assert(calc.abs(calculate(`0 celsius to kelvin`).exact - 273.15) < 1e-9)

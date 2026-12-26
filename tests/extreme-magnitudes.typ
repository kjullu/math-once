// Very large and very small magnitudes, with prefixes, in display and storage.
#import "../math-once.typ": calculate, calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#calculate(`6.02214076 * 10^23 * 2`).display

#calculate(`1.6 * 10^(-19) * 3`).display

#calculate(`3 * 10^8 m/s * 1 ns`, unit: `m`).display

#calculate(`1 Tm + 1 Gm`, unit: `km`).display

#calculate(`5 pm * 3`).display

#calculate(`1 / (6.674 * 10^(-11))`).display

#calculate(`999999999`).display

#calculate(`1000000000`).display

#calculate(`0.0001`).display

#calculate(`0.00009999`).display

#let eq = calculation-builder(key: "extreme-magnitudes", digits: 3, block: true)
#eq($M := 1.989 dot 10^30 "kg"$)
#eq($G := 6.674 dot 10^(-11) "N" "m"^2 / "kg"^2$)
#eq($r := 1.496 dot 10^11 m$)
#eq($g_s := G M / r^2$, unit: $"mm"/s^2$)
#eq($g_s dot 10^(-20)$)
#eq($M / 10^40$)
#eq($10^(-300) dot 10^(-5)$)
#eq($10^300 dot 10^5$)
#context assert(calc.abs(eq().g_s.si-value / 5.931e-3 - 1) < 0.001)

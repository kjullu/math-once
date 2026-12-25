// Inline and block layout with text around results, labels and numbering.
#import "../math-once.typ": calculation-builder, number-labelled-equations
#set page(width: 320pt, height: auto, margin: 12pt)
#show: number-labelled-equations

#let eq = calculation-builder(key: "inline-block-mixing", digits: 2)
The speed is #eq($v := 12 m/s$) and doubled it is #eq($v dot 2$).

#eq($ t_1 := 3 s $) <time>

Distance in @time context: #eq($v t_1$, result-only: true).

#eq($ d_1 := v t_1 $) <dist>

See @dist. Inline forced block:
#eq($v / 2$, block: true)
Block forced inline: #eq($ v / 4 $, block: false) end.

#eq($ v^2 / 2 $)

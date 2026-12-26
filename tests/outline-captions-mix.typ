// equation-outline with captioned builder equations, references and plain equations.
#import "../math-once.typ": calculation-builder, equation, equation-outline, number-labelled-equations
#set page(width: 320pt, height: auto, margin: 12pt)
#show: number-labelled-equations

#equation-outline()

#let eq = calculation-builder(key: "outline-captions-mix", digits: 2)
#eq($ k_1 := 4 "N"/m $, caption: [Spring constant]) <spring>
#eq($ x_1 := 3 "cm" $, caption: [Extension])
#eq($ F_1 := k_1 x_1 $) <force>
#equation($ E = m c^2 $, caption: [Mass energy]) <emc>

See @spring, @force and @emc.

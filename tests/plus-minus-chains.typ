// Paired plus/minus results with units, stored operands and chained signs.
#import "../math-once.typ": calculation-builder
#set page(width: 320pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "plus-minus-chains", digits: 2, block: true)
#eq($10 m plus.minus 25 "cm"$)
#eq($x_0 := 4$)
#eq($x_0 plus.minus 1$)
#eq($x_0 minus.plus 1$)
#eq($(x_0 plus.minus 2) dot 3$)
#eq($-x_0 plus.minus sqrt(x_0)$)
#eq($y_0 = x_0 plus.minus 0.5$)
#eq($1 plus.minus 2 plus.minus 3$)
#eq($100 "kg" plus.minus 5 %$)

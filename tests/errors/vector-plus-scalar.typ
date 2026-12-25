#import "../../math-once.typ": calculation-builder
#let eq = calculation-builder(key: "vector-plus-scalar", strict: true)
#eq($vec(1, 2) + 3$)

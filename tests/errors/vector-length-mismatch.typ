#import "../../math-once.typ": calculation-builder
#let eq = calculation-builder(key: "vector-length-mismatch", strict: true)
#eq($vec(1, 2) + vec(1, 2, 3)$)

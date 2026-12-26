#import "../../math-once.typ": calculation-builder
#let eq = calculation-builder(key: "matrix-shape-mismatch", strict: true)
#eq($mat(1, 2; 3, 4) mat(1, 2, 3)$)

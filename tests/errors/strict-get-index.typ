#import "../../math-once.typ": calculation-builder,get
#let eq = calculation-builder(key: "strict-get-index", strict: true)
#eq($get(vec(1, 2), 5)$)

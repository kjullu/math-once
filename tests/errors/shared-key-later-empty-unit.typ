#import "../../math-once.typ": *

#let first = calculation-builder(initial-state: (x: 2))
#let second = calculation-builder()
#context repr(first().keys())
#second("z := x", unit: "", hidden: true)

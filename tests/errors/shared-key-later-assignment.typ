#import "../../math-once.typ": *

#let first = calculation-builder(initial-state: (oops: "invalid"))
#let second = calculation-builder()
#context repr(first().keys())
#second(`z := 1`)

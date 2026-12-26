#import "../../math-once.typ": *

#let first = calculation-builder(initial-state: (oops: "invalid"))
#let second = calculation-builder()
#second($z := 1$)
#context repr(first().keys())

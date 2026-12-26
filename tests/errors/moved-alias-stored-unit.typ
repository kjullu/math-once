#import "../../math-once.typ": *

#let eq = calculation-builder()
#rename-unit("m", "len")
#eq(`x := 2 len`)
#rename-unit("len", "long")
#eq(`x + x`)

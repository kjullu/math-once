#import "../math-once.typ": *
#set document(date: none)

// A function with `±` stores both results, with the same fields as other values.
#let eq = calculation-builder()
#eq(`f(x) := x ± 1`)
#eq(`y := f(3)`)
#context assert.eq(eq().y.variable, "y")

// Under an unloaded unit name the value can be overwritten.
#unload("m")
#eq(`m := f(3)`)
#eq(`m := 7`)
#eq(`m + 1`)
#context assert(eq().m.unloaded)

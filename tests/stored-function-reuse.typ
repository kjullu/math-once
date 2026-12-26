#import "../math-once.typ": *
#set document(date: none)

// Functions whose body is a vector or matrix can be passed on with `eq()`.
#let eq = calculation-builder()
#eq(`f(t) := vec(t, 2)`)
#eq(`h_2(t) := mat(t, 2; 3, 4)`)
#eq(`x := 3`)

#context calculate(`x + 1`, scope: eq()).display
#context {
  let other = calculation-builder(key: "other", initial-state: eq())
  [
    #other(`f(3)`)
    #other(`h_2(x)`)
    #other(`f(x) + vec(1, 2)`)
  ]
}

// An assignment has to fit on one line, so this one keeps the old value.
#eq("x := 2 +\n 3")
#context assert.eq(eq().x.value, 3.0)

// Moving the alias of a unit name that holds a value marks the value as renamed.
#rename-unit("m", "len", key: "renamed")
#let renamed = calculation-builder(key: "renamed")
#renamed(`m := 2`)
#context assert("renamed-unit" not in renamed().m)
#rename-unit("len", "long", key: "renamed")
#context assert(renamed().m.renamed-unit)
#renamed(`m := 4`)
#context assert("renamed-unit" not in renamed().m)

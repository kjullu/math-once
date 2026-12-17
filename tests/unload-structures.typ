#import "../math-once.typ": calculation-builder, unload, rename-unit, restore-units

#let eq = calculation-builder(digits: 2)

// Vectors and matrices stored under an unloaded unit name must stay usable.
// `D` is a unit name, so it has to be unloaded before it can hold a point.
#unload($D$, $N$)
#eq($D := vec(5, 2, 0)$)
#eq($G := vec(3.5, 3.5, 0)$)
#eq($ arrow(D G) := D - G $)
#eq($D$)

#eq($N := mat(1, 2; 3, 4)$)
#eq($ X := 2 N $)

#context {
  let state = eq()
  assert(state.D.vector)
  assert(state.D.values == (5.0, 2.0, 0.0))
  assert(state.arrow_DG.values == (1.5, -1.5, 0.0))
  assert(state.N.matrix)
  assert(state.X.values == ((2.0, 4.0), (6.0, 8.0)))
}

// Releasing the same unit names again must preserve their assigned values.
#unload($D$, $N$)
#context {
  assert(eq().D.values == (5, 2, 0))
  assert(eq().N.values == ((1, 2), (3, 4)))
}

// Moving an alias again must leave the original variable intact.
#rename-unit("m", "vme")
#eq($m := D$, hidden: true)
#rename-unit("vme", "vmet")
#context assert(eq().m.values == (5, 2, 0))

// Unit state belongs to the source name, not to copies of its value.
#eq($Q := D$, hidden: true)
#eq($X := N$, hidden: true)
#eq($Y := m$, hidden: true)
#restore-units()
#context {
  let state = eq()
  assert("D" not in state and "N" not in state)
  assert(state.Q.values == (5, 2, 0))
  assert(state.X.values == ((1, 2), (3, 4)))
  assert(state.Y.values == (5, 2, 0) and "renamed-unit" not in state.Y)
}

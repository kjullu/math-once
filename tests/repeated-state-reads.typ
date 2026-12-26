#import "../math-once.typ": *
#set document(date: none)

// Read the state after every step. The order of the names has to survive values
// that are removed, restored, unloaded or stored again.
#let eq = calculation-builder(initial-state: (x: 0, w_1: decimal("1.20")))
#unload("m")
#for i in range(70) {
  eq("x := x + 1", hidden: true)
  if calc.rem(i, 14) == 0 { eq("y_" + str(i) + " := x * 2") }
  if i == 20 { reset-variables("x", "y_14") }
  if i == 33 { eq("m := 4"); unload("s"); rename-unit("N", "newt") }
  if i == 34 { eq("w_1 := 9") }
  if i == 40 { reset-variables() }
  if i == 41 { eq("s := 2"); restore-units("m") }
  if i == 50 { eq("p_1 := vec(x, 2)"); eq("h_1(t) := t + x") }
  if i == 55 { reset-functions(); reset-unit-aliases() }
  context {
    let state = eq()
    let x = state.at("x", default: 0)
    [#i: #(if type(x) == dictionary { x.value } else { x }) #state.keys().join(" ") \ ]
  }
}
#reset()
#context assert.eq(eq(), (:))
#eq("x := 5")
#context assert.eq(eq().keys(), ("x",))

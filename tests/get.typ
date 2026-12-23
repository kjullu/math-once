#import "../math-once.typ": calculation-builder, calculate, get, unload
#set page(width: 290pt, height: auto, margin: 14pt)
#let eq = calculation-builder(digits: auto)
#unload($D$)
#eq($D := vec(5, 2, 0)$)
#eq($x := 42$)
#eq($ R_1 := get(D, x) + get(D, y)^2 $)
#eq($ R_2 := get(D, 3) $)
#eq($ X := mat(1, 2; 3, 4) $)
#eq($ Y := get(X, 2, 1) $)
#eq($ arrow(v) := vec(1.25 "m", 2 "m") $)
#eq($ Q := 2 get(arrow(v), 1) $)
#context {
  let state = eq()
  assert(calculate($get(v, x)$, scope: (v: state.arrow_v), unit: "cm").exact == 125)
  assert(calculate($get(D, x) + get(X, 2, 1) + x$, scope: state).exact == 50)
  assert(state.R_1.exact == 9)
  assert(state.R_2.exact == 0)
  assert(state.Y.exact == 3)
  assert(state.Q.exact == 2.5 and state.Q.unit == "m" and state.Q.digits == 2)
}
#assert(calculate($get(vec(3, 4), y)$).exact == 4)
#assert(calculate(`get(vec(1, 2, 3, 4), 4)`).exact == 4)
#assert(calculate(`get(vec(get(vec(1, 2), y), 3), x)`).exact == 2)
#assert(calculate(`get(vec(1.25 m, 2 m), 1) to cm`).exact == 125)

// The substitution step shows the picked number.
#eq($ k := 3 $)
#eq($ k + get(D, x) $)
#eq($ get(arrow(v), 2) dot get(X, 1, 2) $)

// A function or variable the user named `get` replaces the built-in lookup.
#let user = calculation-builder(key: "user-get")
#user($ get(a_1, b_1) := a_1 * b_1 $)
#user($ f(t) := get(2, t) $)
#user($ y_1 := f(5) $)
#context assert.eq(user().y_1.exact, 10)
#assert.eq(calculate(`get (2 + 1)`, scope: (get: 4)).exact, 12)

// A stored J or Nm vector keeps its unit through get.
#let torque = calculation-builder(key: "get-torque")
#torque($ r_v := vec(1 "m", 2 "m", 0 "m") $)
#torque($ F_v := vec(3 "N", 4 "N", 5 "N") $)
#torque($ M_v := r_v × F_v $, unit: $"N" "m"$)
#torque($ get(M_v, z) $)
#torque($ get(r_v × F_v, z) $, unit: $"J"$)
#context {
  let state = torque()
  assert.eq(calculate($get(M_v, z)$, scope: state).unit, "Nm")
}

#import "../math-once.typ": calculate, calculation-builder, rename-unit, reset, text-unit, unload

#set page(width: 19cm, height: auto, margin: 1cm)

// 1. Iterative parser precedence, unary signs, affine units, and functions.
#{
  assert(calculate("-2^2").exact == -4)
  assert(calculate("(-2)^2").exact == 4)
  assert(calc.abs(calculate("2^-3^2").exact - calc.pow(2, -9)) < 1e-12)
  assert(calculate("--3").exact == 3)
  assert(calc.abs(calculate("sin(30 deg)^2").exact - 0.25) < 1e-12)
  assert(calculate("root(3, -8)").exact == -2)
  assert(calc.abs(calculate($log_4(32)$).exact - 2.5) < 1e-12)
  assert(calc.abs(calculate("log(32, 4)").exact - 2.5) < 1e-12)
  assert(calc.abs(calculate("atan2(1, 1)", unit: "deg").exact - 45) < 1e-12)
  assert(calculate("sqrt(9 m^2)").exact == 3)
  assert(calculate("sqrt(9 m^2)").unit == "m")
  assert(calc.abs(calculate("-20 celsius", unit: "K").exact - 253.15) < 1e-12)
  assert(calculate("2 kHz + 500 Hz", unit: "Hz").exact == 2500)
  assert(calculate("2 GiB", unit: "MiB").exact == 2048)
  assert(calculate("1.5 kohm", unit: "ohm").exact == 1500)
  assert(calculate("2.5 MPa", unit: "kPa").exact == 2500)
}

// 2. Fast-store calculation shapes, native rendering, and exact entry fields.
#let eq = calculation-builder(key: "perf-opt-main", digits: 2)
#eq($ k := 5 $)
#eq($ m_1 := 11.5 "kg" $)
#eq($ a_1 := 2.4 m / s^2 $)
#eq($ F_1 := m_1 * a_1 $, unit: $N$)
#eq($ s_1 := 3.5 m $)
#eq($ W_1 := F_1 * s_1 $, unit: $J$)
#eq($ t_1 := 2.5 s $)
#eq($ P_1 := W_1 / t_1 $, unit: $W$)
#eq($ d_1 := s_1 + 1.5 m $)
#eq($ d_2 := d_1 - s_1 $)
#eq($ x_1 := sqrt(3^2 + 4^2) + 2 pi + 1 $)
#eq($ E_1 := 0.5 * m_1 * (a_1 * t_1)^2 $, unit: $J$)
#eq($ R_1 := 1.5 "kohm" $)
#eq($ alpha := 3 $)
#eq($ v_"max" := alpha * 2 m / s $)
#eq($ b_1 := 4 $, unit: $#text-unit("boxes")$)

Inline power: #eq($P_1$, result-only: true) and value #eq($k$, result-only: true).

// 3. Length auto-scaling guard on inline result-only fast path.
#eq($ d_"small" := 0.005 m $, unit: $m$)
Auto-scaled read: #eq($d_"small"$, result-only: true).

#context {
  let state = eq()
  assert(state.k.exact == 5 and state.k.unit == none and state.k.source == "5")
  assert(state.m_1.exact == 11.5 and state.m_1.unit == "kg")
  assert(calc.abs(state.F_1.exact - 27.6) < 1e-12 and state.F_1.unit == "N")
  assert(calc.abs(state.W_1.exact - 96.6) < 1e-12 and state.W_1.unit == "J")
  assert(calc.abs(state.P_1.exact - 38.64) < 1e-12 and state.P_1.unit == "W")
  assert(calc.abs(state.d_1.exact - 5.0) < 1e-12 and state.d_2.exact == 1.5)
  assert(calc.abs(state.x_1.exact - (6 + 2 * calc.pi)) < 1e-12)
  assert(calc.abs(state.E_1.exact - 207.0) < 1e-12 and state.E_1.unit == "J")
  assert(state.R_1.exact == 1.5 and state.R_1.unit == "kohm")
  assert(state.v_max.exact == 6 and state.v_max.unit == "m/s")
  assert(state.d_small.exact == 0.005 and state.d_small.unit == "m")
  // Check exact public entry key ordering preserved on fast-calculate path.
  let keys = state.P_1.keys()
  assert(keys.position(k => k == "display") < keys.position(k => k == "variable"))
  assert("source" in keys and "input-digits" in keys and "input-significant-digits" in keys)
}

// 4. Precision propagation (decimal and significant modes) through fast shapes.
#let dec = calculation-builder(key: "perf-opt-dec", digits: auto, auto-digits: "decimal")
#dec($ x_a := 12.30 m $)
#dec($ t_b := 4.5 s $)
#dec($ v_c := x_a / t_b $)
#dec($ d_e := v_c * t_b $, unit: $m$)
#context {
  let s = dec()
  assert(s.x_a.input-digits == 2 and s.x_a.input-significant-digits == 4)
  assert(s.t_b.input-digits == 1 and s.t_b.input-significant-digits == 2)
  assert(s.v_c.digits == 1 and s.v_c.input-digits == 1)
  assert(s.d_e.digits == 1 and s.d_e.value == 12.3)
}

#let sig = calculation-builder(key: "perf-opt-sig", digits: auto, auto-digits: "significant")
#sig($ p_1 := 0.050 m $)
#sig($ q_1 := 2.00 s $)
#sig($ r_1 := p_1 / q_1 $)
#context {
  let s = sig()
  assert(s.p_1.input-significant-digits == 2)
  assert(s.q_1.input-significant-digits == 3)
  assert(s.r_1.significant-digits == 2)
  assert(s.r_1.value == 0.025)
}

// 5. 32-bucket state stress test: 40 variables, overwrite preserves insertion order.
#let many = calculation-builder(key: "perf-opt-buckets", digits: 2)
#{
  for i in range(1, 41) {
    many("v_" + str(i) + " := " + str(i) + " m", hidden: true)
  }
}
// Overwrite an early variable and verify it keeps its original key order.
#many($ v_3 := 300 m $, hidden: true)
// Failed write must preserve previous value and clear last-write status.
#many($ v_3 := u_0 + 1 m $)
#context {
  let all = many()
  assert(all.len() == 40)
  let keys = all.keys()
  assert(keys.at(0) == "v_1")
  assert(keys.at(2) == "v_3")
  assert(keys.at(39) == "v_40")
  assert(all.v_3.exact == 300)
}

// 6. Transition from fast scalar state to special state (function, alias, unload, vector, CAS) and reset.
#let mixed = calculation-builder(key: "perf-opt-mixed", digits: 2)
#mixed($ x := 4 m $)
#mixed($ f(u) := 2 u + 1 m $)
#mixed($ y := f(x) $)
#rename-unit($m$, $v$, key: "perf-opt-mixed")
#mixed($ z := y + 1 v $, unit: $v$)
#unload($g$, key: "perf-opt-mixed")
#mixed($ g := 9.81 v / s^2 $)
#mixed($ u_a := vec(3, 4) $)
#mixed(`q_1 := simplify(t^2 + 2 t + t^2)`)
#context {
  let s = mixed()
  assert(s.y.exact == 9 and s.y.unit == "m")
  assert(s.z.exact == 10 and s.z.unit == "v")
  assert(s.g.exact == 9.81 and s.g.unloaded == true)
  assert(s.u_a.vector == true)
  assert(s.q_1.symbolic == true)
}
#reset(key: "perf-opt-mixed")
#mixed($ w := 2 "kg" $)
#context {
  let s = mixed()
  assert(s.keys() == ("w",))
  assert(s.w.exact == 2 and s.w.unit == "kg")
}

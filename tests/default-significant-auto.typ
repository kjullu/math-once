#import "../math-once.typ": calculate, calculation-builder

#set page(width: 16cm, height: auto, margin: 1cm)

// `digits: auto` counts significant figures unless `auto-digits` says otherwise.
#let eq = calculation-builder(key: "default-significant-auto", digits: auto, strict: true)
#eq(`n := 1.5 "mol"`)
#eq(`T_Delta := abs(300 K - 600 K)`)
#eq(`c := 20.8 J/(mol * K)`)
#eq(`E := n * c * T_Delta`, unit: `kJ`)
#eq(`E_d := n * c * T_Delta`, unit: `kJ`, auto-digits: "decimal")
#context {
  let r = eq()
  assert(r.E.value == 9.4)
  assert(r.E.at("significant-digits") == 2)
  assert(r.E_d.value == 9)
}
#assert(calculate(`1.5 mol * 20.8 J/(mol*K) * 300 K to kJ`, digits: auto).value == 9.4)

// Without `digits`, the default keeps 4 decimal places.
#assert(calculate(`1 atm to Pa`).value == 101325.0)
#assert(calculate(`10 m/s + 1 km/h`).value == 10.2778)
#assert(calculate(`2 / 3`).digits == 4)
// An explicit significant mode still rounds automatically by itself.
#assert(calculate(`2.0 / 3`, auto-digits: "significant").value == 0.67)

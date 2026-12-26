#import "../math-once.typ": *
#set document(date: none)

// The builder that writes `v` decides whether `factor` is its own function.
#let source = calculation-builder(key: "source")
#source("factor(t) := 10*t")
#let plain = calculation-builder(key: "cas")
#plain("v := factor(3)")
#context {
  let shadowing = calculation-builder(key: "cas", initial-state: source())
  shadowing().v.display
  shadowing("w := factor(3)")
}
#plain("w")

// Unloading a name again keeps a function with a vector or matrix body.
#let eq = calculation-builder()
#unload("m", "s")
#eq("m(x) := vec(x, 2)")
#eq("s(x) := mat(x, 2; 3, 4)")
#unload("m", "s")
#eq("m(3)")
#eq("s(3)")
#context assert(eq().m.unloaded and eq().s.unloaded)

// `unit:` and `size:` are only read when the equation is calculated.
#eq("x = y", unit: $m'$)
#eq("f(x) := 2*x", size: [bad])
#eq("f(2)")

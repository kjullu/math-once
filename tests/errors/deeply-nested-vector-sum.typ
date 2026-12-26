#import "../../math-once.typ": calculation-builder
// Long vector sums recurse too; they must not overflow the WebAssembly stack.
#let eq = calculation-builder(strict: true)
#eq($v := vec(1, 2)$)
#eq("v" + "+v" * 2000, result-only: true)

#import "../../math-once.typ": calculate
// Very deep nesting gives a clear error instead of a WebAssembly stack overflow.
#calculate("(" * 2000 + "1" + ")" * 2000)

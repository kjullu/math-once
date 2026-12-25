// evaluate-code with digits, scopes, unit labels, raw input and block layout.
#import "../math-once.typ": evaluate-code
#set page(width: 320pt, height: auto, margin: 12pt)

#evaluate-code("2 + 3 * 4").display

#evaluate-code(`902 / 3.6`, digits: 2, unit: `m/s`).display

#let r = evaluate-code("a * b", scope: (a: 3, b: 4.5), digits: 1)
#r.display
#assert(r.exact == 13.5)

#evaluate-code(`1 / 7`, digits: 6, block: true).display

#evaluate-code(`-10 / 4`, digits: 3, unit: "kg").display

#evaluate-code(`2 * x`, scope: (x: -0.125), digits: 4, unit: `N*m`, block: true).display

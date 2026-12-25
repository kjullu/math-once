// Matrix products, sums, scaling and matrix-vector products of various sizes.
#import "../math-once.typ": calculation-builder
#set page(width: 340pt, height: auto, margin: 12pt)

#let eq = calculation-builder(key: "matrix-operations", digits: 2, block: true)
#eq($A_m := mat(1, 2, 3; 4, 5, 6)$)
#eq($B_m := mat(1, 0; 0, 1; 1, 1)$)
#eq($A_m B_m$)
#eq($B_m A_m$)
#eq($A_m + A_m$)
#eq($2.5 A_m$)
#eq($A_m - A_m$)
#eq($A_m vec(1, 1, 1)$)
#eq($mat(0, -1; 1, 0) vec(3, 4)$)
#eq($mat(0.5, 0; 0, 2) mat(2, 0; 0, 0.5)$)
#eq($mat(1, 2; 3, 4) mat(1, 2; 3, 4) mat(1, 0; 0, 1)$)
#eq($mat(1 m, 0 m; 0 m, 1 m) vec(2, 3)$)

#import "../math-once.typ": calculate

// A label on the `log` operator text does not change the calculation.
#assert.eq(calculate($#math.op([#[log]<lab>])_2 8$).value, 3)
#calculate($#math.op([#[log]<lab>])_2 8$).display

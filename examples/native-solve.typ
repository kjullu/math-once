#import "../math-once.typ": calculation-builder

#set page(paper: "a4", margin: (x: 24mm, y: 21mm))
#set text(size: 11pt)
#set par(leading: 0.65em)
#show heading.where(level: 2): it => block(above: 1.5em, below: 0.6em)[
  #text(size: 13pt, weight: "bold", fill: rgb("#196257"), it.body)
]
#let eq = calculation-builder(key: "native-demo", digits: 4, strict: true)

= Solving equations in math-once

== How does force determine acceleration?
With no measurements, the letters stand for variables.
#eq(`solve(F, m*a, a)`)

Apply 20 N to a mass of 5 kg. Find the speed after 3 seconds from rest.
#eq(`force := 20 N`, hidden: true)
#eq(`mass := 5 kg`, hidden: true)
#eq(`a := solve(force, mass*a, a)`)
#eq(`speed := a * 3 s`, unit: "km/h")

== When does the ball hit the ground?
A ball starts 15 m above the ground at 10 m/s upwards. Use $g = 10 "m"/"s"^2$.
#eq(`height(t) := 15 m + 10 m/s*t - 5 m/s^2*t^2`)
#eq(`solve(height(t), 0 m, t)`)

Restrict the answer to the first ten seconds after launch.
#eq(`t := solve(height(t), 0 m, t, 0 s, 10 s)`)

== Which roots are valid?
#eq(`solve(x^2 - 2, x)`)
#eq(`solve((x^2 - 1)/(x - 1), 0, x)`)
#eq(`solve(x^2 + 1, x)`)

== How do we undo a power or search an interval?
#eq(`solve(120 * 1.05^x, 240, x)`)
#eq(`solve(sin(x), 0.5, x, 0, 360)`)
#eq(`solve(cos(x rad), x, x, 0, 1)`)

#text(size: 9.5pt)[
  Bare angles use degrees. Write `x rad` for radians.
  Numerical searches can miss roots between samples.
]

#import "style.typ": accent, ink

#let bar(name, fraction, value, highlight) = grid(
  columns: (74pt,1fr,67pt), gutter: 8pt,
  align: (left+horizon, left+horizon, right+horizon),
  text(size: 10pt, name),
  rect(height: 9pt, width: fraction*100%,fill: if highlight {accent} else {ink}),
  text(size: 10pt, value))

== Base dataset
*Median total time across timed operations*
#bar("C SQL",0.503268,"242.55 ms",false)
#bar("Lua SQL",0.488517,"235.44 ms",false)
#bar("LP SQLite",1.000000,"481.95 ms",true)
#bar("LP LMDB",0.622838,"300.18 ms",false)
#bar("LP Tree",0.909805,"438.48 ms",false)
*Median peak resident memory*
#bar("C SQL",0.356415,"2.73 MiB",false)
#bar("Lua SQL",0.441955,"3.39 MiB",false)
#bar("LP SQLite",0.515275,"3.95 MiB",true)
#bar("LP LMDB",1.000000,"7.67 MiB",false)
#bar("LP Tree",0.407332,"3.12 MiB",false)
== Large dataset
*Median total time across timed operations*
#bar("C SQL",0.373094,"5,527.67 ms",false)
#bar("Lua SQL",0.332659,"4,928.60 ms",false)
#bar("LP SQLite",1.000000,"14,815.78 ms",true)
#bar("LP LMDB",0.567362,"8,405.91 ms",false)
#bar("LP Tree",0.890599,"13,194.92 ms",false)
*Median peak resident memory*
#bar("C SQL",0.036521,"2.91 MiB",false)
#bar("Lua SQL",0.042608,"3.39 MiB",false)
#bar("LP SQLite",0.052032,"4.14 MiB",true)
#bar("LP LMDB",1.000000,"79.58 MiB",false)
#bar("LP Tree",0.040448,"3.22 MiB",false)

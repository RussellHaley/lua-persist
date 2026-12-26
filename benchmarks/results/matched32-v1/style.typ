#let ink = rgb("#183048")
#let accent = rgb("#00695e")
#let pale = rgb("#eaf5f2")
#let template(kind, version: "0.2", body) = {
  set document(title: "LuaPersist / " + kind, author: "LuaPersist")
  set page(paper: "us-letter", margin: (x: 0.83in, y: 0.82in),
    header: text(9pt, fill: accent, weight: "bold")[LUAPERSIST  /  #version #h(1fr) #upper(kind)],
    footer: text(9pt, fill: ink)[PRETTYLIT   /   SOFTWARE RESEARCH #h(1fr) #context counter(page).display("1 / 1",both:true)])
  set text(font: "Libertinus Serif", size: 11.4pt, fill: ink)
  set par(leading: 0.62em)
  show heading: it => {
    set text(font: "Arial", fill: if it.level==1 {ink} else {accent},
      size: if it.level==1 {21pt} else {13pt})
    block(above: 1em,below: 0.6em, it.body)
  }
  show raw: set text(font: "DejaVu Sans Mono", size: 8.7pt)
  show raw.where(block:true): it => block(width:100%,inset:9pt,fill:rgb("#f1f4f8"),radius:4pt,it)
  set table(stroke: (bottom: 0.4pt + rgb("#c8d8d8")), inset: 6pt,
    fill: (_, y) => if y==0 {pale})
  show table: set text(size:10.5pt)
  body
}
#let note(body) = block(width:100%,inset:10pt,fill:pale,stroke:(left:2pt+accent),body)

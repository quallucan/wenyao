#import "@preview/mitex:0.2.8": mi, mitex
#let body-fonts = ("Noto Serif SC", "New Computer Modern Math", "JetBrains Mono")
#set text(font: body-fonts, size: font-size)
#set par(leading: 0.65em, justify: true)
#set page(paper: sheet, margin: margins,
  header: text(size: 8pt)[#source-name #h(1fr) #product],
  footer: align(center, context counter(page).display("1 / 1", both: true)))
#show heading: set text(font: ("Noto Sans SC",) + body-fonts)
#show heading: set block(sticky: true)
#show math.equation: set text(font: ("New Computer Modern Math",) + body-fonts)
#show raw: set text(font: ("JetBrains Mono",) + body-fonts, size: 0.9em)
#show raw.where(block: true): it => block(width: 100%, fill: luma(245), inset: 6pt, radius: 2pt, it)
#set table(stroke: none, inset: 4pt)

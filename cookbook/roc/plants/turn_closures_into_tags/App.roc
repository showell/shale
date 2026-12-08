## The root the plants are typed on: roc-types reads an app's modules.
app [main] { pf: platform "./Pf.roc" }

import Lower

main : Str
main = if Lower.run({ emitting: Bool.True }, 3, [Lower.ret], |k| k + 1).len() > 0 "y" else "n"

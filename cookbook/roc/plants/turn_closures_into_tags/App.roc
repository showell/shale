## The root the plants are typed on: roc-types reads an app's modules.
app [main] { pf: platform "./Pf.roc" }

import Lower
import Owned

main : Str
main = if Lower.run({ emitting: Bool.True }, 3, [Lower.ret], |k| k + 1).len() > Owned.lowered({ emitting: Bool.True }, 3, "x").len() "y" else "n"

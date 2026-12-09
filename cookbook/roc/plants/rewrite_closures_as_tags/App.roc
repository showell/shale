## The root the plants are typed on: roc-types reads an app's modules.
app [main] { pf: platform "./Pf.roc" }

import Lower
import Owned
import StepLowering
import HopLowering

main : Str
main = if Lower.run({ emitting: Bool.True }, 3, [Lower.ret], |k| k + 1).len() > Owned.lowered({ emitting: Bool.True }, 3, "x").len() + StepLowering.stepped({ emitting: Bool.True }, 1).len() + HopLowering.hopped({ emitting: Bool.True }, 1).len() "y" else "n"

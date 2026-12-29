(* map_constructor_flow.shale's plant: a guard arm over Lib.kind, a type
   whose interface declares it too: the ranking counts it under kind, and
   the count of arms no flow counts doesn't. *)

let plain = function Lib.Plain -> 1 | Lib.Fancy -> invalid_arg "fancy"

let fancy = Lib.Fancy

(* map_constructor_flow.shale's plant: a file that opens Groups and declares a
   Spilled of its own, so its bare Spilled is never Flow's, and names
   Flow's location qualified. ocaml-ast
   parses this; nothing builds it. *)

open Groups

type held = Spilled of int | Kept

let other_spill = Spilled 3

let elsewhere = Flow.Register 2

let guarded = function
  | Flow.Lost -> invalid_arg "lost here" (* want: guard_site *)
  | _ -> 0

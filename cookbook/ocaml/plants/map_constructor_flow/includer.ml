(* map_constructor_flow.shale's plant: a file that includes Groups, so its bare
   Spilled is Groups', not Flow's. ocaml-ast parses this; nothing builds
   it. *)

include Groups

let spilled_included = Spilled 6

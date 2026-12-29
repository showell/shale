(* map_constructor_flow.shale's plant: a file that only opens Groups, so its
   bare Spilled is Groups', not Flow's, while its bare Remade, which only
   Groups.Inner declares, is Flow's. ocaml-ast parses this; nothing
   builds it. *)

open Groups

let spilled_again = Spilled 4

let remade_again = Remade 5

(* map_constructor_flow.shale's plant: a file that only opens Groups, so its
   bare Spilled is Groups', not Flow's, while its bare Remade, which only
   Groups.Inner declares, is Flow's, as its type says. *)

open Groups

let spilled_again = Spilled 4

let remade_again : Flow.location = Remade 5

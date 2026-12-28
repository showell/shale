(* rename_identifier.shale's plants for the pun case: Check's count_steps
   passed as a punned label. *)

open Check

let call g = g ~count_steps (* want: refuse-pun *)

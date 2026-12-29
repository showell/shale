(* survey_symptoms.shale's plant: the guard helper across_a.ml calls, read after
   it. ocaml-ast parses this; nothing builds it. *)

let stuck_later () = invalid_arg "stuck later" (* want: guard *)

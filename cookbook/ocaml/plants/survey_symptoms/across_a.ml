(* survey_symptoms.shale's plant for a guard helper found across files: `relayed`
   calls a helper only a later file defines, so one pass in file order
   misses it. ocaml-ast parses this; nothing builds it. *)

let relayed () = Across_z.stuck_later () (* want: guard *)

let used = function
  | Some x -> x
  | None -> relayed () (* want: guard_arm *)

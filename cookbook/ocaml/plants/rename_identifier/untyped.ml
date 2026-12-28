(* rename_identifier.shale's plants for the bytype case: a bare Print with
   no declaration around it, and one qualified by a module the files don't
   hold. *)

let guess (s : Check.step) = match s with Print _ -> 1 | _ -> 0 (* want: refuse-bytype *)
let far = Lib.Check.Print 1 (* want: refuse-bytype *)

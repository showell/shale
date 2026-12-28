(* rename_identifier.shale's plants for the bytype case: a module with a
   Print of its own, matched beside Check's constructors. *)

type local = Print of string

let pick (s : Check.step) = match s with
  | Print _ -> 1 (* want: refuse-bytype *)
  | Check.Printer _ -> 2
  | _ -> 0

let own = Print "mixed"

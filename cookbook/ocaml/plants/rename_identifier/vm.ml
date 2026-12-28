(* rename_identifier.shale's plants: the module Vm, which uses Check's names
   qualified and declares a Print, a count_steps and an x1 of its own, which
   no case renames. *)

type op = Print of string | Halt (* want: refuse-twice *)
type line = Line of { x1 : int }

let ours (s : Check.step) = match s with (* want: type *)
  | Check.Print n -> string_of_int n (* want: ctor *)
  | Check.Printer _ -> "printer"
  | _ -> ""

let own = Print "vm"
let own_arms = function Print s -> s | Halt -> ""
let counted = Check.count_steps [] (* want: value *)
let shadow = let count_steps = 2 in count_steps
let xs (p : Check.point) = p.Check.x + p.y (* want: field *)
let built = { Check.x = 1; y = 2 } (* want: field *)
let own_line = Line { x1 = 1 }

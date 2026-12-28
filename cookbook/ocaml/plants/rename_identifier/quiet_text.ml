(* rename_identifier.shale's quiet plant: names that hold or resemble the
   renamed ones, none of them Check's, so no case changes a line here. *)

type step = Print of int | Printer of int
type point = { x : int }

let count_steps = 0
let again = count_steps + 1
let text = "Print count_steps step x"
(* Print count_steps step x x1 *)
let other = Other.Print 1
let printer = Printer 5
let own (s : step) = match s with Print n -> n | Printer n -> n
let px (p : point) = p.x

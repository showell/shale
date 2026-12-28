(* find_match_arms.shale's quiet plant, judged with constructor=Check.Print
   also=Draw_line: Print appears here in no match arm, so nothing is found.
   ocaml-ast parses this; nothing builds it. *)

type step = Print of int | Draw_line of int | Printer of int

let make x = Print x

let first (Print x) = x

let Print y = make 1

let elsewhere = function
  | Other.Print _ -> 1
  | Printer _ -> 2
  | _ -> 0

let text = "| Print _ -> ()"

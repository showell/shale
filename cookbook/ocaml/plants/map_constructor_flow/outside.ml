(* map_constructor_flow.shale's plant for the guard arms no type's flow
   counts, which type=all tells by their types: the wildcard arm over one,
   a type of the files' own of one constructor, names none of them, and
   the arm over a list is over a builtin. *)

type one = One of int

let positive = function One n when n > 0 -> n | _ -> invalid_arg "not positive"

let first = function x :: _ -> x | [] -> invalid_arg "empty"

(* rename_identifier.shale's plants: the module Check, whose names the
   self-test's cases rename. A line ending with a mark is where a case
   changes or refuses something. ocaml-ast parses these; nothing builds them. *)

type step = (* want: type *)
  | Print of int (* want: ctor, refuse-twice *)
  | Printer of int (* want: refuse-taken *)
  | Draw_line of { x1 : int; y1 : int } (* want: inline *)
  | Seq of step list (* want: type *)

type point = { mutable x : int; y : int } (* want: field *)

type box = { count_steps : int list -> int }

let rec count_steps = function (* want: value *)
  | [] -> 0
  | Print _ :: rest -> 1 + count_steps rest (* want: ctor, value *)
  | _ :: rest -> count_steps rest (* want: value *)

let printed = Print 1 (* want: ctor *)
let near_misses = (Printer 2, "Print count_steps", (* Print count_steps *) Printer 3)
let shadowed count_steps = count_steps + 1
let around steps = let n = 1 in n + count_steps steps (* want: value, refuse-capture *)
let steps : step list = [] (* want: type *)

let make x y = { x; y } (* want: field *)
let moved p = { p with x = p.x + 1 } (* want: field, field *)
let set_x p v = p.x <- v (* want: field *)
let left_of { x; _ } = x (* want: field *)
let y_of p = p.y

let first_x = function
  | Draw_line { x1; _ } -> x1 (* want: inline *)
  | _ -> 0

let line_at a b = Draw_line { x1 = a; y1 = b } (* want: inline *)

module Walk = struct
  let step = function
    | Print n -> n (* want: ctor *)
    | Printer _ -> 0
    | _ -> 1

  let total (s : step) = count_steps [ s ] (* want: type, value *)
end

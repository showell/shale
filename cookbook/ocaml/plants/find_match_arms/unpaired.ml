(* find_match_arms.shale's plants for also=Draw_line: each match with an arm
   naming Print and none naming Draw_line ends its first line with
   `unpaired`. ocaml-ast parses these; nothing builds them. *)

let forgets step =
  match step with (* want: unpaired *)
  | Check.Print e -> Some e (* want: arm forgets *)
  | _ -> None

let forgets_function = function (* want: unpaired *)
  | Print _ -> 1 (* want: arm forgets_function *)
  | Assign _ -> 2

let tries f =
  try f () with (* want: unpaired *)
  | Print _ -> 0 (* want: arm tries *)
  | Not_found -> 1

(* The outer match names Draw_line and not Print, which is no finding; the
   inner one names Print and not Draw_line, since an arm's body is not its
   pattern. *)
let inner_only step =
  match step with
  | Seq steps ->
      (match steps with (* want: unpaired *)
      | Print _ :: _ -> 1 (* want: arm inner_only *)
      | _ -> 0)
  | Draw_line _ -> 2
  | _ -> 3

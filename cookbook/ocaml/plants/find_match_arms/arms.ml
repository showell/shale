(* find_match_arms.shale's plants, judged with constructor=Check.Print
   also=Draw_line: each arm that names Print ends with a mark giving the
   top-level value it is in. ocaml-ast parses these; nothing builds them. *)

let qualified step =
  match step with
  | Check.Print e -> Some e (* want: arm qualified *)
  | Check.Draw_line _ -> None
  | _ -> None

let bare = function
  | Print _ -> 1 (* want: arm bare *)
  | Draw_line _ -> 2
  | _ -> 0

let either = function
  | Print _ | Draw_line _ -> true (* want: arm either *)
  | _ -> false

let spread = function
  | Assign _
  | Draw_line _
  | Print _ -> true (* want: arm spread *)
  | _ -> false

let nested steps =
  match steps with
  | Some (Check.Print e) :: _ -> Some e (* want: arm nested *)
  | (Check.Draw_line _ | Assign _) :: _ -> None
  | _ -> None

let record = function
  | Print { value; _ } -> value (* want: arm record *)
  | Draw_line { x1; _ } -> x1
  | _ -> 0

let guarded step =
  match step with
  | Print e when e = 0 -> 0 (* want: arm guarded *)
  | Print _ -> 1 (* want: arm guarded *)
  | Draw_line _ -> 2
  | _ -> 3

let aliased = function
  | (Print _ as p) -> Some p (* want: arm aliased *)
  | Draw_line _ -> None
  | _ -> None

let raised f =
  match f () with
  | exception Check.Print _ -> 0 (* want: arm raised *)
  | Draw_line _ -> 1
  | _ -> 2

let outer program =
  let rec walk = function
    | Print _ :: rest -> walk rest (* want: arm outer *)
    | Draw_line _ :: rest -> walk rest
    | _ -> ()
  in
  walk program

module Walk = struct
  let step = function
    | Print _ -> 1 (* want: arm Walk.step *)
    | Draw_line _ -> 2
    | _ -> 0
end

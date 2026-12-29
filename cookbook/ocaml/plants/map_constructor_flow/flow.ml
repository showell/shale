(* map_constructor_flow.shale's plant for type=location (in=flow.ml, since
   groups.ml declares a location too): each line that must give a finding
   ends with a mark naming them. spare, last, shares Fresh: a bare name in
   the declaring file counts for the type asked about. ocaml-ast parses this; nothing builds it. *)

type location =
  | Register of int (* want: constructor, ambiguous *)
  | Spilled of int (* want: constructor, ambiguous *)
  | Remade of int (* want: constructor, ambiguous *)
  | Lost (* want: constructor, never_built *)
  | Fresh (* want: constructor, never_matched, ambiguous *)

module type Placed = sig
  type location = Sig_only
end

module Other = struct
  type t = Register of string
end

let place n = if n < 4 then Register n else Spilled n

let remake n = Remade n

let fresh () = Fresh

let foreign = Other.Register "elsewhere"

let first = function Some (Remade s) :: _ -> s | _ -> 0

let slot = function
  | Spilled s -> s
  | Remade s when s < 0 -> invalid_arg "negative"
  | Remade s -> s
  | Register _ | Lost -> invalid_arg "not spilled" (* want: guard_site, guard_site *)

let name = function
  | Register _ -> "register"
  | Spilled _ -> failwith "never spilled here" (* want: guard_site *)
  | Remade _ -> "remade"
  | Lost -> (* want: guard_site *)
      invalid_arg "lost"
  | _ -> "other"

let spill_slot = function
  | Spilled s -> Some s
  | Register _ | Remade _ | Lost -> None
  | _ -> None

let moved a b =
  match a, b with
  | Remade _, (Register _ | Spilled _ | Remade _ | Lost | Fresh) -> invalid_arg "into remade" (* want: guard_site *)
  | _, _ -> 0

let is_fresh l = l = Fresh

let same a b = a = b

let picked = function l when same l Fresh -> 1 | _ -> 0

let is_moving l = List.mem l [ Register 0; Spilled 0 ]

let found = function Some l -> l | None -> invalid_arg "nothing found"

type wrapped = Wrapped of location (* want: constructor *)

let wrap l = Wrapped l

let unwrap (Wrapped l) = l

let placed l =
  let reloaded = function
    | Spilled s | Remade s -> s
    | Register _ -> invalid_arg "not reloaded" (* want: guard_site *)
    | _ -> 0
  in
  let kept = function
    | Register r -> r
    | Spilled _ | Remade _ -> invalid_arg "not kept" (* want: guard_site, guard_site *)
    | _ -> 0
  in
  reloaded l + kept l

type spare = Fresh | Spare

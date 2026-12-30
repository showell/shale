(* survey_symptoms.shale's plants: each line that must give a finding ends with a
   mark naming its kinds. *)

type shape = Circle of float | Square of float | Dot

let stuck () = failwith "stuck" (* want: guard *)

let twice () = stuck () (* want: guard *)

let mismatched what = invalid_arg ("mismatched: " ^ what) (* want: guard *)

let area = function
  | Circle r -> r *. r
  | Square s -> s *. s
  | Dot -> twice () (* want: guard_arm *)

let side = function
  | Square s -> s
  | Circle _ | Dot ->
      mismatched "side" (* want: guard_arm *)

let checked n = if n < 0 then invalid_arg "negative" else n (* want: guard *)

let asserted n =
  assert (n > 0); (* want: guard *)
  n

let lookup tbl k =
  match Hashtbl.find_opt tbl k with
  | Some v -> v
  | None -> raise Not_found (* want: guard_arm *)

let typed = function
  | Circle r -> r
  | Square _ | Dot -> (Stdlib.failwith "typed" : float) (* want: guard_arm *)

let guarded n = function
  | Circle r when r > n -> r
  | Circle _ when n > 0.0 -> raise (Invalid_argument "small") (* want: guard_arm *)
  | Circle r | Square r -> r
  | Dot -> 0.0

let pair a b =
  match a, b with
  | Circle r, Dot -> r
  | _, _ -> assert false (* want: guard_arm *)

let explained = function
  | Some x -> x
  | None ->
      let why = "none" in
      prerr_endline why;
      failwith why (* want: guard_arm *)

let piped = function Some x -> x | None -> invalid_arg @@ "piped" (* want: guard_arm *)

let fed () = "fed" |> failwith (* want: guard *)

let execute stack =
  let halt () = failwith "halt" in (* want: guard *)
  match stack with
  | [ x ] -> x
  | _ :: _ :: _ -> halt () (* want: guard_arm *)
  | [] -> halt () (* want: guard_arm *)

let check n = assert (n > 0) (* want: guard *)

let measured = function
  | Circle r -> check 1; r
  | Square s -> check 2; s
  | Dot -> 0.0

let round = function Circle _ -> true | Square _ | Dot -> false (* want: bool_match *)

let first l = List.hd l (* want: partial *)
let paired l = List.assq 1 l (* want: partial *)

let sums xs ys = List.map2 ( + ) xs ys (* want: partial *)

let gets l = List.map Option.get l (* want: partial *)

let cut s = String.sub s 0 4 (* want: partial *)

module Small : sig
  type t
  val make : int -> t
end = struct
  type t = { bits : int }
  let make n = if n < 0 then invalid_arg "negative" else { bits = n } (* want: boundary *)
end

module Table : sig
  type t
  val width : t -> int
end = struct
  type t = (string * int) list
  let width t = match List.assoc_opt "width" t with Some w -> w | None -> failwith "no width" (* want: guard_arm *)
end

type request = {
  size : int; (* want: bare_field *)
  label : string option; (* want: bare_field *)
  bits : int64;
  drawn : shape;
}

type step =
  | Push of int (* want: bare_field *)
  | Pair of shape * bool (* want: bare_field *)
  | Move of { from : shape; wide : bool } (* want: bare_field *)
  | Halt

module Slots = Map.Make (Int) (* want: int_key *)

let slot k m = Slots.find k m (* want: partial *)

let slot_or k m = Slots.find_opt k m

let opened l = let open List in hd l (* want: partial *)

module L = List

let aliased l = L.tl l (* want: partial *)

let numeral s = int_of_string s (* want: partial *)

let labelled l = ListLabels.hd l (* want: partial *)

let more_labelled t k = let open MoreLabels in Hashtbl.find t k (* want: partial *)

type registers = { held : (int, shape) Hashtbl.t } (* want: int_key *)

module Global = struct end

type global_read = {
  global : int; (* want: bare_field *)
  count : int; (* want: bare_field *)
}

module Bits : sig
  type t
  val of_bits : int -> t option
  val of_int : int -> t
end = struct
  type t = int
  let of_bits n = if n < 256 then Some n else None
  let of_int n = if n < 256 then n else invalid_arg "wide" (* want: guard *)
end

module Id : sig
  type 'k t
  val make : int -> 'k t
end = struct
  type 'k t = int
  let make n = if n < 0 then invalid_arg "negative id" else n (* want: boundary *)
end

module Exported : sig
  type step = Push of int
end = struct
  type step =
    | Push of int (* want: bare_field *)
end

module Outer : sig
  type t
  val make : int -> t
end = struct
  type t = int
  module Inner = struct
    let make n = if n < 0 then invalid_arg "inner" else n (* want: guard *)
  end
  let make n = n
end

let indexed : (int, string) Hashtbl.t = Hashtbl.create 8 (* want: int_key *)

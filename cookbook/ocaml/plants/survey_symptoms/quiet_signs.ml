(* survey_symptoms.shale's quiet plant: nothing here is a sign. *)

type nothing = |

let never (n : nothing) = match n with _ -> .

type trap = Overflow | Division_by_zero

exception Trap of trap

let overflow () = raise (Trap Overflow)

let classify = function 0 -> "zero" | 1 -> "one" | _ -> "many"

let held = function Some x -> x | _ -> 0

let total = function Overflow -> 1 | Division_by_zero -> 2

let head l = match l with x :: _ -> x | [] -> 0

let present = function Some _ -> true | None -> false

let refuted = function Overflow -> 1 | Division_by_zero -> 2 | _ -> .

let rescued f = try f () with Not_found -> 0 | _ -> 1

let trapped f = match f () with exception Trap _ -> 0 | n -> n

let halt n = n + 1

let after = function Some x -> x | None -> halt 0

type wide = { bits : int64; count : Int32.t; shape : trap list }

module Named = Map.Make (String)

type names = { by_name : (string, trap) Hashtbl.t }

module Ids = Set.Make (Int)

let has f = try f (); true with Not_found -> false

let missing f = try f (); false with Not_found -> true

let text = "invalid_arg \"x\" List.hd"

let found tbl k = Hashtbl.find_opt tbl k

let failing = invalid_arg

module Mine = struct
  module List = struct
    let hd _ = 0
  end

  let first l = List.hd l
end

let find x = x

let found = find 1

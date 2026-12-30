module Slots = Map.Make (Int)

type local = { slot : int }
type bound = Value of int | Var of int
type env = { locals : bound Slots.t; arrays : int Slots.t }

let local_slot l = l.slot
let array_slot l = l.slot + 1
let empty = { locals = Slots.empty; arrays = Slots.empty }
let bind env l v = { env with locals = Slots.add (local_slot l) (Value v) env.locals } (* want: write *)
let bind_array env l n = { env with arrays = Slots.add (array_slot l) n env.arrays } (* want: table, write *)

let read env l =
  match Slots.find_opt (local_slot l) env.locals with (* want: read *)
  | Some (Value v) -> v
  | Some (Var v) -> v
  | None -> invalid_arg "a local read before it is bound" (* want: guard_arm *)

let length env l = Slots.find (array_slot l) env.arrays (* want: partial *)
let bound env l = Slots.mem (local_slot l) env.locals (* want: read *)
let piped env = env.locals |> Slots.find_opt 0 (* want: read *)

let both env l =
  match (Slots.find_opt 0 env.locals, Slots.find_opt (array_slot l) env.arrays) with (* want: read, read *)
  | Some _, Some n -> n
  | None, _ | Some _, None -> failwith "unbound" (* want: guard_arm, guard_arm *)

let known env l = Slots.find_opt (local_slot l) env.locals (* want: read *)
let known_again env l = known env l (* want: read *)
let use env l = match known_again env l with Some _ -> 1 | None -> assert false (* want: read, guard_arm *)
let emptied env l = match Slots.remove (local_slot l) env.locals with m when Slots.is_empty m -> invalid_arg "emptied" | m -> m (* want: write *)
let finder k = Slots.find_opt k (* want: table, read *)
let gathered = List.fold_left (fun found l -> Slots.add l 1 found) Slots.empty [ 1; 2 ] (* want: table, write *)

module Sealed : sig
  val get : env -> local -> bound
end = struct
  let get env l = match Slots.find_opt (local_slot l) env.locals with Some b -> b | None -> failwith "unbound" (* want: read, guard_arm *)
end

let sealed_get env l = Sealed.get env l (* want: partial *)

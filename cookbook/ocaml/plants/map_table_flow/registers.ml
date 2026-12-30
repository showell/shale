type state = { reads : (int, string) Hashtbl.t; mutable next : int }

let fresh () = { reads = Hashtbl.create 8; next = 0 }
let define s index = Hashtbl.replace s.reads index "local" (* want: table, write *)
let read s index = match Hashtbl.find_opt s.reads index with Some r -> r | None -> failwith "a read before its definition" (* want: read, guard_arm *)

module H = Hashtbl

let counted () =
  let seen = Hashtbl.create 8 in
  Hashtbl.add seen "a" 1; (* want: table, write *)
  H.find seen "a" (* want: partial *)

let opened t =
  let open Hashtbl in
  find_opt t 1 (* want: table, read *)

let passed t = List.filter_map (Hashtbl.find_opt t) [ 1; 2 ] (* want: table, read *)
let must t = try Hashtbl.find t 1 with Not_found -> failwith "missing" (* want: table, partial, guard_arm *)

module Names = Hashtbl.Make (struct
  type t = string

  let equal = String.equal
  let hash = Hashtbl.hash
end)

let named = Names.create 4
let name n = Names.replace named n () (* want: module, table, write *)
let put t k = Hashtbl.replace t k "" (* want: table, write *)
let put_again t k = put t k (* want: table, write *)

let filled () =
  let mine = Hashtbl.create 4 in
  put_again mine 1; (* want: table, write *)
  Hashtbl.find_opt mine 1 (* want: read *)

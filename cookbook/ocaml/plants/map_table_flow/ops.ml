module M = Map.Make (Int)

type box = { key : int }
type k = K of int

let ops (h : (int, int) Hashtbl.t) (m : int M.t) (l : (int * int) list) (c : (k, int) Hashtbl.t) b =
  Hashtbl.add h 1 1; (* want: table, write *)
  Hashtbl.remove h b.key; (* want: write *)
  ignore (Hashtbl.mem h (fst (1, 2))); (* want: read *)
  ignore (Hashtbl.find_all h (if b.key > 0 then 1 else 2)); (* want: read *)
  ignore (M.update 1 (fun x -> x) m); (* want: table, write *)
  ignore (M.remove 2 m); (* want: write *)
  ignore (M.find_opt 3 @@ m); (* want: read *)
  ignore (List.assq 1 l); (* want: table, partial *)
  ignore (List.assq_opt 1 l); (* want: read *)
  ignore (List.mem_assoc 1 l); (* want: read *)
  ignore (List.mem_assq 1 l); (* want: read *)
  ignore (List.remove_assq 1 l); (* want: write *)
  ignore (Hashtbl.find_opt c (K 1)); (* want: table, read *)
  Hashtbl.find_opt (fst (h, 0)) 1 (* want: table, read *)

module S = M

let aliased (m : int M.t) = S.find_opt 1 m (* want: table, read *)

type held = { cells : (int, string) Hashtbl.t }

let cell { cells } k = match Hashtbl.find_opt cells k with Some c -> c | None -> failwith "no cell" (* want: table, read, guard_arm *)
let set_cell h k = Hashtbl.replace h.cells k "" (* want: write *)
let fill_cells h = Registers.put h.cells 2 (* want: write *)
let named_cell { cells = (found : (int, string) Hashtbl.t) } k = Hashtbl.mem found k (* want: read *)
let alias_name { cells = (c as d) } = Hashtbl.find_opt d 4 (* want: read *)
let shadow { cells } k = let cells = Hashtbl.create 1 in Hashtbl.replace cells k ""; cells (* want: table, write *)
let obj (m : < f : int -> int > M.t) = M.find_opt 1 m (* want: table, read *)

type 'a poly = { slots : (int, 'a) Hashtbl.t }

let poly_int (p : int poly) = Hashtbl.find_opt p.slots 1 (* want: table, read *)
let poly_str (p : string poly) = Hashtbl.find_opt p.slots 1 (* want: read *)
let poly_pat { slots } = Hashtbl.mem slots 2 (* want: read *)

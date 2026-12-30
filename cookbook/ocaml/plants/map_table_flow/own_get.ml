module Option = struct
  let get o = match o with Some x -> x | None -> ""
end

let not b = b

let soft (h : (int, string) Hashtbl.t) k = Option.get (Hashtbl.find_opt h k) (* want: table, read *)
let negated (h : (int, string) Hashtbl.t) k = if not (Hashtbl.mem h k) then failwith "own not" (* want: table, read *)

type store = { got : (int, string) Hashtbl.t; flags : (int, unit) Hashtbl.t }

let direct s k = Option.get (Hashtbl.find_opt s.got k) (* want: table, partial *)
let piped s k = Hashtbl.find_opt s.got k |> Option.get (* want: partial *)
let applied s k = Option.get @@ (Hashtbl.find_opt s.got k : string option) (* want: partial *)
let through s k = direct s k (* want: partial *)
let looked s k = Hashtbl.find_opt s.got k (* want: read *)
let looked_got s k = Option.get (looked s k) (* want: partial *)
let through_got s k = looked_got s k (* want: partial *)
let looked_typed s k = Option.get (looked s k : string option) (* want: partial *)
let refused s k = match Option.get (Hashtbl.find_opt s.got k) with "" -> failwith "empty" | v -> v (* want: partial, guard_arm *)
let kept s k = Option.value ~default:"" (Hashtbl.find_opt s.got k) (* want: read *)
let plain (o : int option) = Option.get o

let must s k = if not (Hashtbl.mem s.flags k) then failwith "no flag" (* want: table, read, guard_arm *)
let fresh s k = if Hashtbl.mem s.flags k then invalid_arg "dup" else Hashtbl.replace s.flags k () (* want: read, guard_arm, write *)
let in_else s k = if (Hashtbl.mem s.flags k : bool) then () else assert false (* want: read, guard_arm *)
let soft s k = if not (Hashtbl.mem s.flags k) then print_string "no" (* want: read *)
let known s k = Hashtbl.mem s.flags k (* want: read *)
let by_reader s k = if not (known s k) then failwith "unknown" (* want: read, guard_arm *)
let later s k =
  if not (Hashtbl.mem s.flags k) then begin (* want: read *)
    print_string "missing";
    failwith "no flag" (* want: guard_arm *)
  end

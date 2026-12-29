let width t = List.assoc "width" t (* want: table, partial *)
let height t = match List.assoc_opt "height" t with Some h -> h | None -> invalid_arg "no height" (* want: table, read, guard_arm *)
let dropped t = List.remove_assoc "depth" t (* want: table, write *)

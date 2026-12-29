let look env l = Tables.known env l (* want: read *)
let looked env l = match Lookup.find_local env l with Some _ -> 0 | None -> failwith "unbound" (* want: read, guard_arm *)
let sub_look env l = Lookup.Sub.find_local env l
let again env l = Lookup.redefined env l

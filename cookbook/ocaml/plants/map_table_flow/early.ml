let early env l = User.look env l (* want: module, table, read *)
let earlier env l = match early env l with Some _ -> 1 | None -> 0 (* want: read *)

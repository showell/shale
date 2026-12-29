let find_local env l = Tables.known env l (* want: read *)

module Sub = struct
  let find_local _ _ = None
end

let redefined env l = Tables.known env l (* want: read *)
let redefined _ _ = None

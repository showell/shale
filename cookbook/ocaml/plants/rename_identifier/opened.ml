(* rename_identifier.shale's plants: Check's names reached through open. *)

open Check

let bare = Print 1 (* want: ctor *)
let local_open = Check.(Print 2) (* want: ctor *)
let let_open = let open Check in count_steps [ Print 3 ] (* want: ctor, value *)
let counted = count_steps [] (* want: value *)
let boxed = { count_steps } (* want: value *)
let typed : step = Printer 4 (* want: type *)
let pointed p = p.x (* want: field *)

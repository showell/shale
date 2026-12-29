module Find = struct
  let find_opt _ _ = None
  let add _ _ _ = ()
end

let own () = Find.find_opt 1 2
let added = Find.add 1 2 3
let size t = Hashtbl.length t
let walked t = Hashtbl.iter (fun _ _ -> ()) t
let pairs = [ (1, "a") ]
let listed = List.mem 1 [ 1 ]
let twin t = MoreLabels.Hashtbl.find t 1

module LS = MoreLabels.Set.Make (Int)

let s_mem s = LS.mem 1 s

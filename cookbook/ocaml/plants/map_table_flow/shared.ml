let seen : (int, unit) Hashtbl.t = Hashtbl.create 1
let mark k = Hashtbl.replace seen k () (* want: write *)

module Slot : sig
  type t

  val make : int -> t
  val index : t -> int
end = struct
  type t = int

  let make n = n
  let index t = t
end

module Typed : sig
  type 'k t

  val index : 'k t -> int
end = struct
  type 'k t = int

  let index t = t
end

module Wide : sig
  type t

  val bits : t -> int64
end = struct
  type t = int64

  let bits t = t
end

let wide_bits w = Wide.bits w

module Shown = struct
  type t = { n : int } (* want: bare_field *)

  let n r = r.n
end

let shown_n r = Shown.n r

module Open = struct
  type t = int

  let index t = t
end

module Outer = struct
  module Inner : sig
    type t

    val index : t -> int
  end = struct
    type t = int

    let index t = t
  end
end

let inner_key i = Outer.Inner.index i (* want: id_index *)
let slot_key s = Slot.index s (* want: id_index *)
let keys l = List.map Slot.index l (* want: id_index *)
let open_key o = Open.index o
let typed_key (k : bool Typed.t) = Typed.index k (* want: id_index *)
let via s = slot_key s (* want: id_index *)
let made = Slot.make 1
let wider s = Int64.of_int (Slot.index s) (* want: id_index *)
let added s n = Slot.index s + n (* want: id_index *)
let with_added s = added s 1 (* want: id_index *)
let pair (n, s) = n + Slot.index s (* want: id_index *)
let use_pair p = pair p
let pair_rev ((s : Slot.t), n) = n
let use_pair_rev p = pair_rev p
let hashed (s : Slot.t) = Hashtbl.hash s
let sized _ = 1
let uses_sized (s : Slot.t) = sized s
let fun_typed (k : (int -> int) Typed.t) = Typed.index k (* want: id_index *)

module Named : sig
  type id

  val index : id -> int
  val labelled : s:id -> int
end = struct
  type id = int

  let index i = i
  let labelled ~s = s
end

let named i = Named.index i (* want: id_index *)
let label i = Named.labelled ~s:i (* want: id_index *)

module Outer2 : sig
  module Inner : sig
    type t

    val index : t -> int
  end
end = struct
  module Inner = struct
    type t = int

    let index t = t
  end
end

let inner2 i = Outer2.Inner.index i (* want: id_index *)
let offset_by n s = n + Slot.index s (* want: id_index *)
let offset s = offset_by 1 s

module Spot : sig
  type t

  val displacement : t -> int -> int
end = struct
  type t = int

  let displacement k bytes = k * bytes
end

let spot_bytes s = Spot.displacement s 8 (* want: id_index *)

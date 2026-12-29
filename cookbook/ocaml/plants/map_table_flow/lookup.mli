val find_local : Tables.env -> Tables.local -> Tables.bound option

module Sub : sig
  val find_local : 'a -> 'b -> 'c option
end

val redefined : Tables.env -> Tables.local -> Tables.bound option

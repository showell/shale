(* map_constructor_flow.shale's plant: Groups is opened only inside a module,
   so the top level's bare Spilled is Flow's, as its type says. *)

module Local = struct
  open Groups

  let one = 1
end

let spilled_here : Flow.location = Spilled 7

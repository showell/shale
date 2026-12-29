(* map_constructor_flow.shale's plant: Groups is opened only inside a module,
   so the top level's bare Spilled is Flow's. ocaml-ast parses this;
   nothing builds it. *)

module Local = struct
  open Groups

  let one = 1
end

let spilled_here = Spilled 7

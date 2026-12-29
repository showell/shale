(* map_constructor_flow.shale's plants for groups, and slot, which two
   consumers refine to {Stack Rebuilt} by refusing Reg, a classifier
   (on_stack) linking nothing. event stands for two, its
   consumers refusing each other's half, and its Quit, a group of one, is no
   group. signal (two queries, each passing the other's half as kava's
   lumped None arms do), mark (each constructor its own builder, one total
   consumer), value (one query) and figure (two partial consumers that
   refuse nothing) stand for one. Also a location of its own, so flow.ml's needs
   in=, and a Spilled of its own, which this file's and opener.ml's bare
   Spilled mean. ocaml-ast parses this; nothing builds it. *)

type event = (* want: groups *)
  | Key of char (* want: constructor *)
  | Click of int (* want: constructor *)
  | Tick (* want: constructor *)
  | Frame of int (* want: constructor *)
  | Quit (* want: constructor *)
  | Idle (* want: constructor *)

let key c = Key c

let click n = Click n

let tick () = Tick

let frame n = Frame n

let quit () = Quit

let idle () = Idle

let on_input = function
  | Key c -> Char.code c
  | Click n -> n
  | Tick | Frame _ -> invalid_arg "not input" (* want: guard_site, guard_site *)

let on_time = function
  | Tick -> 0
  | Frame n -> n
  | Key _ | Click _ -> invalid_arg "not time" (* want: guard_site, guard_site *)

let on_quit = function
  | Quit -> 0
  | Key _ | Click _ | Tick | Frame _ -> invalid_arg "not quit" (* want: guard_site, guard_site, guard_site, guard_site *)

let describe = function Key _ -> "key" | Click _ -> "click" | Tick -> "tick" | Frame _ -> "frame" | Quit -> "quit" | Idle -> "idle"

type signal =
  | Rise (* want: constructor *)
  | Fall (* want: constructor *)
  | Hold of int (* want: constructor *)
  | Release of int (* want: constructor *)

let signals n = [ Rise; Fall; Hold n; Release n ]

let edge = function
  | Rise -> Some 1
  | Fall -> Some (-1)
  | Hold _ | Release _ -> None

let held = function
  | Hold n -> Some n
  | Release n -> Some (-n)
  | Rise | Fall -> None

let signal_name = function Rise -> "rise" | Fall -> "fall" | Hold _ -> "hold" | Release _ -> "release"

type mark =
  | Top (* want: constructor *)
  | Bottom (* want: constructor *)
  | Middle (* want: constructor *)

let top () = Top

let bottom () = Bottom

let middle () = Middle

let height = function Top -> 2 | Bottom -> 0 | Middle -> 1

let any_mark = function Top | Bottom | Middle -> ()

type value =
  | Int of int (* want: constructor *)
  | Float of float (* want: constructor *)
  | Name of string (* want: constructor *)
  | Pair of value * value (* want: constructor *)

let values n = [ Int n; Float 1.0; Name "n"; Pair (Int n, Int n) ]

let constant_given = function
  | Int n -> Some (float_of_int n)
  | Float f -> Some f
  | Name _ | Pair _ -> None

let show = function Int _ -> "int" | Float _ -> "float" | Name s -> s | Pair _ -> "pair"

type figure =
  | Circle of float (* want: constructor *)
  | Square of float (* want: constructor *)
  | Triangle of float (* want: constructor *)
  | Hexagon of float (* want: constructor *)

let figures n = [ Circle n; Square n; Triangle n; Hexagon n ]

let round = function Circle r -> r | Square s -> s | _ -> 0.0

let pointed = function Triangle t -> t | Hexagon h -> h | _ -> 0.0

let size = function Circle r | Square r -> r | Triangle _ | Hexagon _ -> 0.0

type slot = (* want: refines *)
  | Reg of int (* want: constructor *)
  | Stack of int (* want: constructor *)
  | Rebuilt of int (* want: constructor *)

let slots n = [ Reg n; Stack n; Rebuilt n ]

let on_stack = function Stack _ | Rebuilt _ -> true | Reg _ -> false

let offset = function
  | Stack s | Rebuilt s -> s
  | Reg _ -> invalid_arg "in a register" (* want: guard_site *)

let nudged = function
  | Stack s -> s + 1
  | Rebuilt s -> s - 1
  | Reg _ -> invalid_arg "not on the stack" (* want: guard_site *)

let slot_name = function Reg _ -> "reg" | Stack _ -> "stack" | Rebuilt _ -> "rebuilt"

module Inner = struct
  type t = Remade of int
end

type location = Elsewhere

type spill = Spilled of int

let spilled n = Spilled n

let unspilled = function Spilled n -> n

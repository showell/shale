open Other (* want: counted open Other *)

type shape = Circle of int | Dot (* want: decl type shape *)

type size = { width : int; mutable height : int } (* want: decl type size *)

exception Empty (* want: decl exception Empty *)

let scale = 2 (* want: decl scale *)

let area s = match s with Circle r -> r * r * scale | Dot -> 0 (* want: decl area, uses scale, uses type shape *)

let circle r = Circle r (* want: decl circle, uses type shape *)

let widen (z : size) = z.height <- z.width (* want: decl widen, uses type size *)

let square w = { width = w; height = w } (* want: decl square, uses type size *)

let shadowed scale = scale + 1 (* want: decl shadowed *)

external identity : 'a -> 'a = "%identity" (* want: decl identity *)

let kept = identity scale (* want: decl kept, uses identity, uses scale *)

let rec even n = n = 0 || odd (n - 1) (* want: decl even, uses odd *)
and odd n = n <> 0 && even (n - 1) (* want: decl odd, uses even *)

let rec count n = if n = 0 then 0 else count (n - 1) (* want: decl count *)

module Walk = struct (* want: decl module Walk, uses area *)
  type shape = Leaf

  let step = function Leaf -> 1
  let leaf_only (l : shape) = l
  let total s = area s + step (leaf_only Leaf)
end

let walked = Walk.total Dot (* want: decl walked, uses module Walk, uses type shape *)

module Ints = Map.Make (Int) (* want: decl module Ints *)

let empty_ints : int Ints.t = Ints.empty (* want: decl empty_ints, uses module Ints *)

module type Sized = sig (* want: decl module type Sized *)
  val size : int
end

module Fixed : Sized = struct (* want: decl module Fixed, uses module type Sized, uses scale *)
  let size = scale
end

let first = function [] -> raise Empty | x :: _ -> x (* want: decl first, uses exception Empty *)

let borrowed = helper + Other.helper + scale (* want: decl borrowed, uses scale *)

let () = print_int (area (circle scale) + walked + Fixed.size) (* want: decl (), uses area, uses circle, uses module Fixed, uses scale, uses walked *)

module W = Walk (* want: decl module W, uses module Walk *)

let gw z = z.width (* want: decl gw, uses type size *)

let h { width; _ } = width (* want: decl h, uses type size *)

let leaf = Walk.Leaf (* want: decl leaf, uses module Walk *)

module Util = struct (* want: decl module Util *)
  type t = int

  let y = 1
end

module Big = struct (* want: decl module Big *)
  module Util = struct
    type t = int

    let y = 2
  end

  let z : Util.t = Util.y
end

module Errors = struct (* want: decl module Errors *)
  exception Bad of string
end

let fail_bad s = raise (Errors.Bad s) (* want: decl fail_bad, uses module Errors *)

type kind = Round (* want: decl type kind *)

module Walk2 = struct (* want: decl module Walk2, uses type kind *)
  let f (s : kind) = s

  type kind = Leaf

  let g (l : kind) = l
end

type tree = Node of forest (* want: decl type tree, uses type forest *)
and forest = tree list (* want: decl type forest, uses type tree *)

let p = 1 and q = 2 (* want: decl p, decl q *)

let uses_p = p (* want: decl uses_p, uses p *)

let lm () = let module Later = struct let w = 3 end in Later.w (* want: decl lm *)

module Later = struct (* want: decl module Later *)
  let w = 4
end

let scale = 3 (* want: decl scale@111 *)

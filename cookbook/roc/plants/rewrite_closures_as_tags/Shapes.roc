## A plant module Owned.roc imports: an alias in its block, which Owned can
## write (`Shapes.Wide`), and one outside it, private, which Owned can't
## (`Narrow`): a record it spells stays written out.
Shapes :: [].{

	Wide : { left : U64, right : U64 }

	wide_of : U64 -> { left : U64, right : U64 }
	wide_of = |n| { left: n, right: n + 1 }

	narrow_of : U64 -> { up : U64, down : U64 }
	narrow_of = |n| narrowed(n)
}

Narrow : { up : U64, down : U64 }

narrowed : U64 -> Narrow
narrowed = |n| { up: n, down: n }

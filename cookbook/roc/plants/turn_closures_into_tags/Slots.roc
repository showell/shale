## A plant module that Owned.roc does not import: the checker names its
## types in Owned's captures all the same, and the rewrite must write them as
## Owned can.
Slots :: [].{

	Span : { first : U64, last : U64 }

	Mark := [Marked, Unmarked]

	mark : U64 -> Slots.Mark
	mark = |n| if n > 1 { Marked } else { Unmarked }

	is_marked : Slots.Mark -> Bool
	is_marked = |given|
		match given {
			Marked => Bool.True
			Unmarked => Bool.False
		}
}

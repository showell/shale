## The rewrite's plant: its sites rewritten must give Owned.want, byte for
## byte, before `roc fmt`.
import Lower
import Shapes

Owned :: [].{

	lowered : Lower.Site, U64, Str -> List(Lower.Statement)
	lowered = |site, depth, name| {
		top = |down| depth - down
		items = |_| [Mov(top(1)), Mov(top(0))]
		named = Lower.site_items(site, items)
		placed = Lower.site_items(site, |_| [Mov(depth)])
		bare = Lower.site_items(site, |_| [Ret])
		block = Lower.site_items(site, |_| {
			count = name.count_utf8_bytes()
			[Mov(top(count))]
		})
		member = Lower.site_items(site, |_| [Mov(bumped(depth))])
		[named, placed, bare, block, member, below(site, depth), traced(site, depth)].join()
	}

	## Captures whose types the checker names in its own spelling: a record
	## an alias in scope spells (`bounds`), an alias of a module not imported
	## (`span`, written out; `mark`, nominal, so the site is left), and a
	## record holding statements (`made`, code, which moves).
	traced : Lower.Site, U64 -> List(Lower.Statement)
	traced = |site, depth| {
		bounds = Lower.bounds_of(depth)
		span = Lower.span_of(depth)
		mark = Lower.mark_of(depth)
		made = Lower.lowered_of(depth)
		bounded = Lower.site_items(site, |_| [Mov(bounds.low), Mov(span.first)])
		held = Lower.site_items(site, |_| made.statements)
		marked = Lower.site_items(site, |_| if Lower.is_marked(mark) { [Ret] } else { [] })
		wide = Shapes.wide_of(depth)
		narrow = Shapes.narrow_of(depth)
		shaped = Lower.site_items(site, |_| [Mov(wide.left), Mov(narrow.up)])
		[bounded, held, marked, shaped].join()
	}

	bumped : U64 -> U64
	bumped = |n| n + 1
}

## A function below the block, its site's body calling another one bare:
## its plan goes into the block all the same, beside the block's own.
below : Lower.Site, U64 -> List(Lower.Statement)
below = |site, depth| Lower.site_items(site, |_| [Mov(doubled(depth))])

doubled : U64 -> U64
doubled = |n| n * 2

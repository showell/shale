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
		[named, placed, bare, block, member, below(site, depth), traced(site, depth), paired(site, depth), clashing(site, depth), helped(site, depth), spread_out(site, depth), matched(site, depth), ticketed(site, depth), halves(site, depth)].join()
	}

	## A site inside a helper that another site moves stays a closure (the
	## helper's text moves whole); `Lower.run`'s `arithmetic`, moved by
	## none, is the near miss.
	helped : Lower.Site, U64 -> List(Lower.Statement)
	helped = |site, depth| {
		wrapped = |extra| Lower.site_items(site, |_| [Mov(extra)])
		code = wrapped(depth)
		later = Lower.site_items(site, |_| code)
		[later, wrapped(1)].join()
	}

	## A payload field that a moving helper binds again (`width`) would be
	## shadowed in the arm: hard, beside `helped`'s, which moves.
	spread_out : Lower.Site, U64 -> List(Lower.Statement)
	spread_out = |site, depth| {
		spread = |width| [Mov(width)]
		if depth > 1 {
			width = depth + 2
			Lower.site_items(site, |_| spread(width))
		} else {
			[]
		}
	}

	## A capture of the module's own private alias (`Ticket`, out of the
	## block), written bare: `Owned.Ticket` names only the block's.
	ticketed : Lower.Site, U64 -> List(Lower.Statement)
	ticketed = |site, depth| {
		ticket = ticket_of(depth)
		Lower.site_items(site, |_| [Mov(ticket.seat)])
	}

	## A record destructuring holding code, one field used after the closure
	## (`back`): it stays as `{ front: _, back }`, and moves as
	## `{ front, back: _ }`.
	halves : Lower.Site, U64 -> List(Lower.Statement)
	halves = |site, depth| {
		{ front, back } = { front: [Mov(depth)], back: depth + 1 }
		Lower.site_items(site, |_| front).concat([Mov(back)])
	}

	## A body that is a `match`, which the tree gives no span.
	matched : Lower.Site, U64 -> List(Lower.Statement)
	matched = |site, depth|
		Lower.site_items(site, |_| match depth {
			0 => [Ret]
			_ => [Mov(depth)]
		})

	## Destructuring definitions holding code: one whose other name is used
	## after the closure stays (`size`), and one the closure alone uses moves
	## whole.
	paired : Lower.Site, U64 -> List(Lower.Statement)
	paired = |site, depth| {
		(head, size) = ([Mov(depth)], depth + 1)
		(lead, rest) = ([Ret], [Mov(depth)])
		kept = Lower.site_items(site, |_| head).concat([Mov(size)])
		whole = Lower.site_items(site, |_| lead.concat(rest))
		[kept, whole].join()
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

## A function below the block whose local shares its name with a block
## member (`bumped`): moved into the block it would shadow it, so the site
## is left, beside `below`'s, which moves.
clashing : Lower.Site, U64 -> List(Lower.Statement)
clashing = |site, depth| {
	bumped = [Mov(depth)]
	Lower.site_items(site, |_| bumped)
}

## The module's private alias, out of its block.
Ticket : { seat : U64, row : U64 }

ticket_of : U64 -> Ticket
ticket_of = |n| { seat: n, row: n + 1 }

doubled : U64 -> U64
doubled = |n| n * 2

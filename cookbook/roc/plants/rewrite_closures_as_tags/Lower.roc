## The plants of rewrite_closures_as_tags: each call of `site_items` ends
## with the class it must get, `# easy`, `# medium`, `# helper` or `# hard`, and a
## reason after a colon that the row's reasons must hold. The near misses
## sit beside each refused case.
module [Statement, Site, Bounds, Lowered, site_items, run, ret, bounds_of, span_of, lowered_of, mark_of, is_marked, State, decided, tried]

import Slots

Statement : [Mov(U64), Ret]

Site : { emitting : Bool }

State : { depth : U64, mode : [Fast, Slow] }

ret : Statement
ret = Ret

Bounds : { low : U64, high : U64 }

Lowered : { statements : List(Statement), depth : U64 }

bounds_of : U64 -> { low : U64, high : U64 }
bounds_of = |n| { low: n, high: n + 1 }

span_of : U64 -> Slots.Span
span_of = |n| { first: n, last: n }

lowered_of : U64 -> Lowered
lowered_of = |n| { statements: [Mov(n)], depth: n }

mark_of : U64 -> Slots.Mark
mark_of = |n| Slots.mark(n)

is_marked : Slots.Mark -> Bool
is_marked = |mark| Slots.is_marked(mark)

site_items : Site, ({} -> List(Statement)) -> List(Statement)
site_items = |site, items|
	if site.emitting {
		items({})
	} else {
		[]
	}

header : List(Statement)
header = [Ret]

helper : U64 -> U64
helper = |n| n + 1

run : Site, U64, List(Statement), (U64 -> U64) -> List(Statement)
run = |site, n, extra, pass| {
	m = n + 1
	loaded = [Mov(n), Mov(m)]
	twice = |k| k * 2
	made = |_| [Mov(m)]
	wrap = |own| own.concat([Ret])
	bumped = |k| pass(k)
	easy_place = site_items(site, |_| [Mov(n), Mov(m)]) # easy
	easy_named = site_items(site, made) # easy
	module_code = site_items(site, |_| header.concat([Mov(n)])) # easy
	module_function = site_items(site, |_| [Mov(helper(n))]) # easy
	inner_bound = site_items(site, |_| { # easy
		own = [Mov(n)]
		own.concat([Ret])
	})
	medium = site_items(site, |_| loaded.concat([Ret])) # medium
	from_parameter = site_items(site, |_| extra) # hard: `extra` holds code
	helper_function = site_items(site, |_| [Mov(twice(n))]) # helper
	from_function_parameter = site_items(site, |_| [Mov(pass(n))]) # hard: `pass` is a function, and a parameter,
	helper_of_parameter = site_items(site, |_| [Mov(bumped(n))]) # hard: `bumped`'s definition captures `pass`
	arithmetic = |op| site_items(site, |_| [Mov(op)]) # easy
	outside_helper = |k| site_items(site, made).concat([Mov(k)]) # easy
	[easy_place, easy_named, module_code, module_function, inner_bound, medium, from_parameter, helper_function, from_function_parameter, helper_of_parameter, arithmetic(m), outside_helper(n), wrap(loaded)].join()
}

refusal : U64 -> List(Statement)
refusal = |n| [Mov(n), Ret]

checked : U64 -> Try(List(Statement), [Missing])
checked = |n| if n > 0 { Ok([Mov(n)]) } else { Err(Missing) }

## Bodies that decide: each hard site sits beside a near miss that moves.
decided : Site, State, U64 -> List(Statement)
decided = |site, state, n| {
	returned = site_items(site, |_| { # hard: `return`
		if n > 3 {
			return [Ret]
		}
		[Mov(n)]
	})
	inner_return = site_items(site, |_| { # easy
		first = |k| {
			if k > 3 {
				return 0
			}
			k
		}
		[Mov(first(n))]
	})
	refused = site_items(site, |_| if n > 9 { refusal(n) } else { [Mov(n)] }) # hard: refuses
	state_matched = site_items(site, |_| match state.mode { # hard: matches while it captures the state
		Fast => [Ret]
		Slow => [Mov(state.depth)]
	})
	state_read = site_items(site, |_| [Mov(state.depth)]) # easy
	data_matched = site_items(site, |_| match n { # easy
		0 => [Ret]
		_ => [Mov(n)]
	})
	[returned, inner_return, refused, state_matched, state_read, data_matched].join()
}

## A code definition made with `?` would move with its closure: hard, beside
## one made plainly, which moves.
tried : Site, U64 -> Try(List(Statement), [Missing])
tried = |site, n| {
	loaded = checked(n)?
	plain = [Mov(n)]
	asked = site_items(site, |_| loaded) # hard: `?`
	moved = site_items(site, |_| plain) # medium
	Ok(asked.concat(moved))
}

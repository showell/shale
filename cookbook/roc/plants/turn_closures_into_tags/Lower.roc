## The plants of turn_closures_into_tags: each call of `site_items` ends
## with the class it must get, `# easy`, `# medium` or `# hard`, and a
## reason after a colon that the row's reasons must hold. The near misses
## sit beside each refused case.
module [Statement, Site, site_items, run, ret]

Statement : [Mov(U64), Ret]

Site : { emitting : Bool }

ret : Statement
ret = Ret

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

run : Site, U64, List(Statement) -> List(Statement)
run = |site, n, extra| {
	m = n + 1
	loaded = [Mov(n), Mov(m)]
	twice = |k| k * 2
	made = |_| [Mov(m)]
	wrap = |own| own.concat([Ret])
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
	hard_function = site_items(site, |_| [Mov(twice(n))]) # hard: `twice` is a function
	arithmetic = |op| site_items(site, |_| [Mov(op)]) # hard: inside closure `arithmetic`
	outside_helper = |k| site_items(site, made).concat([Mov(k)]) # easy
	[easy_place, easy_named, module_code, module_function, inner_bound, medium, from_parameter, hard_function, arithmetic(m), outside_helper(n), wrap(loaded)].join()
}

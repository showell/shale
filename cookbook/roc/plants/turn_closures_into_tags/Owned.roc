## The rewrite's plant: its sites rewritten must give Owned.want, byte for
## byte, before `roc fmt`.
import Lower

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
		[named, placed, bare, block].join()
	}
}

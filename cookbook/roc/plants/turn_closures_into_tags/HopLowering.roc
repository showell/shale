## A rewrite plant whose module binds `hop_items` itself: its emitter is
## hop_plan_items (StepLowering.roc, the near miss, gets step_items).
import Lower

HopLowering :: [].{

	hopped : Lower.Site, U64 -> List(Lower.Statement)
	hopped = |site, depth| Lower.site_items(site, |_| [Mov(depth)]).concat(hop_items(depth))

	hop_items : U64 -> List(Lower.Statement)
	hop_items = |depth| [Mov(depth + 1)]
}

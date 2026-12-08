## A rewrite plant whose module's name ends in `Lowering`: its plan is
## StepPlan, run by step_items (Owned.roc, the near miss, gives OwnedPlan and
## owned_items).
import Lower

StepLowering :: [].{

	stepped : Lower.Site, U64 -> List(Lower.Statement)
	stepped = |site, depth| Lower.site_items(site, |_| [Mov(depth)])
}

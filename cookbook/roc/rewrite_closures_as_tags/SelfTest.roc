## The recipe's self-test: the plants in
## cookbook/roc/plants/rewrite_closures_as_tags/, typed through their app.
## Each call of `site_items` in Lower.roc ends with `# easy`, `# medium`,
## `# helper` or `# hard`, and maybe `: <text>` that the row's reasons must hold; each
## marked line must give one row of that class, and no unmarked line a row.
import pf.Shale
import Inventory
import Rewrite
import lib.Tree

SelfTest := [].{

	## The plants judged: every fault said, then a stop, or the PASS line.
	## The rewrite's plant, Owned.roc, rewritten in memory, must be
	## Owned.want.
	run! : ({ paths : List(Str), function : Str, root : Str, types_from : Str } => List(Inventory.Row)), (List(Inventory.Row) => List({ path : Str, text : Str, left : List(Str) })) => {}
	run! = |inventory!, rewrite!| {
		plants = plants!({})
		path = "${plants}Lower.roc"
		owned = "${plants}Owned.roc"
		stepped = "${plants}StepLowering.roc"
		hopped = "${plants}HopLowering.roc"
		all_rows = inventory!({ paths: [path, owned, stepped, hopped], function: "site_items", root: "${plants}App.roc", types_from: "" })
		rows = all_rows.keep_if(|row| row.path == path)
		text = match Shale.read!(path) {
			Found(found) => found
			Missing => {
				Shale.fail!("rewrite_closures_as_tags self_test: no ${path}")
				""
			}
		}
		var $faults = []
		$marks : U64
		var $marks = 0
		$number : U64
		var $number = 0
		for line in text.split_on("\n") {
			$number = $number + 1
			here = rows.keep_if(|row| row.line == $number)
			place = "${path}:${$number.to_str()}"
			match line.split_on(" # ").last() {
				Ok(mark) if line.contains(" # ") and line.contains("site_items(") => {
					$marks = $marks + 1
					class = mark.split_on(":").first() ?? ""
					reason = mark.split_on(": ").drop_first(1)
					match here {
						[row] => {
							if row.class != class {
								$faults = $faults.append("${place}: ${row.class}, want ${class} (${Str.join_with(row.reasons, "; ")})")
							}
							for wanted in reason {
								if !(row.reasons.any(|said| said.contains(wanted))) {
									$faults = $faults.append("${place}: no reason holds ${wanted}")
								}
							}
						}
						_ => {
							$faults = $faults.append("${place}: ${here.len().to_str()} rows, want 1")
						}
					}
				}
				_ =>
					if !(here.is_empty()) {
						$faults = $faults.append("${place}: a row on a line not marked")
					}
			}
		}
		medium = rows.keep_if(|row| row.class == "medium")
		if medium.map(|row| Str.join_with(row.moved, "; ")) != ["loaded = {n, m}", "plain = {n}"] {
			$faults = $faults.append("the medium rows' definitions should be `loaded = {n, m}` and `plain = {n}`")
		}
		declared = rows.join_map(|row| row.captures).keep_if(|capture| capture.name == "extra" and capture.declared)
		if declared.is_empty() {
			$faults = $faults.append("`extra` should take its type from the signature")
		}
		if !(rows.any(|row| row.helpers == ["arithmetic"])) {
			$faults = $faults.append("the site inside `arithmetic` should carry it as a note")
		}
		out_of_scope = all_rows.keep_if(|row| row.path == owned and row.class == "hard")
		wanted_hard = ["`mark`'s type is Slots.Mark, which names a type out of the file's scope", "`bumped` would shadow the module's `bumped` in the emitter", "it sits inside a helper (`wrapped`) that the site at line", "`width`, a payload field, is bound again inside a definition that moves"]
		if out_of_scope.len() != wanted_hard.len() or !(wanted_hard.all(|wanted| out_of_scope.any(|row| row.reasons.any(|said| said.contains(wanted))))) {
			$faults = $faults.append("Owned.roc's hard sites should be `mark`'s, its type out of scope, and `bumped`'s, a name the block binds")
		}
		for file in rewrite!(all_rows.keep_if(|row| row.path == owned or row.path == stepped or row.path == hopped)) {
			want_path = "${file.path.drop_suffix(".roc")}.want"
			got_path = "scratch:rewrite_closures_as_tags_${Tree.module_name(file.path)}.got"
			want = match Shale.read!(want_path) {
				Found(found) => found
				Missing => ""
			}
			if file.text != want {
				Shale.write!(got_path, file.text)
				$faults = $faults.append("${file.path} rewritten is not ${want_path} (what it gave: ${got_path})")
			}
		}
		# Two edits over one span overlap, and stop the file; two insertions at
		# one place, the near miss, don't. (Placed past the marks' count, so the
		# compiler can't settle them.)
		base = $marks
		if Rewrite.overlapping([{ from: base + 3, to: base + 9, text: "a" }, { from: base + 5, to: base + 6, text: "b" }]).len() != 1 {
			$faults = $faults.append("edits over bytes 3-9 and 5-6 should overlap")
		}
		if !(Rewrite.overlapping([{ from: base + 5, to: base + 5, text: "a" }, { from: base + 5, to: base + 5, text: "b" }, { from: base + 5, to: base + 8, text: "c" }]).is_empty()) {
			$faults = $faults.append("insertions at byte 5 beside an edit from it should not overlap")
		}
		if $marks == 0 {
			$faults = $faults.append("no plant line holds a mark")
		}
		for fault in $faults {
			Shale.print!("FAIL ${fault}")
		}
		if !($faults.is_empty()) {
			Shale.fail!("rewrite_closures_as_tags self_test: ${$faults.len().to_str()} faults")
		}
		Shale.print!("rewrite_closures_as_tags self_test: PASS (${$marks.to_str()} marked sites, each of its class, its reasons held; Owned.roc, StepLowering.roc and HopLowering.roc rewritten as their .want)")
	}
}

## Where the plants are: the run's own checkout's, when it is run in one
## (a lane, before the cookbook mount holds it), or else the cookbook's.
plants! : {} => Str
plants! = |{}| {
	own = "cookbook/roc/plants/rewrite_closures_as_tags/"
	if Shale.exists!("${own}Lower.roc") {
		own
	} else {
		"cookbook:roc/plants/rewrite_closures_as_tags/"
	}
}

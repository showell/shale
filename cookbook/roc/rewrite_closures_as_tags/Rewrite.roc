## The rewrite, pass 3: each site that is not hard becomes a tag of the
## module's `<Stem>Plan` (each module's its own name, so no two modules
## declare one name in two shapes), and one function, `<stem>_items`,
## matches
## on it and runs the
## old closure's body. On spans of the text, so each body moves byte for
## byte:
##   - the closure argument becomes `|_| <Module>.<stem>_items(site, <Tag>({ a, b }))`
##     (bare in a module with no block),
##     the payload the closure's data captures and those of the definitions
##     that move (`site` is never payload: `<stem>_items` takes it). The stem is
##     the module's name without a closing `Lowering` (plan_names): TypedLowering
##     gives TypedPlan and typed_items, Owned OwnedPlan and owned_items;
##   - the arm destructures the payload, then holds each definition that moves
##     (a local helper, or a definition holding code), in the text's order,
##     then the body;
##   - a named closure's definition, and a moved definition, is deleted when
##     nothing else uses it;
##   - the plan type and its emitter go at the end of the module's block
##     (`Module :: [].{ ... }`), called by the module's name, wherever the
##     sites are, so a moved body keeps its bare calls: of the module's
##     functions, from a function below the block, and of the block's
##     members, from one inside. A module with no block holds them after
##     the last top-level function with a site, called bare;
## The sites keep calling the function (`site_items`) with a closure: that
## form stays until the walk carries plans. Nothing is formatted: `roc fmt`
## runs after.
import Declared
import Inventory
import Scope
import lib.Tree

Rewrite := [].{

	## The pairs of edits that overlap (`overlaps`), for the self-test.
	overlapping : List({ from : U64, to : U64, text : Str }) -> List(({ from : U64, to : U64, text : Str }, { from : U64, to : U64, text : Str }))
	overlapping = |edits| overlaps(edits)

	## The text of a file with its sites rewritten, the tags given beside
	## their rows, or why it can't be: a hard site is left, and said.
	rewritten : { path : Str, text : Str, nodes : List(Tree.Node) }, List({ row : Inventory.Row, tag : Str }) -> { text : Str, left : List(Str) }
	rewritten = |file, sites| {
		nodes = file.nodes
		bytes = file.text.to_utf8()
		starts = line_starts(bytes)
		from_of = |place| (span_of({ nodes, bytes, starts }, place) ?? { from: 1, to: 1 }).from
		to_of = |place| (span_of({ nodes, bytes, starts }, place) ?? { from: 1, to: 1 }).to
		text_of = |place| Str.from_utf8_lossy(bytes.sublist({ start: from_of(place) - 1, len: to_of(place) - from_of(place) }))
		module_name = Tree.module_name(file.path)
		block = module_block(nodes, module_name)
		# Inside the module's block the plan and its emitter are members, called
		# by the module's name; a module with no block holds them at the top
		# level, called bare.
		qualifier = if block.is_ok() {
			"${module_name}."
		} else {
			""
		}
		naming = match plan_names(module_name, module_names(nodes)) {
			Ok(named) => named
			Err(Clash(why)) => {
				return { text: file.text, left: sites.map(|{ row, .. }| "${row.path}:${row.line.to_str()}: left: ${why}") }
			}
		}
		indent = if block.is_ok() {
			"\t"
		} else {
			""
		}
		var $edits = []
		var $arms = []
		var $tags = []
		var $left = []
		var $site_type = ""
		var $code_type = ""
		var $last_top = 0
		var $regions = []
		var $uses_site = Bool.False
		var $site_name = "site"
		var $candidates = []
		for { row, tag } in sites {
			site_place = row.arguments.first() ?? 0
			argument = row.arguments.last() ?? 0
			why = refusal(nodes, row, site_place)
			if why != "" {
				$left = $left.append("${row.path}:${row.line.to_str()}: left: ${why}")
			} else {
				site_name = text_of(site_place)
				$site_name = site_name
				binder = Scope.binder_of(nodes, site_place, site_name) ?? { place: 0, how: Parameter }
				$site_type = Declared.type_of(nodes, binder, site_name) ?? $site_type
				$code_type = row.code_type
				payload = row.payload.keep_if(|capture| capture.name != site_name)
				$uses_site = $uses_site or payload.len() < row.payload.len()
				names = payload.map(|capture| capture.name)
				constructor = if names.is_empty() {
					tag
				} else if names.len() == 1 {
					"${tag}({ ${Str.join_with(names, "")}: ${Str.join_with(names, "")} })"
				} else {
					"${tag}({ ${Str.join_with(names, ", ")} })"
				}
				pattern = if names.is_empty() {
					tag
				} else {
					"${tag}({ ${Str.join_with(names, ", ")} })"
				}
				$tags = $tags.append(
					if names.is_empty() {
						tag
					} else {
						"${tag}({ ${Str.join_with(payload.map(|capture| "${capture.name} : ${capture.type}"), ", ")} })"
					},
				)
				$edits = $edits.append({ from: from_of(argument), to: to_of(argument), text: "|_| ${qualifier}${naming.runner}(${site_name}, ${constructor})" })
				$regions = $regions.append(argument)
				$candidates = $candidates.concat(row.named_decls).concat(row.moved_decls)
				body = Tree.last_kid(Tree.node_at(nodes, row.lambda))
				body_text = text_of(body)
				# A destructuring definition moves with the names the closure (or
				# another moved definition) doesn't use made `_`.
				moved = row.moved_decls.map(
					|decl| {
						users = [row.lambda].concat(row.moved_decls.drop_if(|other| other == decl))
						blanked = unused_names(nodes, decl, { inside: users, gone: [] })
						start = from_of(decl)
						text = applied(bytes.sublist({ start: start - 1, len: to_of(decl) - start }), blanked.map(|blank| { from: from_of(blank.place) - start + 1, to: to_of(blank.place) - start + 1, text: blank.text }))
						# A helper moves with its type written above it, when the
						# closure captures it and the file can write that type: in
						# the arm nothing else pins it down.
						name = Scope.bound_name(nodes, Tree.first_kid(Tree.node_at(nodes, decl))) ?? ""
						match row.captures.find_first(|capture| capture.name == name and capture.kind == Function and !(capture.type.starts_with("?"))) {
							Ok(capture) => "${name} : ${capture.type}\n${text}"
							Err(_) => text
						}
					},
				)
				arm = if moved.is_empty() {
					"${pattern} => ${body_text}"
				} else if Tree.node_at(nodes, body).kind == "e-block" {
					inner = body_text.drop_prefix("{").drop_suffix("}")
					"${pattern} => {\n${Str.join_with(moved, "\n")}\n${inner}}"
				} else {
					"${pattern} => {\n${Str.join_with(moved, "\n")}\n${body_text}\n}"
				}
				$arms = $arms.append(arm)
				top = top_decl(nodes, row.lambda)
				$last_top = if top > $last_top {
					top
				} else {
					$last_top
				}
			}
		}
		if $arms.is_empty() {
			{ text: file.text, left: $left }
		} else {
			deleted = deletions(nodes, { candidates: $candidates, regions: $regions })
			line_span = |place| {
				node = Tree.node_at(nodes, place)
				{ from: starts.get(node.line - 1) ?? 0, to: starts.get(node.end_line) ?? 0, text: "" }
			}
			plan_text = Str.join_with(
				[
					"",
					"${indent}## The plans of this module's `site_items` closures, a tag each, its",
					"${indent}## payload the closure's captures (cookbook's rewrite_closures_as_tags).",
					"${indent}${naming.plan} : [",
					Str.join_with($tags.map(|text| "${indent}\t${text},"), "\n"),
					"${indent}]",
					"",
					"${indent}## The statements a plan emits at a site: each arm a closure's old body.",
					"${indent}${naming.runner} : ${$site_type}, ${qualifier}${naming.plan} -> List(${$code_type})",
					if $uses_site {
						"${indent}${naming.runner} = |${$site_name}, plan|"
					} else {
						"${indent}${naming.runner} = |_${$site_name}, plan|"
					},
					"${indent}\tmatch plan {",
					Str.join_with($arms.map(|arm| "${indent}\t\t${arm}"), "\n"),
					"${indent}\t}",
					"",
				],
				"\n",
			)
			# In a block, before its closing brace, wherever the sites are: a body
			# moved in from a function below the block keeps its bare calls of the
			# module's functions, and one from inside, of the block's members.
			# Else after the last top-level function with a site.
			at = match block {
				Ok(place) => to_of(place) - 1
				Err(_) => starts.get(Tree.node_at(nodes, $last_top).end_line) ?? 0
			}
			insertion = { from: at, to: at, text: plan_text }
			# A destructuring definition that stays (a name of it used outside
			# the closures) has the names only the closures used made `_`.
			gone = $regions.concat(deleted)
			kept = $candidates.drop_if(|decl| deleted.contains(decl))
			blanks = kept
				.fold([], |seen, decl| if seen.contains(decl) { seen } else { seen.append(decl) })
				.join_map(|decl| unused_names(nodes, decl, { inside: [1], gone }))
				.map(|blank| { from: from_of(blank.place), to: to_of(blank.place), text: blank.text })
			all = $edits.concat(deleted.map(line_span)).concat(blanks).append(insertion)
			line_of = |byte_at| starts.keep_if(|start| start <= byte_at).len()
			span_words = |edit| "lines ${line_of(edit.from).to_str()}-${line_of(if edit.to > edit.from { edit.to - 1 } else { edit.from }).to_str()}"
			match overlaps(all) {
				[] => { text: applied(bytes, all), left: $left }
				clashes => {
					said = clashes.map(|(first, second)| "${file.path}: left whole: two edits overlap, ${span_words(first)} and ${span_words(second)}")
					{ text: file.text, left: $left.concat(said) }
				}
			}
		}
	}
}

## The bytes a node spans, `from` and `to` counted from 1 (`to` one past
## the end). The tree gives some nodes no span (line 0: a `match`, a
## `statements`): theirs is their kids', and a `match`'s reaches back over
## its keyword and on over its closing brace.
span_of : { nodes : List(Tree.Node), bytes : List(U8), starts : List(U64) }, U64 -> Try({ from : U64, to : U64 }, [NoSpan])
span_of = |file, place| {
	node = Tree.node_at(file.nodes, place)
	offset = |line, column| (file.starts.get(line - 1) ?? 1) + column - 1
	if node.line != 0 {
		Ok({ from: offset(node.line, node.column), to: offset(node.end_line, node.end_column) })
	} else {
		kids = node.kids.keep_oks(|kid| span_of(file, kid))
		match (kids.first(), kids.last()) {
			(Ok(first), Ok(last)) => {
				from = kids.fold(first.from, |least, kid| if kid.from < least { kid.from } else { least })
				to = kids.fold(last.to, |most, kid| if kid.to > most { kid.to } else { most })
				if node.kind == "e-match" {
					Ok({ from: keyword_before(file.bytes, from, "match"), to: brace_after(file.bytes, to) })
				} else {
					Ok({ from, to })
				}
			}
			_ => Err(NoSpan)
		}
	}
}

## Where `word` starts, when only blanks lie between it and byte `at`
## (counted from 1); else `at`.
keyword_before : List(U8), U64, Str -> U64
keyword_before = |bytes, at, word| {
	var $back = at
	while $back > 1 and [' ', '\t', '\n'].contains(bytes.get($back - 2) ?? 'x') {
		$back = $back - 1
	}
	size = word.to_utf8().len()
	if $back > size and bytes.sublist({ start: $back - 1 - size, len: size }) == word.to_utf8() {
		$back - size
	} else {
		at
	}
}

## One past the `}` that follows byte `at` (counted from 1, one past the
## end of what came before), when only blanks lie between; else `at`.
brace_after : List(U8), U64 -> U64
brace_after = |bytes, at| {
	var $next = at
	while [' ', '\t', '\n'].contains(bytes.get($next - 1) ?? 'x') {
		$next = $next + 1
	}
	if bytes.get($next - 1) == Ok('}') {
		$next + 1
	} else {
		at
	}
}

## Why a site is left as it is, `""` when it is rewritten.
refusal : List(Tree.Node), Inventory.Row, U64 -> Str
refusal = |nodes, row, site_place|
	if row.class == "hard" {
		"hard: ${Str.join_with(row.reasons, "; ")}"
	} else if site_place == 0 or Tree.node_at(nodes, site_place).kind != "e-ident" {
		"the call's first argument is not a name"
	} else {
		args = Tree.node_at(nodes, Tree.first_kid(Tree.node_at(nodes, row.lambda)))
		plain = args.kids.all(|kid| Tree.node_at(nodes, kid).kind == "p-underscore")
		if plain {
			""
		} else {
			"the closure's parameter is not `_`"
		}
	}

## A module's plan type and its emitter, named as the hand-made plans
## are (OwnedPlan and owned_items): the module's name without a closing
## `Lowering`, then `Plan`, and in snake case, then `_items`. A module
## that binds `<stem>_items` itself gets `<stem>_plan_items` (CallLowering's
## call_plan_items); one that binds that too, or the plan's name, is a
## clash, named.
plan_names : Str, List(Str) -> Try({ plan : Str, runner : Str }, [Clash(Str)])
plan_names = |module_name, taken| {
	cut = module_name.drop_suffix("Lowering")
	stem = if cut == "" {
		module_name
	} else {
		cut
	}
	var $snake = []
	for byte in stem.to_utf8() {
		if byte >= 'A' and byte <= 'Z' {
			if !($snake.is_empty()) {
				$snake = $snake.append('_')
			}
			$snake = $snake.append(byte + 32)
		} else {
			$snake = $snake.append(byte)
		}
	}
	snake = Str.from_utf8_lossy($snake)
	plan = "${stem}Plan"
	runner = if taken.contains("${snake}_items") {
		"${snake}_plan_items"
	} else {
		"${snake}_items"
	}
	if taken.contains(plan) {
		Err(Clash("the module binds `${plan}`, the plan's name, itself"))
	} else if taken.contains(runner) {
		Err(Clash("the module binds `${snake}_items` and `${runner}`, the emitter's names, itself"))
	} else {
		Ok({ plan, runner })
	}
}

## The names the module binds outside any function: its definitions and
## its types, in its block or not.
module_names : List(Tree.Node) -> List(Str)
module_names = |nodes|
	nodes
		.map_with_index(|node, index| (node, index + 1))
		.keep_if(|(node, place)| (node.kind == "s-decl" or node.kind == "s-type-decl") and !(Scope.ancestors(nodes, place).any(|above| Tree.node_at(nodes, above).kind == "e-lambda" or Tree.node_at(nodes, above).kind == "e-block")))
		.join_map(
			|(node, _)| {
				first = Tree.first_kid(node)
				if node.kind == "s-type-decl" {
					[Tree.attribute(Tree.node_at(nodes, first), "name")]
				} else {
					match Scope.bound_name(nodes, first) {
						Ok(name) => [name]
						Err(_) => []
					}
				}
			},
		)

## The module's own block, `Module :: [].{ ... }`: the place of its
## `s-type-decl`, when the file has one.
module_block : List(Tree.Node), Str -> Try(U64, [NoBlock])
module_block = |nodes, module_name| {
	var $place = 1
	while $place <= nodes.len() {
		node = Tree.node_at(nodes, $place)
		if node.kind == "s-type-decl" and !(node.kids.is_empty()) {
			named = Tree.attribute(Tree.node_at(nodes, Tree.first_kid(node)), "name") == module_name
			if named and node.kids.any(|kid| Tree.node_at(nodes, kid).kind == "associated") {
				return Ok($place)
			}
		}
		$place = $place + 1
	}
	Err(NoBlock)
}

## The top-level definition around a place: the outermost lambda's `s-decl`.
top_decl : List(Tree.Node), U64 -> U64
top_decl = |nodes, place| {
	lambdas = Scope.ancestors(nodes, place).keep_if(|above| Tree.node_at(nodes, above).kind == "e-lambda")
	Tree.node_at(nodes, lambdas.last() ?? place).parent
}

## The definitions among `candidates` that nothing uses once the `regions`
## (replaced arguments) and the deleted definitions are gone, found by
## dropping, until none drops, each candidate something else still uses.
deletions : List(Tree.Node), { candidates : List(U64), regions : List(U64) } -> List(U64)
deletions = |nodes, { candidates, regions }| {
	var $kept = candidates.fold([], |seen, decl| if seen.contains(decl) { seen } else { seen.append(decl) })
	var $changed = Bool.True
	while $changed {
		$changed = Bool.False
		gone = regions.concat($kept)
		match $kept.find_first(|decl| is_used(nodes, decl, gone)) {
			Ok(used) => {
				$kept = $kept.drop_if(|other| other == used)
				$changed = Bool.True
			}
			Err(_) => {}
		}
	}
	$kept
}

## Whether a name the definition binds, any of them in a destructuring
## pattern, is used outside the places `gone`.
is_used : List(Tree.Node), U64, List(U64) -> Bool
is_used = |nodes, decl, gone|
	bound_places(nodes, Tree.first_kid(Tree.node_at(nodes, decl)))
		.any(|place| name_used(nodes, { decl, name: Scope.bound_name(nodes, place) ?? "", inside: [1], gone }))

## The places a pattern binds a name at.
bound_places : List(Tree.Node), U64 -> List(U64)
bound_places = |nodes, pattern| {
	last = Scope.last_below(nodes, pattern)
	var $found = []
	var $place = pattern
	while $place <= last {
		if Scope.bound_name(nodes, $place).is_ok() {
			$found = $found.append($place)
		}
		$place = $place + 1
	}
	$found
}

## The names of a destructuring definition that no place `inside` (and
## not `gone`) uses, each with what it becomes: `_` in a tuple, `name: _`
## in a record; none for a definition of one name.
unused_names : List(Tree.Node), U64, { inside : List(U64), gone : List(U64) } -> List({ place : U64, text : Str })
unused_names = |nodes, decl, { inside, gone }| {
	pattern = Tree.first_kid(Tree.node_at(nodes, decl))
	places = bound_places(nodes, pattern)
	if places.len() < 2 {
		[]
	} else {
		places
			.drop_if(|place| name_used(nodes, { decl, name: Scope.bound_name(nodes, place) ?? "", inside, gone }))
			.map(
				|place| {
					node = Tree.node_at(nodes, place)
					if node.kind == "field" {
						{ place, text: "${Scope.bound_name(nodes, place) ?? ""}: _" }
					} else {
						{ place, text: "_" }
					}
				},
			)
	}
}

## Whether `name`, which `decl` binds, is used at a place within one of
## `inside` and none of `gone`.
name_used : List(Tree.Node), { decl : U64, name : Str, inside : List(U64), gone : List(U64) } -> Bool
name_used = |nodes, { decl, name, inside, gone }| {
	var $place = 1
	while $place <= nodes.len() {
		match Scope.used_name(nodes, $place) {
			Ok(used) if used == name and inside.any(|root| Scope.is_within(nodes, $place, root)) and !(gone.any(|root| Scope.is_within(nodes, $place, root))) =>
				match Scope.binder_of(nodes, $place, name) {
					Ok({ how: Definition(found), .. }) if found == decl => {
						return Bool.True
					}
					_ => {}
				}
			_ => {}
		}
		$place = $place + 1
	}
	Bool.False
}

## The pairs of edits that overlap, in the order of the text: a second
## that starts before the first ends (two insertions at one place don't).
overlaps : List({ from : U64, to : U64, text : Str }) -> List(({ from : U64, to : U64, text : Str }, { from : U64, to : U64, text : Str }))
overlaps = |edits| {
	sorted = edits.sort_with(|a, b| if a.from < b.from { Before } else if a.from > b.from { After } else { Same })
	var $found = []
	var $previous = []
	for edit in sorted {
		for earlier in $previous {
			if edit.from < earlier.to {
				$found = $found.append((earlier, edit))
			}
		}
		$previous = $previous.append(edit)
	}
	$found
}

## The bytes with each edit made, `from` and `to` byte offsets counted from
## 1 (`to` one past the end), none overlapping (`overlaps` says first; an
## overlap here is a stop, never an overflow).
applied : List(U8), List({ from : U64, to : U64, text : Str }) -> Str
applied = |bytes, edits| {
	sorted = edits.sort_with(|a, b| if a.from < b.from { Before } else if a.from > b.from { After } else { Same })
	var $out = []
	var $at = 1
	for edit in sorted {
		if edit.from < $at {
			crash "Rewrite.applied: an edit at byte ${edit.from.to_str()} overlaps the one ending at byte ${$at.to_str()}"
		}
		$out = $out.concat(bytes.sublist({ start: $at - 1, len: edit.from - $at })).concat(edit.text.to_utf8())
		$at = edit.to
	}
	Str.from_utf8_lossy($out.concat(bytes.drop_first($at - 1)))
}

## The byte at which each line starts, counted from 1, and one past the end.
line_starts : List(U8) -> List(U64)
line_starts = |bytes| {
	var $starts = [1]
	$at : U64
	var $at = 0
	for byte in bytes {
		$at = $at + 1
		if byte == '\n' {
			$starts = $starts.append($at + 1)
		}
	}
	$starts.append(bytes.len() + 1)
}

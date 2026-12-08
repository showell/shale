## Names and where they are bound, in one file's tree (lib's Tree): a
## subtree's span of places, the uses of plain names, the binder each use
## resolves to by walking its scopes outward, and so a subtree's free
## variables. Roc forbids shadowing, so a name resolves to the nearest
## binder that holds it; a name no enclosing scope binds is the module's (a
## top-level definition) or an import's.
import lib.Tree

Scope := [].{

	## The last place of the subtree at `place`: the tree gives its nodes in
	## pre-order, so a subtree is the places from its root to this one.
	last_below : List(Tree.Node), U64 -> U64
	last_below = |nodes, place| {
		node = Tree.node_at(nodes, place)
		match node.kids.last() {
			Ok(kid) => Scope.last_below(nodes, kid)
			Err(_) => place
		}
	}

	## Whether `place` is in the subtree at `root`.
	is_within : List(Tree.Node), U64, U64 -> Bool
	is_within = |nodes, place, root| root != 0 and place >= root and place <= Scope.last_below(nodes, root)

	## The places above `place`, the nearest first, the root's parent (0) left
	## out.
	ancestors : List(Tree.Node), U64 -> List(U64)
	ancestors = |nodes, place| {
		var $above = []
		var $at = Tree.node_at(nodes, place).parent
		while $at != 0 {
			$above = $above.append($at)
			$at = Tree.node_at(nodes, $at).parent
		}
		$above
	}

	## The name a node binds, when it is a binding: a pattern's identifier, a
	## record pattern's field written alone (`{ state }`), a list pattern's
	## named rest (`.. as rest`) or a `var`.
	bound_name : List(Tree.Node), U64 -> Try(Str, [NotBinding])
	bound_name = |nodes, place| {
		node = Tree.node_at(nodes, place)
		parent_kind = if node.parent == 0 {
			""
		} else {
			Tree.node_at(nodes, node.parent).kind
		}
		name = Tree.attribute(node, "name")
		if node.kind == "p-ident" {
			Ok(Tree.attribute(node, "raw"))
		} else if node.kind == "field" and parent_kind == "p-record" and node.kids.is_empty() and name != "" {
			Ok(name)
		} else if (node.kind == "p-list-rest" or node.kind == "s-var") and name != "" {
			Ok(name)
		} else {
			Err(NotBinding)
		}
	}

	## The name a node uses, when it is a use of a plain name: an identifier
	## with no module before it, or a record field written alone (`{ s }`).
	used_name : List(Tree.Node), U64 -> Try(Str, [NotUse])
	used_name = |nodes, place| {
		node = Tree.node_at(nodes, place)
		raw = Tree.attribute(node, "raw")
		field = Tree.attribute(node, "field")
		parent_kind = if node.parent == 0 {
			""
		} else {
			Tree.node_at(nodes, node.parent).kind
		}
		if node.kind == "e-ident" and raw != "" and !(raw.contains(".")) {
			Ok(raw)
		} else if node.kind == "field" and parent_kind == "e-record" and node.kids.is_empty() and field != "" {
			Ok(field)
		} else {
			Err(NotUse)
		}
	}

	## How a name is bound: a lambda's parameter, a definition (the `s-decl`'s
	## place), a `var`, a `match` branch's pattern or a `for` loop's.
	How : [Parameter, Definition(U64), Variable(U64), BranchPattern, LoopPattern]

	## A binder: the node that binds the name, and how.
	Binder : { place : U64, how : Scope.How }

	## The binder a use of `name` at `place` resolves to, through the scopes
	## around it, the nearest first.
	binder_of : List(Tree.Node), U64, Str -> Try(Scope.Binder, [Unbound])
	binder_of = |nodes, place, name| {
		for above in Scope.ancestors(nodes, place) {
			match binder_in_scope(nodes, above, name) {
				Ok(binder) => {
					return Ok(binder)
				}
				Err(_) => {}
			}
		}
		Err(Unbound)
	}

	## A use of a name and what it resolves to.
	Use : { name : Str, place : U64, binder : Scope.Binder }

	## The free variables of the subtree at `inside` that the subtree at
	## `top` binds (so not the module's names, nor the subtree's own), each
	## once, at its first use, in the order of the text.
	free_in : List(Tree.Node), { inside : U64, top : U64 } -> List(Scope.Use)
	free_in = |nodes, { inside, top }| {
		last = Scope.last_below(nodes, inside)
		var $seen = []
		var $free = []
		var $place = inside
		while $place <= last {
			match Scope.used_name(nodes, $place) {
				Ok(name) if !($seen.contains(name)) =>
					match Scope.binder_of(nodes, $place, name) {
						Ok(binder) => {
							outside = binder.place < inside or binder.place > last
							if outside and Scope.is_within(nodes, binder.place, top) {
								$seen = $seen.append(name)
								$free = $free.append({ name, place: $place, binder })
							}
						}
						Err(_) => {}
					}
				_ => {}
			}
			$place = $place + 1
		}
		$free
	}
}

## The binder of `name` that the scope at `above` holds: a lambda's
## parameters, a block's statements, a branch's pattern or a loop's.
binder_in_scope : List(Tree.Node), U64, Str -> Try(Scope.Binder, [NotHere])
binder_in_scope = |nodes, above, name| {
	node = Tree.node_at(nodes, above)
	in_pattern = |pattern, how|
		match binding_below(nodes, pattern, name) {
			Ok(found) => Ok({ place: found, how })
			Err(_) => Err(NotHere)
		}
	if node.kind == "e-lambda" {
		in_pattern(Tree.first_kid(node), Parameter)
	} else if node.kind == "branch" {
		in_pattern(Tree.first_kid(node), BranchPattern)
	} else if node.kind == "s-for" {
		in_pattern(Tree.first_kid(node), LoopPattern)
	} else if node.kind == "statements" {
		for kid in node.kids {
			kid_node = Tree.node_at(nodes, kid)
			if kid_node.kind == "s-var" and Tree.attribute(kid_node, "name") == name {
				return Ok({ place: kid, how: Variable(kid) })
			}
			if kid_node.kind == "s-decl" {
				match binding_below(nodes, Tree.first_kid(kid_node), name) {
					Ok(found) => {
						return Ok({ place: found, how: Definition(kid) })
					}
					Err(_) => {}
				}
			}
		}
		Err(NotHere)
	} else {
		Err(NotHere)
	}
}

## The place in the pattern at `pattern` that binds `name`.
binding_below : List(Tree.Node), U64, Str -> Try(U64, [NotBound])
binding_below = |nodes, pattern, name| {
	last = Scope.last_below(nodes, pattern)
	var $place = pattern
	while $place <= last {
		match Scope.bound_name(nodes, $place) {
			Ok(bound) if bound == name => {
				return Ok($place)
			}
			_ => {}
		}
		$place = $place + 1
	}
	Err(NotBound)
}

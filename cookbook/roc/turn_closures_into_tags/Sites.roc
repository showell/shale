## The calls of a named function in one file's tree, and for each the
## closure it is given as its last argument: written in place, or a name
## followed through local definitions to the closure it is bound to. With it,
## the top-level function the call is in, and the closures between that
## function and the given closure (a helper like `arithmetic = |operation|
## ...`).
import Scope
import lib.Tree

Sites := [].{

	## Where a site's closure is: written in place, a name bound to one (the
	## names followed, the first the call's), or not found, and why.
	Closure : [InPlace(U64), Named({ names : List(Str), place : U64, decls : List(U64) }), Unresolved(Str)]

	## A call of the function: its place and line, its arguments' places, the top-level function
	## around it (its lambda's place, 0 for none, and its name), the closure
	## given, and the closures that hold that closure inside the top-level
	## function, the outermost first, each named by its binding or `<line N>`.
	Site : {
		call : U64,
		line : U64,
		arguments : List(U64),
		top : U64,
		function : Str,
		closure : Sites.Closure,
		helpers : List(Str),
	}

	## The calls of `function` in a file, by its bare name (`site_items`) or
	## qualified (`LoweringBasics.site_items`), in the order of the text.
	sites_in : List(Tree.Node), Str -> List(Sites.Site)
	sites_in = |nodes, function| {
		var $sites = []
		var $place = 1
		while $place <= nodes.len() {
			node = Tree.node_at(nodes, $place)
			if node.kind == "e-apply" and calls(nodes, node, function) {
				$sites = $sites.append(site_at(nodes, $place))
			}
			$place = $place + 1
		}
		$sites
	}

	## The code type the function's own signature declares, in this file:
	## the element of the list it returns (`site_items : Site, ({} ->
	## List(Statement)) -> List(Statement)` gives `Statement`).
	declared_code : List(Tree.Node), Str -> Try(Str, [Undeclared])
	declared_code = |nodes, function| {
		for node in nodes {
			if node.kind == "s-type-anno" and Tree.attribute(node, "name") == function and !(node.kids.is_empty()) {
				type = Tree.node_at(nodes, Tree.first_kid(node))
				if type.kind == "ty-fn" {
					result = Tree.written_type(nodes, Tree.last_kid(type))
					if result.starts_with("List(") and result.ends_with(")") {
						return Ok(result.drop_prefix("List(").drop_suffix(")"))
					}
				}
			}
		}
		Err(Undeclared)
	}

	## The place of the closure's lambda, when it was found.
	lambda_of : Sites.Closure -> Try(U64, [NoLambda])
	lambda_of = |closure|
		match closure {
			InPlace(place) => Ok(place)
			Named({ place, .. }) => Ok(place)
			Unresolved(_) => Err(NoLambda)
		}

	## The name a lambda is bound to by the definition right above it, or
	## `<line N>` for one written in place.
	lambda_name : List(Tree.Node), U64 -> Str
	lambda_name = |nodes, place| {
		node = Tree.node_at(nodes, place)
		parent = Tree.node_at(nodes, node.parent)
		if parent.kind == "s-decl" {
			match Scope.bound_name(nodes, Tree.first_kid(parent)) {
				Ok(name) => name
				Err(_) => "<line ${node.line.to_str()}>"
			}
		} else {
			"<line ${node.line.to_str()}>"
		}
	}
}

## Whether an apply calls `function`.
calls : List(Tree.Node), Tree.Node, Str -> Bool
calls = |nodes, node, function| {
	callee = Tree.node_at(nodes, Tree.first_kid(node))
	raw = Tree.attribute(callee, "raw")
	callee.kind == "e-ident" and (raw == function or raw.ends_with(".${function}"))
}

## The site of the call at `place`.
site_at : List(Tree.Node), U64 -> Sites.Site
site_at = |nodes, place| {
	call = Tree.node_at(nodes, place)
	lambdas = Scope.ancestors(nodes, place).keep_if(|above| Tree.node_at(nodes, above).kind == "e-lambda")
	top = lambdas.last() ?? 0
	function = if top == 0 {
		""
	} else {
		Sites.lambda_name(nodes, top)
	}
	closure = closure_of(nodes, Tree.last_kid(call), { names: [], decls: [] })
	helpers = match Sites.lambda_of(closure) {
		Ok(lambda) =>
			Scope.ancestors(nodes, lambda)
				.keep_if(|above| above != top and Tree.node_at(nodes, above).kind == "e-lambda")
				.sort_with(|a, b| if a < b { Before } else if a > b { After } else { Same })
				.map(|above| Sites.lambda_name(nodes, above))
		Err(_) => []
	}
	{ call: place, line: call.line, arguments: call.kids.drop_first(1), top, function, closure, helpers }
}

## The closure the expression at `place` is: a lambda, or a name followed to
## the definition that binds it. `names` are the names followed so far, and
## `decls` their definitions.
closure_of : List(Tree.Node), U64, { names : List(Str), decls : List(U64) } -> Sites.Closure
closure_of = |nodes, place, { names, decls }| {
	node = Tree.node_at(nodes, place)
	if node.kind == "e-lambda" {
		if names.is_empty() {
			InPlace(place)
		} else {
			Named({ names, place, decls })
		}
	} else {
		match Scope.used_name(nodes, place) {
			Ok(name) =>
				match Scope.binder_of(nodes, place, name) {
					Ok({ how: Definition(decl), .. }) =>
						closure_of(nodes, Tree.last_kid(Tree.node_at(nodes, decl)), { names: names.append(name), decls: decls.append(decl) })
					Ok(_) => Unresolved("`${name}` is a parameter or a pattern's, not a definition")
					Err(_) => Unresolved("`${name}` is the module's, not a local")
				}
			Err(_) => Unresolved("the argument is a ${node.kind}")
		}
	}
}

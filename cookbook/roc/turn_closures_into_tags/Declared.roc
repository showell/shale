## A name's declared type, where the code writes one: a definition's own
## annotation (`k : List(Str)` above `k = ...`), or a parameter's, out of its
## function's annotation, a destructured record's field by its name
## (`f : U64, { a : Str } -> Str` above `f = |n, { a }| ...`). The checker's
## type stands only where no signature says (Inventory).
import Scope
import lib.Tree

Declared := [].{

	## The declared type of the name a binder binds, as Roc writes it.
	type_of : List(Tree.Node), Scope.Binder, Str -> Try(Str, [Undeclared])
	type_of = |nodes, binder, name|
		match binder.how {
			Definition(decl) =>
				match annotation_of(nodes, decl, name) {
					Ok(type) => Ok(Tree.written_type(nodes, type))
					Err(_) => Err(Undeclared)
				}
			Parameter => parameter_type(nodes, binder.place)
			_ => Err(Undeclared)
		}
}

## The type node of the annotation of `name` beside the definition `decl`,
## in the same statements.
annotation_of : List(Tree.Node), U64, Str -> Try(U64, [Undeclared])
annotation_of = |nodes, decl, name| {
	parent = Tree.node_at(nodes, Tree.node_at(nodes, decl).parent)
	for kid in parent.kids {
		kid_node = Tree.node_at(nodes, kid)
		if kid_node.kind == "s-type-anno" and Tree.attribute(kid_node, "name") == name and !(kid_node.kids.is_empty()) {
			return Ok(Tree.first_kid(kid_node))
		}
	}
	Err(Undeclared)
}

## The declared type of the parameter bound at `place`: its lambda's
## definition's annotation, a function type, at the parameter's position,
## and for a field of a record pattern, that field of the record type.
parameter_type : List(Tree.Node), U64 -> Try(Str, [Undeclared])
parameter_type = |nodes, place| {
	above = Scope.ancestors(nodes, place)
	args = above.find_first(|at| Tree.node_at(nodes, at).kind == "args") ?? 0
	lambda = Tree.node_at(nodes, args).parent
	decl = Tree.node_at(nodes, lambda).parent
	if args == 0 or Tree.node_at(nodes, decl).kind != "s-decl" {
		Err(Undeclared)
	} else {
		name = Scope.bound_name(nodes, Tree.first_kid(Tree.node_at(nodes, decl))) ?? ""
		arg_kids = Tree.node_at(nodes, args).kids
		index = arg_kids.find_first_index(|kid| Scope.is_within(nodes, place, kid)) ?? 0
		arg = arg_kids.get(index) ?? 0
		match annotation_of(nodes, decl, name) {
			Ok(type) => {
				fn = Tree.node_at(nodes, type)
				if fn.kind != "ty-fn" or index + 1 >= fn.kids.len() {
					Err(Undeclared)
				} else {
					parameter = fn.kids.get(index) ?? 0
					if arg == place {
						Ok(Tree.written_type(nodes, parameter))
					} else {
						field_type(nodes, { pattern: arg, place, record: parameter })
					}
				}
			}
			Err(_) => Err(Undeclared)
		}
	}
}

## The type of a record pattern's field at `place`, out of the record type at
## `record`, by the field's name.
field_type : List(Tree.Node), { pattern : U64, place : U64, record : U64 } -> Try(Str, [Undeclared])
field_type = |nodes, { pattern, place, record }| {
	field = ([place].concat(Scope.ancestors(nodes, place)))
		.find_first(|at| Tree.node_at(nodes, at).kind == "field" and Tree.node_at(nodes, Tree.node_at(nodes, at).parent).kind == "p-record")
		?? 0
	record_node = Tree.node_at(nodes, record)
	if field == 0 or Tree.node_at(nodes, field).parent != pattern or record_node.kind != "ty-record" {
		Err(Undeclared)
	} else {
		name = Tree.attribute(Tree.node_at(nodes, field), "name")
		match record_node.kids.find_first(|kid| Tree.attribute(Tree.node_at(nodes, kid), "name") == name) {
			Ok(found) => Ok(Tree.written_type(nodes, Tree.first_kid(Tree.node_at(nodes, found))))
			Err(_) => Err(Undeclared)
		}
	}
}

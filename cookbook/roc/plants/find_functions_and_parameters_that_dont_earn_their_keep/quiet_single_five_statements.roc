# Quiet for boundaries' `single`: a body of five statements is work of its
# own, though it has one caller.
bracketed : Str -> Str
bracketed = |s| {
	t = Str.trim(s)
	u = Str.concat("[", t)
	v = Str.concat(u, "]")
	w = Str.concat(v, "!")
	Str.concat(w, "?")
}

wrapped : Str -> Str
wrapped = |s| {
	b = bracketed(s)
	Str.concat(b, ".")
}

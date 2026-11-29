# A plant for boundaries' `single`: a body of four statements with one
# caller is still a helper to read inline ("under 3–4 lines").
framed : Str -> Str
framed = |s| {
	t = Str.trim(s)
	u = Str.concat("[", t)
	v = Str.concat(u, "]")
	Str.concat(v, "!")
}

boxed : Str -> Str
boxed = |s| {
	f = framed(s)
	Str.concat(f, "?")
}

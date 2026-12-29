// parse_library.h: a later prelude checked before the script, and a library a
// `use` names, read through the host's `ParseLoader`, checked and bound. Each
// check parses in a parser of its own, thrown away after, so the real parse's
// loaded slots are left alone.

#ifndef SHALE_PARSE_LIBRARY_H
#define SHALE_PARSE_LIBRARY_H

#include "parse_expr.h"

// ── checking a prelude or a library ──

// A parser of prelude or library `k`'s source alone, to check it and be thrown
// away: its own loaded slots, so the check leaves the real parse's alone.
static inline STATUS_MUST_USE Status parse_throwaway(Parser *p, size_t k, Parser *q) {
    if (p->extra.len > PARSE_EXTRAS_MAX) return parse_fail(p, parse_pos(1, 1), CLASS_ARGUMENT, S("more than 16 preludes"));
    parse_init(q, p->arena, at(p->extra, k - 1).prelude.source, p->max_nesting);
    q->in_prelude = k;
    q->core = p->core;
    q->core_index = p->core_index;
    TRY(parse_slots(p->arena, p->core_index.len, &q->core_loaded));
    ParseExtra *own = ARENA_ARRAY(p->arena, ParseExtra, p->extra.len);
    if (own == NULL) return STOP;
    ParseExtras extras = {own, p->extra.len};
    for (size_t e = 0; e < p->extra.len; e++) {
        at(extras, e) = at(p->extra, e);
        TRY(parse_slots(p->arena, at(p->extra, e).loaded.len, &at(extras, e).loaded));
    }
    q->extra = extras;
    // The `const`s bound so far, so a library's functions see those of the
    // libraries it `use`s, as they will in the real parse.
    for (size_t i = 0; i < p->consts.len; i++) {
        TRY(ParseStrVec_push(&q->consts, at(p->consts, i)));
        TRY(ParseOwnerVec_push(&q->const_owner, at(p->const_owner, i)));
    }
    return OK;
}

// A prelude's source from its start: function after function to its end.
static inline STATUS_MUST_USE Status parse_only_functions(Parser *q, Str name) {
    TRY(parse_advance(q));
    while (q->tok.tag != TAG_EOF) {
        if (q->tok.tag != TAG_KW_FUNCTION) return parse_fail_cat(q, parse_here(q), CLASS_SYNTAX, 3, name, S(" holds only functions, found "), parse_describe(q, q->tok));
        TRY(parse_function(q, parse_here(q)));
    }
    return OK;
}

// Checks prelude `k` before the script: it takes no name an earlier prelude
// has, none twice, and holds only functions that parse, in a parse of its own
// thrown away after. A failure is a stop naming the prelude, at its line. A
// fixed prelude is checked on every parse: one found sound once passes every
// time, so checking it again says the same and costs only time.
static inline STATUS_MUST_USE Status parse_check_prelude(Parser *p, size_t k) {
    const ParseExtra *x = &at(p->extra, k - 1);
    for (size_t i = 0; i < x->index.len; i++) {
        PreludeFunction f = at(x->index, i);
        Pos pos = parse_pos(f.line, 1);
        if (parse_index_at(p->core_index, f.name) >= 0)
            return parse_fail_cat(p, pos, CLASS_NAME, 5, x->prelude.name, S("'s `"), f.name, S("` is the prelude's already: a later prelude may not redefine an earlier one's function"), S(""));
        for (size_t e = 0; e + 1 < k; e++) {
            if (parse_index_at(at(p->extra, e).index, f.name) >= 0)
                return parse_fail_cat(p, pos, CLASS_NAME, 6, x->prelude.name, S("'s `"), f.name, S("` is "), at(p->extra, e).prelude.name, S("'s already: a later prelude may not redefine an earlier one's function"));
        }
        if (parse_index_before(x->index, i, f.name) >= 0)
            return parse_fail_cat(p, pos, CLASS_NAME, 4, x->prelude.name, S(" declares `"), f.name, S("` twice"));
    }
    Parser q;
    TRY(parse_throwaway(p, k, &q));
    if (parse_only_functions(&q, x->prelude.name) == OK) return OK;
    if (!q.stopped) return STOP;
    Stop s = q.stop;
    Str message = s.message;
    Str name = x->prelude.name;
    bool names_it = false;
    if (name.len == 0) names_it = true;
    for (size_t i = 0; name.len > 0 && i + name.len <= message.len; i++) {
        if (str_eq(str_sub(message, i, i + name.len), name)) names_it = true;
    }
    if (names_it) {
        Str copy = {0};
        if (!arena_dup(p->arena, message, &copy)) return STOP;
        return parse_fail(p, parse_pos(s.line, s.column), s.cls, copy);
    }
    return parse_fail_cat(p, parse_pos(s.line, s.column), s.cls, 3, name, S(": "), message);
}

// Whether `e` is a literal: a string, a number, a boolean, or a list or map of
// them.
static inline bool parse_literal(const Expr *e) {
    switch (e->kind) {
    case EXPR_BOOLEAN:
    case EXPR_INT:
    case EXPR_STRING:
    case EXPR_EMPTY_TABLE:
        return true;
    case EXPR_LIST:
        for (size_t i = 0; i < e->as.list.len; i++) {
            if (!parse_literal(at(e->as.list, i))) return false;
        }
        return true;
    case EXPR_MAP:
        for (size_t i = 0; i < e->as.map.len; i++) {
            if (!parse_literal(at(e->as.map, i).value)) return false;
        }
        return true;
    default:
        return false;
    }
}

// Whether a `use`'s path names its library through a mount, `name:path`.
static inline bool parse_use_path_ok(Str path) {
    // An empty path may hold NULL, and memchr of NULL is undefined even for
    // a length of 0; it names no mount either way.
    if (path.len == 0) return false;
    const char *colon_at = mem_find_byte(path.ptr, ':', path.len);
    size_t colon = colon_at != NULL ? (size_t)(colon_at - path.ptr) : 0;
    if (colon == 0) return false;
    for (size_t i = 0; i < colon; i++) {
        uint8_t c = str_byte(path, i);
        if (!(lex_is_alpha(c) || lex_is_digit(c) || c == '_' || c == '-')) return false;
    }
    return colon + 1 < path.len && str_byte(path, colon + 1) != '/';
}

// Whether a `use`'s path is one beside the script's own file, `./` and then
// parts that are each a name: none empty, none `.` or `..`, no `:`. The host
// resolves it against the script's folder, so a recipe and its library load
// together wherever the recipe's file is.
static inline bool parse_use_beside_ok(Str path) {
    if (path.len <= 2 || !str_starts_with(path, S("./"))) return false;
    Str rest = str_sub(path, 2, path.len);
    size_t start = 0;
    for (size_t i = 0; i <= rest.len; i++) {
        if (i < rest.len && str_byte(rest, i) == ':') return false;
        if (i < rest.len && str_byte(rest, i) != '/') continue;
        Str part = str_sub(rest, start, i);
        if (part.len == 0 || str_eq(part, S(".")) || str_eq(part, S(".."))) return false;
        start = i + 1;
    }
    return true;
}

// Whether a `use`'s path is one a library may be named by: through a mount,
// `name:path`, or beside its user's file, `./` and then names.
static inline bool parse_use_path_named(Str path) {
    if (str_starts_with(path, S("./")) || str_starts_with(path, S("../"))) return parse_use_beside_ok(path);
    return parse_use_path_ok(path);
}

// The refusal of a `use`'s path that names no library the way a library is
// named, its text by the path's kind.
static inline STATUS_MUST_USE Status parse_use_path_refused(Parser *p, Pos pos, Str path) {
    if (str_starts_with(path, S("./")) || str_starts_with(path, S("../")))
        return parse_fail_cat(p, pos, CLASS_ARGUMENT, 3, S("`use(\""), path, S("\")`: a path beside the script's file is `./` and then names (`./items.shale`, `./sub/x.shale`), never `..`: a library outside the script's folder is named through a mount (`cookbook:c/items.shale`)"));
    return parse_fail_cat(p, pos, CLASS_ARGUMENT, 3, S("`use(\""), path, S("\")`: a library is named through a mount, `name:path` (`cookbook:roc/pinned.shale`), or beside the script's own file, `./name.shale`; never by an absolute path or the root's: a script runs from other repositories' roots"));
}

// A library's `use("path")` from the `use` on, `*path` its path; a path that
// names no library is refused.
static inline STATUS_MUST_USE Status parse_library_use(Parser *q, Str *path) {
    Pos pos = parse_here(q);
    TRY(parse_advance(q));
    Token t = {0};
    TRY(parse_expect(q, TAG_LPAREN, S("`(` after `use`: `use(\"cookbook:c/items.shale\")`"), &t));
    if (q->tok.tag != TAG_STRING) return parse_fail(q, parse_here(q), CLASS_SYNTAX, S("`use` takes one string literal, a library's path through a mount: `use(\"cookbook:roc/pinned.shale\")`"));
    *path = q->tok.text;
    TRY(parse_advance(q));
    TRY(parse_expect(q, TAG_RPAREN, S("`)` after the library's path: `use` takes one"), &t));
    if (!parse_use_path_named(*path)) return parse_use_path_refused(q, pos, *path);
    return OK;
}

// A library's source from its start: its `use`s, then functions and
// `const`s to its end.
static inline STATUS_MUST_USE Status parse_library_source(Parser *q, size_t k) {
    const ParseExtra *x = &at(q->extra, k - 1);
    size_t functions = 0;
    size_t consts = 0;
    bool past_uses = false;
    TRY(parse_advance(q));
    while (q->tok.tag != TAG_EOF) {
        Pos pos = parse_here(q);
        if (q->tok.tag == TAG_NAME && str_eq(q->tok.text, S("use"))) {
            if (past_uses) return parse_fail(q, pos, CLASS_SYNTAX, S("a library's `use`s come first, before its functions and `const`s, so its own see what they bring"));
            if (pos.column != 1) return parse_fail(q, pos, CLASS_SYNTAX, S("a library's `use`s each begin at the start of a line"));
            Str path = {0};
            TRY(parse_library_use(q, &path));
            continue;
        }
        past_uses = true;
        if (q->tok.tag != TAG_KW_FUNCTION && q->tok.tag != TAG_KW_CONST) return parse_fail_cat(q, pos, CLASS_SYNTAX, 2, S("a library holds only functions and `const`s, found "), parse_describe(q, q->tok));
        if (pos.column != 1) return parse_fail(q, pos, CLASS_SYNTAX, S("a library's functions and `const`s each begin at the start of a line"));
        if (q->tok.tag == TAG_KW_FUNCTION) {
            TRY(parse_function(q, pos));
            functions++;
            continue;
        }
        TRY(parse_advance(q));
        Token name = {0};
        TRY(parse_expect(q, TAG_NAME, S("a name after `const`"), &name));
        if (q->tok.tag != TAG_ASSIGN) return parse_fail(q, parse_here(q), CLASS_SYNTAX, S("a `const` needs its value: `const NAME = ...`"));
        TRY(parse_advance(q));
        Expr *value = NULL;
        TRY(parse_expr(q, &value));
        if (!parse_literal(value)) return parse_fail_cat(q, pos, CLASS_REFUSED, 3, S("a library's `const "), name.text, S("` is a literal (a string, a number, a boolean, or a list or map of them): a library runs nothing and reads no launch value where it is used"));
        TRY(ParseStrVec_push(&q->consts, name.text));
        TRY(ParseOwnerVec_push(&q->const_owner, k));
        consts++;
    }
    // The index found each by the start of its line; a long string's line
    // that begins `function ` or `const ` would be one it finds and the parse
    // does not.
    if (functions != x->index.len || consts != x->library.consts.len)
        return parse_fail(q, parse_pos(1, 1), CLASS_SYNTAX, S("a line inside a long string begins `function ` or `const `, which marks a library's own: begin it otherwise"));
    return OK;
}

// Checks library `k` where it is used, in a parse of its own thrown away
// after. A failure is a stop at the `use` (by its `path` as written), naming
// the library's line.
static inline STATUS_MUST_USE Status parse_check_library(Parser *p, size_t k, Pos pos, Str path) {
    Parser q;
    TRY(parse_throwaway(p, k, &q));
    if (parse_library_source(&q, k) == OK) return OK;
    if (!q.stopped) return STOP;
    Str name = at(p->extra, k - 1).prelude.name;
    bool refused = false;
    Str line = parse_num(p, q.stop.line, &refused);
    Str column = parse_num(p, q.stop.column, &refused);
    if (refused) return STOP;
    return parse_fail_cat(p, pos, q.stop.cls, 10, S("`use(\""), path, S("\")`: "), name, S(":"), line, S(":"), column, S(": "), q.stop.message);
}

// What a name of a library's already is here, or "" when it is nothing yet:
// a builtin, the language's own, a prelude's function, another library's, the
// script's function or local, or the library's own twice. `self` is the
// library's own place among the preludes when it is in already (one a
// library brought, which the script now `use`s), else 0.
static inline STATUS_MUST_USE Status parse_library_name_was(Parser *p, Str path, size_t self, PreludeFunctions functions, PreludeFunctions consts, bool is_const, size_t i, Str *was) {
    Str name = is_const ? at(consts, i).name : at(functions, i).name;
    Builtin b = {0};
    *was = S("");
    if (ast_builtin_named(name, &b)) {
        *was = S("a builtin");
        return OK;
    }
    if (str_eq(name, S("attempt")) || str_eq(name, S("use")) || parse_lua_name(name).len > 0) {
        *was = S("the language's own");
        return OK;
    }
    if (parse_index_at(p->core_index, name) >= 0) {
        *was = S("the prelude's");
        return OK;
    }
    Message m;
    message_init(&m, p->arena);
    for (size_t k = 0; k < p->extra.len; k++) {
        const ParseExtra *e = &at(p->extra, k);
        if (k + 1 == self) continue; // skip: the library's own names
        if (parse_index_at(e->index, name) < 0 && !(e->is_library && parse_index_at(e->library.consts, name) >= 0)) continue;
        message_str(&m, e->prelude.name);
        message_str(&m, S("'s"));
        if (e->is_library) {
            message_str(&m, S(", by the `use` at line "));
            message_u64(&m, e->library.use_line);
        }
        if (m.s != OK) return STOP;
        *was = buf_view(&m.b);
        return OK;
    }
    uint32_t fi = 0;
    if (ParseFunctionNames_get(&p->function_names, name, &fi)) {
        message_str(&m, S("the script's function at line "));
        message_u64(&m, at(p->functions, fi).pos.line);
        if (m.s != OK) return STOP;
        *was = buf_view(&m.b);
        return OK;
    }
    if (parse_lookup(p, name) >= 0) {
        *was = S("a local or `const` of the script above this line");
        return OK;
    }
    bool twice = parse_index_before(functions, is_const ? functions.len : i, name) >= 0 || (is_const && parse_index_before(consts, i, name) >= 0);
    if (twice) {
        message_str(&m, path);
        message_str(&m, S("'s own, twice"));
        if (m.s != OK) return STOP;
        *was = buf_view(&m.b);
    }
    return OK;
}

// Refuses a library's name that is already something here, naming both places:
// the `use` by its `path` as written, the library's line by its `name`;
// `self` as parse_library_name_was takes it.
static inline STATUS_MUST_USE Status parse_library_names(Parser *p, Pos pos, Str path, Str name, size_t self, PreludeFunctions functions, PreludeFunctions consts) {
    for (int kind = 0; kind < 2; kind++) {
        PreludeFunctions list = kind == 0 ? functions : consts;
        for (size_t i = 0; i < list.len; i++) {
            Str was = {0};
            TRY(parse_library_name_was(p, name, self, functions, consts, kind == 1, i, &was));
            if (was.len == 0) continue;
            bool refused = false;
            Str line = parse_num(p, at(list, i).line, &refused);
            if (refused) return STOP;
            return parse_fail_cat(p, pos, CLASS_NAME, 13, S("`use(\""), path, S("\")`: its "), kind == 0 ? S("function") : S("const"), S(" `"), at(list, i).name, S("` ("), name, S(":"), line, S(") is "), was, S(" already"));
        }
    }
    return OK;
}

// Binds each of library `k`'s `const`s on the `use`'s line: its literal parsed
// from the library, its name the script's from here on when `visible`, else
// one no script can write, so only the libraries that `use` it see it.
static inline STATUS_MUST_USE Status parse_library_consts(Parser *p, size_t k, Pos pos, bool visible) {
    const ParseExtra *x = &at(p->extra, k - 1);
    for (size_t i = 0; i < x->library.consts.len; i++) {
        PreludeFunction c = at(x->library.consts, i);
        Lexer saved_lexer = p->lexer;
        Token saved_tok = p->tok;
        bool saved_has_ahead = p->has_ahead;
        Token saved_ahead = p->ahead;
        lexer_init(&p->lexer, p->arena, x->prelude.source);
        p->lexer.at = c.at;
        p->lexer.line = c.line;
        p->has_ahead = false;
        p->in_prelude = k;
        // `const`, its name, `=`, then the value's first token.
        Status read = OK;
        for (int t = 0; t < 4 && read == OK; t++) read = parse_advance(p);
        Stmt s;
        parse_stmt_init(&s, pos, STMT_CONSTANT);
        if (read == OK) read = parse_expr(p, &s.as.constant.value);
        // The script's place, put back on every way out.
        p->in_prelude = PARSE_SCRIPT;
        p->lexer = saved_lexer;
        p->tok = saved_tok;
        p->has_ahead = saved_has_ahead;
        p->ahead = saved_ahead;
        TRY(read);
        Str local = c.name;
        if (!visible) {
            Message m;
            message_init(&m, p->arena);
            message_str(&m, c.name);
            message_str(&m, S(" (a library's, which the script does not `use`)"));
            if (m.s != OK) return STOP;
            local = buf_view(&m.b);
        }
        TRY(parse_declare(p, local, pos, &s.as.constant.slot));
        at(p->frame.locals, p->frame.locals.len - 1).constant = true;
        if (p->consts.len == UINT16_MAX) return parse_fail(p, pos, CLASS_SYNTAX, S("too many constants"));
        s.as.constant.index = (uint16_t)p->consts.len;
        TRY(ParseStrVec_push(&p->consts, c.name));
        TRY(ParseOwnerVec_push(&p->const_owner, k));
        TRY(ParseStmtVec_push(&p->stmts, s));
    }
    return OK;
}

// The library already loaded that is the file `f` (by its device and inode
// when the host says them, else by its name), its place among the preludes,
// or 0.
static inline size_t parse_library_loaded(const Parser *p, const ParseLibraryFile *f) {
    for (size_t k = 1; k <= p->extra.len; k++) {
        const ParseExtra *x = &at(p->extra, k - 1);
        if (!x->is_library) continue; // skip: a prelude is no library
        bool known = f->device != 0 || f->inode != 0;
        if (known && x->library.device == f->device && x->library.inode == f->inode) return k;
        if (str_eq(x->prelude.name, f->name)) return k;
    }
    return 0;
}

// The libraries on their way in, each `use`d by the one before it: the
// loop a `use` would close is refused, naming them.
VEC_DEFINE(ParseBringing, ParseLibraryFile)

// The paths library `source` `use`s, from its first lines; a line that is
// no `use` ends them. Read in a parse of their own, thrown away after: what
// is wrong with them is the library's check's to say.
static inline STATUS_MUST_USE Status parse_library_uses(Parser *p, Str source, ParseStrVec *out) {
    *out = ParseStrVec_make(p->arena);
    Parser q;
    parse_init(&q, p->arena, source, p->max_nesting);
    if (parse_advance(&q) != OK) return q.stopped ? OK : STOP;
    while (q.tok.tag == TAG_NAME && str_eq(q.tok.text, S("use"))) {
        Str path = {0};
        if (parse_library_use(&q, &path) != OK) return q.stopped ? OK : STOP;
        TRY(ParseStrVec_push(out, path));
    }
    return OK;
}

static inline STATUS_MUST_USE Status parse_bring(Parser *p, Pos pos, Str from, Str path, bool for_script, ParseBringing *on_way, size_t *k_out);

// Library `k` and each library it `use`s, which come in first (`*uses`
// their places), `on_way` the libraries already on their way in.
static inline STATUS_MUST_USE Status parse_bring_uses(Parser *p, Pos pos, const ParseLibraryFile *f, ParseBringing *on_way, ParseUses *uses) {
    ParseStrVec paths;
    TRY(parse_library_uses(p, f->source, &paths));
    size_t *places = ARENA_ARRAY(p->arena, size_t, paths.len);
    if (paths.len > 0 && places == NULL) return STOP;
    ParseUses got = {places, paths.len};
    if (on_way->len == PARSE_LIBRARIES_MAX) return parse_fail(p, pos, CLASS_ARGUMENT, S("`use`: libraries `use`d by libraries more than 16 deep"));
    TRY(ParseBringing_push(on_way, *f));
    for (size_t i = 0; i < paths.len; i++) TRY(parse_bring(p, pos, f->name, at(paths, i), false, on_way, &at(got, i)));
    on_way->len--;
    *uses = got;
    return OK;
}

// The refusal of a `use` of `f`, which is on its way in already: the
// loop, each library named.
static inline STATUS_MUST_USE Status parse_bring_loop(Parser *p, Pos pos, const ParseBringing *on_way, size_t from, const ParseLibraryFile *f) {
    Message m;
    message_init(&m, p->arena);
    message_str(&m, S("`use`: libraries that `use` each other in a loop: "));
    for (size_t i = from; i < on_way->len; i++) {
        message_str(&m, at(*on_way, i).name);
        message_str(&m, S(" uses "));
    }
    message_str(&m, f->name);
    if (m.s != OK) return STOP;
    return parse_fail(p, pos, CLASS_REFUSED, buf_view(&m.b));
}

// Brings the library `path` names, `use`d by the library `from` (by its
// name) or by the script (""), into the parse, its `const`s bound at the
// script's `use` on `pos`'s line, and gives its place. One already in is
// not read in again: the script's own `use` of one only a library brought
// makes its names the script's here, and the script's second `use` of one
// is refused.
static inline STATUS_MUST_USE Status parse_bring(Parser *p, Pos pos, Str from, Str path, bool for_script, ParseBringing *on_way, size_t *k_out) {
    Str why = S("");
    ParseLibraryFile f;
    memset(&f, 0, sizeof f);
    bool got = false;
    TRY(p->loader.load(p->loader.ctx, p->arena, from, path, &why, &f, &got));
    if (!got) return parse_fail_cat(p, pos, CLASS_FILE_SYSTEM, 4, S("`use(\""), path, S("\")`: "), why);
    if (f.name.len == 0) f.name = path;
    bool known = f.device != 0 || f.inode != 0;
    for (size_t i = 0; i < on_way->len; i++) {
        const ParseLibraryFile *w = &at(*on_way, i);
        bool same = known ? w->device == f.device && w->inode == f.inode : str_eq(w->name, f.name);
        if (same) return parse_bring_loop(p, pos, on_way, i, &f);
    }
    size_t have = parse_library_loaded(p, &f);
    if (have > 0) {
        *k_out = have;
        ParseExtra *x = &at(p->extra, have - 1);
        if (!for_script) return OK;
        if (x->library.script_used) {
            bool refused = false;
            Str line = parse_num(p, x->library.use_line, &refused);
            if (refused) return STOP;
            return parse_fail_cat(p, pos, CLASS_NAME, 4, S("`use(\""), path, S("\")` again: it is used at line "), line);
        }
        TRY(parse_library_names(p, pos, path, x->prelude.name, have, x->index, x->library.consts));
        x->library.script_used = true;
        x->library.use_line = pos.line;
        return parse_library_consts(p, have, pos, true);
    }
    ParseUses uses = {NULL, 0};
    TRY(parse_bring_uses(p, pos, &f, on_way, &uses));
    if (p->extra.len == p->extra_cap) {
        bool refused = false;
        Str most = parse_num(p, PARSE_LIBRARIES_MAX, &refused);
        if (refused) return STOP;
        return parse_fail_cat(p, pos, CLASS_ARGUMENT, 4, S("`use(\""), path, S("\")`: more than "), most, S(" libraries"));
    }
    // Indexed as a prelude is: each `function` and `const` from the start of
    // its line.
    PreludeFunctions functions;
    PreludeFunctions consts;
    TRY(parse_index(p->arena, f.source, parse_next_function, &functions));
    TRY(parse_index(p->arena, f.source, parse_next_const, &consts));
    TRY(parse_library_names(p, pos, path, f.name, 0, functions, consts));
    ParseExtra x = {0};
    memset(&x, 0, sizeof x);
    x.prelude.name = f.name;
    x.prelude.source = f.source;
    x.index = functions;
    TRY(parse_slots(p->arena, functions.len, &x.loaded));
    x.is_library = true;
    x.library.use_line = pos.line;
    x.library.consts = consts;
    x.library.uses = uses;
    x.library.script_used = for_script;
    x.library.device = f.device;
    x.library.inode = f.inode;
    size_t k = p->extra.len + 1;
    p->extra.len = k;
    at(p->extra, k - 1) = x;
    TRY(parse_check_library(p, k, pos, path));
    *k_out = k;
    return parse_library_consts(p, k, pos, for_script);
}

// `use("mount:path.shale")` or `use("./path.shale")`, beside the script's
// file: reads the library through the host's `ParseLoader`, and the
// libraries it `use`s before it, checks each, and adds each after the
// preludes, so its functions load at their first call as a prelude's do.
// Their `const`s are bound here.
static inline STATUS_MUST_USE Status parse_use_statement(Parser *p, Pos pos, Stmt *out) {
    if (p->in_function || p->frame.depth > 1) return parse_fail(p, pos, CLASS_REFUSED, S("`use` is a top-level statement only: a library's names are the whole script's, from its line on"));
    TRY(parse_advance(p));
    TRY(parse_advance(p));
    if (p->tok.tag != TAG_STRING) return parse_fail(p, parse_here(p), CLASS_SYNTAX, S("`use` takes one string literal, a library's path through a mount: `use(\"cookbook:roc/pinned.shale\")`"));
    Str path = p->tok.text;
    TRY(parse_advance(p));
    Token t = {0};
    TRY(parse_expect(p, TAG_RPAREN, S("`)` after the library's path: `use` takes one"), &t));
    if (p->loader.load == NULL) return parse_fail(p, pos, CLASS_HOST, S("`use`: this host loads no library"));
    if (!parse_use_path_named(path)) return parse_use_path_refused(p, pos, path);
    size_t from = p->stmts.len;
    Stmt s;
    parse_stmt_init(&s, pos, STMT_DO);
    ParseBringing on_way = ParseBringing_make(p->arena);
    size_t k = 0;
    Status bound = parse_bring(p, pos, S(""), path, true, &on_way, &k);
    if (bound == OK) bound = parse_take_stmts(p, from, &s.as.do_);
    // The statements' stack, put back on every way out.
    p->stmts.len = from;
    TRY(bound);
    *out = s;
    return OK;
}

#endif

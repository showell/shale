// vm.c: runs a script's compiled ops (compile.h) on a run (run.h): the operand
// stack, the frames and a loop that never recurses. An `attempt` is a frame
// marked with its answer: a stop that is not a budget's unwinds to the
// innermost such frame, and the answer says what it was. Here too are the
// builtins' table and the copy a `yield` makes. A program includes it after
// builtins.c and builtins_text.c.

// ── the builtins' table ──

typedef struct {
    uint8_t at_least;
    uint8_t at_most;
    // NULL for `print`, the VM's own op, which never reaches builtins_call.
    BuiltinImpl impl;
} BuiltinSpec;

SLICE_TYPE(BuiltinSpecs, const BuiltinSpec);

// Every builtin's arity, in ast.h's order, and its function.
static BuiltinSpecs builtin_specs(void) {
    static const BuiltinSpec specs[] = {
        {1, 1, builtin_ls},             // ls
        {1, 1, builtin_stat},           // stat
        {1, 1, builtin_exists},         // exists
        {1, 1, builtin_is_dir},         // is_dir
        {1, 3, builtin_read},           // read
        {2, 2, builtin_read_or},        // read_or
        {1, 3, builtin_read_lines},     // read_lines
        {2, 2, builtin_line_at},        // line_at
        {2, 2, builtin_grep},           // grep
        {1, 3, builtin_count_lines},    // count_lines
        {2, 4, builtin_count_in},       // count_in
        {2, 4, builtin_find_in},        // find_in
        {2, 2, builtin_replace},        // replace
        {2, 2, builtin_append},         // append
        {1, 1, builtin_mkdir},          // mkdir
        {1, 1, builtin_remove},         // remove
        {1, 1, builtin_remove_tree},    // remove_tree
        {1, 2, builtin_walk},           // walk
        {2, 4, builtin_edit},           // edit
        {2, 2, builtin_split},          // split
        {2, 2, builtin_join},           // join
        {2, 2, builtin_starts_with},    // starts_with
        {2, 2, builtin_ends_with},      // ends_with
        {2, 2, builtin_contains},       // contains
        {2, 3, builtin_find},           // find
        {2, 3, builtin_sub},            // sub
        {1, 1, builtin_bad_utf8},       // bad_utf8
        {1, 1, builtin_trim},           // trim
        {1, 1, builtin_trim_start},     // trim_start
        {1, 1, builtin_trim_end},       // trim_end
        {1, 1, builtin_upper},          // upper
        {1, 1, builtin_lower},          // lower
        {1, 1, builtin_tostring},       // tostring
        {1, 1, builtin_tonumber},       // tonumber
        {1, 1, builtin_parse_int},      // parse_int
        {1, 1, builtin_lines},          // lines
        {1, 1, builtin_words},          // words
        {2, 2, builtin_like},           // like
        {2, 2, builtin_rep},            // rep
        {3, 4, builtin_substitute},     // substitute
        {1, 4, builtin_path},           // path
        {2, 2, builtin_match_path},     // match_path
        {1, 1, builtin_basename},       // basename
        {1, 1, builtin_is_name},        // is_name
        {2, 2, builtin_strip_suffix},   // strip_suffix
        {3, 3, builtin_between},        // between
        {2, 3, builtin_re_find},        // re_find
        {2, 3, builtin_re_match},       // re_match
        {3, 4, builtin_re_replace},     // re_replace
        {2, 3, builtin_re_find_all},    // re_find_all
        {2, 4, builtin_min},            // min
        {2, 4, builtin_max},            // max
        {1, 1, builtin_abs},            // abs
        {1, 1, builtin_date},           // date
        {1, 1, builtin_seconds},        // seconds
        {1, 1, builtin_human},          // human
        {2, 2, builtin_pad},            // pad
        {2, 2, builtin_table},          // table
        {2, 2, builtin_push},           // push
        {1, 1, builtin_pop},            // pop
        {1, 3, builtin_sort},           // sort
        {1, 1, builtin_keys},           // keys
        {2, 2, builtin_has_key},        // has_key
        {2, 3, builtin_get},            // get
        {1, 1, builtin_count},          // count
        {1, 1, builtin_reverse},        // reverse
        {2, 2, builtin_take},           // take
        {2, 2, builtin_last},           // last
        {2, 2, builtin_same},           // same
        {0, 0, builtin_now},            // now
        {1, 2, builtin_arg},            // arg
        {0, 0, builtin_arg_names},      // arg_names
        {1, 1, builtin_fail},           // fail
        {1, 4, builtin_host},           // host
        {0, 0, builtin_budget},         // budget
        {0, 0, builtin_call_bytes},     // call_bytes
        {0, 0, builtin_yield},          // yield
        {0, 255, NULL},                 // print, the VM's own op
    };
    // Sized by its specs: sized by the enum, a spec left out would be
    // zero-filled, a builtin of no arguments and no function.
    _Static_assert(sizeof specs / sizeof *specs == BUILTIN_COUNT_OF, "a spec for every builtin");
    BuiltinSpecs all = {specs, BUILTIN_COUNT_OF};
    return all;
}

// Whether builtin `b` changes the file system: what a background run refuses.
static bool builtin_changes_files(Builtin b) {
    return b == BUILTIN_REPLACE || b == BUILTIN_APPEND || b == BUILTIN_MKDIR || b == BUILTIN_REMOVE || b == BUILTIN_REMOVE_TREE || b == BUILTIN_EDIT;
}

static STATUS_MUST_USE Status builtins_too_many(Run *r, Pos pos, Builtin b) {
    return run_failf(r, pos, CLASS_ARGUMENT, "`{s}` takes at most {d} arguments", S("`"), builtin_name(b), S("` takes at most "), run_unum(r, at(builtin_specs(), (size_t)b).at_most), S(" arguments"));
}

// Calls builtin `b` after counting its arguments against its spec.
static STATUS_MUST_USE Status builtins_call(Run *r, Pos pos, Builtin b, ConstValues args, Value *out) {
    const BuiltinSpec *s = &at(builtin_specs(), (size_t)b);
    if (builtin_changes_files(b)) r->tried_change = true;
    if (args.len < s->at_least || args.len > s->at_most) {
        Str name = builtin_name(b);
        Str plural = s->at_least == 1 ? S("") : S("s");
        if (s->at_least == s->at_most) return run_failf(r, pos, CLASS_ARGUMENT, "`{s}` takes {d} argument{s}, given {d}", S("`"), name, S("` takes "), run_unum(r, s->at_least), S(" argument"), plural, S(", given "), run_unum(r, args.len));
        return run_failf(r, pos, CLASS_ARGUMENT, "`{s}` takes {d} to {d} arguments, given {d}", S("`"), name, S("` takes "), run_unum(r, s->at_least), S(" to "), run_unum(r, s->at_most), S(" arguments, given "), run_unum(r, args.len));
    }
    if (s->impl == NULL) c_bug("vm: a call of `print`, the VM's own op, reached the builtins' table");
    return s->impl(r, pos, args, out);
}

// Whether `name` is a function of Shale's own preludes (the core's, the
// Linux's and git's), which the `── steps:` line counts as a builtin, and
// its name there, `grep_tree`; a repo's prelude, the user's and a library
// are the script's own code.
static bool vm_own_prelude_function(Str name, Str *shown) {
    Str prefix = S("the prelude's ");
    if (!str_starts_with(name, prefix)) prefix = S("the Linux prelude's ");
    if (!str_starts_with(name, prefix)) prefix = S("the git prelude's ");
    if (!str_starts_with(name, prefix)) return false;
    *shown = str_sub(name, prefix.len, name.len);
    return true;
}

// ── the copy at a yield ──

// The copy's bookkeeping, made fresh at each yield in an arena of its own:
// old table to its copy, and old string (where it starts and how long it is)
// to its copy, so a string or a table reached twice is copied once. Each key
// is the bytes of the old pointer (and length), as map.h keys by bytes.
typedef struct {
    Run *r;
    Pos pos;
    Arena *books;
    ValueMap seen_tables;
    ValueMap seen_strings;
    // Copies whose contents still point into the old arena: old, then new.
    ValueVec todo;
    uint64_t values;
    uint64_t bytes;
} Copier;

typedef struct {
    uintptr_t ptr;
    size_t len;
} StrKey;

static STATUS_MUST_USE Status copier_key(Copier *c, uintptr_t ptr, size_t len, Str *out) {
    StrKey *k = ARENA_NEW(c->books, StrKey);
    if (k == NULL) return run_machine_oom(c->r, c->pos);
    memset(k, 0, sizeof *k);
    k->ptr = ptr;
    k->len = len;
    Str s = {(const char *)k, sizeof *k};
    *out = s;
    return OK;
}

static STATUS_MUST_USE Status copier_string(Copier *c, Str s, Str *out) {
    Str key = {0};
    TRY(copier_key(c, (uintptr_t)s.ptr, s.len, &key));
    Value got;
    if (ValueMap_get(&c->seen_strings, key, &got)) {
        *out = got.as.string;
        return OK;
    }
    c->bytes += s.len;
    Str copy = {0};
    if (!arena_dup(c->r->ctx.values, s, &copy)) return run_budget_stop(&c->r->ctx, c->pos, BUDGET_KEPT);
    value_string(&got, copy);
    if (ValueMap_put(&c->seen_strings, key, got) != OK) return run_machine_oom(c->r, c->pos);
    *out = copy;
    return OK;
}

static STATUS_MUST_USE Status copier_table(Copier *c, Table *old, Table **out) {
    Str key = {0};
    TRY(copier_key(c, (uintptr_t)old, 0, &key));
    Value got;
    if (ValueMap_get(&c->seen_tables, key, &got)) {
        *out = got.as.table;
        return OK;
    }
    Table *t = ARENA_NEW(c->r->ctx.values, Table);
    if (t == NULL) return run_budget_stop(&c->r->ctx, c->pos, BUDGET_KEPT);
    t->kind = old->kind;
    t->list = ValueVec_make(c->r->ctx.values);
    t->map = ValueMap_make(c->r->ctx.values);
    value_table(&got, t);
    if (ValueMap_put(&c->seen_tables, key, got) != OK) return run_machine_oom(c->r, c->pos);
    Value ov;
    value_table(&ov, old);
    if (ValueVec_push(&c->todo, ov) != OK || ValueVec_push(&c->todo, got) != OK) return run_machine_oom(c->r, c->pos);
    *out = t;
    return OK;
}

// `v` in the fresh arena; a table's contents follow from `todo`.
static STATUS_MUST_USE Status copier_copy(Copier *c, Value *v) {
    c->values++;
    if (v->tag == VALUE_STRING) return copier_string(c, v->as.string, &v->as.string);
    if (v->tag == VALUE_TABLE) return copier_table(c, v->as.table, &v->as.table);
    return OK;
}

// Every pending table's contents copied, until the worklist is empty: a
// worklist, not recursion, so a list nested a million deep is copied in a loop.
static STATUS_MUST_USE Status copier_drain(Copier *c) {
    while (c->todo.len > 0) {
        Table *t = ValueVec_pop(&c->todo).as.table;
        Table *old = ValueVec_pop(&c->todo).as.table;
        // A list keeps exactly its capacity: a list literal half built when an
        // item's call yielded has reserved room for the rest, and the growth
        // rule's half again would grow a kept list at every yield.
        if (old->list.cap > 0) {
            Value *items = ARENA_ARRAY(c->r->ctx.values, Value, old->list.cap);
            if (items == NULL) return run_budget_stop(&c->r->ctx, c->pos, BUDGET_KEPT);
            t->list.ptr = items;
            t->list.cap = old->list.cap;
        }
        for (size_t i = 0; i < old->list.len; i++) {
            Value item = at(old->list, i);
            TRY(copier_copy(c, &item));
            if (ValueVec_push(&t->list, item) != OK) return run_budget_stop(&c->r->ctx, c->pos, BUDGET_KEPT);
        }
        for (size_t i = 0; i < ValueMap_len(&old->map); i++) {
            Str k = {0};
            TRY(copier_string(c, ValueMap_key_at(&old->map, i), &k));
            Value x = ValueMap_value_at(&old->map, i);
            TRY(copier_copy(c, &x));
            if (ValueMap_put(&t->map, k, x) != OK) return run_budget_stop(&c->r->ctx, c->pos, BUDGET_KEPT);
        }
    }
    return OK;
}

SLICE_TYPE(TableSlots, Table *);

// Replaces the run's values arena with a fresh one holding only what `slots`
// and the attempts' answers `outs` reach, with the run's consts. Each is
// updated in place to its copy. A step for each value and each 16 bytes of
// string; past the kept budget the run stops.
// DRAGON: use after free. The old arena goes back to the system here, so
// any pointer into it held outside these roots dangles: a builtin's buffer,
// the `..` chain's tail, a stop's message made before the yield.
// REMEDY: the VM yields only between ops, when the stack, the operands, the
// attempts' answers and the consts are all it holds; the tail is cleared
// below, and a stop the copy makes has its message in the fresh arena.
static STATUS_MUST_USE Status collect_run(Run *r, Pos pos, Values stack, Values operands, TableSlots outs) {
    r->collections++;
    Arena *values = r->ctx.values;
    Arena old = *values;
    arena_init(values, old.limit, old.refused);
    Arena books;
    arena_init(&books, r->ctx.budgets.machine_bytes, &r->ctx.refused);
    Copier c;
    memset(&c, 0, sizeof c);
    c.r = r;
    c.pos = pos;
    c.books = &books;
    c.seen_tables = ValueMap_make(&books);
    c.seen_strings = ValueMap_make(&books);
    c.todo = ValueVec_make(&books);
    // The effects go first, since the run reports them however it ends;
    // should even they not fit, the old arena is put back and the run stops
    // with what it had.
    if (r->files != NULL) {
        Effects kept = Effects_make(values);
        bool fits = Effects_reserve(&kept, r->files->effects.len) == OK;
        for (size_t i = 0; fits && i < r->files->effects.len; i++) {
            Effect e = at(r->files->effects, i);
            c.bytes += e.path.len;
            fits = arena_dup(values, e.path, &e.path) && Effects_push(&kept, e) == OK;
        }
        if (!fits) {
            arena_deinit(&books);
            arena_deinit(values);
            *values = old;
            return run_budget_stop(&r->ctx, pos, BUDGET_KEPT);
        }
        r->files->effects = kept;
        r->files->scan_buf.ptr = NULL;
        r->files->scan_buf.len = 0;
        r->files->walk = NULL;
    }
    Status s = OK;
    for (size_t i = 0; s == OK && i < stack.len; i++) s = copier_copy(&c, &at(stack, i));
    for (size_t i = 0; s == OK && i < operands.len; i++) s = copier_copy(&c, &at(operands, i));
    for (size_t i = 0; s == OK && i < outs.len; i++) {
        if (at(outs, i) != NULL) s = copier_table(&c, at(outs, i), &at(outs, i));
    }
    Value *consts = NULL;
    if (s == OK) {
        consts = ARENA_ARRAY(values, Value, r->consts_len);
        if (consts == NULL) s = run_budget_stop(&r->ctx, pos, BUDGET_KEPT);
    }
    if (s == OK) {
        Values from = {r->consts, r->consts_len};
        Values to = {consts, r->consts_len};
        for (size_t i = 0; s == OK && i < from.len; i++) {
            at(to, i) = at(from, i);
            // An unset const is nil, and nil is no value to count.
            if (at(to, i).tag != VALUE_NIL) s = copier_copy(&c, &at(to, i));
        }
        r->consts = consts;
    }
    if (s == OK) s = copier_drain(&c);
    arena_deinit(&books);
    // A stop's message, made in the fresh arena, outlives the old one.
    arena_deinit(&old);
    r->tail_ptr = NULL;
    r->tail_used = 0;
    r->tail_cap = 0;
    TRY(s);
    TRY(run_charge(r, pos, c.values + (c.bytes + BUILTIN_BYTES_PER_STEP - 1) / BUILTIN_BYTES_PER_STEP));
    if (values->held > r->ctx.budgets.kept_bytes) return run_budget_stop(&r->ctx, pos, BUDGET_KEPT);
    return OK;
}

// ── the machine ──

typedef struct {
    const CodeFunc *func;
    // Where the caller resumes.
    uint32_t ret_pc;
    // Its slots in the run's stack.
    size_t base;
    // The walk's depth where its body starts (the walker's `Run.walk`).
    uint32_t walk;
    // The operand stack's height below its call.
    size_t sp;
    // The caller's function name, put back when it ends.
    Str caller;
    // The answer table, when an `attempt` called this frame; NULL otherwise.
    Table *out;
    // The `attempt`'s place.
    Pos at;
} VmFrame;

VEC_DEFINE(VmFrameVec, VmFrame)

typedef struct {
    Run *r;
    const Code *code;
    ValueVec operands;
    VmFrameVec frames;
    uint32_t pc;
    // The top frame's `walk`, kept here for every op's enters.
    uint32_t walk;
    // For each function of the code, 1 when it is one of Shale's own
    // preludes' (vm_own_prelude_function), which spends steps as its own when
    // script code calls it.
    Bytes own;
    // How many frames there were with that function's frame on top, 0 while
    // the script's own code spends the steps.
    size_t spent_frame;
} Machine;

static inline RUN_HOT VmFrame *vm_frame(Machine *m) {
    return &at(m->frames, m->frames.len - 1);
}

static inline RUN_HOT Value *vm_slot(Machine *m, uint32_t s) {
    return &at(m->r->stack, m->r->base + s);
}

static inline RUN_HOT Value *vm_top(Machine *m) {
    return &at(m->operands, m->operands.len - 1);
}

static inline RUN_HOT Value vm_pop(Machine *m) {
    Value v = at(m->operands, m->operands.len - 1);
    m->operands.len--;
    return v;
}

// `v` pushed onto the operands, which never grow here: a frame reserves its
// function's deepest operand stack, `operands + 1`, when it is entered
// (vm_enter_frame, vm_main), and the compiler's count bounds every push of
// its body. The `at` of the spare room is the one compare, and a push past
// the reserve traps as a bug in the C. Its Status is always OK, kept so a
// caller's `return vm_push(...)` reads as every op's answer does.
static inline RUN_HOT STATUS_MUST_USE Status vm_push(Machine *m, Pos pos, const Value *v) {
    (void)pos;
    Values room = {m->operands.ptr, m->operands.cap};
    at(room, m->operands.len) = *v;
    m->operands.len++;
    return OK;
}

static inline RUN_HOT STATUS_MUST_USE Status vm_push_nil(Machine *m, Pos pos) {
    Value v;
    value_nil(&v);
    return vm_push(m, pos, &v);
}

// The top `n` operands, as a slice.
static ConstValues vm_args(Machine *m, size_t n) {
    ConstValues all = {m->operands.ptr, m->operands.len};
    ConstValues top = {all.ptr, 0};
    if (n > 0) top = SLICE_SUB(ConstValues, all, all.len - n, all.len);
    return top;
}

// The enters one at a time, when the run may not fit them all: each node's
// step, then its depth, checked in the walker's order.
static RUN_COLD STATUS_MUST_USE Status vm_enters_each(Machine *m, const VmOp *op) {
    Run *r = m->r;
    uint32_t walk = m->walk;
    const Budgets *b = &r->ctx.budgets;
    for (uint32_t k = op->enter; k < op->enter + op->enters; k++) {
        const VmEnter *e = &at(m->code->enters, k);
        r->steps++;
        if (r->steps > b->steps) return run_budget_stop(&r->ctx, e->pos, BUDGET_STEPS);
        if ((uint64_t)walk + e->depth >= b->depth) return run_budget_stop(&r->ctx, e->pos, BUDGET_DEPTH);
    }
    return OK;
}

// The walker's enters before an op's work: a step each, the steps budget and
// then the depth budget checked at each node; all at once when the run fits.
static inline STATUS_MUST_USE Status vm_enters(Machine *m, const VmOp *op) {
    Run *r = m->r;
    const Budgets *b = &r->ctx.budgets;
    if (op->enters <= run_sat_sub(b->steps, r->steps) && (uint64_t)m->walk + op->deepest < b->depth) {
        r->steps += op->enters;
        return OK;
    }
    return vm_enters_each(m, op);
}

// Function `fi` of the code, one of Shale's own preludes', spends the steps
// from here on as its own, its frame on top; out of line, as a call of one
// from script code is rare beside the ops.
static RUN_COLD void vm_steps_from(Machine *m, uint32_t fi) {
    Run *r = m->r;
    size_t by = 1 + BUILTIN_COUNT_OF + fi;
    at(r->spent, by).calls++;
    r->spent_by = by;
    r->spent_from = r->steps;
    m->spent_frame = m->frames.len;
}

// A frame for `func`, its `argc` arguments taken off the operand stack. Its
// walk starts `op->c` deeper than the caller's frame's.
static STATUS_MUST_USE Status vm_enter_frame(Machine *m, const VmOp *op, const CodeFunc *func, uint32_t argc, Table *out) {
    Run *r = m->r;
    size_t base = r->stack.len;
    if (ValueVec_reserve(&r->stack, func->frame) != OK) return run_machine_oom(r, op->pos);
    Value nil;
    value_nil(&nil);
    for (uint32_t k = 0; k < func->frame; k++) {
        if (ValueVec_push(&r->stack, nil) != OK) return run_machine_oom(r, op->pos);
    }
    ConstValues args = vm_args(m, argc);
    for (uint32_t k = 0; k < argc; k++) at(r->stack, base + k) = at(args, k);
    m->operands.len -= argc;
    if (ValueVec_reserve(&m->operands, (size_t)func->operands + 1) != OK) return run_machine_oom(r, op->pos);
    uint32_t caller_walk = vm_frame(m)->walk;
    Call call = {op->pos.line, op->pos.column, r->ctx.function};
    if (CallVec_push(&r->ctx.calls, call) != OK) return run_machine_oom(r, op->pos);
    VmFrame f = {func, m->pc, base, caller_walk + op->c, m->operands.len, r->ctx.function, out, op->pos};
    if (VmFrameVec_push(&m->frames, f) != OK) return run_machine_oom(r, op->pos);
    r->base = base;
    r->ctx.function = func->name;
    r->depth++;
    m->pc = func->entry;
    m->walk = vm_frame(m)->walk;
    // A function of Shale's own preludes, called from script code, spends
    // its steps as its own until its frame ends.
    if (r->spent_by == 0 && at(m->own, op->a) != 0) vm_steps_from(m, op->a);
    return OK;
}

// The steps back to the script's own code once the frame that spent them as
// its own is gone, `frames` frames left. Out of line, so the frames' paths
// carry only its test.
static RUN_COLD void vm_steps_back_now(Machine *m) {
    m->spent_frame = 0;
    run_steps_end(m->r);
}

static inline void vm_steps_back(Machine *m, size_t frames) {
    if (m->spent_frame > frames) vm_steps_back_now(m);
}

// Ends the top frame with `v`; `*more` false when it was the script's top
// level.
static STATUS_MUST_USE Status vm_leave(Machine *m, const Value *v, bool *more) {
    Run *r = m->r;
    VmFrame f = VmFrameVec_pop(&m->frames);
    *more = m->frames.len > 0;
    if (!*more) return OK;
    vm_steps_back(m, m->frames.len);
    r->stack.len = f.base;
    r->base = vm_frame(m)->base;
    m->walk = vm_frame(m)->walk;
    r->ctx.function = f.caller;
    r->depth = count_less_u32(r->depth, 1);
    (void)CallVec_pop(&r->ctx.calls);
    m->operands.len = f.sp;
    m->pc = f.ret_pc;
    if (f.out == NULL) return vm_push(m, f.at, v);
    Value answer;
    TRY(run_attempt_returned(r, f.at, f.out, v, &answer));
    return vm_push(m, f.at, &answer);
}

// Unwinds the current stop to the innermost `attempt` frame, unless it is a
// budget's. `*caught` says whether the run goes on.
static STATUS_MUST_USE Status vm_caught(Machine *m, bool *caught) {
    Run *r = m->r;
    *caught = false;
    Stop s = r->ctx.stop;
    if (s.cls == CLASS_BUDGET) return OK;
    size_t i = m->frames.len;
    while (i > 1) {
        i--;
        VmFrame f = at(m->frames, i);
        if (f.out == NULL) continue; // skip: a frame no `attempt` made, passed by
        m->frames.len = i;
        vm_steps_back(m, i);
        r->stack.len = f.base;
        r->base = vm_frame(m)->base;
        m->walk = vm_frame(m)->walk;
        r->ctx.function = f.caller;
        r->depth = (uint32_t)(i - 1);
        m->operands.len = f.sp;
        m->pc = f.ret_pc;
        r->ctx.stopped = false;
        Value answer;
        TRY(run_attempt_failed(r, f.at, f.out, &s, &answer));
        TRY(vm_push(m, f.at, &answer));
        // Cut only after the answer, which is made from the stop's whole trail.
        r->ctx.calls.len = i - 1;
        *caught = true;
        return OK;
    }
    return OK;
}

// The `yield()` op: every value the machine holds is a root.
static STATUS_MUST_USE Status vm_yield(Machine *m, Pos pos) {
    Run *r = m->r;
    Table **outs_buf = ARENA_ARRAY(r->machine, Table *, m->frames.len);
    if (outs_buf == NULL) return run_machine_oom(r, pos);
    TableSlots outs = {outs_buf, m->frames.len};
    for (size_t i = 0; i < outs.len; i++) at(outs, i) = at(m->frames, i).out;
    Values stack = {r->stack.ptr, r->stack.len};
    Values operands = {m->operands.ptr, m->operands.len};
    Status s = collect_run(r, pos, stack, operands, outs);
    for (size_t i = 0; i < outs.len; i++) at(m->frames, i).out = at(outs, i);
    arena_free(r->machine, outs_buf, outs.len * sizeof(Table *));
    return s;
}

static Str vm_for_what(uint32_t a) {
    if (a == 0) return S("a `for`'s start");
    if (a == 1) return S("a `for`'s end");
    return S("a `for`'s step");
}

// An operator on two integers, its answer in `*out`: false when it has
// none here (an overflow, a zero divisor, a `== nil`), for vm_binary to
// give it or its stop, `*out` then untouched. `out` may be where `a` was:
// both are read first.
static inline RUN_HOT bool vm_binary_int(BinOp bop, int64_t a, int64_t b, Value *out) {
    int64_t got = 0;
    switch (bop) {
    case BINOP_ADD:
    case BINOP_SUB:
    case BINOP_MUL:
    case BINOP_IDIV:
    case BINOP_MOD:
        if (!run_int_arith(bop, a, b, &got)) return false;
        value_int(out, got);
        return true;
    case BINOP_EQ: value_bool(out, a == b); return true;
    case BINOP_NE: value_bool(out, a != b); return true;
    case BINOP_LT: value_bool(out, a < b); return true;
    case BINOP_LE: value_bool(out, a <= b); return true;
    case BINOP_GT: value_bool(out, a > b); return true;
    case BINOP_GE: value_bool(out, a >= b); return true;
    default: return false;
    }
}

static RUN_COLD STATUS_MUST_USE Status vm_binary(Machine *m, const VmOp *op) {
    Run *r = m->r;
    Value rv = vm_pop(m);
    Value lv = vm_pop(m);
    BinOp bop = (BinOp)op->a;
    Value out;
    switch (bop) {
    case BINOP_ADD:
    case BINOP_SUB:
    case BINOP_MUL:
    case BINOP_IDIV:
    case BINOP_MOD: TRY(run_arith(r, op->pos, bop, &lv, &rv, &out)); break;
    case BINOP_EQ:
    case BINOP_NE: {
        bool eq = false;
        TRY(run_equal(r, op->pos, &lv, &rv, &eq));
        value_bool(&out, eq == (bop == BINOP_EQ));
        break;
    }
    case BINOP_EQ_NIL:
    case BINOP_NE_NIL: {
        bool both = lv.tag == VALUE_NIL && rv.tag == VALUE_NIL;
        value_bool(&out, both == (bop == BINOP_EQ_NIL));
        break;
    }
    case BINOP_LT:
    case BINOP_LE:
    case BINOP_GT:
    case BINOP_GE: TRY(run_compare(r, op->pos, bop, &lv, &rv, &out)); break;
    default: c_bug("vm: a binary op of an operator the compiler gives its own op");
    }
    return vm_push(m, op->pos, &out);
}

// `print(l)` of one list of strings: each on its own line, a step an item.
// A list holding anything but strings stops as any table does, before a
// line is written.
static RUN_COLD STATUS_MUST_USE Status vm_print_lines(Run *r, Pos place, const Value *list) {
    const Table *t = list->as.table;
    TRY(run_charge(r, place, t->list.len));
    for (size_t i = 0; i < t->list.len; i++) {
        if (at(t->list, i).tag == VALUE_STRING) continue;
        IntText it;
        Str text = {0};
        return builtin_scalar_text(r, place, list, &it, S("print"), &text);
    }
    for (size_t i = 0; i < t->list.len; i++) {
        TRY(run_write(r, place, at(t->list, i).as.string));
        TRY(run_write(r, place, S("\n")));
    }
    return OK;
}

// `print(m)` of one flat map: each key and its value on a line, a tab
// between, in the order the keys were first set, a step a key. A map holding
// a table stops as any table does, before a line is written.
static RUN_COLD STATUS_MUST_USE Status vm_print_map(Run *r, Pos place, const Value *map) {
    const Table *t = map->as.table;
    size_t n = table_count(t);
    TRY(run_charge(r, place, n));
    for (size_t i = 0; i < n; i++) {
        if (ValueMap_value_at(&t->map, i).tag != VALUE_TABLE) continue;
        IntText it;
        Str text = {0};
        return builtin_scalar_text(r, place, map, &it, S("print"), &text);
    }
    for (size_t i = 0; i < n; i++) {
        Value v = ValueMap_value_at(&t->map, i);
        IntText it;
        Str text = {0};
        TRY(builtin_scalar_text(r, place, &v, &it, S("print"), &text));
        TRY(run_write(r, place, ValueMap_key_at(&t->map, i)));
        TRY(run_write(r, place, S("\t")));
        TRY(run_write(r, place, text));
        TRY(run_write(r, place, S("\n")));
    }
    return OK;
}

static RUN_COLD STATUS_MUST_USE Status vm_print(Machine *m, const VmOp *op) {
    Run *r = m->r;
    ConstValues vals = vm_args(m, op->a);
    Positions places = {m->code->positions.ptr, m->code->positions.len};
    const Value *one = vals.len == 1 ? &at(vals, 0) : NULL;
    if (one != NULL && one->tag == VALUE_TABLE && one->as.table->kind == TABLE_MAP) {
        TRY(vm_print_map(r, at(places, op->b), one));
        m->operands.len -= op->a;
        return vm_push_nil(m, op->pos);
    }
    if (one != NULL && one->tag == VALUE_TABLE && one->as.table->kind == TABLE_LIST) {
        TRY(vm_print_lines(r, at(places, op->b), one));
        m->operands.len -= op->a;
        return vm_push_nil(m, op->pos);
    }
    for (size_t i = 0; i < vals.len; i++) {
        Pos place = at(places, op->b + i);
        if (i > 0) TRY(run_write(r, op->pos, S("\t")));
        IntText t;
        Str text = {0};
        TRY(builtin_scalar_text(r, place, &at(vals, i), &t, S("print"), &text));
        TRY(run_write(r, place, text));
    }
    TRY(run_write(r, op->pos, S("\n")));
    m->operands.len -= op->a;
    return vm_push_nil(m, op->pos);
}

// Runs one of the ops vm_run leaves to it, those whose work is rare or heavy
// (a table made, a call, a builtin, a print); `*done` set when the top level
// ended. It reads and sets `m->pc`, which vm_run keeps in step around it.
static RUN_COLD STATUS_MUST_USE Status vm_op(Machine *m, const VmOp *op, bool *done) {
    Run *r = m->r;
    const Code *code = m->code;
    switch (op->tag) {
    case OP_NEW_TABLE:
    case OP_LIST_BEGIN:
    case OP_MAP_BEGIN: {
        Table *t = NULL;
        TRY(run_new_table(r, op->pos, &t));
        if (op->tag == OP_LIST_BEGIN) {
            if (ValueVec_reserve(&t->list, op->a) != OK) return run_values_oom(r, op->pos);
            t->kind = TABLE_LIST;
        }
        if (op->tag == OP_MAP_BEGIN) t->kind = TABLE_MAP;
        Value v;
        value_table(&v, t);
        return vm_push(m, op->pos, &v);
    }
    case OP_LIST_ITEM: {
        Value v = vm_pop(m);
        if (v.tag == VALUE_NIL) return run_fail(&r->ctx, op->pos, CLASS_TYPE, S("a list cannot hold nil"));
        return run_list_push(r, op->pos, vm_top(m)->as.table, &v);
    }
    case OP_MAP_ENTRY: {
        Value v = vm_pop(m);
        if (v.tag == VALUE_NIL) return run_fail(&r->ctx, op->pos, CLASS_TYPE, S("a map cannot hold nil"));
        Pos place = at(code->positions, op->b);
        Str key = at(code->strings, op->a);
        TRY(run_charge(r, place, key.len));
        return run_map_put(r, place, vm_top(m)->as.table, key, &v);
    }
    case OP_UNARY: {
        Value v = vm_pop(m);
        Value out;
        TRY(run_unary(r, op->pos, (UnOp)op->a, &v, &out));
        return vm_push(m, op->pos, &out);
    }
    case OP_CONCAT: {
        ConstValues parts = vm_args(m, op->a);
        Positions all = {code->positions.ptr, code->positions.len};
        Positions places = SLICE_SUB(Positions, all, op->b, op->b + op->a);
        Value v;
        TRY(run_join_chain(r, op->pos, parts, places, &v));
        m->operands.len -= op->a;
        return vm_push(m, op->pos, &v);
    }
    case OP_BUILTIN: {
        ConstValues args = vm_args(m, op->b);
        Value v;
        // A builtin called from script code spends its steps as its own; one
        // called inside a prelude's function spends them as that function's.
        // A builtin never runs script code, so nothing inside it is counted.
        uint64_t from = r->steps;
        Status called = builtins_call(r, op->pos, (Builtin)op->a, args, &v);
        if (r->spent_by == 0) {
            StepsSpent *spent = &at(r->spent, 1 + (size_t)op->a);
            spent->steps += run_sat_sub(r->steps, from);
            spent->calls++;
        }
        TRY(called);
        m->operands.len -= op->b;
        return vm_push(m, op->pos, &v);
    }
    case OP_COLLECT:
        TRY(vm_yield(m, op->pos));
        return vm_push_nil(m, op->pos);
    case OP_PRINT: return vm_print(m, op);
    case OP_TOO_MANY: return builtins_too_many(r, op->pos, (Builtin)op->a);
    case OP_CALL_PREP:
        if (r->depth >= r->ctx.budgets.call_depth) return run_budget_stop(&r->ctx, op->pos, BUDGET_CALL_DEPTH);
        return OK;
    case OP_CALL: return vm_enter_frame(m, op, &at(code->functions, op->a), op->b, NULL);
    case OP_ATTEMPT: {
        Table *out = NULL;
        TRY(run_attempt_table(r, op->pos, &out));
        if (r->depth >= r->ctx.budgets.call_depth) return run_budget_stop(&r->ctx, op->pos, BUDGET_CALL_DEPTH);
        return vm_enter_frame(m, op, &at(code->functions, op->a), op->b, out);
    }
    case OP_RET:
    case OP_RET_NIL: {
        Value v;
        value_nil(&v);
        if (op->tag == OP_RET) v = vm_pop(m);
        bool more = false;
        TRY(vm_leave(m, &v, &more));
        *done = !more;
        return OK;
    }
    case OP_FOR_INT: return run_int_of(r, op->pos, vm_top(m), vm_for_what(op->a));
    case OP_FOR_NUM_INIT: {
        int64_t step = 1;
        if (op->b != 0) step = vm_pop(m).as.integer;
        int64_t to = vm_pop(m).as.integer;
        int64_t from = vm_pop(m).as.integer;
        if (step == 0) return run_fail(&r->ctx, op->pos, CLASS_ARGUMENT, S("a `for` with a step of 0 never ends"));
        value_int(vm_slot(m, op->a), from);
        value_int(vm_slot(m, op->a + 1), to);
        value_int(vm_slot(m, op->a + 2), step);
        return OK;
    }
    case OP_FOR_LIST_INIT: {
        Value l = vm_pop(m);
        Table *t = NULL;
        TRY(run_list_to_walk(r, op->pos, &l, &t));
        if (t == NULL) {
            m->pc = op->b;
            return OK;
        }
        size_t n = t->list.len;
        TRY(run_charge(r, at(code->positions, op->c), n));
        value_table(vm_slot(m, op->a), t);
        value_int(vm_slot(m, op->a + 1), (int64_t)n);
        value_int(vm_slot(m, op->a + 2), 0);
        return OK;
    }
    default: break;
    }
    c_bug("vm: an op vm_run's loop runs itself reached vm_op");
    // Never reached: TCC refuses a function that might return no value.
    return STOP;
}

// Runs ops until the top level ends or a stop no `attempt` catches. The ops
// every loop runs (the pushes, the loads and stores, the operators, the
// jumps, a `for`'s turn, an index) are done here, with the pc in a local;
// the rest go to vm_op, with `m->pc` set from it before and read back after,
// as a stop's unwinding reads and sets it too.
static STATUS_MUST_USE Status vm_run(Machine *m) {
    Run *r = m->r;
    const Code *code = m->code;
    uint32_t pc = m->pc;
    for (;;) {
        const VmOp *op = &at(code->ops, pc);
        pc++;
        Status s = OK;
        if (op->enters != 0) s = vm_enters(m, op);
        if (s == OK) {
            switch (op->tag) {
            case OP_NOP: break;
            case OP_PUSH_NIL: s = vm_push_nil(m, op->pos); break;
            case OP_PUSH_BOOL: {
                Value v;
                value_bool(&v, op->a != 0);
                s = vm_push(m, op->pos, &v);
                break;
            }
            case OP_PUSH_INT: {
                Value v;
                value_int(&v, at(code->ints, op->a));
                s = vm_push(m, op->pos, &v);
                break;
            }
            case OP_PUSH_STRING: {
                Value v;
                value_string(&v, at(code->strings, op->a));
                s = vm_push(m, op->pos, &v);
                break;
            }
            case OP_PUSH_LOCAL: {
                Value v = *vm_slot(m, op->a);
                s = vm_push(m, op->pos, &v);
                break;
            }
            case OP_PUSH_CONST: {
                // Set before it is read: the parser shows a const only below
                // its line.
                Values consts = {r->consts, r->consts_len};
                Value v = at(consts, op->a);
                s = vm_push(m, op->pos, &v);
                break;
            }
            case OP_POP: (void)vm_pop(m); break;
            case OP_STORE_LOCAL: *vm_slot(m, op->a) = vm_pop(m); break;
            case OP_STORE_CONST: {
                Value v = vm_pop(m);
                *vm_slot(m, op->a) = v;
                Values consts = {r->consts, r->consts_len};
                at(consts, op->b) = v;
                break;
            }
            case OP_INDEX_GET: {
                Value key = vm_pop(m);
                Value obj = vm_pop(m);
                Value v;
                s = run_get_index(r, op->pos, &obj, &key, &v);
                if (s == OK) s = vm_push(m, op->pos, &v);
                break;
            }
            case OP_INDEX_SET: {
                Value key = vm_pop(m);
                Value obj = vm_pop(m);
                Value v = vm_pop(m);
                s = run_set_index(r, op->pos, &obj, &key, &v);
                break;
            }
            case OP_BINARY: {
                size_t n = m->operands.len;
                Value *lv = &at(m->operands, n - 2);
                const Value *rv = &at(m->operands, n - 1);
                // The answer is written over the left operand, field by field:
                // a Value made on the stack and copied whole costs a stalled
                // load, its 16-byte read of two smaller writes.
                if (lv->tag == VALUE_INT && rv->tag == VALUE_INT && vm_binary_int((BinOp)op->a, lv->as.integer, rv->as.integer, lv)) {
                    m->operands.len = n - 1;
                    break;
                }
                s = vm_binary(m, op);
                break;
            }
            case OP_JUMP: pc = op->a; break;
            case OP_JUMP_FALSE: {
                Value v = vm_pop(m);
                if (!value_truthy(&v)) pc = op->a;
                break;
            }
            case OP_AND_JUMP:
            case OP_OR_JUMP: {
                bool truthy = value_truthy(vm_top(m));
                if (truthy == (op->tag == OP_OR_JUMP)) {
                    pc = op->a;
                } else {
                    (void)vm_pop(m);
                }
                break;
            }
            case OP_FOR_NUM_ITER: {
                int64_t i = vm_slot(m, op->a)->as.integer;
                int64_t to = vm_slot(m, op->a + 1)->as.integer;
                int64_t step = vm_slot(m, op->a + 2)->as.integer;
                if (!(step > 0 ? i <= to : i >= to)) {
                    pc = op->b;
                    break;
                }
                s = run_charge(r, op->pos, 1);
                if (s == OK) value_int(vm_slot(m, op->c), i);
                break;
            }
            case OP_FOR_NUM_NEXT: {
                int64_t i = vm_slot(m, op->a)->as.integer;
                int64_t step = vm_slot(m, op->a + 2)->as.integer;
                int64_t next = 0;
                // A step that would overflow ends the loop.
                if (int_add(i, step, &next)) {
                    value_int(vm_slot(m, op->a), next);
                    pc = op->b;
                } else {
                    pc = op->c;
                }
                break;
            }
            case OP_FOR_LIST_ITER: {
                int64_t i = vm_slot(m, op->a + 2)->as.integer;
                Table *t = vm_slot(m, op->a)->as.table;
                // A list `pop` shortened ends the loop at its new end.
                if (i >= vm_slot(m, op->a + 1)->as.integer || (uint64_t)i >= t->list.len) {
                    pc = op->b;
                    break;
                }
                s = run_charge(r, op->pos, 1);
                if (s != OK) break; // skip: `s` is the loop's answer, below
                *vm_slot(m, op->c) = at(t->list, (size_t)i);
                value_int(vm_slot(m, op->a + 2), i + 1);
                break;
            }
            default: {
                bool done = false;
                m->pc = pc;
                s = vm_op(m, op, &done);
                pc = m->pc;
                if (s == OK && done) return OK;
                break;
            }
            }
        }
        if (s == OK) continue;
        m->pc = pc;
        // A STOP with no stop recorded is an arena's refusal, and
        // run_values_oom aborts on one no arena made.
        if (!r->ctx.stopped) TRY(run_values_oom(r, op->pos));
        bool caught = false;
        TRY(vm_caught(m, &caught));
        if (!caught) return STOP;
        pc = m->pc;
    }
}

// Where the run's steps went, for the report's `── steps:` line: a prelude's
// function the run stopped inside counted to its stop, the script's own code
// given what the others leave, then the CLI_STEPS_TOP that spent the most,
// most first, a tie to the slot counted first. A run vm_main never set
// counting for spent them all in the script's own code.
static void vm_steps_top(Run *r, const Code *code, StepsTop *out) {
    memset(out, 0, sizeof *out);
    out->all = r->steps;
    StepsSpender *items = out->top;
    SLICE_TYPE(Spenders, StepsSpender);
    Spenders top = {items, CLI_STEPS_TOP};
    if (r->spent.len == 0) {
        if (r->steps == 0) return;
        at(top, 0).name = S("script");
        at(top, 0).steps = r->steps;
        out->top_len = 1;
        return;
    }
    run_steps_end(r);
    uint64_t others = 0;
    for (size_t k = 1; k < r->spent.len; k++) others += at(r->spent, k).steps;
    at(r->spent, 0).steps = run_sat_sub(r->steps, others);
    for (size_t k = 0; k < r->spent.len; k++) {
        StepsSpent s = at(r->spent, k);
        if (s.steps == 0) continue;
        size_t i = out->top_len;
        while (i > 0 && at(top, i - 1).steps < s.steps) i--;
        if (i == CLI_STEPS_TOP) continue;
        if (out->top_len < CLI_STEPS_TOP) out->top_len++;
        for (size_t j = out->top_len - 1; j > i; j--) at(top, j) = at(top, j - 1);
        StepsSpender one = {S("script"), s.steps, s.calls, k != 0};
        if (k >= 1 && k <= BUILTIN_COUNT_OF) one.name = builtin_name((Builtin)(k - 1));
        if (k > BUILTIN_COUNT_OF && !vm_own_prelude_function(at(code->functions, k - 1 - BUILTIN_COUNT_OF).name, &one.name)) c_bug("vm: steps spent by a function that is not of Shale's own preludes");
        at(top, i) = one;
    }
}

// The script's top level run whole: the consts first, then the main frame at
// the stack's foot.
static STATUS_MUST_USE Status vm_main(Run *r, const Code *code) {
    Pos at_main = r->program->main.pos;
    r->consts_len = r->program->const_names.len;
    r->consts = ARENA_ARRAY(r->ctx.values, Value, r->consts_len);
    if (r->consts == NULL) return run_values_oom(r, at_main);
    Values consts = {r->consts, r->consts_len};
    for (size_t k = 0; k < consts.len; k++) value_nil(&at(consts, k));
    Value nil;
    value_nil(&nil);
    for (uint32_t k = 0; k < code->main.frame; k++) {
        if (ValueVec_push(&r->stack, nil) != OK) return run_machine_oom(r, at_main);
    }
    r->base = 0;
    Machine m;
    memset(&m, 0, sizeof m);
    m.r = r;
    m.code = code;
    m.operands = ValueVec_make(r->machine);
    m.frames = VmFrameVec_make(r->machine);
    m.pc = code->main.entry;
    // A slot of steps for the script's own code, each builtin and each
    // function, and which functions are Shale's own preludes'.
    size_t spenders = 1 + BUILTIN_COUNT_OF + code->functions.len;
    StepsSpent *spent = ARENA_ARRAY(r->machine, StepsSpent, spenders);
    char *own = ARENA_ARRAY(r->machine, char, code->functions.len + 1);
    if (spent == NULL || own == NULL) return run_machine_oom(r, at_main);
    r->spent.ptr = spent;
    r->spent.len = spenders;
    for (size_t k = 0; k < spenders; k++) {
        at(r->spent, k).steps = 0;
        at(r->spent, k).calls = 0;
    }
    r->spent_by = 0;
    r->spent_from = 0;
    m.own.ptr = own;
    m.own.len = code->functions.len;
    for (size_t k = 0; k < m.own.len; k++) {
        Str shown = {0};
        at(m.own, k) = vm_own_prelude_function(at(code->functions, k).name, &shown) ? 1 : 0;
    }
    if (ValueVec_reserve(&m.operands, (size_t)code->main.operands + 1) != OK) return run_machine_oom(r, at_main);
    VmFrame top = {&code->main, 0, 0, 0, 0, S(""), NULL, at_main};
    if (VmFrameVec_push(&m.frames, top) != OK) return run_machine_oom(r, at_main);
    return vm_run(&m);
}

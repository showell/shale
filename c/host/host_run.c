// host_run.c: the Linux host's `run` and `sleep`: `run`'s options, the
// program started, its output streamed, and the answer.
//
// A program's output streams through the scrubber (host_run_secrets.c),
// then to the log, and to the keep (keep.c) or `whole`'s buffer, all in an
// arena of the stream's own capped at what is left of the run's arena
// budget, so a tail of 3 over a 10 GB log holds three lines; only the answer
// goes to the values' arena.
//
// Include host.c, host_confine.c, host_refusals.c, host_unconfined.c,
// host_write_gate.c and host_run_secrets.c first.

// The most a `sleep` waits in one call: ten minutes.
enum { HOST_SLEEP_MAX_MS = 600000 };

// What a failed program's output keeps in a budget's stop, from its end.
enum { HOST_BUDGET_STOP_OUTPUT = 2000 };

// ── the options ──

// What `run` keeps of the program's output, decided once where the options
// are read: the code below switches on it, and never asks which options were
// given.
typedef enum {
    // `head` and `tail` lines (or both), through the filters.
    HOST_KEEP_LINES,
    // `whole = N`: every byte, up to N.
    HOST_KEEP_WHOLE,
    // `stdout_secret`: stdout to the secret's file, stderr's last
    // HOST_SECRET_ERR_TAIL lines kept.
    HOST_KEEP_SECRET,
} HostKeepMode;

// `run`'s options, as the script gives them. An integer option not given is
// HOST_UNSET, a value option nil (a script's map never holds nil), and `env`
// and `secrets` empty. `before`, `after` and `nocase` are 0 or false unset.
typedef struct {
    uint64_t timeout_ms;
    // `re`, `not_re`, `want` and `stage`: strings.
    Value re;
    Value not_re;
    bool nocase;
    uint64_t before;
    uint64_t after;
    uint64_t head;
    uint64_t tail;
    uint64_t width;
    uint64_t whole;
    // `log` and `cwd`: strings. `stdin` and `stdout_secret`: checked at
    // their use.
    Value log;
    Value cwd;
    Value stdin_v;
    HostEnvOpt env;
    HostEnvOpt secrets;
    // Each a secret's path, its value put in the argv at `<secret NAME>`.
    HostEnvOpt secret_args;
    Value want;
    Value stdout_secret;
    bool secret_replace;
    // HOST_UNSET is no budget: no program's CPU time passes it.
    uint64_t cpu_budget_ms;
    Value stage;
    // The program's niceness, 0 to 19; HOST_UNSET leaves `shale`'s.
    uint64_t nice;
    // `cpus = {0}`: the CPUs the program runs on, each online, none twice,
    // never the timing CPU; `has_cpus` false leaves `shale`'s own.
    bool has_cpus;
    CpuMask cpus;
    // `timing = true`: the program run on CPUS_TIMING under the timing lock
    // (cpus.c), once CPU 1 is quiet.
    bool timing;
    // `unconfined = "tag: why"`: a `git push` run outside the Landlock
    // confinement (host_run_unconfined); nil for none.
    Value unconfined;
    // Decided from the keep options once they are read: then `head` and
    // `tail` are 0 unset, and `width` KEEP_WIDTH_DEFAULT.
    HostKeepMode keep;
} RunOpts;

// A string option the script gave, checked to be one, kept as its value.
static STATUS_MUST_USE Status host_str_value_opt(Run *r, Pos pos, Str who, Str k, const Value *x, Value *out) {
    Str unused = S("");
    TRY(host_str_opt(r, pos, who, k, x, &unused));
    *out = *x;
    return OK;
}

// Decides `o->keep` from the keep options the script gave, holding them to
// the mode's rules: `stdout_secret` takes no keep, filter or log; `whole`
// no filter or keep; and without either, `head` or `tail` is required. Then
// the sizes unset are made what the keep takes.
static STATUS_MUST_USE Status host_keep_decide(Run *r, Pos pos, RunOpts *o) {
    bool filtered = host_given(&o->re) || host_given(&o->not_re) || o->before > 0 || o->after > 0 || o->nocase;
    bool kept = o->head != HOST_UNSET || o->tail != HOST_UNSET;
    o->keep = host_given(&o->stdout_secret) ? HOST_KEEP_SECRET : o->whole != HOST_UNSET ? HOST_KEEP_WHOLE : HOST_KEEP_LINES;
    if (o->keep != HOST_KEEP_SECRET && o->secret_replace) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `secret_replace` is `stdout_secret`'s: it says a stored secret may be replaced"));
    switch (o->keep) {
    case HOST_KEEP_SECRET:
        if (o->whole != HOST_UNSET || filtered || kept || o->width != HOST_UNSET || host_given(&o->log)) {
            return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `stdout_secret` sends stdout to the secret alone, so it takes no keep, filter or log (`whole`, `head`, `tail`, `re`, `not_re`, `nocase`, `before`, `after`, `width`, `log`): its `out` is stderr's last {d} lines"), MESSAGE_ARGS(MESSAGE_FROM_HOST(S("20"))));
        }
        o->tail = HOST_SECRET_ERR_TAIL;
        break;
    case HOST_KEEP_WHOLE:
        if (filtered || kept) {
            return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `whole` keeps everything, and takes no filter or keep (`re`, `not_re`, `nocase`, `before`, `after`, `head`, `tail`)"));
        }
        break;
    case HOST_KEEP_LINES:
        if (!kept) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run` needs a keep: `head`, `tail` (or both), or `whole = N`: what to keep of the output is the script's to say"));
        break;
    }
    if ((o->before > 0 || o->after > 0) && !host_given(&o->re)) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `before` and `after` are a match's context, and need `re`"));
    if (o->head == HOST_UNSET) o->head = 0;
    if (o->tail == HOST_UNSET) o->tail = 0;
    if (o->width == HOST_UNSET) o->width = KEEP_WIDTH_DEFAULT;
    return OK;
}

// `run`'s `cpus`, a list of CPUs by number, into `*out`: one at least, each
// one the kernel has online, none twice. A CPU that is not there is refused
// here, naming the CPUs that are, rather than in the child, where the kernel
// would say only EINVAL.
static STATUS_MUST_USE Status host_cpus_opt(Run *r, Pos pos, const Value *x, CpuMask *out) {
    Str example = S("`cpus = {0}`");
    if (x->tag != VALUE_TABLE || x->as.table->kind == TABLE_MAP) return host_fail(r, pos, CLASS_TYPE, S("`run`'s `cpus` is a list of CPUs by number, {s}, not {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(example), MESSAGE_FROM_HOST(x->tag == VALUE_TABLE ? S("a map") : value_type_name(x))));
    Table *t = x->as.table;
    if (t->kind == TABLE_EMPTY || t->list.len == 0) return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `cpus` is empty: name a CPU at least, {s} (unset, a program runs on `shale`'s own)"), MESSAGE_ARGS(MESSAGE_FROM_HOST(example)));
    CpusOnline online;
    if (!cpus_online(&online)) return host_fail_plain(r, pos, CLASS_HOST, S("`run`'s `cpus`: /sys/devices/system/cpu/online does not read as a list of CPUs, so no CPU can be checked"));
    cpus_clear(out);
    for (size_t i = 0; i < t->list.len; i++) {
        const Value *v = &at(t->list, i);
        if (v->tag != VALUE_INT) return host_fail(r, pos, CLASS_TYPE, S("`run`'s `cpus`[{d}] is {s}, not a CPU's number"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_unum(r, i + 1)), MESSAGE_FROM_HOST(value_type_name(v))));
        int64_t cpu = v->as.integer;
        if (cpu < 0 || !cpus_has(&online.mask, (size_t)cpu)) return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `cpus` names CPU {d}, which this machine does not have online (its CPUs: {s})"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_num(r, cpu)), MESSAGE_FROM_HOST(online.text)));
        if (cpus_has(out, (size_t)cpu)) return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `cpus` names CPU {d} twice"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_num(r, cpu))));
        cpus_add(out, (size_t)cpu);
    }
    return OK;
}

// `timing` and `cpus` held to the timing lock's rules (cpus.c): `cpus` never
// names the timing CPU on a machine of more than one, which `timing = true`
// alone takes, and `timing` takes no `cpus`, needs a CPU 1 online and a
// `shale` that follows the lock.
static STATUS_MUST_USE Status host_timing_opts(Run *r, Pos pos, const RunOpts *o) {
    CpusOnline online;
    if (!(o->timing || o->has_cpus)) return OK;
    if (!cpus_online(&online)) return host_fail_plain(r, pos, CLASS_HOST, S("`run`'s `cpus` or `timing`: /sys/devices/system/cpu/online does not read as a list of CPUs, so no CPU can be checked"));
    bool several = cpus_count(&online.mask) > 1;
    if (o->timing && o->has_cpus) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `timing = true` puts the program on CPU 1 itself, and takes no `cpus`: drop the `cpus`"));
    if (!o->timing && several && cpus_has(&o->cpus, CPUS_TIMING)) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `cpus` names CPU 1, the timing CPU, which every run shares unless a timing holds the timing lock: a timing says `timing = true` (in place of `cpus`), which takes the lock and CPU 1 (host/cpus.c)"));
    if (!o->timing) return OK;
    if (!several) return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `timing`: this machine has one CPU online ({s}), so there is no quiet CPU to time on"), MESSAGE_ARGS(MESSAGE_FROM_HOST(online.text)));
    if (!cpus_has(&online.mask, CPUS_TIMING)) return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `timing`: this machine does not have CPU 1 online (its CPUs: {s}), the CPU a timing runs on"), MESSAGE_ARGS(MESSAGE_FROM_HOST(online.text)));
    if (!cpus_state.follows) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `timing`: this `shale` was started on fewer CPUs than the machine's (inside a timing, a `taskset` or a cgroup), so it does not follow the timing lock and cannot take it: start the timing from a `shale` on every CPU"));
    return OK;
}

// The timing lock taken for `run`'s `timing = true`, CPU 1 waited quiet
// (cpus.c's `cpus_timing_take`), into `*fd`, and the wait charged to the
// run's sleeps; a take that failed stops the run, saying why, the program
// not run.
static STATUS_MUST_USE Status host_timing_take(Host *h, Run *r, Pos pos, int *fd, uint64_t *waited) {
    CpusTaken t;
    cpus_timing_take(CPUS_QUIET_WAIT_MS, &t);
    h->time.sleep_ms += t.waited_ms;
    *waited = t.waited_ms;
    switch (t.took) {
    case CPUS_TAKEN:
        *fd = t.fd;
        return OK;
    case CPUS_NO_LOCK_FILE:
        return host_fail(r, pos, CLASS_HOST, S("`run`'s `timing`: the timing lock's file ({s}) does not open: {s}; a `shale` started outside any other's run makes it at its start (one inside a run is confined, and cannot), so run one there once, or name an existing file in SHALE_TIMING_LOCK; the program was not run"), MESSAGE_ARGS(MESSAGE_FROM_HOST(cpus_str(cpus_state.lock)), MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(t.err)))));
    case CPUS_LOCK_BUSY:
        return host_fail(r, pos, CLASS_HOST, S("`run`'s `timing`: another timing held the timing lock for all of {d} ms, so the program was not run; time it when the other is done"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_unum(r, t.waited_ms))));
    case CPUS_NOT_QUIET:
        return host_fail(r, pos, CLASS_HOST, S("`run`'s `timing`: CPU 1 was not quiet in {d} ms (busy {d}% of its last {d} ms, over the {d}% a timing takes): programs started before the lock took it still run there, and are waited out, never moved; the program was not run, so time it when the box's long jobs are done"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_unum(r, t.waited_ms)), MESSAGE_FROM_HOST(run_unum(r, t.busy_pct)), MESSAGE_FROM_HOST(run_unum(r, CPUS_QUIET_WINDOW_MS)), MESSAGE_FROM_HOST(run_unum(r, cpus_state.quiet_most_pct))));
    case CPUS_NO_TICKS:
        return host_fail_plain(r, pos, CLASS_HOST, S("`run`'s `timing`: /proc/stat does not read as CPU 1's ticks, so its quiet cannot be judged; the program was not run"));
    }
    return host_fail_plain(r, pos, CLASS_HOST, S("`run`'s `timing`: the take ended as no case says"));
}

// The options read, each held to its rules.
static STATUS_MUST_USE Status host_read_opts(Run *r, Pos pos, const Value *v, RunOpts *o) {
    memset(o, 0, sizeof *o);
    o->timeout_ms = HOST_UNSET;
    o->head = HOST_UNSET;
    o->tail = HOST_UNSET;
    o->width = HOST_UNSET;
    o->whole = HOST_UNSET;
    o->cpu_budget_ms = HOST_UNSET;
    o->nice = HOST_UNSET;
    value_nil(&o->re);
    value_nil(&o->not_re);
    value_nil(&o->log);
    value_nil(&o->cwd);
    value_nil(&o->stdin_v);
    value_nil(&o->want);
    value_nil(&o->stdout_secret);
    value_nil(&o->stage);
    value_nil(&o->unconfined);
    if (v->tag != VALUE_TABLE) return host_fail(r, pos, CLASS_TYPE, S("`run`'s options are a map, not {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(value_type_name(v))));
    Table *m = v->as.table;
    if (m->kind == TABLE_LIST) return host_fail_plain(r, pos, CLASS_TYPE, S("`run`'s options are a map, `{{timeout_ms = ..., tail = ...}}`, not a list"));
    Str who = S("run");
    for (size_t i = 0; i < ValueMap_len(&m->map); i++) {
        Str k = ValueMap_key_at(&m->map, i);
        Value x = ValueMap_value_at(&m->map, i);
        if (str_eq(k, S("timeout_ms"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->timeout_ms));
        } else if (str_eq(k, S("re"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->re));
        } else if (str_eq(k, S("not_re"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->not_re));
        } else if (str_eq(k, S("nocase"))) {
            TRY(host_bool_opt(r, pos, who, k, &x, &o->nocase));
        } else if (str_eq(k, S("before"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->before));
        } else if (str_eq(k, S("after"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->after));
        } else if (str_eq(k, S("head"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->head));
        } else if (str_eq(k, S("tail"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->tail));
        } else if (str_eq(k, S("width"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->width));
        } else if (str_eq(k, S("stdout_secret"))) {
            o->stdout_secret = x;
        } else if (str_eq(k, S("secret_replace"))) {
            TRY(host_bool_opt(r, pos, who, k, &x, &o->secret_replace));
        } else if (str_eq(k, S("whole"))) {
            if (x.tag != VALUE_INT) return host_fail(r, pos, CLASS_TYPE, S("`run`'s `whole` takes a byte limit, `whole = 65536`, not {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(value_type_name(&x))));
            TRY(host_int_opt(r, pos, who, k, &x, &o->whole));
        } else if (str_eq(k, S("log"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->log));
        } else if (str_eq(k, S("cwd"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->cwd));
        } else if (str_eq(k, S("stdin"))) {
            o->stdin_v = x;
        } else if (str_eq(k, S("env"))) {
            TRY(host_env_opt(r, pos, who, k, &x, false, &o->env));
        } else if (str_eq(k, S("secrets"))) {
            TRY(host_env_opt(r, pos, who, k, &x, true, &o->secrets));
        } else if (str_eq(k, S("secret_args"))) {
            TRY(host_env_opt(r, pos, who, k, &x, true, &o->secret_args));
        } else if (str_eq(k, S("want"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->want));
        } else if (str_eq(k, S("cpu_budget_ms"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->cpu_budget_ms));
        } else if (str_eq(k, S("stage"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->stage));
        } else if (str_eq(k, S("unconfined"))) {
            TRY(host_str_value_opt(r, pos, who, k, &x, &o->unconfined));
        } else if (str_eq(k, S("cpus"))) {
            TRY(host_cpus_opt(r, pos, &x, &o->cpus));
            o->has_cpus = true;
        } else if (str_eq(k, S("timing"))) {
            TRY(host_bool_opt(r, pos, who, k, &x, &o->timing));
        } else if (str_eq(k, S("nice"))) {
            TRY(host_int_opt(r, pos, who, k, &x, &o->nice));
            if (o->nice > 19) return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `nice` is 0 to 19 (19 the lowest priority), not {d}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_num(r, x.as.integer))));
        } else {
            return host_fail(r, pos, CLASS_ARGUMENT, S("`run` takes timeout_ms, re, not_re, nocase, before, after, head, tail, width, whole, log, cwd, stdin, env, secrets, secret_args, want, stdout_secret, secret_replace, cpu_budget_ms, stage, nice, cpus, timing and unconfined, not `{s}`"), MESSAGE_ARGS(MESSAGE_FROM_SCRIPT(k)));
        }
    }
    TRY(host_timing_opts(r, pos, o));
    if (o->timeout_ms == HOST_UNSET) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run` needs `timeout_ms`: how long the program may take is the script's to say"));
    if (host_given(&o->stage) && o->cpu_budget_ms == HOST_UNSET) return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s `stage` names the program in a `cpu_budget_ms` stop, and needs one"));
    return host_keep_decide(r, pos, o);
}

// ── `run` ──

// `run`'s `re` or `not_re`, compiled, as the keep matches it.
typedef struct {
    RegexProgram program;
    RegexScratch scratch;
} HostPattern;

static bool host_pattern_matches(void *ctx, Str line, uint64_t *work) {
    HostPattern *p = ctx;
    RegexSearched got = regex_search(&p->program, &p->scratch, line, UINT64_MAX);
    *work += got.positions * p->program.insts.len + (got.skipped + 15) / 16;
    return got.found;
}

static size_t host_count_lines(Str s) {
    size_t n = 0;
    for (size_t i = 0; i < s.len; i++) n += str_byte(s, i) == '\n';
    if (s.len > 0 && str_byte(s, s.len - 1) != '\n') n++;
    return n;
}

static Str host_ended_word(SpawnEnded e) {
    switch (e) {
    case SPAWN_EXIT: return S("exit");
    case SPAWN_TIMEOUT: return S("timeout");
    case SPAWN_SIGNAL: return S("signal");
    case SPAWN_INTERRUPTED: return S("interrupted");
    }
    c_bug("host_run: a program's end of no kind spawn.c says");
    // Never reached: TCC refuses a function that might return no value.
    return S("");
}

// The stop for a stream past what is left of the arena budget.
static STATUS_MUST_USE Status host_stream_over(Run *r, Pos pos, uint64_t most) {
    Buf m = buf_make(r->ctx.values);
    Status s = buf_lit(&m, "`run`: what it holds of the output is past the arena budget (");
    if (s == OK) s = buf_u64(&m, most);
    if (s == OK) s = buf_lit(&m, " bytes live): a smaller `before`, `head`, `tail` or `whole`");
    return host_budget_fail(r, pos, BUDGET_ARENA, &m, s, S("`run`: what it holds of the output is past the arena budget"));
}

// A budget's stop in place of `run`'s answer, saying how a program that also
// failed ended, and its output's end.
static STATUS_MUST_USE Status host_over_budget(Run *r, Pos pos, Str stage, uint64_t most, const SpawnOutcome *o, Str out) {
    Buf m = buf_make(r->ctx.values);
    Status s = buf_lit(&m, "`run`: stage `");
    if (s == OK) s = buf_str(&m, stage);
    if (s == OK) s = buf_lit(&m, "` took ");
    if (s == OK) s = buf_u64(&m, o->cpu_ms);
    if (s == OK) s = buf_lit(&m, " ms of CPU, over its `cpu_budget_ms` of ");
    if (s == OK) s = buf_u64(&m, most);
    if (s == OK) s = buf_lit(&m, " (");
    if (s == OK) s = buf_u64(&m, o->ms);
    if (s == OK) s = buf_lit(&m, " ms of wall time)");
    bool failed = o->ended != SPAWN_EXIT || o->code != 0;
    if (s == OK && failed) {
        s = buf_lit(&m, "; it also ended ");
        if (s == OK) s = buf_str(&m, host_ended_word(o->ended));
        if (s == OK && o->code != SPAWN_NO_CODE) s = buf_byte(&m, ' ');
        if (s == OK && o->code != SPAWN_NO_CODE) s = buf_u64(&m, (uint64_t)o->code);
        if (s == OK) s = buf_lit(&m, ", its output's end:\n");
        if (s == OK) s = buf_str(&m, str_sub(out, out.len > HOST_BUDGET_STOP_OUTPUT ? out.len - HOST_BUDGET_STOP_OUTPUT : 0, out.len));
    }
    return host_budget_fail(r, pos, BUDGET_CPU, &m, s, S("`run`: a stage is over its `cpu_budget_ms`"));
}

// What `run` holds while a program runs, released on every way out (a
// defer, in C): the stream's arena, the log, the secret's file and the
// Landlock ruleset.
typedef struct {
    Arena stream;
    bool has_stream;
    int log_fd;
    HostSecretFile secret;
    bool has_secret;
    int confine_fd;
    // The timing lock's file, held while a `timing = true` program runs; -1
    // for none.
    int timing_fd;
} HostRunHeld;

static void host_run_release(HostRunHeld *held) {
    if (held->has_secret) host_secret_discard(&held->secret);
    host_confine_close(&held->confine_fd);
    cpus_timing_release(&held->timing_fd);
    if (held->log_fd >= 0) close(held->log_fd);
    held->log_fd = -1;
    if (held->has_stream) arena_deinit(&held->stream);
    held->has_stream = false;
}

// `run`'s stdin: a string, or a `whole` run's result, whose `out` is the
// program's output whole. `*has` false for none.
static STATUS_MUST_USE Status host_run_stdin(Run *r, Pos pos, const RunOpts *o, bool *has, Str *out) {
    *has = false;
    if (!host_given(&o->stdin_v)) return OK;
    const Value *v = &o->stdin_v;
    if (v->tag == VALUE_STRING) {
        *has = true;
        *out = v->as.string;
        return OK;
    }
    if (v->tag != VALUE_TABLE) return host_fail(r, pos, CLASS_TYPE, S("`run`'s stdin is a string or a run's result, not {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(value_type_name(v))));
    Table *t = v->as.table;
    if (t->kind != TABLE_MAP) return host_fail_plain(r, pos, CLASS_TYPE, S("`run`'s stdin is a string or a run's result, not a list"));
    Value whole;
    Value got;
    if (ValueMap_get(&t->map, S("whole"), &whole) && whole.tag == VALUE_BOOL && whole.as.boolean && ValueMap_get(&t->map, S("out"), &got) && got.tag == VALUE_STRING) {
        *has = true;
        *out = got.as.string;
        return OK;
    }
    return host_fail_plain(r, pos, CLASS_ARGUMENT, S("`run`'s stdin is a kept result: its `out` is not the program's output (lines left out, lines cut); run it with `whole = N` to pipe it"));
}

// The answer's `argv`, `code`, `ended`, `ms` and `cpu_ms`.
static STATUS_MUST_USE Status host_run_answer(Run *r, Pos pos, SpawnStrs argv, const SpawnOutcome *o, Table **out) {
    Table *t = NULL;
    TRY(run_new_table(r, pos, &t));
    t->kind = TABLE_MAP;
    Table *list = NULL;
    TRY(run_new_table(r, pos, &list));
    list->kind = TABLE_LIST;
    for (size_t i = 0; i < argv.len; i++) {
        Value s;
        value_string(&s, at(argv, i).s);
        TRY(run_list_push(r, pos, list, &s));
    }
    Value lv;
    value_table(&lv, list);
    TRY(run_map_put(r, pos, t, S("argv"), &lv));
    if (o->code != SPAWN_NO_CODE && o->ended == SPAWN_EXIT) TRY(run_map_put_int(r, pos, t, S("code"), o->code));
    TRY(run_map_put_str(r, pos, t, S("ended"), o->ended == SPAWN_INTERRUPTED ? S("signal") : host_ended_word(o->ended)));
    TRY(run_map_put_int(r, pos, t, S("ms"), (int64_t)o->ms));
    TRY(run_map_put_int(r, pos, t, S("cpu_ms"), (int64_t)o->cpu_ms));
    *out = t;
    return OK;
}

// The record of a program run: `run ARGV[ ENV] [(want: W)] [(unconfined:
// U)] -> ENDED[ CODE]
// (MS ms)[, stdout to ...]`.
static STATUS_MUST_USE Status host_run_record(Host *h, Run *r, Pos pos, Str joined, Str shown_env, const RunOpts *o, const SpawnOutcome *out, Str secret_said) {
    Buf b = buf_make(r->ctx.values);
    Status s = buf_lit(&b, "run ");
    if (s == OK) s = buf_str(&b, joined);
    if (s == OK) s = buf_str(&b, shown_env);
    if (s == OK && host_given(&o->want)) s = buf_lit(&b, " (want: ");
    if (s == OK && host_given(&o->want)) s = buf_str(&b, o->want.as.string);
    if (s == OK && host_given(&o->want)) s = buf_byte(&b, ')');
    if (s == OK && host_given(&o->unconfined)) s = buf_lit(&b, " (unconfined: ");
    if (s == OK && host_given(&o->unconfined)) s = buf_str(&b, o->unconfined.as.string);
    if (s == OK && host_given(&o->unconfined)) s = buf_byte(&b, ')');
    if (s == OK) s = buf_lit(&b, " -> ");
    if (s == OK) s = buf_str(&b, host_ended_word(out->ended));
    if (s == OK && out->code != SPAWN_NO_CODE) s = buf_byte(&b, ' ');
    if (s == OK && out->code != SPAWN_NO_CODE) s = buf_u64(&b, (uint64_t)out->code);
    if (s == OK) s = buf_lit(&b, " (");
    if (s == OK) s = buf_u64(&b, out->ms);
    if (s == OK) s = buf_lit(&b, " ms)");
    if (s == OK) s = buf_str(&b, secret_said);
    return host_record(h, r, pos, &b, s);
}

// The stop when a sink refused the output: the stream's arena past its cap
// is the arena budget's stop (`most` the bytes it had), else the values'
// arena ran out.
static STATUS_MUST_USE Status host_stream_refused(Run *r, Pos pos, const Arena *sa, uint64_t most) {
    return sa->hit ? host_stream_over(r, pos, most) : run_values_oom(r, pos);
}

// A program's argv, `run`'s or `job_start`'s (`who`): a list of strings, one
// at least. Both callers' stops say the same: an example for a value not a
// list, and why for an argument not a string.
static STATUS_MUST_USE Status host_argv_arg(Run *r, Pos pos, Str who, const Value *av, SpawnStrs *out) {
    Str example = S(", `{\"zig\", \"build\"}`");
    Str why = S(": every argument is one, written as the program takes it");
    if (av->tag != VALUE_TABLE) return host_fail(r, pos, CLASS_TYPE, S("`{s}`'s argv is a list of strings{s}, not {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(who), MESSAGE_FROM_HOST(example), MESSAGE_FROM_HOST(value_type_name(av))));
    Table *argv_t = av->as.table;
    if (argv_t->kind == TABLE_MAP) return host_fail(r, pos, CLASS_TYPE, S("`{s}`'s argv is a list of strings, not a map"), MESSAGE_ARGS(MESSAGE_FROM_HOST(who)));
    if (argv_t->kind == TABLE_EMPTY || argv_t->list.len == 0) return host_fail(r, pos, CLASS_ARGUMENT, S("`{s}` of an empty argv: name the program"), MESSAGE_ARGS(MESSAGE_FROM_HOST(who)));
    size_t n = argv_t->list.len;
    OsStr *argv = ARENA_ARRAY(r->ctx.values, OsStr, n);
    if (argv == NULL) return run_values_oom(r, pos);
    SLICE_TYPE(ArgvRoom, OsStr);
    ArgvRoom room = {argv, n};
    for (size_t i = 0; i < n; i++) {
        const Value *v = &at(argv_t->list, i);
        if (v->tag != VALUE_STRING) {
            return host_fail(r, pos, CLASS_TYPE, S("`{s}`'s argv[{d}] is {s}, not a string{s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(who), MESSAGE_FROM_HOST(run_unum(r, i + 1)), MESSAGE_FROM_HOST(value_type_name(v)), MESSAGE_FROM_HOST(why)));
        }
    }
    // A NUL is refused once every item is known to be a string.
    for (size_t i = 0; i < n; i++) {
        Str what = S("");
        IntText nth;
        TRY(paths_cat(&builtin_files_of(r)->path, pos, S("argument "), uint_text(&nth, i + 1), S(""), &what));
        TRY(os_str(r, pos, who, what, at(argv_t->list, i).as.string, &at(room, i)));
    }
    out->ptr = argv;
    out->len = n;
    return OK;
}

// Stops `run` or `job_start` (`who`) at an argument that starts with one of
// the script's mounts and a `:` (`build:x/y.wasm`). The program is handed the
// text as it is and fails on its own ENOENT, naming a path that is no file;
// `real("build:x/y.wasm")` is the path it can open. Not a mount's name
// (`HEAD:path`, `user@host:path`, `a:b`): left alone. A secrets mount has no
// real path, so its name is left alone as well. A nested `shale` (argv[0]'s
// last part is exactly `shale`) is let through whole: it reads mount paths
// itself, so `shale cookbook:x.shale data=essays:` is how a recipe is called.
// An argument holding whitespace is prose, never a mount path on this box (an
// issue's title, `cookbook: fix the walk`), so it is let through too.
// There is no way to pass
// such an argument as it is: a program argument that begins with a mount's
// name and a colon, and is not a path there, is vanishingly rare, and
// `real` or a different spelling reaches it.
// Whether `a` holds a space, a tab or a line break: prose, to the mount stop.
static bool host_arg_is_prose(Str a) {
    for (size_t i = 0; i < a.len; i++) {
        uint8_t c = str_byte(a, i);
        if (c == ' ' || c == '\t' || c == '\n' || c == '\r') return true;
    }
    return false;
}

static STATUS_MUST_USE Status host_refuse_mount_args(const Host *h, Run *r, Pos pos, Str who, SpawnStrs argv) {
    if (argv.len > 0 && str_eq(path_basename(at(argv, 0).s), S("shale"))) return OK;
    for (size_t i = 1; i < argv.len; i++) { // argv[0] has guards of its own
        Str a = at(argv, i).s;
        if (host_arg_is_prose(a)) continue;
        for (size_t k = 0; k < h->paths.mounts.len; k++) {
            const Mount *m = &at(h->paths.mounts, k);
            if (m->secrets) continue;
            if (a.len <= m->name.len || !str_starts_with(a, m->name) || str_byte(a, m->name.len) != ':') continue;
            return host_fail(r, pos, CLASS_ARGUMENT, S("`{s}`: argument {d}, \"{s}\", starts with the mount `{s}:`, which a program cannot open: pass real(\"{s}\")"),
                             MESSAGE_ARGS(MESSAGE_FROM_HOST(who), MESSAGE_FROM_HOST(run_unum(r, i + 1)), MESSAGE_FROM_SCRIPT(a), MESSAGE_FROM_HOST(m->name), MESSAGE_FROM_SCRIPT(a)));
        }
    }
    return OK;
}

// The argv as one line, its parts by spaces: the time line's and the
// records' name for a program.
static STATUS_MUST_USE Status host_argv_joined(Run *r, Pos pos, SpawnStrs argv, Str *out) {
    Buf jb = buf_make(r->ctx.values);
    for (size_t i = 0; i < argv.len; i++) {
        if ((i > 0 && buf_byte(&jb, ' ') != OK) || buf_str(&jb, at(argv, i).s) != OK) return run_values_oom(r, pos);
    }
    *out = buf_view(&jb);
    return OK;
}

// Opens `run`'s log, the script's `shown`, for writing. The log is a change
// the host makes for the script: `may_change` first, then an open that
// neither waits on a FIFO nor follows a link (both DRAGONs at their
// functions).
static STATUS_MUST_USE Status host_run_open_log(Host *h, Run *r, Pos pos, Str shown, int *fd) {
    Str path = S("");
    TRY(host_change_os_path(h, r, pos, shown, S(""), &path));
    FileSystemCPath cp;
    const char *c = NULL;
    FileSystemErr ce = file_system_cstr(&cp, os_str_own(path), &c);
    int opened = ce == FILE_SYSTEM_OK ? host_open_regular(c, true, fd) : ENAMETOOLONG;
    if (opened == HOST_NOT_REGULAR) return host_fail(r, pos, CLASS_REFUSED, S("`run`: its log {s} is there and is not a file"), MESSAGE_ARGS(MESSAGE_FROM_SCRIPT(shown)));
    if (opened != 0) return host_fail(r, pos, CLASS_FILE_SYSTEM, S("`run`: its log {s} cannot be written: {s}"), MESSAGE_ARGS(MESSAGE_FROM_SCRIPT(shown), MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(opened)))));
    return OK;
}

// Where a program's output streams, in the stream's arena: the scrubber,
// then the log and the keep or `whole`'s buffer. Made in place
// (`host_run_sinks`), since each points at the next.
typedef struct {
    HostOut out;
    Buf whole;
    Keep keeper;
    // `re` and `not_re`, as the keeper matches them.
    HostPattern re;
    HostPattern not_re;
    HostScrub scrub;
} HostRunSinks;

// `run`'s `re` or `not_re` (`name`) compiled into `p`, in the values' arena,
// and `kp` the keep's hold of it. A pattern the regex refuses stops the run,
// naming its byte.
static STATUS_MUST_USE Status host_run_pattern(Run *r, Pos pos, Str name, Str pattern, bool nocase, HostPattern *p, KeepPattern *kp) {
    Arena *a = r->ctx.values;
    RegexOptions ro = {nocase};
    RegexRefusal why;
    memset(&why, 0, sizeof why);
    if (regex_compile(a, pattern, ro, &p->program, &why) != OK) {
        if (!why.refused) return run_values_oom(r, pos);
        return host_fail(r, pos, CLASS_ARGUMENT, S("`run`'s `{s}`, at its byte {d}: {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(name), MESSAGE_FROM_HOST(run_unum(r, (uint64_t)why.at + 1)), MESSAGE_FROM_HOST(why.message)));
    }
    if (regex_scratch_make(a, &p->program, &p->scratch) != OK) return run_values_oom(r, pos);
    KeepPattern hold = {p, host_pattern_matches};
    *kp = hold;
    return OK;
}

// Makes the sinks in place: the log opened when given, then `whole`'s buffer
// or the keep (its patterns compiled), and the scrubber in front of them.
static STATUS_MUST_USE Status host_run_sinks(Host *h, Run *r, Pos pos, const RunOpts *o, HostRunHeld *held, HostSecrets secrets, HostRunSinks *s) {
    Arena *sa = &held->stream;
    memset(s, 0, sizeof *s);
    s->out.log_fd = -1;
    if (host_given(&o->log)) {
        TRY(host_run_open_log(h, r, pos, o->log.as.string, &held->log_fd));
        s->out.log_fd = held->log_fd;
    }
    s->whole = buf_make(sa);
    switch (o->keep) {
    case HOST_KEEP_WHOLE:
        s->out.whole = &s->whole;
        s->out.whole_max = o->whole;
        break;
    case HOST_KEEP_LINES:
    case HOST_KEEP_SECRET: {
        KeepOptions ko;
        keep_options_default(&ko);
        ko.head = (size_t)o->head;
        ko.tail = (size_t)o->tail;
        ko.width = (size_t)o->width;
        ko.before = (size_t)o->before;
        ko.after = (size_t)o->after;
        if (host_given(&o->re)) TRY(host_run_pattern(r, pos, S("re"), o->re.as.string, o->nocase, &s->re, &ko.re));
        if (host_given(&o->not_re)) TRY(host_run_pattern(r, pos, S("not_re"), o->not_re.as.string, o->nocase, &s->not_re, &ko.not_re));
        if (keep_init(&s->keeper, sa, ko) != OK) return run_values_oom(r, pos);
        s->out.keeper = &s->keeper;
        break;
    }
    }
    s->scrub.secrets = secrets;
    s->scrub.carry = buf_make(sa);
    s->scrub.scanned = buf_make(sa);
    s->scrub.marks = buf_make(sa);
    s->scrub.next = &s->out;
    return OK;
}

// Starts the program as `spec` says and streams its output into the sinks
// until it ends. One that could not be started stops the run, saying why.
static STATUS_MUST_USE Status host_run_spawn(Run *r, Pos pos, const SpawnSpec *spec, HostRunSinks *s, const Arena *sa, uint64_t most, SpawnOutcome *outcome) {
    SpawnSink sink = {&s->scrub, host_scrub_write};
    Str argv0 = at(spec->argv, 0).s;
    memset(outcome, 0, sizeof *outcome);
    r->host_runs++;
    // Where the timing lock says, so the program starts there (cpus.c).
    int followed = cpus_follow_lock();
    if (followed != 0) return host_fail(r, pos, CLASS_HOST, S("`run`: shale could not put itself where the timing lock says (host/cpus.c), so the program was not run: {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(followed)))));
    switch (spawn_run(r->ctx.values, spec, sink, outcome)) {
    case SPAWN_OK: break;
    case SPAWN_OUT_OF_MEMORY: return run_values_oom(r, pos);
    case SPAWN_SINK_STOPPED: return host_stream_refused(r, pos, sa, most);
    case SPAWN_NOT_FOUND: return host_fail(r, pos, CLASS_HOST, S("`run`: `{s}` is not found{s}"), MESSAGE_ARGS(MESSAGE_FROM_SCRIPT(argv0), MESSAGE_FROM_HOST(str_find_byte(argv0, '/') == NULL ? S(" along PATH") : S(""))));
    case SPAWN_NOT_RUNNABLE: return host_fail(r, pos, CLASS_HOST, S("`run`: `{s}` is there but cannot be run (its permissions, or not a program)"), MESSAGE_ARGS(MESSAGE_FROM_SCRIPT(argv0)));
    case SPAWN_NO_CWD: return host_fail(r, pos, CLASS_ARGUMENT, S("`run`: its cwd is not a folder that can be entered: {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(outcome->err)))));
    case SPAWN_REFUSED: return host_fail(r, pos, CLASS_HOST, S("`run`: the program could not be started (a pipe, a fork or a pidfd refused): {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(outcome->err)))));
    case SPAWN_NOT_CONFINED: return host_fail(r, pos, CLASS_HOST, S("`run`: the kernel refused the program its Landlock confinement, so it was not run: {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(outcome->err)))));
    case SPAWN_NO_CPUS: return host_fail(r, pos, CLASS_HOST, S("`run`: the kernel would not put the program on its `cpus` (a cgroup's cpuset without them?), so it was not run: {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(file_system_err_name(file_system_err_of(outcome->err)))));
    }
    if (host_scrub_finish(&s->scrub) != OK) return host_stream_refused(r, pos, sa, most);
    return OK;
}

// The log's record, `log PATH`, which says so when a write failed (fsync's
// EIO among them) and the log is short.
static STATUS_MUST_USE Status host_run_log_record(Host *h, Run *r, Pos pos, int fd, Str shown, bool failed) {
    if (fsync(fd) != 0 && errno == EIO) failed = true;
    Buf lb = buf_make(r->ctx.values);
    Status s = buf_lit(&lb, "log ");
    if (s == OK) s = buf_str(&lb, shown);
    if (s == OK) s = buf_str(&lb, failed ? S(": a write failed, the log is short") : S(""));
    return host_record(h, r, pos, &lb, s);
}

// The answer's `out` and its line counts, by the keep: `whole`'s buffer
// whole (refused past `whole = N`), or what the keep kept, its filters'
// work charged to the caller's steps. `*kept_out` is the `out` given.
static STATUS_MUST_USE Status host_run_out(Run *r, Pos pos, const RunOpts *o, HostRunSinks *s, const Arena *sa, uint64_t most, Table *t, Str *kept_out) {
    Arena *a = r->ctx.values;
    switch (o->keep) {
    case HOST_KEEP_WHOLE: {
        if (s->out.whole_over) {
            return host_fail(r, pos, CLASS_ARGUMENT, S("`run`: `whole = {d}` is a byte limit, and the output was {d} bytes: raise it, or keep lines with `head` and `tail`, which take any size"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_unum(r, o->whole)), MESSAGE_FROM_HOST(run_unum(r, s->out.bytes))));
        }
        int64_t lines = (int64_t)host_count_lines(buf_view(&s->whole));
        if (!arena_dup(a, buf_view(&s->whole), kept_out)) return run_values_oom(r, pos);
        TRY(run_map_put_str(r, pos, t, S("out"), *kept_out));
        TRY(run_map_put_bool(r, pos, t, S("whole"), true));
        TRY(run_map_put_int(r, pos, t, S("total_lines"), lines));
        TRY(run_map_put_int(r, pos, t, S("matched_lines"), lines));
        TRY(run_map_put_int(r, pos, t, S("kept_lines"), lines));
        break;
    }
    case HOST_KEEP_LINES:
    case HOST_KEEP_SECRET: {
        Kept kept;
        if (keep_finish(&s->keeper, &kept) != OK) return host_stream_refused(r, pos, sa, most);
        TRY(run_charge(r, pos, kept.work));
        if (!arena_dup(a, kept.out, kept_out)) return run_values_oom(r, pos);
        TRY(run_map_put_str(r, pos, t, S("out"), *kept_out));
        TRY(run_map_put_int(r, pos, t, S("total_lines"), (int64_t)kept.total));
        TRY(run_map_put_int(r, pos, t, S("matched_lines"), (int64_t)kept.matched));
        TRY(run_map_put_int(r, pos, t, S("kept_lines"), (int64_t)kept.kept));
        break;
    }
    }
    return OK;
}

// Runs the program, streams its output through the scrubber to the log and
// the keep, and gives the answer, once `host_run_program` has read the
// options.
static STATUS_MUST_USE Status host_run_spawned(Host *h, Run *r, Pos pos, SpawnStrs argv, const RunOpts *o, HostRunHeld *held, Value *out) {
    Arena *a = r->ctx.values;
    // The guards' order is the DRAGON at host_guard_program; `secret_args`'
    // markers are held first, the DRAGON at host_secret_args_check.
    TRY(host_secret_args_check(r, pos, argv, &o->secret_args, &o->secrets));
    HostProgram prog = {S("run"), argv, &o->cwd, &o->env, &o->secrets, host_given(&o->want), host_given(&o->unconfined)};
    Str cwd = S("");
    TRY(host_guard_program(h, r, pos, &prog, &cwd));
    // The fenced secret's shapes, before any secret is read: the DRAGON at
    // HOST_SECRET_FENCED.
    bool fenced = false;
    HostFenceHead head;
    TRY(host_secret_fence(h, r, pos, argv, &o->env, &o->secrets, &o->secret_args, host_given(&o->want), host_given(&o->unconfined), host_given(&o->stdout_secret), &fenced, &head));

    Buf shown_env = buf_make(a);
    SpawnStrs env = {NULL, 0};
    HostSecrets env_secrets = {NULL, 0};
    TRY(host_run_env(h, r, pos, &o->env, &o->secrets, &shown_env, &env, &env_secrets));
    // The scrubber's secrets: the environment's, then the argv's.
    size_t nargs = o->secret_args.names.len;
    HostSecret *all = ARENA_ARRAY(a, HostSecret, env_secrets.len + nargs);
    if (all == NULL && env_secrets.len + nargs > 0) return run_values_oom(r, pos);
    SLICE_TYPE(AllRoom, HostSecret);
    AllRoom room = {all, env_secrets.len + nargs};
    for (size_t i = 0; i < env_secrets.len; i++) at(room, i) = at(env_secrets, i);
    SpawnStrs filled = argv;
    TRY(host_secret_args_fill(h, r, pos, argv, &o->secret_args, &shown_env, &filled, nargs == 0 ? NULL : &at(room, env_secrets.len)));
    HostSecrets secrets = {all, env_secrets.len + nargs};
    bool has_stdin = false;
    Str stdin_bytes = S("");
    TRY(host_run_stdin(r, pos, o, &has_stdin, &stdin_bytes));
    bool secret = o->keep == HOST_KEEP_SECRET;
    if (secret) {
        TRY(host_secret_open(h, r, pos, &o->stdout_secret, o->secret_replace, &held->secret));
        held->has_secret = true;
    }

    // The stream's arena, capped at what is left of the run's arena budget:
    // what grows as output arrives grows by how the pipe's reads fall.
    uint64_t most = run_sat_sub(r->ctx.budgets.arena_bytes, a->held);
    arena_init(&held->stream, (size_t)most, &r->ctx.refused);
    held->has_stream = true;
    HostRunSinks sinks;
    TRY(host_run_sinks(h, r, pos, o, held, secrets, &sinks));

    SpawnSpec spec;
    spawn_spec_default(&spec);
    // The values in the argv go to the program alone: the DRAGON at
    // host_secret_args_fill.
    spec.argv = filled;
    // The folder is a CheckedPath's, made absolute (host_guard_program).
    spec.cwd = os_str_own(cwd);
    spec.env = env;
    spec.stdin_bytes = has_stdin ? &stdin_bytes : NULL;
    if (secret) host_secret_as_stdout(&held->secret, &spec);
    if (o->nice != HOST_UNSET) spec.nice = (int)o->nice;
    if (o->has_cpus) spec.cpus = &o->cpus;
    // The confinement is the mounts' alone: a `want` lets a refused program
    // run, and never widens what it may touch. Only `unconfined`, for a git
    // push and a deploy's ssh, scp and rsync to a host of the hosts file,
    // runs a program outside it, its shape checked on the filled argv
    // (`secret_args`' values in place) and named by the script's.
    if (host_given(&o->unconfined)) {
        TRY(host_run_unconfined(h, r, pos, argv, filled, &o->env, o->unconfined.as.string, cwd, &spec.argv, &spec.env));
    } else {
        if (fenced) TRY(host_secret_fence_pin(h, r, pos, argv, &spec.argv, &spec.env));
        // A fenced comment's or edit's pull request has its head on one of
        // our forks, asked of GitHub by the same gh with the same token: the
        // DRAGON at host_fence_head_ours.
        if (head.check) TRY(host_fence_head_ours(h, r, pos, &spec, &head));
        TRY(host_confine_open(h, r, pos, S("run"), &held->confine_fd));
    }
    spec.confine_fd = held->confine_fd;
    spec.timeout_ms = o->timeout_ms;
    // The timing lock last, just before the start, so it is held for the
    // program's run alone; host_run_release lets it go.
    CpuMask timing_cpu;
    uint64_t timing_wait_ms = 0;
    if (o->timing) {
        TRY(host_timing_take(h, r, pos, &held->timing_fd, &timing_wait_ms));
        cpus_only(&timing_cpu, CPUS_TIMING);
        spec.cpus = &timing_cpu;
    }
    SpawnOutcome outcome;
    TRY(host_run_spawn(r, pos, &spec, &sinks, &held->stream, most, &outcome));

    // The output charged as bulk work and as read bytes.
    TRY(builtin_charge_bytes(r, pos, sinks.out.bytes));
    r->read_bytes += sinks.out.bytes;
    Str joined = S("");
    TRY(host_argv_joined(r, pos, argv, &joined));
    if (host_time_ran(&h->time, h->paths.arena, joined, outcome.ms) != OK) return run_values_oom(r, pos);
    Str argv0 = at(argv, 0).s;
    bool secret_stored = false;
    uint64_t secret_bytes = 0;
    Buf said = buf_make(a);
    if (secret) TRY(host_run_secret_end(r, pos, &held->secret, argv0, o->secret_replace, &outcome, &said, &secret_stored, &secret_bytes));
    TRY(host_run_record(h, r, pos, joined, buf_view(&shown_env), o, &outcome, buf_view(&said)));
    if (host_given(&o->log)) TRY(host_run_log_record(h, r, pos, held->log_fd, o->log.as.string, sinks.out.log_failed));

    Table *t = NULL;
    TRY(host_run_answer(r, pos, argv, &outcome, &t));
    Str kept_out = S("");
    TRY(host_run_out(r, pos, o, &sinks, &held->stream, most, t, &kept_out));
    if (o->timing) TRY(run_map_put_int(r, pos, t, S("timing_wait_ms"), (int64_t)timing_wait_ms));
    if (secret) {
        TRY(run_map_put_bool(r, pos, t, S("secret_written"), secret_stored));
        TRY(run_map_put_int(r, pos, t, S("secret_bytes"), (int64_t)secret_bytes));
    }
    if (r->read_bytes > r->ctx.budgets.read_bytes) return run_budget_stop(&r->ctx, pos, BUDGET_READ_BYTES);
    // An interrupted `shale` stops here, once the program's group is gone.
    if (outcome.ended == SPAWN_INTERRUPTED) return host_fail(r, pos, CLASS_HOST, S("`run`: shale was told to stop (TERM or HUP) while `{s}` ran; it was ended"), MESSAGE_ARGS(MESSAGE_FROM_SCRIPT(argv0)));
    if (outcome.cpu_ms > o->cpu_budget_ms) return host_over_budget(r, pos, host_given(&o->stage) ? o->stage.as.string : joined, o->cpu_budget_ms, &outcome, kept_out);
    value_table(out, t);
    return OK;
}

// `host("run", argv, opts)`.
static STATUS_MUST_USE Status host_run_program(Host *h, Run *r, Pos pos, ConstValues args, Value *out) {
    if (args.len != 2) {
        return host_fail(r, pos, CLASS_ARGUMENT, S("`run` takes argv and its options, `run({{\"zig\", \"build\"}}, {{timeout_ms = ..., tail = 20}})`, given {d} arguments"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_unum(r, args.len))));
    }
    SpawnStrs argv = {NULL, 0};
    TRY(host_argv_arg(r, pos, S("run"), &at(args, 0), &argv));
    TRY(host_refuse_mount_args(h, r, pos, S("run"), argv));
    RunOpts o;
    TRY(host_read_opts(r, pos, &at(args, 1), &o));
    TRY(run_charge(r, pos, argv.len));
    if (r->host_runs >= r->ctx.budgets.programs) return run_budget_stop(&r->ctx, pos, BUDGET_PROGRAMS);
    HostRunHeld held;
    memset(&held, 0, sizeof held);
    held.log_fd = -1;
    held.secret.file.fd = -1;
    held.confine_fd = -1;
    held.timing_fd = -1;
    Status s = host_run_spawned(h, r, pos, argv, &o, &held, out);
    host_run_release(&held);
    return s;
}

// `host("sleep", ms)`: a wait that is no program, so it spends none of the
// `programs` budget.
static STATUS_MUST_USE Status host_sleep(Host *h, Run *r, Pos pos, ConstValues args, Value *out) {
    if (args.len != 1) return host_fail(r, pos, CLASS_ARGUMENT, S("`sleep` takes one argument, the ms, given {d}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(run_unum(r, args.len))));
    const Value *v = &at(args, 0);
    if (v->tag != VALUE_INT) return host_fail(r, pos, CLASS_TYPE, S("`sleep`'s ms must be an integer, not {s}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(value_type_name(v))));
    int64_t ms = v->as.integer;
    if (ms < 0 || ms > HOST_SLEEP_MAX_MS) return host_fail(r, pos, CLASS_ARGUMENT, S("`sleep` takes 0 to {d} ms, not {d}"), MESSAGE_ARGS(MESSAGE_FROM_HOST(S("600000")), MESSAGE_FROM_HOST(run_num(r, ms))));
    TRY(run_charge(r, pos, 1));
    struct timespec ts = {(time_t)(ms / 1000), (long)(ms % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {
    }
    h->time.sleep_ms += (uint64_t)ms;
    value_nil(out);
    return OK;
}

// test_host_run.c: the Linux host's `run`, `sleep` and jobs (c/host/
// host_run.c and the four files before it, jobs.c, host_jobs.c), each
// source run as the C `shale` runs it (ran.c), with `host(...)` called bare
// since ran.c loads no prelude.
// Every message is C Shale's own, as the goldens hold it.

// A part of ran_tests.c (`TEST_PART`, test.h), which defines _GNU_SOURCE and
// includes test.h and ran.c before it.


static Str host_text_of(Ran *x) {
    return buf_view(&x->r.out);
}

TEST(run_keeps_the_head_and_tail_and_answers_every_field) {
    static Ran x;
    ran_source(&x, S("local r = host(\"run\", {\"seq\", \"1\", \"20\"}, {timeout_ms = 5000, head = 2, tail = 2})\n"
                     "print(r.code, r.ended, r.total_lines, r.matched_lines, r.kept_lines, #r.argv, r.argv[3])\nprint(r.out)\n"),
               ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("0\texit\t20\t20\t4\t3\t20\n1\n2\n… 16 lines left out …\n19\n20\n\n"));
    // 51 bytes of output: what is read, and a record of the program.
    EXPECT_EQ(x.r.read_bytes, 51);
    EXPECT_EQ(x.r.host_runs, 1);
    EXPECT_EQ(x.lh.records.len, 1);
    EXPECT(str_starts_with(at(x.lh.records, 0), S("run seq 1 20 -> exit 0 (")));
    EXPECT_EQ(x.lh.time.runs, 1);
    ran_free(&x);
}

TEST(run_charges_its_output_a_step_per_16_bytes) {
    static Ran a;
    static Ran b;
    ran_source(&a, S("host(\"run\", {\"printf\", \"\"}, {timeout_ms = 5000, whole = 100})\n"), ran_budgets());
    ran_source(&b, S("host(\"run\", {\"printf\", \"xxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx\"}, {timeout_ms = 5000, whole = 100})\n"), ran_budgets());
    EXPECT_OK_IN(&a.r.ctx, a.ran);
    EXPECT_OK_IN(&b.r.ctx, b.ran);
    // 33 bytes are three steps' worth; the argvs are the same length.
    EXPECT_EQ(b.r.steps - a.r.steps, 3);
    EXPECT_EQ(b.r.read_bytes, 33);
    EXPECT_EQ(a.r.read_bytes, 0);
    ran_free(&a);
    ran_free(&b);
}

TEST(run_refuses_each_bad_call_with_its_message) {
    static Ran x;
    ran_source(&x, S("function f(a, o) return host(\"run\", a, o) end\n"
                     "print(attempt(f, {\"bash\"}, {timeout_ms = 1, tail = 1}).error)\n"
                     "print(attempt(f, {\"grep\", \"x\"}, {timeout_ms = 1, tail = 1, want = \"a: b\"}).class)\n"
                     "print(attempt(f, {\"python3.12\"}, {timeout_ms = 1, tail = 1}).error)\n"
                     "print(attempt(f, {\"./nope.sh\"}, {timeout_ms = 1000, tail = 1}).error)\n"
                     "print(attempt(f, {\"echo\"}, {tail = 1}).error)\n"
                     "print(attempt(f, {\"echo\"}, {timeout_ms = 1}).error)\n"
                     "print(attempt(f, {\"echo\"}, {timeout_ms = 1, whole = 1, tail = 1}).error)\n"
                     "print(attempt(f, {\"echo\"}, {timeout_ms = 1, whole = true}).error)\n"
                     "print(attempt(f, {\"no-such-program-x\"}, {timeout_ms = 1000, tail = 1}).error)\n"),
               ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("`run` of `bash`: a shell or an interpreter: Shale is the script; {want = \"tag: why\"} to run it anyway\n"
                                   "refused\n"
                                   "`run` of `python3`: a shell or an interpreter: Shale is the script; {want = \"tag: why\"} to run it anyway\n"
                                   "`run` of `./nope.sh`: a program by path that git does not track (a script just written?); {want = \"tag: why\"} to run it anyway\n"
                                   "`run` needs `timeout_ms`: how long the program may take is the script's to say\n"
                                   "`run` needs a keep: `head`, `tail` (or both), or `whole = N`: what to keep of the output is the script's to say\n"
                                   "`run`'s `whole` keeps everything, and takes no filter or keep (`re`, `not_re`, `nocase`, `before`, `after`, `head`, `tail`)\n"
                                   "`run`'s `whole` takes a byte limit, `whole = 65536`, not a boolean\n"
                                   "`run`: `no-such-program-x` is not found along PATH\n"));
    // Only the program that was found ran.
    EXPECT_EQ(x.r.host_runs, 1);
    EXPECT_EQ(x.lh.records.len, 0);
    ran_free(&x);
}

TEST(run_s_whole_is_a_byte_limit_and_an_output_past_it_says_so) {
    static Ran x;
    ran_source(&x, S("host(\"run\", {\"echo\", \"hello\"}, {timeout_ms = 5000, whole = 1})\n"), ran_budgets());
    EXPECT_EQ(x.ran, STOP);
    EXPECT_EQ(x.r.ctx.stop.cls, CLASS_ARGUMENT);
    EXPECT_STR(x.r.ctx.stop.message, S("`run`: `whole = 1` is a byte limit, and the output was 6 bytes: raise it, or keep lines with `head` and `tail`, which take any size"));
    ran_free(&x);
}

TEST(a_stream_past_the_arena_budget_stops_on_it_and_the_program_is_ended) {
    static Ran x;
    Budgets b = ran_budgets();
    b.arena_bytes = 4u << 20;
    ran_source(&x, S("host(\"run\", {\"seq\", \"1\", \"2000000\"}, {timeout_ms = 20000, whole = 100000000})\n"), b);
    EXPECT_EQ(x.ran, STOP);
    EXPECT_EQ(x.r.ctx.stop.cls, CLASS_BUDGET);
    EXPECT_EQ(x.r.ctx.stop.budget, BUDGET_ARENA);
    EXPECT(str_starts_with(x.r.ctx.stop.message, S("`run`: what it holds of the output is past the arena budget (")));
    EXPECT_EQ(x.lh.records.len, 0);
    ran_free(&x);
}

TEST(a_cpu_budget_stops_naming_the_stage_and_how_the_program_ended) {
    static Ran x;
    ran_source(&x, S("host(\"run\", {\"sh\", \"-c\", \"i=0; while [ $i -lt 30000 ]; do i=$((i+1)); done; echo out; exit 2\"}, {timeout_ms = 20000, tail = 5, cpu_budget_ms = 0, stage = \"busy\", want = \"t: sh\"})\n"), ran_budgets());
    EXPECT_EQ(x.ran, STOP);
    EXPECT_EQ(x.r.ctx.stop.budget, BUDGET_CPU);
    Str m = x.r.ctx.stop.message;
    EXPECT(str_starts_with(m, S("`run`: stage `busy` took ")));
    Str end = S("; it also ended exit 2, its output's end:\nout\n");
    EXPECT(m.len > end.len && str_eq(str_sub(m, m.len - end.len, m.len), end));
    // The program ran to its end and was recorded before the stop.
    EXPECT_EQ(x.lh.records.len, 1);
    Str report = ran_report_of(&x, &x.host, false);
    EXPECT(str_starts_with(report, S("── stopped at stdin:1:1: budget cpu: `run`: stage `busy` took ")));
    ran_free(&x);
}

TEST(the_scrubber_holds_back_a_secret_split_across_reads_and_widens_an_overlap) {
    bool refused = false;
    Arena a;
    arena_init(&a, (size_t)1 << 20, &refused);
    HostSecret all[2] = {{S("K"), S("abc")}, {S("L"), S("bcdef")}};
    HostSecrets secrets = {all, 2};
    Buf whole = buf_make(&a);
    HostOut out;
    memset(&out, 0, sizeof out);
    out.log_fd = -1;
    out.whole = &whole;
    out.whole_max = 1000;
    HostScrub s = {secrets, buf_make(&a), buf_make(&a), &out, buf_make(&a), {NULL, 0}, false};
    EXPECT_EQ(host_scrub_write(&s, S("xa")), OK);
    // `a` may begin `abc`: held back.
    EXPECT_STR(buf_view(&whole), S("x"));
    EXPECT_EQ(host_scrub_write(&s, S("bcdefy ab")), OK);
    // `abc` then `bcdef` inside it: one secret's name, none of either raw.
    EXPECT_STR(buf_view(&whole), S("x<secret K>y "));
    EXPECT_EQ(host_scrub_finish(&s), OK);
    EXPECT_STR(buf_view(&whole), S("x<secret K>y ab"));
    EXPECT_EQ(out.bytes, 15);
    arena_deinit(&a);
}

// A part of a secret, any 12 bytes of it or more, is taken out as the whole
// is: a token's first 33 characters (what `gh auth status` prints), and a
// part split across reads, held back until it is decided. 11 bytes of it
// pass, and so does a rest that is still held at the last read.
TEST(the_scrubber_takes_out_a_part_of_a_secret_twelve_bytes_or_more) {
    bool refused = false;
    Arena a;
    arena_init(&a, (size_t)1 << 20, &refused);
    HostSecret all[1] = {{S("T"), S("ghp_ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789ab")}};
    HostSecrets secrets = {all, 1};
    Buf whole = buf_make(&a);
    HostOut out;
    memset(&out, 0, sizeof out);
    out.log_fd = -1;
    out.whole = &whole;
    out.whole_max = 1000;
    HostScrub s = {secrets, buf_make(&a), buf_make(&a), &out, buf_make(&a), {NULL, 0}, false};
    EXPECT_EQ(host_scrub_write(&s, S("Token: ghp_ABCDEFGHIJKLMNOPQRS")), OK);
    EXPECT_STR(buf_view(&whole), S("Token: "));
    EXPECT_EQ(host_scrub_write(&s, S("TUVWXYZ012 then IJKLMNOPQRS raw, MNOPQR")), OK);
    EXPECT_STR(buf_view(&whole), S("Token: <secret T> then IJKLMNOPQRS raw, "));
    EXPECT_EQ(host_scrub_write(&s, S("STUVWX caught\nab")), OK);
    EXPECT_STR(buf_view(&whole), S("Token: <secret T> then IJKLMNOPQRS raw, <secret T> caught\n"));
    EXPECT_EQ(host_scrub_finish(&s), OK);
    EXPECT_STR(buf_view(&whole), S("Token: <secret T> then IJKLMNOPQRS raw, <secret T> caught\nab"));
    arena_deinit(&a);
}

TEST(the_time_line_keeps_the_slowest_three_and_both_ends_of_a_long_argv) {
    bool refused = false;
    Arena a;
    arena_init(&a, (size_t)1 << 20, &refused);
    HostTime t;
    memset(&t, 0, sizeof t);
    EXPECT(host_time_ran(&t, &a, S("git log"), 200) == OK);
    EXPECT(host_time_ran(&t, &a, S("zig build test"), 1200) == OK);
    EXPECT(host_time_ran(&t, &a, S("ls"), 10) == OK);
    EXPECT(host_time_ran(&t, &a, S("true"), 5) == OK);
    t.waits = 1;
    t.wait_ms = 40000;
    t.sleep_ms = 300;
    EXPECT(host_time_worth_saying(&t, false));
    Buf w = buf_make(&a);
    EXPECT_EQ(host_time_write(&w, &t), OK);
    EXPECT_STR(buf_view(&w), S("── time: 4 programs, 1.4 s in all; the slowest 1.2 s (2%): zig build test; 0.2 s (0%): git log; 0.0 s (0%): ls; 1 job wait, 40.0 s; slept 0.3 s\n"));
    Str kept = S("");
    Str long_argv = S("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaz");
    EXPECT(host_keep_ends(&a, long_argv, &kept));
    EXPECT_EQ(kept.len, 80);
    EXPECT(str_starts_with(kept, S("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\xe2\x80\xa6")));
    EXPECT_EQ(str_byte(kept, 79), 'z');
    HostTime quiet;
    memset(&quiet, 0, sizeof quiet);
    EXPECT(!host_time_worth_saying(&quiet, true));
    arena_deinit(&a);
}

TEST(sleep_takes_0_to_600000_ms_and_counts_its_time) {
    static Ran x;
    ran_source(&x, S("function f(n) return host(\"sleep\", n) end\nprint(attempt(f, -1).error)\nprint(attempt(f, 600001).error)\nprint(attempt(f, \"1\").error)\nhost(\"sleep\", 20)\n"), ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("`sleep` takes 0 to 600000 ms, not -1\n`sleep` takes 0 to 600000 ms, not 600001\n`sleep`'s ms must be an integer, not a string\n"));
    EXPECT_EQ(x.lh.time.sleep_ms, 20);
    EXPECT_EQ(x.r.host_runs, 0);
    ran_free(&x);
}

TEST(a_job_runs_past_its_start_is_waited_for_and_a_stopped_run_ends_the_rest) {
    static Ran x;
    RanOpts o = {NULL, false, false};
    ran_init(&x, o);
    // The reaper is the C `shale` the tier built.
    char exe[PATH_MAX];
    EXPECT(realpath("c/out/tcc/shale", exe) != NULL);
    x.lh.reaper = ran_cs(exe);
    ran_run(&x, S("local j = host(\"job_start\", {\"sh\", \"-c\", \"echo hello; exit 4\"}, {log = \"j.log\", want = \"t: sh\"})\n"
                  "local w = host(\"job_wait\", j, {timeout_ms = 10000})\nprint(j.record, w.ended, w.code)\n"
                  "local k = host(\"job_start\", {\"sleep\", \"30\"}, {log = \"k.log\"})\nprint(host(\"job_alive\", k))\nfail(\"stop\")\n"),
           ran_budgets());
    EXPECT_EQ(x.ran, STOP);
    EXPECT_STR(host_text_of(&x), S("j.log.job\texited\t4\ntrue\n"));
    Str log = S("");
    EXPECT(ran_file(&x, "root/j.log", &log));
    EXPECT_STR(log, S("hello\n"));
    EXPECT_EQ(x.lh.started.len, 2);
    EXPECT_EQ(x.r.host_runs, 2);
    EXPECT_EQ(x.lh.time.waits, 1);
    Buf w = buf_make(&x.host);
    EXPECT_EQ(host_jobs_stop_with_run(&x.lh, &w), OK);
    EXPECT_STR(buf_view(&w), S("── stopped with the run, 1 job it started: `sleep 30` (log k.log)\n"));
    // The job is gone now: a second look stops nothing.
    Buf again = buf_make(&x.host);
    EXPECT_EQ(host_jobs_stop_with_run(&x.lh, &again), OK);
    EXPECT_EQ(again.len, 0);
    ran_free(&x);
}

// A folder given to the run (`own_folder`, which `fresh_dir` calls) goes
// at its end, a stop's too, but one `keep_folder` kept, which the end's line
// names; keeping a folder never given is refused.
TEST(a_folder_given_to_the_run_goes_at_its_end_but_one_kept) {
    static Ran x;
    ran_source(&x, S("mkdir(\"a\")\nmkdir(\"b\")\nreplace(\"a/f\", \"x\")\nreplace(\"b/g\", \"y\")\n"
                     "print(host(\"own_folder\", \"a\"), host(\"own_folder\", \"b\"), host(\"keep_folder\", \"b\"))\n"
                     "function k(p) return host(\"keep_folder\", p) end\nprint(attempt(k, \"c\").error)\nfail(\"stop\")\n"),
               ran_budgets());
    EXPECT_STR(host_text_of(&x), S("true\ttrue\ttrue\n`keep_dir`: c is no folder `fresh_dir` made in this run\n"));
    EXPECT_EQ(x.ran, STOP);
    Buf w = buf_make(&x.host);
    EXPECT_EQ(host_owned_end(&x.lh, &w), OK);
    EXPECT_STR(buf_view(&w), S("── kept (keep_dir): b\n"));
    Str text = S("");
    EXPECT(!ran_file(&x, "root/a/f", &text));
    EXPECT(ran_file(&x, "root/b/g", &text));
    ran_free(&x);
}

// While a job the run started still runs, the run's folders stay (it may be
// using one), and the end's line says so; once the job is stopped, they go.
TEST(a_folder_stays_while_a_job_the_run_started_runs_and_goes_once_it_ends) {
    static Ran x;
    RanOpts o = {NULL, false, false};
    ran_init(&x, o);
    char exe[PATH_MAX];
    EXPECT(realpath("c/out/tcc/shale", exe) != NULL);
    x.lh.reaper = ran_cs(exe);
    ran_run(&x, S("mkdir(\"a\")\nreplace(\"a/f\", \"x\")\nhost(\"own_folder\", \"a\")\n"
                  "local k = host(\"job_start\", {\"sleep\", \"30\"}, {log = \"k.log\"})\nprint(host(\"job_alive\", k))\n"),
           ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("true\n"));
    EXPECT_EQ(x.lh.started.len, 1);
    Buf w = buf_make(&x.host);
    EXPECT_EQ(host_owned_end(&x.lh, &w), OK);
    EXPECT_STR(buf_view(&w), S("── left, since a job the run started still runs: a\n"));
    Str text = S("");
    EXPECT(ran_file(&x, "root/a/f", &text));
    Buf stopped = buf_make(&x.host);
    EXPECT_EQ(host_jobs_stop_with_run(&x.lh, &stopped), OK);
    Buf again = buf_make(&x.host);
    EXPECT_EQ(host_owned_end(&x.lh, &again), OK);
    EXPECT_EQ(again.len, 0);
    EXPECT(!ran_file(&x, "root/a/f", &text));
    ran_free(&x);
}

// A loop polling a job holds the arena flat: each look's record is kept at
// its length, not in a 64 KiB buffer of the limit, which would hold 6.5 MB
// over 100 looks.
TEST(a_poll_of_job_alive_holds_the_arena_flat) {
    static Ran x;
    RanOpts o = {NULL, false, false};
    ran_init(&x, o);
    char exe[PATH_MAX];
    EXPECT(realpath("c/out/tcc/shale", exe) != NULL);
    x.lh.reaper = ran_cs(exe);
    ran_run(&x, S("local k = host(\"job_start\", {\"sleep\", \"30\"}, {log = \"p.log\"})\nprint(host(\"job_alive\", k))\n"
                  "local before = budget().arena_bytes\nlocal i = 0\n"
                  "while i < 100 do\n  i = i + 1\n  if not host(\"job_alive\", k) then fail(\"ended\") end\nend\n"
                  "local held = before - budget().arena_bytes\nprint(held < 100 * 2048)\nprint(host(\"job_stop\", k))\n"),
           ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("true\ntrue\ntrue\n"));
    ran_free(&x);
}

TEST(job_calls_refuse_each_bad_call_with_its_message) {
    static Ran x;
    ran_source(&x, S("function s(a, o) return host(\"job_start\", a, o) end\nfunction w(j, o) return host(\"job_wait\", j, o) end\n"
                     "print(attempt(s, {\"echo\"}, {}).error)\nprint(attempt(s, {\"echo\"}, {log = \"x.log\", secrets = {}}).error)\n"
                     "print(attempt(s, {\"echo\"}, {log = \"x.log\"}).error)\n"
                     "print(attempt(w, \"nope\", {timeout_ms = 1}).error)\nprint(attempt(w, \"nope.job\", {timeout_ms = 1}).error)\n"
                     "print(attempt(w, \"a.job\", {timeout_ms = 1, contains = \"\"}).error)\n"
                     "print(attempt(s, {\"echo\"}, {log = 3}).error)\nprint(attempt(s, {\"echo\"}, {log = \"x.log\", env = {A = 1}}).error)\n"
                     "print(attempt(w, \"a.job\", {timeout_ms = 1, contains = 3}).error)\nprint(attempt(s, {\"echo\", 2}, {log = \"x.log\"}).error)\n"
                     "print(attempt(s, 5, {log = \"x.log\"}).error)\n"),
               ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("`job_start` needs a `log`: a job's output goes there, and its record beside it\n"
                                   "`job_start`: no `secrets` on a job: a detached job's log has nobody to scrub it\n"
                                   "`job_start`: this host has no reaper to start a job under\n"
                                   "`job_wait`: nope is not a job's record (`<log>.job`)\n"
                                   "`job_wait`: no job's record at nope.job\n"
                                   "`job_wait`'s `contains` is \"\": every file holds it\n"
                                   // Each option's stop names its builtin.
                                   "`job_start`: its `log` must be a string, not an integer\n"
                                   "`job_start`: its `env` must be a string, not an integer\n"
                                   "`job_wait`: its `contains` must be a string, not an integer\n"
                                   // The argv's stops are `run`'s words.
                                   "`job_start`'s argv[2] is an integer, not a string: every argument is one, written as the program takes it\n"
                                   "`job_start`'s argv is a list of strings, `{\"zig\", \"build\"}`, not an integer\n"));
    EXPECT_EQ(x.r.host_runs, 0);
    EXPECT_EQ(x.lh.started.len, 0);
    ran_free(&x);
}

TEST(run_s_cpus_puts_the_program_on_those_cpus_and_refuses_a_set_that_is_not_there) {
    // The program reads its own Cpus_allowed_list: CPU 0 when `cpus` names
    // it. CPU 1 is the timing's (the test below).
    CpusOnline online;
    EXPECT(cpus_online(&online));
    size_t last = 0;
    bool refused = false;
    Arena sa;
    arena_init(&sa, (size_t)1 << 20, &refused);
    Buf src = buf_make(&sa);
    EXPECT(buf_lit(&src, "function cpus_of(o)\n"
                         "  local s = host(\"run\", {\"cat\", \"/proc/self/status\"}, o).out\n"
                         "  return re_find(s, \"Cpus_allowed_list:[\\t ]+([0-9,-]+)\").group\n"
                         "end\n"
                         "function f(o) return host(\"run\", {\"true\"}, o) end\n"
                         "local w = \"test: the program's own status\"\n"
                         "print(cpus_of({timeout_ms = 5000, whole = 8192, want = w, cpus = {") == OK);
    EXPECT(buf_u64(&src, last) == OK);
    EXPECT(buf_lit(&src, "}}))\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {}}).error)\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {9999}}).error)\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {-1}}).error)\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {0, 0}}).error)\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = 1}).error)\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {a = 1}}).error)\n"
                         "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {\"1\"}}).error)\n") == OK);
    static Ran x;
    ran_source(&x, buf_view(&src), ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    Buf want = buf_make(&x.host);
    EXPECT(buf_u64(&want, last) == OK);
    EXPECT(buf_lit(&want, "\n`run`'s `cpus` is empty: name a CPU at least, `cpus = {0}` (unset, a program runs on `shale`'s own)\n"
                          "`run`'s `cpus` names CPU 9999, which this machine does not have online (its CPUs: ") == OK);
    EXPECT(buf_str(&want, online.text) == OK);
    EXPECT(buf_lit(&want, ")\n`run`'s `cpus` names CPU -1, which this machine does not have online (its CPUs: ") == OK);
    EXPECT(buf_str(&want, online.text) == OK);
    EXPECT(buf_lit(&want, ")\n`run`'s `cpus` names CPU 0 twice\n"
                          "`run`'s `cpus` is a list of CPUs by number, `cpus = {0}`, not an integer\n"
                          "`run`'s `cpus` is a list of CPUs by number, `cpus = {0}`, not a map\n"
                          "`run`'s `cpus`[1] is a string, not a CPU's number\n") == OK);
    EXPECT_STR(host_text_of(&x), buf_view(&want));
    // Only the one asked to run did: the refusals came before a fork.
    EXPECT_EQ(x.r.host_runs, 1);
    ran_free(&x);
    arena_deinit(&sa);
}

TEST(run_s_timing_runs_the_program_on_cpu_1_under_the_lock_and_lets_it_go) {
    // The lock is a file of the test's own, so the box's timings never see
    // it, and any CPU 1 is quiet enough: the wait is cpus.c's tests'.
    mkdir("c/out/ran-tmp", 0777);
    char tmpl[] = "c/out/ran-tmp/timing.XXXXXX";
    char dir[PATH_MAX];
    EXPECT(mkdtemp(tmpl) != NULL && realpath(tmpl, dir) != NULL);
    char lock[PATH_MAX + 16];
    snprintf(lock, sizeof lock, "%s/timing.lock", dir);
    setenv("SHALE_TIMING_LOCK", lock, 1);
    // On every CPU, as Claude Code's shell starts a `shale` (the `shale`
    // that runs the tests may have put this process on fewer).
    CpusOnline online;
    EXPECT(cpus_online(&online));
    EXPECT_EQ(cpus_set_own(&online.mask), 0);
    EXPECT_EQ(cpus_start(), 0);
    cpus_state.quiet_most_pct = 100;
    bool several = cpus_count(&online.mask) > 1;
    static Ran x;
    ran_source(&x, S("function cpus_of(o)\n"
                     "  local r = host(\"run\", {\"cat\", \"/proc/self/status\"}, o)\n"
                     "  return re_find(r.out, \"Cpus_allowed_list:[\\t ]+([0-9,-]+)\").group .. \" \" .. (r.timing_wait_ms >= 0 and \"waited\" or \"\")\n"
                     "end\n"
                     "function f(o) return host(\"run\", {\"true\"}, o) end\n"
                     "local w = \"test: the program's own status\"\n"
                     "local got = attempt(cpus_of, {timeout_ms = 5000, whole = 8192, want = w, timing = true})\n"
                     "print(got.ok and got.value or got.error)\n"
                     "print(attempt(f, {timeout_ms = 1000, tail = 1, timing = true, cpus = {0}}).error)\n"
                     "print(attempt(f, {timeout_ms = 1000, tail = 1, cpus = {1}}).error)\n"),
               ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    if (several) {
        EXPECT_STR(host_text_of(&x), S("1 waited\n"
                                       "`run`'s `timing = true` puts the program on CPU 1 itself, and takes no `cpus`: drop the `cpus`\n"
                                       "`run`'s `cpus` names CPU 1, the timing CPU, which every run shares unless a timing holds the timing lock: a timing says `timing = true` (in place of `cpus`), which takes the lock and CPU 1 (host/cpus.c)\n"));
        EXPECT_EQ(x.r.host_runs, 1);
    } else {
        EXPECT(str_starts_with(host_text_of(&x), S("`run`'s `timing`: this machine has one CPU online")));
        EXPECT_EQ(x.r.host_runs, 0);
    }
    // The run over, the lock is free and this process is on every CPU.
    EXPECT(!cpus_lock_held());
    CpuMask own;
    EXPECT_EQ(cpus_own(&own), 0);
    EXPECT(cpus_same(&own, &online.mask));
    cpus_state.quiet_most_pct = CPUS_QUIET_MOST_PCT;
    ran_free(&x);
}

TEST(run_keeps_a_line_of_4096_bytes_whole_unset_and_cuts_one_past_it) {
    // The default width, 4 KiB: a line exactly that long comes back whole,
    // one byte longer keeps both ends and says the byte left out, and a
    // `width` given still cuts where it says.
    static Ran x;
    ran_source(&x, S("local s = \"\"\nfor i = 1, 4095 do s = s .. \"x\" end\ns = s .. \"P\"\n"
                     "local a = host(\"run\", {\"printf\", s}, {timeout_ms = 5000, tail = 1}).out\n"
                     "local b = host(\"run\", {\"printf\", s .. \"Q\"}, {timeout_ms = 5000, tail = 1}).out\n"
                     "local c = host(\"run\", {\"printf\", \"0123456789AB\"}, {timeout_ms = 5000, tail = 1, width = 10}).out\n"
                     "print(#a, sub(a, -3), #b, sub(b, 2047, 2075), sub(b, -4))\nprint(c)\n"),
               ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    EXPECT_STR(host_text_of(&x), S("4097\txP\n\t4122\txx \xe2\x80\xa6 1 byte left out \xe2\x80\xa6 xx\txPQ\n\n"
                                   "01234 \xe2\x80\xa6 2 bytes left out \xe2\x80\xa6 789AB\n\n"));
    EXPECT_EQ(x.r.host_runs, 3);
    ran_free(&x);
}

TEST(run_s_nice_sets_the_programs_niceness_and_refuses_one_past_19) {
    // The program reads its own niceness, /proc/self/stat's 19th field:
    // 19 when asked, whatever `shale`'s own, and `shale`'s own unset (the
    // tests may run under `nice`, so that one is read, not assumed).
    errno = 0;
    int own = getpriority(PRIO_PROCESS, 0);
    EXPECT_EQ(errno, 0);
    static Ran x;
    ran_source(&x, S("function niceness(o)\n"
                     "  local s = host(\"run\", {\"cat\", \"/proc/self/stat\"}, o).out\n"
                     "  return words(sub(s, find(s, \") \") + 2))[17]\n"
                     "end\n"
                     "function f(o) return host(\"run\", {\"true\"}, o) end\n"
                     "function g(a) return host(\"run\", a, {timeout_ms = 1000, tail = 1}) end\n"
                     "local w = \"test: the program's own stat\"\n"
                     "print(niceness({timeout_ms = 5000, whole = 4096, want = w, nice = 19}), niceness({timeout_ms = 5000, whole = 4096, want = w}))\n"
                     "print(attempt(f, {timeout_ms = 1000, tail = 1, nice = 20}).error)\n"
                     "print(attempt(f, {timeout_ms = 1000, tail = 1, nice = -1}).error)\n"
                     "print(attempt(f, {timeout_ms = 1000, tail = 1, nice = \"19\"}).error)\n"
                     "print(attempt(g, {\"nice\", \"true\"}).error)\n"),
               ran_budgets());
    EXPECT_OK_IN(&x.r.ctx, x.ran);
    Buf want = buf_make(&x.host);
    EXPECT(buf_lit(&want, "19\t") == OK);
    EXPECT(buf_i64(&want, own) == OK);
    EXPECT(buf_lit(&want, "\n`run`'s `nice` is 0 to 19 (19 the lowest priority), not 20\n"
                          "`run`: its `nice` must be 0 or more, not -1\n"
                          "`run`: its `nice` must be an integer, not a string\n"
                          "`run` of `nice`: a wrapper that runs another program: run that program, with run's own `nice = N` (0 to 19); {want = \"tag: why\"} to run it anyway\n") == OK);
    EXPECT_STR(host_text_of(&x), buf_view(&want));
    // Only the two that were asked to run did: the refusals came first.
    EXPECT_EQ(x.r.host_runs, 2);
    ran_free(&x);
}

TEST_PART(host_run, TEST_CASE(run_s_nice_sets_the_programs_niceness_and_refuses_one_past_19),
          TEST_CASE(run_s_cpus_puts_the_program_on_those_cpus_and_refuses_a_set_that_is_not_there),
          TEST_CASE(run_s_timing_runs_the_program_on_cpu_1_under_the_lock_and_lets_it_go),
          TEST_CASE(run_keeps_a_line_of_4096_bytes_whole_unset_and_cuts_one_past_it),
          TEST_CASE(run_keeps_the_head_and_tail_and_answers_every_field), TEST_CASE(run_charges_its_output_a_step_per_16_bytes),
          TEST_CASE(run_refuses_each_bad_call_with_its_message), TEST_CASE(run_s_whole_is_a_byte_limit_and_an_output_past_it_says_so),
          TEST_CASE(a_stream_past_the_arena_budget_stops_on_it_and_the_program_is_ended),
          TEST_CASE(a_cpu_budget_stops_naming_the_stage_and_how_the_program_ended),
          TEST_CASE(the_scrubber_holds_back_a_secret_split_across_reads_and_widens_an_overlap),
          TEST_CASE(the_scrubber_takes_out_a_part_of_a_secret_twelve_bytes_or_more),
          TEST_CASE(the_time_line_keeps_the_slowest_three_and_both_ends_of_a_long_argv), TEST_CASE(sleep_takes_0_to_600000_ms_and_counts_its_time),
          TEST_CASE(a_job_runs_past_its_start_is_waited_for_and_a_stopped_run_ends_the_rest), TEST_CASE(a_folder_given_to_the_run_goes_at_its_end_but_one_kept), TEST_CASE(a_folder_stays_while_a_job_the_run_started_runs_and_goes_once_it_ends), TEST_CASE(a_poll_of_job_alive_holds_the_arena_flat),
          TEST_CASE(job_calls_refuse_each_bad_call_with_its_message));

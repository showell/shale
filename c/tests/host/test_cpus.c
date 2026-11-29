// cpus.c's tests: the online list and /proc/stat read, `shale`'s start
// (every CPU by default, CPU 0 while a timing holds the lock, a set chosen
// kept, a machine of one CPU left alone), and the timing lock taken, held on
// CPU 0, and let go at a timing's end and at its kill. Each start is a
// forked child that sets its CPUs as a launcher would, starts as main does,
// then execs `cat` of its own /proc/self/status, whose Cpus_allowed_list is
// what the kernel gave the program. The lock is a file of the test's own
// (SHALE_TIMING_LOCK), under c/out/cpus-tmp, so the box's timings never see
// it.
#define _GNU_SOURCE
#include "test.h"

#include <signal.h>
#include <sys/wait.h>

#include "../../host/cpus.c"

SLICE_TYPE(PipeEnds, int);

// The test's lock file, made once in a folder of its own, its path pinned
// in SHALE_TIMING_LOCK for this process and every child.
static const char *test_lock(void) { // cstr: the environment's
    static char path[PATH_MAX + 16];
    static bool made = false;
    if (!made) {
        made = true;
        mkdir("c/out/cpus-tmp", 0777);
        char tmpl[] = "c/out/cpus-tmp/t.XXXXXX";
        char dir[PATH_MAX];
        if (mkdtemp(tmpl) == NULL || realpath(tmpl, dir) == NULL) abort();
        snprintf(path, sizeof path, "%s/timing.lock", dir);
        int fd = open(path, O_RDONLY | O_CREAT | O_CLOEXEC, 0600);
        if (fd >= 0) close(fd);
        setenv("SHALE_TIMING_LOCK", path, 1);
    }
    return path;
}

// The lock held, exclusive, as a timing holds it; the file, or -1.
static int hold_lock(void) {
    int fd = open(test_lock(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) return -1;
    if (flock(fd, LOCK_EX | LOCK_NB) != 0) {
        close(fd);
        return -1;
    }
    return fd;
}

// The Cpus_allowed_list of a program started by a process that was put on
// `start`, then started as `shale` starts; "" when it did not run.
static Str started_cpus(const CpuMask *start) {
    static char got[8192];
    (void)test_lock();
    int fds[2];
    if (pipe(fds) != 0) return S("");
    PipeEnds ends = {fds, 2};
    int r = at(ends, 0);
    int w = at(ends, 1);
    pid_t pid = fork();
    if (pid == 0) {
        dup2(w, 1);
        close(r);
        if (cpus_set_own(start) != 0) _exit(3);
        if (cpus_start() != 0) _exit(4);
        execlp("cat", "cat", "/proc/self/status", (char *)NULL);
        _exit(5);
    }
    close(w);
    size_t n = 0;
    while (n < sizeof got) {
        ssize_t k = read(r, got + n, sizeof got - n);
        if (k <= 0) break; // skip: the end of the program's output
        n += (size_t)k;
    }
    close(r);
    int status = 0;
    waitpid(pid, &status, 0);
    if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) return S("");
    Str all = {got, n};
    Str key = S("Cpus_allowed_list:\t");
    size_t at_key = mem_find(all.ptr, all.len, key.ptr, key.len);
    if (at_key == SIZE_MAX) return S("");
    Str rest = str_sub(all, at_key + key.len, all.len);
    const char *nl = str_find_byte(rest, '\n');
    return nl == NULL ? rest : str_sub(rest, 0, (size_t)(nl - rest.ptr));
}

// The highest CPU online: on a machine of one CPU, the work CPU.
static size_t last_online(const CpusOnline *o) {
    size_t last = 0;
    for (size_t cpu = 0; cpu < CPUS_MOST; cpu++) {
        if (cpus_has(&o->mask, cpu)) last = cpu;
    }
    return last;
}

TEST(the_online_list_reads_ranges_and_lists_and_refuses_the_rest) {
    CpuMask m;
    EXPECT(cpus_parse(S("0-1"), &m));
    EXPECT_EQ(cpus_count(&m), 2);
    EXPECT(cpus_parse(S("0,2-5"), &m));
    EXPECT_EQ(cpus_count(&m), 5);
    EXPECT(cpus_has(&m, 0) && !cpus_has(&m, 1) && cpus_has(&m, 2) && cpus_has(&m, 5) && !cpus_has(&m, 6));
    EXPECT(cpus_parse(S("7"), &m));
    EXPECT(cpus_has(&m, 7) && cpus_count(&m) == 1);
    EXPECT(!cpus_parse(S(""), &m));
    EXPECT(!cpus_parse(S("1-0"), &m));
    EXPECT(!cpus_parse(S("0-"), &m));
    EXPECT(!cpus_parse(S("a"), &m));
    EXPECT(!cpus_parse(S("0;1"), &m));
    EXPECT(!cpus_parse(S("1024"), &m));
    // This machine's own list reads, and holds the work CPU.
    CpusOnline o;
    EXPECT(cpus_online(&o));
    EXPECT(cpus_has(&o.mask, CPUS_WORK));
    EXPECT(o.text.len > 0);
}

TEST(a_cpu_s_ticks_read_from_proc_stat_s_text) {
    Str stat = S("cpu  9 9 9 9 9 9 9 9 0 0\ncpu0 1 1 1 1 1 1 1 1 0 0\ncpu1 10 20 30 400 5 6 7 8 0 0\ncpu12 1 1 1 1 1 1 1 1 0 0\nintr 5\n");
    CpusTicks t;
    EXPECT(cpus_ticks_parse(stat, 1, &t));
    EXPECT_EQ(t.busy, 10 + 20 + 30 + 6 + 7);
    EXPECT_EQ(t.all, 10 + 20 + 30 + 6 + 7 + 400 + 5 + 8);
    EXPECT(cpus_ticks_parse(stat, 12, &t));
    EXPECT_EQ(t.all, 8);
    EXPECT(!cpus_ticks_parse(stat, 2, &t));
    EXPECT(!cpus_ticks_parse(S("cpu1 1 2\n"), 1, &t));
    // This machine's CPU 0 reads.
    EXPECT(cpus_ticks(CPUS_WORK, &t));
    EXPECT(t.all > 0);
}

TEST(by_default_a_shale_started_on_every_cpu_stays_on_them) {
    // Started on every CPU online, as Claude Code's shell starts it, with no
    // timing: the program has them all (a machine of one CPU, its one).
    CpusOnline o;
    EXPECT(cpus_online(&o));
    EXPECT_STR(started_cpus(&o.mask), o.text);
}

TEST(while_a_timing_holds_the_lock_a_new_shale_starts_on_cpu_0) {
    CpusOnline o;
    EXPECT(cpus_online(&o));
    int fd = hold_lock();
    EXPECT(fd >= 0);
    EXPECT_STR(started_cpus(&o.mask), S("0"));
    close(fd);
    // The lock let go, the next start has every CPU again.
    EXPECT_STR(started_cpus(&o.mask), o.text);
}

TEST(a_shale_started_on_fewer_cpus_than_the_machine_s_keeps_them) {
    // A timing's program that is a `shale`: on CPU 1, the last CPU here, it
    // stays there, held lock or not, rather than being moved to 0.
    CpusOnline o;
    EXPECT(cpus_online(&o));
    size_t last = last_online(&o);
    CpuMask one;
    cpus_only(&one, last);
    char want[24];
    int len = snprintf(want, sizeof want, "%zu", last);
    Str w = {want, (size_t)len};
    EXPECT_STR(started_cpus(&one), w);
    int fd = hold_lock();
    EXPECT(fd >= 0);
    EXPECT_STR(started_cpus(&one), w);
    close(fd);
}

TEST(the_start_decides_who_follows_the_lock_and_leaves_one_cpu_alone) {
    CpuMask two;
    EXPECT(cpus_parse(S("0-1"), &two));
    CpuMask zero;
    cpus_only(&zero, 0);
    CpuMask one;
    cpus_only(&one, 1);
    EXPECT(cpus_start_follows(&two, &two, false));
    EXPECT(cpus_start_follows(&two, &two, true));
    // On CPU 0 alone: put there by a `shale` that followed the lock, or by
    // a launcher on purpose when the lock is free.
    EXPECT(cpus_start_follows(&two, &zero, true));
    EXPECT(!cpus_start_follows(&two, &zero, false));
    EXPECT(!cpus_start_follows(&two, &one, true));
    EXPECT(!cpus_start_follows(&two, &one, false));
    // A machine of one CPU: nothing follows, nothing moves.
    EXPECT(!cpus_start_follows(&zero, &zero, false));
    EXPECT(!cpus_start_follows(&zero, &zero, true));
}

TEST(a_timing_holds_the_lock_on_cpu_0_and_lets_it_go_at_its_end) {
    CpusOnline o;
    EXPECT(cpus_online(&o));
    if (cpus_count(&o.mask) < 2 || !cpus_has(&o.mask, CPUS_TIMING)) return; // skip: a machine of one CPU has no timing
    (void)test_lock();
    // On every CPU, as Claude Code's shell starts a `shale` (the `shale`
    // that runs the tests may have put this process on fewer).
    EXPECT_EQ(cpus_set_own(&o.mask), 0);
    EXPECT_EQ(cpus_start(), 0);
    EXPECT(cpus_state.follows);
    // The lock alone: any CPU 1 is quiet enough.
    cpus_state.quiet_most_pct = 100;
    CpusTaken t;
    cpus_timing_take(5000, &t);
    EXPECT_EQ(t.took, CPUS_TAKEN);
    EXPECT(cpus_lock_held());
    CpuMask own;
    EXPECT_EQ(cpus_own(&own), 0);
    CpuMask work;
    cpus_only(&work, CPUS_WORK);
    EXPECT(cpus_same(&own, &work));
    // A second timing waits, then is refused, and the first still holds.
    CpusTaken second;
    cpus_timing_take(100, &second);
    EXPECT_EQ(second.took, CPUS_LOCK_BUSY);
    EXPECT(second.fd < 0);
    EXPECT(cpus_lock_held());
    cpus_timing_release(&t.fd);
    EXPECT(!cpus_lock_held());
    EXPECT_EQ(cpus_own(&own), 0);
    EXPECT(cpus_same(&own, &o.mask));
    cpus_state.quiet_most_pct = CPUS_QUIET_MOST_PCT;
}

TEST(a_killed_timing_lets_the_lock_go) {
    CpusOnline o;
    EXPECT(cpus_online(&o));
    if (cpus_count(&o.mask) < 2 || !cpus_has(&o.mask, CPUS_TIMING)) return; // skip: a machine of one CPU has no timing
    (void)test_lock();
    EXPECT_EQ(cpus_start(), 0);
    int fds[2];
    EXPECT(pipe(fds) == 0);
    PipeEnds ends = {fds, 2};
    pid_t pid = fork();
    if (pid == 0) {
        close(at(ends, 0));
        if (cpus_set_own(&o.mask) != 0 || cpus_start() != 0) _exit(3);
        cpus_state.quiet_most_pct = 100;
        CpusTaken t;
        cpus_timing_take(5000, &t);
        char said = t.took == CPUS_TAKEN ? 'y' : 'n';
        if (write(at(ends, 1), &said, 1) != 1) _exit(4);
        pause();
        _exit(0);
    }
    close(at(ends, 1));
    char said = 0;
    EXPECT(read(at(ends, 0), &said, 1) == 1);
    close(at(ends, 0));
    EXPECT_EQ(said, 'y');
    EXPECT(cpus_lock_held());
    kill(pid, SIGKILL);
    int status = 0;
    waitpid(pid, &status, 0);
    EXPECT(WIFSIGNALED(status));
    EXPECT(!cpus_lock_held());
}

TEST_MAIN(TEST_CASE(the_online_list_reads_ranges_and_lists_and_refuses_the_rest),
          TEST_CASE(a_cpu_s_ticks_read_from_proc_stat_s_text),
          TEST_CASE(by_default_a_shale_started_on_every_cpu_stays_on_them),
          TEST_CASE(while_a_timing_holds_the_lock_a_new_shale_starts_on_cpu_0),
          TEST_CASE(a_shale_started_on_fewer_cpus_than_the_machine_s_keeps_them),
          TEST_CASE(the_start_decides_who_follows_the_lock_and_leaves_one_cpu_alone),
          TEST_CASE(a_timing_holds_the_lock_on_cpu_0_and_lets_it_go_at_its_end),
          TEST_CASE(a_killed_timing_lets_the_lock_go))

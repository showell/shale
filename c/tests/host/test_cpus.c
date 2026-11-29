// cpus.c's tests: the online list read, and `shale`'s start held to the work
// CPU, which a program it starts inherits, unless it was put on fewer CPUs
// than the machine's on purpose. Each start is a forked child that sets its
// CPUs as a launcher would, holds itself as main does, then execs `cat` of
// its own /proc/self/status, whose Cpus_allowed_list is what the kernel gave
// the program.
#define _GNU_SOURCE
#include "test.h"

#include <sys/wait.h>

#include "../../host/cpus.c"

SLICE_TYPE(PipeEnds, int);

// The Cpus_allowed_list of a program started by a process that was put on
// `start`, then held to the work CPU as `shale` holds itself; "" when it
// did not run.
static Str started_cpus(const CpuMask *start) {
    static char got[8192];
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
        if (cpus_hold_to_work() != 0) _exit(4);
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

TEST(shale_s_start_on_every_cpu_holds_it_to_the_work_cpu_and_its_program_inherits_it) {
    // Started on every CPU online, as Claude Code's shell starts it: the
    // program runs on CPU 0 alone. (A machine of one CPU has only that.)
    CpusOnline o;
    EXPECT(cpus_online(&o));
    EXPECT_STR(started_cpus(&o.mask), S("0"));
}

TEST(a_shale_started_on_fewer_cpus_than_the_machine_s_keeps_them) {
    // A timing harness's `run` with `cpus = {1}` that starts a `shale`: it
    // stays on CPU 1, the last CPU here, rather than being moved back to 0.
    CpusOnline o;
    EXPECT(cpus_online(&o));
    size_t last = last_online(&o);
    CpuMask one;
    cpus_clear(&one);
    cpus_add(&one, last);
    char want[24];
    int len = snprintf(want, sizeof want, "%zu", last);
    Str w = {want, (size_t)len};
    EXPECT_STR(started_cpus(&one), w);
}

TEST_MAIN(TEST_CASE(the_online_list_reads_ranges_and_lists_and_refuses_the_rest),
          TEST_CASE(shale_s_start_on_every_cpu_holds_it_to_the_work_cpu_and_its_program_inherits_it),
          TEST_CASE(a_shale_started_on_fewer_cpus_than_the_machine_s_keeps_them))

// cpus.c: the CPUs `shale` and the programs it starts run on.
//
// On our box, timings are taken on CPU 1: a benchmark pins the program it
// times there, and a timing is only as clean as that CPU is quiet. Every
// command an agent runs on the box is a `shale` (builds, tests, lanes), so
// `shale` holds itself to the work CPU at its start (`cpus_hold_to_work`,
// called from shale.c's main), and every program it starts, and all they
// start, inherit that. A program runs elsewhere only when its `run` says so,
// `cpus = {1}` (host_run.c), set in the child before its exec
// (spawn_child.c), so the only things on CPU 1 are the ones that asked.
//
// A CPU affinity is not a cgroup's cpuset: a program may widen its own (as
// `taskset -c 1` does), so this keeps CPU 1 quiet by default, not by force.
//
// The calls are raw system calls on a mask of our own, so the child's is
// async-signal safe (spawn_child.c's DRAGON). The including file defines
// _GNU_SOURCE before its first include, for syscall. Its functions are
// `static inline`, as landlock.c's are: a unit that includes it for
// spawn_child.c (the tests) calls only some of them.

#include <errno.h>
#include <fcntl.h>
#include <sys/syscall.h>
#include <unistd.h>

// The work CPU: where `shale`, its script and every program it starts run
// unless a `run` names other CPUs. It is 0 because the benchmarks pin the
// programs they time to CPU 1 (roc-js's x86/executables.shale, `pinned_run`).
// shale.c's `--help` and its refusal at the start name it, as the docs do.
enum { CPUS_WORK = 0 };

// The most CPUs a mask holds, Linux's default CONFIG_NR_CPUS on x86-64's
// largest configurations: a machine past it is one Shale does not run on.
enum { CPUS_MOST = 1024 };

// A set of CPUs by number, as the kernel's affinity calls take one: bit `n`
// of the words is CPU `n`.
typedef struct {
    uint64_t bits[CPUS_MOST / 64];
} CpuMask;

SLICE_TYPE(CpuWords, uint64_t);

// The mask's words, to read or change by `at`. A read through a const mask
// casts the const away and writes nothing.
static inline CpuWords cpus_words(const CpuMask *m) {
    CpuWords w = {(uint64_t *)m->bits, CPUS_MOST / 64};
    return w;
}

static inline void cpus_clear(CpuMask *m) {
    memset(m, 0, sizeof *m);
}

static inline void cpus_add(CpuMask *m, size_t cpu) {
    CpuWords w = cpus_words(m);
    at(w, cpu / 64) |= (uint64_t)1 << (cpu % 64);
}

static inline bool cpus_has(const CpuMask *m, size_t cpu) {
    if (cpu >= CPUS_MOST) return false;
    CpuWords w = cpus_words(m);
    return (at(w, cpu / 64) >> (cpu % 64) & 1) != 0;
}

static inline size_t cpus_count(const CpuMask *m) {
    size_t n = 0;
    for (size_t cpu = 0; cpu < CPUS_MOST; cpu++) n += cpus_has(m, cpu) ? 1 : 0;
    return n;
}

static inline bool cpus_same(const CpuMask *a, const CpuMask *b) {
    return mem_compare(a->bits, b->bits, sizeof a->bits) == 0;
}

// A CPU's number at `text`'s byte `*i`, into `*out`, `*i` moved past it.
// False for no digit, or a number past CPUS_MOST.
static inline bool cpus_number(Str text, size_t *i, size_t *out) {
    size_t n = 0;
    size_t start = *i;
    while (*i < text.len && str_byte(text, *i) >= '0' && str_byte(text, *i) <= '9') {
        n = n * 10 + (size_t)(str_byte(text, *i) - '0');
        if (n >= CPUS_MOST) return false;
        (*i)++;
    }
    *out = n;
    return *i > start;
}

// The CPUs the kernel has online, as /sys/devices/system/cpu/online lists
// them (`0-1`, `0,2-5`): the mask, and the list's text (its newline
// dropped) for a refusal to name.
typedef struct {
    CpuMask mask;
    char room[256];
    Str text;
} CpusOnline;

// The list in `text` into `out`. False when it does not parse.
static inline bool cpus_parse(Str text, CpuMask *out) {
    cpus_clear(out);
    size_t i = 0;
    while (i < text.len) {
        size_t from = 0;
        if (!cpus_number(text, &i, &from)) return false;
        size_t to = from;
        if (i < text.len && str_byte(text, i) == '-') {
            i++;
            if (!cpus_number(text, &i, &to) || to < from) return false;
        }
        for (size_t cpu = from; cpu <= to; cpu++) cpus_add(out, cpu);
        if (i < text.len && str_byte(text, i) != ',') return false;
        i++;
    }
    return cpus_count(out) > 0;
}

// The CPUs online into `out`. False when the file does not read or does not
// parse.
static inline bool cpus_online(CpusOnline *out) {
    memset(out, 0, sizeof *out);
    out->text = S("");
    int fd = open("/sys/devices/system/cpu/online", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    ssize_t n = read(fd, out->room, sizeof out->room);
    close(fd);
    if (n <= 0) return false;
    Str text = {out->room, (size_t)n};
    while (text.len > 0 && (str_byte(text, text.len - 1) == '\n' || str_byte(text, text.len - 1) == ' ')) text.len--;
    out->text = text;
    return cpus_parse(text, &out->mask);
}

// This process's own CPUs (sched_getaffinity, raw) into `out`; an errno, or 0.
static inline int cpus_own(CpuMask *out) {
    cpus_clear(out);
    if (syscall(SYS_sched_getaffinity, 0, sizeof out->bits, out->bits) < 0) return errno;
    return 0;
}

// This process put on `m` alone (sched_setaffinity, raw, async-signal safe);
// an errno, or 0.
static inline int cpus_set_own(const CpuMask *m) {
    if (syscall(SYS_sched_setaffinity, 0, sizeof m->bits, m->bits) != 0) return errno;
    return 0;
}

// `shale`'s start: this process held to CPUS_WORK, when it was handed every
// CPU the machine has online. A machine of one CPU has nothing to keep
// clean, and a process handed fewer than all of them was put there on
// purpose (a `run`'s `cpus`, a `taskset`, a cgroup), so it keeps them: a
// `shale` that a timing harness starts on CPU 1 stays there. An errno when a
// call failed, else 0; the caller refuses to run on one.
static inline int cpus_hold_to_work(void) {
    CpusOnline online;
    if (!cpus_online(&online)) return ENOENT;
    if (cpus_count(&online.mask) <= 1 || !cpus_has(&online.mask, CPUS_WORK)) return 0;
    CpuMask own;
    int err = cpus_own(&own);
    if (err != 0) return err;
    if (!cpus_same(&own, &online.mask)) return 0;
    CpuMask work;
    cpus_clear(&work);
    cpus_add(&work, CPUS_WORK);
    return cpus_set_own(&work);
}

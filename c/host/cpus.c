// cpus.c: the CPUs `shale` and the programs it starts run on, and the timing
// lock.
//
// On our box, timings are taken on CPU 1, and a timing is only as clean as
// that CPU is quiet. Every command an agent runs on the box is a `shale`
// (builds, tests, lanes), so the rule is `shale`'s:
// - **By default every CPU is used.** A `shale` started on every CPU online
//   stays on them all, and so do the programs it starts.
// - **A timing takes the timing lock** (`run`'s `timing = true`,
//   host_run.c): an flock, exclusive, on a fixed file
//   (`cpus_lock_path`: `~/.local/state/shale/timing.lock`, or the file
//   SHALE_TIMING_LOCK names), held by the timing's `shale` for that one
//   `run` and no longer. Its program runs on CPU 1 (CPUS_TIMING).
// - **While it is held, every `shale` that follows the lock is on CPU 0**
//   (CPUS_WORK): one started then puts itself there at its start
//   (`cpus_start`, from shale.c's main), and one already running moves
//   itself there before each program it starts (`cpus_follow_lock`, from
//   host_run.c's spawn and jobs.c's), so its programs start there. Once the
//   lock is free, the next program it starts is back on every CPU.
// - **What was already running on CPU 1 is waited out, not moved:** the
//   timing waits, at most CPUS_QUIET_WAIT_MS, for a window in which CPU 1
//   was busy no more than CPUS_QUIET_MOST_PCT of its time (/proc/stat), and
//   otherwise is refused, saying so. Moving other processes' affinities was
//   not chosen: which processes are `shale`'s is not knowable soundly (an
//   orphan is reparented), and what is moved would not move back.
// A `shale` follows the lock when it was started on every CPU, or on CPU 0
// alone while the lock was held (as a `shale` started by one that followed
// it is). One started on other CPUs (a timing's program, a `taskset`, a
// cgroup) keeps them for its life and never follows. A machine of one CPU
// is left as it is, and has no timing.
//
// The lock cannot go stale: the kernel drops an flock when the last file
// that holds it closes, so a timing's `shale` that ends, is killed or
// crashes lets it go. The file is close-on-exec, so no program holds it. A
// program started on CPU 0 while the lock was held stays there for its life
// unless it is a `shale`.
//
// A CPU affinity is not a cgroup's cpuset: a program may widen its own (as
// `taskset -c 1` does), and what `shale` does not start (Claude Code,
// systemd's services) does not follow, so CPU 1 is quiet by agreement and by
// the wait, not by force.
//
// The child's calls are raw system calls on a mask of our own, so they are
// async-signal safe (spawn_child.c's DRAGON). The including file defines
// _GNU_SOURCE before its first include, for syscall. Its functions are
// `static inline`, as landlock.c's are: a unit that includes it for
// spawn_child.c (the tests) calls only some of them.

#include <errno.h>
#include <fcntl.h>
#include <limits.h>
#include <stdlib.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>

// The work CPU: where every `shale` that follows the lock runs while a
// timing holds it. shale.c's `--help` and its refusal at the start name it,
// as the docs do.
enum { CPUS_WORK = 0 };

// The timing CPU: where a timing's program runs (`run`'s `timing = true`).
enum { CPUS_TIMING = 1 };

// The timing's wait for a quiet CPU 1: at most CPUS_QUIET_WAIT_MS in all
// (the lock's wait included), judged by windows of CPUS_QUIET_WINDOW_MS, a
// window quiet when CPU 1 was busy (user, nice, system, irq, softirq) no
// more than CPUS_QUIET_MOST_PCT of its ticks. A quiet box reads 0 to 5 ticks
// of a window's 50 (2026-11-29); a window of 500 ms is 50 ticks at 100 Hz,
// so the bound is 5.
enum {
    CPUS_QUIET_WAIT_MS = 60000,
    CPUS_QUIET_WINDOW_MS = 500,
    CPUS_QUIET_MOST_PCT = 10,
};

// How often a timing tries the lock again while another timing holds it.
enum { CPUS_LOCK_RETRY_MS = 20 };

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

// A mask of one CPU.
static inline void cpus_only(CpuMask *m, size_t cpu) {
    cpus_clear(m);
    cpus_add(m, cpu);
}

// ── The timing lock ──

SLICE_TYPE(CpusChars, char);

// A NUL-ended string of the system's (the environment's, the lock's path)
// as a Str.
static inline Str cpus_str(const char *s) { // cstr: the system's own
    Str out = {s, strlen(s)};
    return out;
}

// The process's own CPU state, set once at `cpus_start`: whether it follows
// the lock, the CPUs online then, a quiet window's bound, and the lock's
// path, NUL-ended ("" when none can be said: no SHALE_TIMING_LOCK and no
// absolute HOME).
typedef struct {
    bool follows;
    CpuMask online;
    // The busiest a quiet window of CPU 1 is, in percent of its ticks:
    // CPUS_QUIET_MOST_PCT, which a test of the lock alone raises to 100.
    uint64_t quiet_most_pct;
    char lock[PATH_MAX];
} CpusState;

static CpusState cpus_state;

// The lock's path into `room`, NUL-ended: SHALE_TIMING_LOCK's (an absolute
// path, which tests pin), else `$HOME/.local/state/shale/timing.lock`. 0, or
// EINVAL for a SHALE_TIMING_LOCK that is not absolute, ENOENT for no HOME
// that is absolute, ENAMETOOLONG for a path past the room.
static inline int cpus_lock_path(CpusChars room) {
    at(room, 0) = 0;
    const char *pinned = getenv("SHALE_TIMING_LOCK"); // cstr: the environment's
    const char *home = getenv("HOME"); // cstr: the environment's
    Str head = S("");
    Str tail = S("/.local/state/shale/timing.lock");
    if (pinned != NULL) {
        head = cpus_str(pinned);
        tail = S("");
        if (head.len == 0 || str_byte(head, 0) != '/') return EINVAL;
    } else {
        if (home == NULL) return ENOENT;
        head = cpus_str(home);
        if (head.len == 0 || str_byte(head, 0) != '/') return ENOENT;
    }
    if (head.len + tail.len + 1 > room.len) return ENAMETOOLONG;
    mem_copy(&at(room, 0), head.ptr, head.len);
    if (tail.len > 0) mem_copy(&at(room, head.len), tail.ptr, tail.len);
    at(room, head.len + tail.len) = 0;
    return 0;
}

// Whether the lock has a path (`cpus_lock_path` said one).
static inline bool cpus_lock_named(void) {
    CpusChars p = {cpus_state.lock, sizeof cpus_state.lock};
    return at(p, 0) != 0;
}

// The lock file opened to read, close-on-exec; -1 when it is not there or
// does not open (then no timing can hold it either: a timing opens the same
// path).
static inline int cpus_lock_open(void) {
    if (!cpus_lock_named()) return -1;
    return open(cpus_state.lock, O_RDONLY | O_CLOEXEC);
}

// Whether a timing holds the lock now: a shared flock that would wait.
static inline bool cpus_lock_held(void) {
    int fd = cpus_lock_open();
    if (fd < 0) return false;
    bool held = false;
    while (true) {
        if (flock(fd, LOCK_SH | LOCK_NB) == 0) break;
        if (errno == EINTR) continue;
        held = errno == EWOULDBLOCK;
        break;
    }
    close(fd); // the shared flock, if taken, goes with it
    return held;
}

// The lock file made when it is not there, its folders with it under HOME
// (a pinned path's folder is the pinner's): best effort, as a file that
// cannot be made is said by the timing that needs it (`cpus_timing_take`).
static inline void cpus_lock_make(void) {
    if (!cpus_lock_named()) return;
    if (access(cpus_state.lock, F_OK) == 0) return;
    if (getenv("SHALE_TIMING_LOCK") == NULL) {
        CpusChars p = {cpus_state.lock, sizeof cpus_state.lock};
        Str all = cpus_str(cpus_state.lock);
        Str tail = S("/.local/state/shale/timing.lock");
        size_t home = all.len - tail.len;
        // Each folder of the tail but the file: `/.local`, `/state`, `/shale`.
        size_t cut = home + 1;
        while (cut < all.len) {
            if (at(p, cut) == '/') {
                at(p, cut) = 0;
                (void)mkdir(cpus_state.lock, 0700); // ignored: one already there is the answer, and a failure shows at the open
                at(p, cut) = '/';
            }
            cut++;
        }
    }
    int fd = open(cpus_state.lock, O_RDONLY | O_CREAT | O_CLOEXEC, 0600);
    if (fd >= 0) close(fd);
}

// `shale`'s start decided: whether a process on `own`, the machine's CPUs
// `online`, the lock `held` or not, follows the lock. On every CPU it does;
// on CPU 0 alone it does when the lock is held (it was put there by a
// `shale` that followed it); on any other set it keeps them. A machine of
// one CPU never does.
static inline bool cpus_start_follows(const CpuMask *online, const CpuMask *own, bool held) {
    if (cpus_count(online) <= 1 || !cpus_has(online, CPUS_WORK)) return false;
    if (cpus_same(own, online)) return true;
    CpuMask work;
    cpus_only(&work, CPUS_WORK);
    return held && cpus_same(own, &work);
}

// A process that follows the lock put where the lock says: CPU 0 alone
// while a timing holds it, every CPU online when none does. Nothing for one
// that does not follow. An errno, or 0.
static inline int cpus_follow_lock(void) {
    if (!cpus_state.follows) return 0;
    CpuMask m = cpus_state.online;
    if (cpus_lock_held()) cpus_only(&m, CPUS_WORK);
    return cpus_set_own(&m);
}

// `shale`'s start: the lock's path said, the file made if need be, whether
// this process follows the lock decided, and the process put where the lock
// says. An errno when a call failed (EINVAL for a SHALE_TIMING_LOCK that is
// not absolute), else 0; the caller refuses to run on one.
static inline int cpus_start(void) {
    memset(&cpus_state, 0, sizeof cpus_state);
    cpus_state.quiet_most_pct = CPUS_QUIET_MOST_PCT;
    CpusChars room = {cpus_state.lock, sizeof cpus_state.lock};
    int path = cpus_lock_path(room);
    if (path == EINVAL || path == ENAMETOOLONG) return path;
    CpusOnline online;
    if (!cpus_online(&online)) return ENOENT;
    cpus_state.online = online.mask;
    CpuMask own;
    int err = cpus_own(&own);
    if (err != 0) return err;
    cpus_lock_make();
    cpus_state.follows = cpus_start_follows(&online.mask, &own, cpus_lock_held());
    return cpus_follow_lock();
}

// Milliseconds on the monotonic clock.
static inline uint64_t cpus_now_ms(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000 + (uint64_t)ts.tv_nsec / 1000000;
}

static inline void cpus_sleep_ms(uint64_t ms) {
    struct timespec ts = {(time_t)(ms / 1000), (long)(ms % 1000) * 1000000L};
    while (nanosleep(&ts, &ts) != 0 && errno == EINTR) {
    }
}

// One CPU's ticks from /proc/stat: busy (user, nice, system, irq, softirq)
// and all (those, idle, iowait and steal).
typedef struct {
    uint64_t busy;
    uint64_t all;
} CpusTicks;

// CPU `cpu`'s ticks in the text of /proc/stat into `*out`; false when its
// line is not there or does not read.
static inline bool cpus_ticks_parse(Str stat, size_t cpu, CpusTicks *out) {
    char name_room[32];
    CpusChars name = {name_room, sizeof name_room};
    size_t n = 0;
    at(name, n++) = 'c';
    at(name, n++) = 'p';
    at(name, n++) = 'u';
    char digits_room[20];
    CpusChars digits = {digits_room, sizeof digits_room};
    size_t d = 0;
    size_t v = cpu;
    do {
        at(digits, d++) = (char)('0' + v % 10);
        v /= 10;
    } while (v > 0);
    while (d > 0) at(name, n++) = at(digits, --d);
    at(name, n++) = ' ';
    Str key = {name_room, n};
    size_t i = 0;
    while (i < stat.len) {
        Str rest = str_sub(stat, i, stat.len);
        const char *nl = str_find_byte(rest, '\n');
        Str line = nl == NULL ? rest : str_sub(rest, 0, (size_t)(nl - rest.ptr));
        i += line.len + 1;
        if (!str_starts_with(line, key)) continue; // skip: another CPU's line
        uint64_t f[8] = {0};
        SLICE_TYPE(CpusFields, uint64_t);
        CpusFields fields = {f, 8};
        size_t j = key.len;
        for (size_t k = 0; k < fields.len; k++) {
            while (j < line.len && str_byte(line, j) == ' ') j++;
            size_t start = j;
            uint64_t x = 0;
            while (j < line.len && str_byte(line, j) >= '0' && str_byte(line, j) <= '9') {
                x = x * 10 + (uint64_t)(str_byte(line, j) - '0');
                j++;
            }
            if (j == start) return false;
            at(fields, k) = x;
        }
        out->busy = at(fields, 0) + at(fields, 1) + at(fields, 2) + at(fields, 5) + at(fields, 6);
        out->all = out->busy + at(fields, 3) + at(fields, 4) + at(fields, 7);
        return true;
    }
    return false;
}

// CPU `cpu`'s ticks now, from /proc/stat; false when it does not read.
static inline bool cpus_ticks(size_t cpu, CpusTicks *out) {
    char room[65536];
    CpusChars r = {room, sizeof room};
    int fd = open("/proc/stat", O_RDONLY | O_CLOEXEC);
    if (fd < 0) return false;
    size_t n = 0;
    while (n < r.len) {
        ssize_t k = read(fd, &at(r, n), r.len - n);
        if (k < 0 && errno == EINTR) continue;
        if (k <= 0) break; // skip: the end of the file, or a read refused, which the parse says
        n += (size_t)k;
    }
    close(fd);
    Str stat = {room, n};
    return cpus_ticks_parse(stat, cpu, out);
}

// How a timing's take ended.
typedef enum {
    CPUS_TAKEN,
    // The lock file did not open or make (`err` says why).
    CPUS_NO_LOCK_FILE,
    // Another timing held the lock for the whole wait.
    CPUS_LOCK_BUSY,
    // CPU 1 was never quiet for a window in the wait (`busy_pct` the last).
    CPUS_NOT_QUIET,
    // /proc/stat did not read as CPU 1's ticks.
    CPUS_NO_TICKS,
} CpusTake;

// A timing's take: what it ended as, the lock's file (held, when TAKEN;
// -1 else), an errno, CPU 1's busy share in the last window and the ms
// waited.
typedef struct {
    CpusTake took;
    int fd;
    int err;
    uint64_t busy_pct;
    uint64_t waited_ms;
} CpusTaken;

// The timing lock taken and CPU 1 waited quiet, within `wait_ms` in all:
// the file opened (made if need be), an exclusive flock tried until it is
// had, this process put on CPU 0 (it follows the lock now held), then
// windows of CPUS_QUIET_WINDOW_MS read until one is quiet. Anything but
// TAKEN has closed the file, so the lock is free again.
static inline void cpus_timing_take(uint64_t wait_ms, CpusTaken *out) {
    memset(out, 0, sizeof *out);
    out->fd = -1;
    uint64_t start = cpus_now_ms();
    cpus_lock_make();
    int fd = cpus_lock_open();
    if (fd < 0) {
        out->took = CPUS_NO_LOCK_FILE;
        out->err = cpus_lock_named() ? errno : ENOENT;
        return;
    }
    while (true) {
        if (flock(fd, LOCK_EX | LOCK_NB) == 0) break;
        if (errno == EINTR) continue;
        if (errno != EWOULDBLOCK) {
            out->took = CPUS_NO_LOCK_FILE;
            out->err = errno;
            close(fd);
            return;
        }
        if (cpus_now_ms() - start >= wait_ms) {
            out->took = CPUS_LOCK_BUSY;
            out->waited_ms = cpus_now_ms() - start;
            close(fd);
            return;
        }
        cpus_sleep_ms(CPUS_LOCK_RETRY_MS);
    }
    int moved = cpus_follow_lock();
    if (moved != 0) {
        out->took = CPUS_NO_LOCK_FILE;
        out->err = moved;
        close(fd);
        return;
    }
    while (true) {
        CpusTicks before;
        CpusTicks after;
        if (!cpus_ticks(CPUS_TIMING, &before)) break;
        cpus_sleep_ms(CPUS_QUIET_WINDOW_MS);
        if (!cpus_ticks(CPUS_TIMING, &after)) break;
        uint64_t all = after.all - before.all;
        uint64_t busy = after.busy - before.busy;
        out->busy_pct = all == 0 ? 100 : busy * 100 / all;
        out->waited_ms = cpus_now_ms() - start;
        if (all > 0 && busy * 100 <= all * cpus_state.quiet_most_pct) {
            out->took = CPUS_TAKEN;
            out->fd = fd;
            return;
        }
        if (out->waited_ms + CPUS_QUIET_WINDOW_MS > wait_ms) {
            out->took = CPUS_NOT_QUIET;
            close(fd);
            return;
        }
    }
    out->took = CPUS_NO_TICKS;
    close(fd);
}

// A timing's lock let go: the file closed, and this process put back where
// the lock now says.
static inline void cpus_timing_release(int *fd) {
    if (*fd < 0) return;
    close(*fd);
    *fd = -1;
    (void)cpus_follow_lock(); // ignored: the next program's start follows again, and refuses on a failure
}

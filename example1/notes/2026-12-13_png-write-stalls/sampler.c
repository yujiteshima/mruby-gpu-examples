/* sampler.c -- the kernel's memory, writeback and disk counters, sampled
 * beside a program, for examples#11 (frames of Example 1 that block while
 * lowpass.png is written on a Raspberry Pi 5). The report is
 * ../2026-12-13_png-write-stalls.md.
 *
 *   cc -O2 -Wall -o sampler sampler.c
 *   sampler [-i ms] [-d disk] [-j prefix] [-t s] -o out.tsv -- command [args ...]
 *
 * It starts the command and, every `ms` milliseconds (default 10), reads
 *
 *   /proc/meminfo     MemFree, MemAvailable, Cached, Dirty, Writeback, Shmem
 *                     and AnonPages, in kB
 *   /proc/vmstat      nr_dirty, nr_writeback, the two dirty thresholds (pages);
 *                     nr_dirtied, nr_written, pgmajfault, pgscan and pgsteal
 *                     (kswapd and direct), allocstall_* summed, and
 *                     workingset_refault_file (counts since boot)
 *   /proc/diskstats   the line of `disk` (default mmcblk0): writes completed,
 *                     sectors written, ms spent writing, I/Os in flight, ms
 *                     with I/O in flight, flushes completed, ms flushing
 *   /proc/pressure/io and /proc/pressure/memory: the totals of "some" and
 *                     "full", in us (empty where the kernel has no PSI)
 *   the command's main thread (/proc/PID/...): its state (R, S, D, ...), its
 *                     CPU time and run-queue wait (schedstat, ns), its major
 *                     faults, wchan (the kernel function it sleeps in, or 0),
 *                     and from /proc/PID/io write_bytes and
 *                     cancelled_write_bytes
 *   the first thread whose name starts with `prefix` (default
 *                     jbd2/mmcblk0p2, the journal of the root file system):
 *                     its state, D while a commit waits for the disk
 *
 * and stamps each sample with CLOCK_REALTIME, the clock of Time.now in mruby.
 * It keeps the lines in memory and writes them to out.tsv when the command
 * has ended and `s` seconds more have been sampled (default 1), so that it
 * writes nothing while it samples. Its exit status is the command's.
 *
 * SIGTERM or SIGINT passes SIGTERM on to the command; the lines are written
 * when it has ended. -r ROOT reads ROOT/proc instead of /proc, and -P NAME
 * reads the thread's files from ROOT/proc/NAME: the self-test uses both.
 */
#define _GNU_SOURCE
#include <ctype.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include <sys/types.h>
#include <sys/wait.h>

#define BUF_SIZE 65536

static char root[512] = "";
static char buf[BUF_SIZE];
static volatile sig_atomic_t stop_requested = 0;

/* The output, kept in memory. */
static char *out;
static size_t out_len, out_cap;

static void emit(const char *fmt, ...) {
  va_list ap;
  for (;;) {
    size_t room = out_cap - out_len;
    va_start(ap, fmt);
    int n = vsnprintf(out + out_len, room, fmt, ap);
    va_end(ap);
    if (n < 0) return;
    if ((size_t)n < room) { out_len += (size_t)n; return; }
    size_t cap = out_cap ? out_cap * 2 : (4u << 20);
    while (cap - out_len <= (size_t)n) cap *= 2;
    char *grown = realloc(out, cap);
    if (!grown) { fprintf(stderr, "sampler: out of memory\n"); exit(70); }
    out = grown;
    out_cap = cap;
  }
}

static int open_proc(const char *rel) {
  char path[1024];
  snprintf(path, sizeof path, "%s/proc/%s", root, rel);
  return open(path, O_RDONLY | O_CLOEXEC);
}

/* The whole file into buf; its length, or -1. */
static ssize_t read_all(int fd) {
  if (fd < 0) return -1;
  if (lseek(fd, 0, SEEK_SET) < 0) return -1;
  size_t len = 0;
  for (;;) {
    ssize_t n = read(fd, buf + len, sizeof buf - 1 - len);
    if (n < 0) { if (errno == EINTR) continue; return -1; }
    if (n == 0) break;
    len += (size_t)n;
    if (len >= sizeof buf - 1) break;
  }
  buf[len] = '\0';
  return (ssize_t)len;
}

/* The number after `key` at the start of a line of buf, or -1. `key` holds
 * its separator ("Dirty:" or "nr_dirty "). */
static long long line_value(const char *key) {
  size_t k = strlen(key);
  const char *p = buf;
  while (p && *p) {
    if (strncmp(p, key, k) == 0) {
      p += k;
      while (*p == ' ' || *p == '\t') p++;
      return strtoll(p, NULL, 10);
    }
    p = strchr(p, '\n');
    if (p) p++;
  }
  return -1;
}

/* The sum of the numbers of the lines that start with `prefix`, or -1. */
static long long prefix_sum(const char *prefix) {
  size_t k = strlen(prefix);
  long long sum = -1;
  const char *p = buf;
  while (p && *p) {
    if (strncmp(p, prefix, k) == 0) {
      const char *q = strchr(p, ' ');
      if (q) sum = (sum < 0 ? 0 : sum) + strtoll(q + 1, NULL, 10);
    }
    p = strchr(p, '\n');
    if (p) p++;
  }
  return sum;
}

/* "total=" of the line that starts with `kind` in a PSI file, or -1. */
static long long psi_total(const char *kind) {
  const char *p = buf;
  size_t k = strlen(kind);
  while (p && *p) {
    if (strncmp(p, kind, k) == 0) {
      const char *t = strstr(p, "total=");
      const char *nl = strchr(p, '\n');
      if (t && (!nl || t < nl)) return strtoll(t + 6, NULL, 10);
      return -1;
    }
    p = strchr(p, '\n');
    if (p) p++;
  }
  return -1;
}

/* Fields 4.. of the diskstats line of `disk`, into f[0..]; how many, or 0. */
static int disk_fields(const char *disk, unsigned long long *f, int max) {
  const char *p = buf;
  while (p && *p) {
    unsigned major, minor;
    char name[64];
    int used = 0;
    if (sscanf(p, " %u %u %63s%n", &major, &minor, name, &used) == 3 && strcmp(name, disk) == 0) {
      const char *q = p + used;
      int n = 0;
      while (n < max) {
        char *end;
        unsigned long long v = strtoull(q, &end, 10);
        if (end == q) break;
        f[n++] = v;
        q = end;
        if (*q == '\n' || *q == '\0') break;
      }
      return n;
    }
    p = strchr(p, '\n');
    if (p) p++;
  }
  return 0;
}

/* After "(comm) " of a stat line: the state, and the field `n` (3 is the
 * state, 12 majflt). */
static const char *stat_after_comm(void) {
  const char *p = strrchr(buf, ')');
  return p ? p + 2 : NULL;
}

static long long stat_field(int n) {
  const char *p = stat_after_comm();
  if (!p) return -1;
  for (int i = 3; i < n && *p; i++) {
    p = strchr(p, ' ');
    if (!p) return -1;
    p++;
  }
  return strtoll(p, NULL, 10);
}

/* The pid of the first process whose name starts with `prefix`, or -1. */
static int find_comm(const char *prefix) {
  char path[1024];
  snprintf(path, sizeof path, "%s/proc", root);
  DIR *d = opendir(path);
  if (!d) return -1;
  struct dirent *e;
  int found = -1;
  while ((e = readdir(d))) {
    if (!isdigit((unsigned char)e->d_name[0])) continue;
    char rel[300];
    snprintf(rel, sizeof rel, "%s/comm", e->d_name);
    int fd = open_proc(rel);
    if (fd < 0) continue;
    ssize_t n = read_all(fd);
    close(fd);
    if (n > 0 && strncmp(buf, prefix, strlen(prefix)) == 0) { found = atoi(e->d_name); break; }
  }
  closedir(d);
  return found;
}

static double clock_s(clockid_t id) {
  struct timespec ts;
  clock_gettime(id, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static void sleep_until(struct timespec *next) {
#ifdef __linux__
  while (clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, next, NULL) == EINTR && !stop_requested) {}
#else
  struct timespec now, d;
  clock_gettime(CLOCK_MONOTONIC, &now);
  d.tv_sec = next->tv_sec - now.tv_sec;
  d.tv_nsec = next->tv_nsec - now.tv_nsec;
  if (d.tv_nsec < 0) { d.tv_nsec += 1000000000L; d.tv_sec--; }
  if (d.tv_sec >= 0) nanosleep(&d, NULL);
#endif
}

static void on_signal(int sig) { (void)sig; stop_requested = 1; }

static void usage(void) {
  fprintf(stderr, "usage: sampler [-i ms] [-d disk] [-j prefix] [-t s] [-r root] [-P name] "
                  "-o out.tsv -- command [args ...]\n");
  exit(64);
}

#define V(x) ((x) < 0 ? -1LL : (long long)(x))

int main(int argc, char **argv) {
  int interval_ms = 10;
  const char *disk = "mmcblk0", *prefix = "jbd2/mmcblk0p2", *path = NULL, *task_name = NULL;
  double tail_s = 1.0;
  int opt;
  while ((opt = getopt(argc, argv, "+i:d:j:t:o:r:P:")) != -1) {
    switch (opt) {
    case 'i': interval_ms = atoi(optarg); break;
    case 'd': disk = optarg; break;
    case 'j': prefix = optarg; break;
    case 't': tail_s = atof(optarg); break;
    case 'o': path = optarg; break;
    case 'r': snprintf(root, sizeof root, "%s", optarg); break;
    case 'P': task_name = optarg; break;
    default: usage();
    }
  }
  if (!path || optind >= argc || interval_ms < 1) usage();
  FILE *check = fopen(path, "w");               /* fail now, not after the run */
  if (!check) { perror(path); return 66; }
  fclose(check);

  struct sigaction sa;
  memset(&sa, 0, sizeof sa);
  sa.sa_handler = on_signal;
  sigaction(SIGTERM, &sa, NULL);
  sigaction(SIGINT, &sa, NULL);

  int fd_mem = open_proc("meminfo"), fd_vm = open_proc("vmstat"), fd_disk = open_proc("diskstats");
  int fd_pio = open_proc("pressure/io"), fd_pmem = open_proc("pressure/memory");
  int jbd2 = find_comm(prefix), fd_jbd2 = -1;
  if (jbd2 > 0) {
    char rel[64];
    snprintf(rel, sizeof rel, "%d/stat", jbd2);
    fd_jbd2 = open_proc(rel);
  }

  pid_t child = fork();
  if (child < 0) { perror("fork"); return 71; }
  if (child == 0) {
    execvp(argv[optind], argv + optind);
    perror(argv[optind]);
    _exit(127);
  }

  char name[64], rel[128];
  if (task_name) snprintf(name, sizeof name, "%s", task_name);
  else snprintf(name, sizeof name, "%d", (int)child);
  snprintf(rel, sizeof rel, "%s/task/%s/stat", name, name);
  int fd_stat = open_proc(rel);
  if (fd_stat < 0) { snprintf(rel, sizeof rel, "%s/stat", name); fd_stat = open_proc(rel); }
  snprintf(rel, sizeof rel, "%s/schedstat", name);
  int fd_sched = open_proc(rel);
  snprintf(rel, sizeof rel, "%s/wchan", name);
  int fd_wchan = open_proc(rel);
  snprintf(rel, sizeof rel, "%s/io", name);
  int fd_io = open_proc(rel);

  emit("# sampler: every %d ms; disk %s; journal thread %s = pid %d; command pid %d:",
       interval_ms, disk, prefix, jbd2, (int)child);
  for (int i = optind; i < argc; i++) emit(" %s", argv[i]);
  emit("\n");
  emit("t\tread_us\tmem_free\tmem_avail\tcached\tdirty\twriteback\tshmem\tanon\t"
       "nr_dirty\tnr_writeback\tdirty_thresh\tdirty_bg_thresh\tnr_dirtied\tnr_written\t"
       "pgmajfault\tpgscan_kswapd\tpgscan_direct\tpgsteal_kswapd\tpgsteal_direct\tallocstall\t"
       "refault_file\twr_ios\twr_sectors\twr_ms\tin_flight\tio_ms\tflush_ios\tflush_ms\t"
       "io_some_us\tio_full_us\tmem_some_us\tmem_full_us\t"
       "state\tcpu_ns\trunq_ns\tmajflt\twchan\twrite_bytes\tcancelled_bytes\tjbd2_state\n");

  struct timespec next;
  clock_gettime(CLOCK_MONOTONIC, &next);
  int status = 0, child_done = 0, signalled = 0;
  double done_at = 0.0;
  for (;;) {
    double t = clock_s(CLOCK_REALTIME);
    double m0 = clock_s(CLOCK_MONOTONIC);
    long long mem[7] = {-1, -1, -1, -1, -1, -1, -1};
    if (read_all(fd_mem) > 0) {
      mem[0] = line_value("MemFree:");   mem[1] = line_value("MemAvailable:");
      mem[2] = line_value("Cached:");    mem[3] = line_value("Dirty:");
      mem[4] = line_value("Writeback:"); mem[5] = line_value("Shmem:");
      mem[6] = line_value("AnonPages:");
    }
    long long vm[13];
    for (int i = 0; i < 13; i++) vm[i] = -1;
    if (read_all(fd_vm) > 0) {
      vm[0] = line_value("nr_dirty ");            vm[1] = line_value("nr_writeback ");
      vm[2] = line_value("nr_dirty_threshold ");  vm[3] = line_value("nr_dirty_background_threshold ");
      vm[4] = line_value("nr_dirtied ");          vm[5] = line_value("nr_written ");
      vm[6] = line_value("pgmajfault ");          vm[7] = line_value("pgscan_kswapd ");
      vm[8] = line_value("pgscan_direct ");       vm[9] = line_value("pgsteal_kswapd ");
      vm[10] = line_value("pgsteal_direct ");     vm[11] = prefix_sum("allocstall_");
      vm[12] = line_value("workingset_refault_file ");
    }
    /* diskstats after the name: 1 reads, 2 merged, 3 sectors, 4 ms reading,
     * 5 writes, 6 merged, 7 sectors, 8 ms writing, 9 in flight, 10 ms of
     * I/O, 11 weighted, 12-15 discards, 16 flushes, 17 ms flushing */
    unsigned long long f[20];
    int nf = read_all(fd_disk) > 0 ? disk_fields(disk, f, 20) : 0;
    long long dk[7] = {-1, -1, -1, -1, -1, -1, -1};
    if (nf >= 11) { dk[0] = f[4]; dk[1] = f[6]; dk[2] = f[7]; dk[3] = f[8]; dk[4] = f[9]; }
    if (nf >= 17) { dk[5] = f[15]; dk[6] = f[16]; }
    long long psi[4] = {-1, -1, -1, -1};
    if (read_all(fd_pio) > 0) { psi[0] = psi_total("some"); psi[1] = psi_total("full"); }
    if (read_all(fd_pmem) > 0) { psi[2] = psi_total("some"); psi[3] = psi_total("full"); }

    char state = '-';
    long long majflt = -1, cpu_ns = -1, runq_ns = -1, wbytes = -1, cbytes = -1;
    char wchan[96] = "-";
    if (!child_done) {
      if (read_all(fd_stat) > 0) {
        const char *p = stat_after_comm();
        if (p) state = *p;
        majflt = stat_field(12);
      }
      if (read_all(fd_sched) > 0) sscanf(buf, "%lld %lld", &cpu_ns, &runq_ns);
      ssize_t n = read_all(fd_wchan);
      if (n > 0) {
        size_t k = strcspn(buf, "\n\t ");
        if (k >= sizeof wchan) k = sizeof wchan - 1;
        memcpy(wchan, buf, k);
        wchan[k] = '\0';
      }
      if (read_all(fd_io) > 0) {
        wbytes = line_value("write_bytes:");
        cbytes = line_value("cancelled_write_bytes:");
      }
    }
    char jstate = '-';
    if (read_all(fd_jbd2) > 0) {
      const char *p = stat_after_comm();
      if (p) jstate = *p;
    }
    double read_us = (clock_s(CLOCK_MONOTONIC) - m0) * 1e6;

    emit("%.6f\t%.0f", t, read_us);
    for (int i = 0; i < 7; i++) emit("\t%lld", V(mem[i]));
    for (int i = 0; i < 13; i++) emit("\t%lld", V(vm[i]));
    for (int i = 0; i < 7; i++) emit("\t%lld", V(dk[i]));
    for (int i = 0; i < 4; i++) emit("\t%lld", V(psi[i]));
    emit("\t%c\t%lld\t%lld\t%lld\t%s\t%lld\t%lld\t%c\n", state, V(cpu_ns), V(runq_ns), V(majflt),
         wchan, V(wbytes), V(cbytes), jstate);

    if (!child_done) {
      pid_t w = waitpid(child, &status, WNOHANG);
      if (w == child) { child_done = 1; done_at = clock_s(CLOCK_MONOTONIC); }
      else if (stop_requested && !signalled) { kill(child, SIGTERM); signalled = 1; }
    }
    if (child_done && clock_s(CLOCK_MONOTONIC) - done_at >= tail_s) break;

    next.tv_nsec += (long)interval_ms * 1000000L;
    while (next.tv_nsec >= 1000000000L) { next.tv_nsec -= 1000000000L; next.tv_sec++; }
    struct timespec now;
    clock_gettime(CLOCK_MONOTONIC, &now);
    if (now.tv_sec > next.tv_sec || (now.tv_sec == next.tv_sec && now.tv_nsec > next.tv_nsec)) {
      next = now;                       /* late: start counting again from now */
    }
    else sleep_until(&next);
  }

  FILE *fp = fopen(path, "w");
  if (!fp || fwrite(out, 1, out_len, fp) != out_len || fclose(fp) != 0) {
    perror(path);
    return 74;
  }
  if (WIFEXITED(status)) return WEXITSTATUS(status);
  return 128 + (WIFSIGNALED(status) ? WTERMSIG(status) : 0);
}

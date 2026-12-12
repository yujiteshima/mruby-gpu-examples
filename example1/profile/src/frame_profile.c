/* frame_profile.c -- clocks and a stack sampler for profile_frame.rb.
 *
 *   FrameProfile.mark(step)          note the clocks, and that `step` starts now
 *   FrameProfile.marks(first, count) `count` marks from mark `first`, as a flat
 *                                    Array: step, wall, CPU of this thread,
 *                                    CPU of the process, system time of this
 *                                    thread, ... (seconds)
 *   FrameProfile.count               how many marks there are
 *   FrameProfile.reset               forget the marks
 *   FrameProfile.sample(us)          start sampling this thread's stack every
 *                                    `us` microseconds of wall time
 *   FrameProfile.stop                stop sampling
 *   FrameProfile.write_samples(path) write the samples and /proc/self/maps;
 *                                    report.py reads that file
 *   FrameProfile.sampler?            whether this platform has the sampler
 *
 * The sampler is for Linux on arm64. A timer sends SIGPROF to the thread that
 * started it. The handler stores the step of the last mark, the wall clock,
 * the thread's CPU clock, the program counter, the link register, and the
 * return addresses of the frame records (x29), which need the program built
 * with -fno-omit-frame-pointer. Addresses are stored raw; report.py gives
 * them names.
 */
#define _GNU_SOURCE
#include <mruby.h>
#include <mruby/array.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <sys/time.h>
#include <sys/resource.h>

#define MAX_MARKS 400000

typedef struct {
  int32_t step;
  double wall, cpu, process, sys;
} Mark;

static Mark *marks;
static uint32_t n_marks;
static volatile int32_t cur_step = -1;

static double clock_s(clockid_t id) {
  struct timespec ts;
  clock_gettime(id, &ts);
  return (double)ts.tv_sec + (double)ts.tv_nsec * 1e-9;
}

static double thread_sys_s(void) {
#ifdef RUSAGE_THREAD
  struct rusage ru;
  getrusage(RUSAGE_THREAD, &ru);
  return (double)ru.ru_stime.tv_sec + (double)ru.ru_stime.tv_usec * 1e-6;
#else
  return 0.0;
#endif
}

static mrb_value fp_mark(mrb_state *mrb, mrb_value self) {
  mrb_int step;
  mrb_get_args(mrb, "i", &step);
  if (!marks) {
    marks = (Mark *)calloc(MAX_MARKS, sizeof(Mark));
    if (!marks) mrb_raise(mrb, E_RUNTIME_ERROR, "FrameProfile: no memory for the marks");
    memset(marks, 0, MAX_MARKS * sizeof(Mark));
  }
  if (n_marks >= MAX_MARKS) mrb_raise(mrb, E_RUNTIME_ERROR, "FrameProfile: too many marks");
  Mark *m = &marks[n_marks++];
  m->step = (int32_t)step;
  m->sys = thread_sys_s();
  m->process = clock_s(CLOCK_PROCESS_CPUTIME_ID);
  m->cpu = clock_s(CLOCK_THREAD_CPUTIME_ID);
  m->wall = clock_s(CLOCK_MONOTONIC);
  cur_step = (int32_t)step;
  return mrb_nil_value();
}

static mrb_value fp_marks(mrb_state *mrb, mrb_value self) {
  mrb_int first, count;
  mrb_get_args(mrb, "ii", &first, &count);
  if (first < 0 || count < 0 || first + count > (mrb_int)n_marks) {
    mrb_raise(mrb, E_RANGE_ERROR, "FrameProfile.marks: no such marks");
  }
  mrb_value ary = mrb_ary_new_capa(mrb, count * 5);
  for (uint32_t i = (uint32_t)first; i < (uint32_t)(first + count); i++) {
    mrb_ary_push(mrb, ary, mrb_fixnum_value(marks[i].step));
    mrb_ary_push(mrb, ary, mrb_float_value(mrb, marks[i].wall));
    mrb_ary_push(mrb, ary, mrb_float_value(mrb, marks[i].cpu));
    mrb_ary_push(mrb, ary, mrb_float_value(mrb, marks[i].process));
    mrb_ary_push(mrb, ary, mrb_float_value(mrb, marks[i].sys));
  }
  return ary;
}

static mrb_value fp_count(mrb_state *mrb, mrb_value self) {
  return mrb_fixnum_value((mrb_int)n_marks);
}

static mrb_value fp_reset(mrb_state *mrb, mrb_value self) {
  n_marks = 0;
  cur_step = -1;
  return mrb_nil_value();
}

/* ---- the sampler ------------------------------------------------------- */

#if defined(__linux__) && defined(__aarch64__)
#include <signal.h>
#include <pthread.h>
#include <ucontext.h>
#include <unistd.h>
#include <sys/syscall.h>
#define HAVE_SAMPLER 1

#define DEPTH 30
#define MAX_SAMPLES 400000

typedef struct {
  int32_t step;
  uint32_t n;
  uint64_t wall_ns, cpu_ns;
  uintptr_t addr[DEPTH];
} Sample;

static Sample *samples;
static volatile uint32_t n_samples, n_dropped;
static uintptr_t stack_hi;
static timer_t timer;
static int timer_on;

static uint64_t clock_ns(clockid_t id) {
  struct timespec ts;
  clock_gettime(id, &ts);
  return (uint64_t)ts.tv_sec * 1000000000ull + (uint64_t)ts.tv_nsec;
}

static void on_sample(int sig, siginfo_t *si, void *ctx) {
  ucontext_t *uc = (ucontext_t *)ctx;
  (void)sig; (void)si;
  if (n_samples >= MAX_SAMPLES) { n_dropped++; return; }
  Sample *s = &samples[n_samples];
  uintptr_t fp = (uintptr_t)uc->uc_mcontext.regs[29];
  uintptr_t lo = (uintptr_t)uc->uc_mcontext.sp;
  uint32_t n = 0;

  s->step = cur_step;
  s->wall_ns = clock_ns(CLOCK_MONOTONIC);
  s->cpu_ns = clock_ns(CLOCK_THREAD_CPUTIME_ID);
  s->addr[n++] = (uintptr_t)uc->uc_mcontext.pc;
  /* The link register names the caller of a leaf function, which has no
   * frame record. Elsewhere it points into the function itself or into its
   * caller, so it is never misleading. */
  s->addr[n++] = (uintptr_t)uc->uc_mcontext.regs[30];
  while (n < DEPTH && fp >= lo && fp + 16 <= stack_hi && (fp & 7) == 0) {
    uintptr_t next = ((uintptr_t *)fp)[0];
    s->addr[n++] = ((uintptr_t *)fp)[1];
    if (next <= fp) break;
    lo = fp;
    fp = next;
  }
  s->n = n;
  n_samples++;
}

static mrb_value fp_sample(mrb_state *mrb, mrb_value self) {
  mrb_int us;
  mrb_get_args(mrb, "i", &us);
  if (us < 50) mrb_raise(mrb, E_ARGUMENT_ERROR, "FrameProfile.sample: at least 50 microseconds");
  if (timer_on) mrb_raise(mrb, E_RUNTIME_ERROR, "FrameProfile.sample: already sampling");
  if (!samples) {
    samples = (Sample *)malloc(MAX_SAMPLES * sizeof(Sample));
    if (!samples) mrb_raise(mrb, E_RUNTIME_ERROR, "FrameProfile: no memory for the samples");
    memset(samples, 0, MAX_SAMPLES * sizeof(Sample));   /* no page faults in the handler */
  }

  pthread_attr_t attr;
  void *base;
  size_t size;
  if (pthread_getattr_np(pthread_self(), &attr) != 0 ||
      pthread_attr_getstack(&attr, &base, &size) != 0) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "FrameProfile: cannot find the stack");
  }
  pthread_attr_destroy(&attr);
  stack_hi = (uintptr_t)base + size;

  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_sigaction = on_sample;
  sa.sa_flags = SA_SIGINFO | SA_RESTART;
  sigemptyset(&sa.sa_mask);
  sigaction(SIGPROF, &sa, NULL);

  struct sigevent ev;
  memset(&ev, 0, sizeof(ev));
  ev.sigev_notify = SIGEV_THREAD_ID;
  ev.sigev_signo = SIGPROF;
#ifndef sigev_notify_thread_id
#define sigev_notify_thread_id _sigev_un._tid
#endif
  ev.sigev_notify_thread_id = (pid_t)syscall(SYS_gettid);
  if (timer_create(CLOCK_MONOTONIC, &ev, &timer) != 0) {
    mrb_raise(mrb, E_RUNTIME_ERROR, "FrameProfile: timer_create failed");
  }
  struct itimerspec its;
  its.it_interval.tv_sec = 0;
  its.it_interval.tv_nsec = (long)us * 1000;
  its.it_value = its.it_interval;
  timer_settime(timer, 0, &its, NULL);
  timer_on = 1;
  return mrb_nil_value();
}

static mrb_value fp_stop(mrb_state *mrb, mrb_value self) {
  if (timer_on) {
    timer_delete(timer);
    timer_on = 0;
    signal(SIGPROF, SIG_IGN);    /* one may still be on its way */
  }
  return mrb_nil_value();
}

static mrb_value fp_write_samples(mrb_state *mrb, mrb_value self) {
  const char *path;
  char line[1024];
  mrb_get_args(mrb, "z", &path);
  FILE *out = fopen(path, "w");
  if (!out) mrb_raisef(mrb, E_RUNTIME_ERROR, "FrameProfile: cannot write %s", path);
  FILE *maps = fopen("/proc/self/maps", "r");
  if (maps) {
    while (fgets(line, sizeof(line), maps)) fprintf(out, "M %s", line);
    fclose(maps);
  }
  fprintf(out, "D %u\n", (unsigned)n_dropped);
  for (uint32_t i = 0; i < n_samples; i++) {
    const Sample *s = &samples[i];
    fprintf(out, "S %d %llu %llu", (int)s->step,
            (unsigned long long)s->wall_ns, (unsigned long long)s->cpu_ns);
    for (uint32_t k = 0; k < s->n; k++) fprintf(out, " %llx", (unsigned long long)s->addr[k]);
    fputc('\n', out);
  }
  fclose(out);
  return mrb_fixnum_value((mrb_int)n_samples);
}

#else  /* no sampler here */
#define HAVE_SAMPLER 0

static mrb_value fp_sample(mrb_state *mrb, mrb_value self) {
  mrb_raise(mrb, E_NOTIMP_ERROR, "FrameProfile.sample: only on Linux arm64");
  return mrb_nil_value();
}
static mrb_value fp_stop(mrb_state *mrb, mrb_value self) { return mrb_nil_value(); }
static mrb_value fp_write_samples(mrb_state *mrb, mrb_value self) {
  mrb_raise(mrb, E_NOTIMP_ERROR, "FrameProfile.write_samples: only on Linux arm64");
  return mrb_nil_value();
}
#endif

static mrb_value fp_has_sampler(mrb_state *mrb, mrb_value self) {
  return mrb_bool_value(HAVE_SAMPLER);
}

void mrb_frame_profile_gem_init(mrb_state *mrb) {
  struct RClass *m = mrb_define_module(mrb, "FrameProfile");
  mrb_define_module_function(mrb, m, "mark", fp_mark, MRB_ARGS_REQ(1));
  mrb_define_module_function(mrb, m, "marks", fp_marks, MRB_ARGS_REQ(2));
  mrb_define_module_function(mrb, m, "count", fp_count, MRB_ARGS_NONE());
  mrb_define_module_function(mrb, m, "reset", fp_reset, MRB_ARGS_NONE());
  mrb_define_module_function(mrb, m, "sample", fp_sample, MRB_ARGS_REQ(1));
  mrb_define_module_function(mrb, m, "stop", fp_stop, MRB_ARGS_NONE());
  mrb_define_module_function(mrb, m, "write_samples", fp_write_samples, MRB_ARGS_REQ(1));
  mrb_define_module_function(mrb, m, "sampler?", fp_has_sampler, MRB_ARGS_NONE());
}

void mrb_frame_profile_gem_final(mrb_state *mrb) {
  (void)mrb;
}

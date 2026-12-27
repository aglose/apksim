// The NDK's ALooper (<android/looper.h>) for loaded ELF code, on macOS and Linux alike (issue 477: native SDKs run
// their event loops on it, and an unresolved ALooper_prepare ended the app).
//
// A looper is a set of watched file descriptors and a wake pipe, polled with poll(2), as Android's Looper does with
// epoll: level-triggered, ALOOPER_POLL_* results, callbacks unregistered when they return 0, idents returned for fds
// without a callback. A thread without a Java Looper (a native thread the library made) runs it itself with
// ALooper_pollOnce/pollAll. A thread with a Java Looper (the main thread, a HandlerThread) gets one backed by it, as on a
// device, where the Java Looper and the native one are the same object: nobody on that thread calls pollOnce, so a
// watcher thread (apksim-alooper) polls its fds and, when one is ready, posts an asynchronous message to that Looper
// (dev.apksim.NativeLoopers) that runs the callbacks there, then waits until it has run before polling again.
//
// AChoreographer (<android/choreographer.h>) is here too, as it runs on the same loopers: frame callbacks on Host's
// vsyncs (dev.apksim.NativeVsync), with times on the clock clock_gettime(CLOCK_MONOTONIC) gives native code.
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#include "elfloader.h"
#ifdef _WIN32
#define LOOPER
#include "windows/events.h"
#define CALLBACK_ABI __attribute__((sysv_abi))
#else
#include <poll.h>
#define CALLBACK_ABI
#endif

enum { POLL_WAKE = -1, POLL_CALLBACK = -2, POLL_TIMEOUT = -3, POLL_ERROR = -4 };
enum { EV_INPUT = 1, EV_OUTPUT = 2, EV_ERROR = 4, EV_HANGUP = 8, EV_INVALID = 16 };
enum { PREPARE_ALLOW_NON_CALLBACKS = 1 };

typedef int (CALLBACK_ABI *Callback)(int fd, int events, void *data);
typedef struct {
  int fd, ident, events, seq;
  Callback cb;
  void *data;
} Req;
typedef struct {
  Req req;
  int events;  // what happened
} Resp;

typedef struct AChoreographerFrameCallbackData {
  int64_t frame_time, vsync_id, deadline, presentation;
} FrameData;
typedef void (CALLBACK_ABI *FrameCallback)(int64_t time, void *data);          // AChoreographer_frameCallback, ...64: long is 64 bits
typedef void (CALLBACK_ABI *VsyncCallback)(const FrameData *frame, void *data);  // AChoreographer_vsyncCallback
typedef void (CALLBACK_ABI *RateCallback)(int64_t period, void *data);         // AChoreographer_refreshRateCallback
typedef struct {
  FrameCallback frame;
  VsyncCallback vsync;  // one of the two
  void *data;
  int64_t due;  // not before
} Frame;
typedef struct {
  RateCallback cb;
  void *data;
} Rate;

typedef struct Looper {
  pthread_mutex_t mu;
  pthread_cond_t cv;
  int refs, allow_non_callbacks;
  int wake_rd, wake_wr;
  Req *reqs;
  int nreq, cap, next_seq;
  Resp *resp;  // the owner thread's, from its last poll
  int nresp, iresp, resp_cap;
  // Backed by a Java Looper: watcher thread and its control pipe, whether a pump message is posted.
  jobject jlooper;
  pthread_t watcher;
  int ctl_rd, ctl_wr, pump_pending, closing;
  int token;  // of the pump message posted last: one a test reset dropped is posted again
  int woken;  // ALooper_wake was called (the wake pipe also carries changes to the fd set)
  // The thread's AChoreographer, which is this Looper by another name. Under mu.
  Frame *frames;
  int nframe, frame_cap;
  Rate *rates;
  int nrate, rate_cap;
  int rates_told;       // the first of `rates`, which have been called
  int64_t vsync_at;     // when the looper runs the frame callbacks itself, 0 when none wait
  int hosted;           // the main thread's under Host's loop, which gives its vsyncs: only the delays are waited for here
  int64_t last_vsync;
  int64_t budget;       // no frame callback runs at a vsync much before this (Host.vsyncFrameAt's frameBudgetNanos)
} Looper;

static JavaVM *vm;
static jclass helper;
static jmethodID m_my_looper, m_post, m_post_frame, m_next_vsync, m_period, m_display_period, m_step;
static pthread_key_t tls;
static pthread_once_t tls_once = PTHREAD_ONCE_INIT;

static void looper_release(Looper *l);
static void tls_destructor(void *p) { looper_release(p); }
static void make_tls(void) { pthread_key_create(&tls, tls_destructor); }

static int make_pipe(int *rd, int *wr) {
  int fds[2];
  if (pipe(fds)) return -1;
  for (int i = 0; i < 2; i++) {
    fcntl(fds[i], F_SETFL, fcntl(fds[i], F_GETFL) | O_NONBLOCK);
    fcntl(fds[i], F_SETFD, FD_CLOEXEC);
  }
  *rd = fds[0];
  *wr = fds[1];
  return 0;
}
static void drain(int fd) {
  char buf[64];
  while (read(fd, buf, sizeof buf) > 0) {
  }
}
static void poke(int fd) {
  char c = 1;
  ssize_t r = write(fd, &c, 1);  // a full pipe already wakes the reader
  (void)r;
}

static short to_poll(int events) { return (short)((events & EV_INPUT ? POLLIN : 0) | (events & EV_OUTPUT ? POLLOUT : 0)); }
static int from_poll(short re) {
  return (re & POLLIN ? EV_INPUT : 0) | (re & POLLOUT ? EV_OUTPUT : 0) | (re & POLLERR ? EV_ERROR : 0) |
         (re & POLLHUP ? EV_HANGUP : 0) | (re & POLLNVAL ? EV_INVALID : 0);
}

static int64_t now_ns(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
// poll until `at` on now_ns' clock (0: for as long as it takes), its last part of a millisecond slept rather than polled.
static int poll_until(struct pollfd *fds, nfds_t n, int64_t at) {
  for (;;) {
    int64_t left = at ? at - now_ns() : 0;
    if (left < 0) left = 0;
    int r = poll(fds, n, at ? (int)(left / 1000000 < 1000000 ? left / 1000000 : 1000000) : -1);
    if (r || !at) return r;
    left = at - now_ns();
    if (left <= 0) return 0;
    if (left < 1000000) nanosleep(&(struct timespec){0, (long)left}, NULL);
  }
}

static JNIEnv *env_for_thread(int *attached) {
  JNIEnv *env = NULL;
  *attached = 0;
  if (!vm) return NULL;
  if ((*vm)->GetEnv(vm, (void **)&env, JNI_VERSION_1_6) == JNI_OK) return env;
  return NULL;
}

static void looper_free(Looper *l) {
  if (l->ctl_rd >= 0) close(l->ctl_rd);
  if (l->ctl_wr >= 0) close(l->ctl_wr);
  close(l->wake_rd);
  close(l->wake_wr);
  free(l->reqs);
  free(l->resp);
  free(l->frames);
  free(l->rates);
  pthread_mutex_destroy(&l->mu);
  pthread_cond_destroy(&l->cv);
  free(l);
}
static int looper_remove(Looper *l, int fd, int seq);

// ---------------------------------------------------------------- the watcher of a Java-backed looper
// References: the thread's own (TLS), each ALooper_acquire, and one while a pump message is outstanding (taken when
// pump_pending goes up, given back by the pump that clears it, or by the watcher when the looper has quit). When they
// reach 0 the watcher frees the looper itself (it holds the JNIEnv the global reference needs).

static void *watch(void *arg) {
  Looper *l = arg;
  JNIEnv *env = NULL;
  JavaVMAttachArgs a = {JNI_VERSION_1_6, "apksim-alooper", NULL};
  int attached = (*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, &a) == JNI_OK;
  if (!attached) fprintf(stderr, "[apksim] ALooper: could not attach its watcher thread; fd callbacks on a Java looper will not run\n");
  struct pollfd *fds = NULL;
  int *seqs = NULL, cap = 0, gone = !attached;
  for (;;) {
    pthread_mutex_lock(&l->mu);
    int repost = 0;
    // A looper that quit (or a thread we could not attach): nothing to post to; wait for the last release.
    while (gone && !l->closing) pthread_cond_wait(&l->cv, &l->mu);
    while (l->pump_pending && !l->closing) {
      // A posted message can be dropped (Robolectric clears loopers between tests, a looper quits): after a
      // second without its pump, post another under the same reference. A late one finds its token stale.
      struct timespec d;
      clock_gettime(CLOCK_REALTIME, &d);
      d.tv_sec += 1;
      if (pthread_cond_timedwait(&l->cv, &l->mu, &d) == ETIMEDOUT && l->pump_pending) {
        repost = 1;
        break;
      }
    }
    if (l->closing) {
      pthread_mutex_unlock(&l->mu);
      break;
    }
    if (!repost) {
      if (cap < l->nreq + 1) {
        int c = l->nreq + 8;
        struct pollfd *f = realloc(fds, c * sizeof *fds);
        int *q = realloc(seqs, c * sizeof *seqs);
        if (f) fds = f;
        if (q) seqs = q;
        if (!f || !q) {
          pthread_mutex_unlock(&l->mu);
          usleep(100000);
          continue;
        }
        cap = c;
      }
      int n = 0;
      fds[n++] = (struct pollfd){l->ctl_rd, POLLIN, 0};
      for (int i = 0; i < l->nreq; i++) {
        seqs[n] = l->reqs[i].seq;
        fds[n++] = (struct pollfd){l->reqs[i].fd, to_poll(l->reqs[i].events), 0};
      }
      int64_t vsync_at = l->vsync_at;
      pthread_mutex_unlock(&l->mu);
      int r = poll_until(fds, (nfds_t)n, vsync_at);
      if (r < 0) {
        if (errno != EINTR) usleep(10000);
        continue;
      }
      if (fds[0].revents) drain(l->ctl_rd);
      int ready = vsync_at && now_ns() >= vsync_at;
      for (int i = 1; i < n; i++) {
        if (fds[i].revents & POLLNVAL) looper_remove(l, fds[i].fd, seqs[i]);  // closed: epoll forgets it
        else ready |= fds[i].revents != 0;
      }
      if (!ready) continue;
      pthread_mutex_lock(&l->mu);
      if (l->closing) {
        pthread_mutex_unlock(&l->mu);
        break;
      }
      if (!l->pump_pending) {
        l->pump_pending = 1;
        l->refs++;  // the outstanding pump's
      }
    }
    int token = ++l->token;
    pthread_mutex_unlock(&l->mu);
    jvalue args[3] = {{.l = l->jlooper}, {.j = (jlong)(intptr_t)l}, {.i = token}};
    jboolean posted = (*env)->CallStaticBooleanMethodA(env, helper, m_post, args);
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionDescribe(env);
      (*env)->ExceptionClear(env);
      posted = JNI_FALSE;
    }
    if (!posted) {  // the looper has quit: stop watching, give back the pump's reference
      pthread_mutex_lock(&l->mu);
      gone = 1;
      if (l->pump_pending) {
        l->pump_pending = 0;
        if (--l->refs == 0) l->closing = 1;
      }
      pthread_mutex_unlock(&l->mu);
    }
  }
  free(fds);
  free(seqs);
  if (attached) {
    (*env)->DeleteGlobalRef(env, l->jlooper);
    (*vm)->DetachCurrentThread(vm);
  }
  looper_free(l);
  return NULL;
}

// ---------------------------------------------------------------- looper objects

static Looper *looper_new(int allow, jobject jlooper, JNIEnv *env) {
  Looper *l = calloc(1, sizeof *l);
  if (!l) return NULL;
  pthread_mutex_init(&l->mu, NULL);
  pthread_cond_init(&l->cv, NULL);
  l->refs = 1;  // the thread's own
  l->allow_non_callbacks = allow;
  l->ctl_rd = l->ctl_wr = -1;
  if (make_pipe(&l->wake_rd, &l->wake_wr)) {
    pthread_mutex_destroy(&l->mu);
    pthread_cond_destroy(&l->cv);
    free(l);
    return NULL;
  }
  if (jlooper) {
    l->jlooper = (*env)->NewGlobalRef(env, jlooper);
    pthread_attr_t at;
    pthread_attr_init(&at);
    pthread_attr_setdetachstate(&at, PTHREAD_CREATE_DETACHED);
    if (make_pipe(&l->ctl_rd, &l->ctl_wr) || pthread_create(&l->watcher, &at, watch, l)) {
      fprintf(stderr, "[apksim] ALooper: no watcher thread; fd callbacks on this Java looper will not run\n");
      (*env)->DeleteGlobalRef(env, l->jlooper);
      l->jlooper = NULL;
      if (l->ctl_rd >= 0) close(l->ctl_rd);
      if (l->ctl_wr >= 0) close(l->ctl_wr);
      l->ctl_rd = l->ctl_wr = -1;
    }
    pthread_attr_destroy(&at);
  }
  return l;
}

static void looper_acquire(Looper *l) {
  pthread_mutex_lock(&l->mu);
  l->refs++;
  pthread_mutex_unlock(&l->mu);
}

static void looper_release(Looper *l) {
  if (!l) return;
  pthread_mutex_lock(&l->mu);
  int left = --l->refs;
  int watched = l->jlooper != NULL;
  if (left == 0 && watched) {  // the watcher frees it
    l->closing = 1;
    pthread_cond_broadcast(&l->cv);
    poke(l->ctl_wr);
  }
  pthread_mutex_unlock(&l->mu);
  if (left == 0 && !watched) looper_free(l);
}

static void changed(Looper *l) {  // under l->mu: the watcher polls the new set
  if (l->jlooper) poke(l->ctl_wr);
}
// A pollOnce under way on another thread polls the new set, as epoll would watch it at once; the owner's own changes
// (a callback adding or removing fds) need no wake.
static void set_changed(Looper *l) {
  if (pthread_getspecific(tls) != l) poke(l->wake_wr);
}

static int looper_add(Looper *l, int fd, int ident, int events, Callback cb, void *data) {
  if (!cb) {
    if (!l->allow_non_callbacks || ident < 0) return -1;
  } else {
    ident = POLL_CALLBACK;
  }
  if (fd < 0 || fcntl(fd, F_GETFD) == -1) return -1;  // as epoll_ctl refuses a bad fd
  pthread_mutex_lock(&l->mu);
  int i = 0;
  while (i < l->nreq && l->reqs[i].fd != fd) i++;
  if (i == l->nreq) {
    if (l->nreq == l->cap) {
      int cap = l->cap ? l->cap * 2 : 8;
      Req *r = realloc(l->reqs, cap * sizeof *r);
      if (!r) {
        pthread_mutex_unlock(&l->mu);
        return -1;
      }
      l->reqs = r;
      l->cap = cap;
    }
    l->nreq++;
  }
  l->reqs[i] = (Req){fd, ident, events, ++l->next_seq, cb, data};
  changed(l);
  pthread_mutex_unlock(&l->mu);
  set_changed(l);
  return 1;
}

// seq < 0: whatever is registered for fd. Else only that registration (a callback returning 0 removes itself, not
// a newer registration of the same fd made meanwhile).
static int looper_remove(Looper *l, int fd, int seq) {
  pthread_mutex_lock(&l->mu);
  int i = 0;
  while (i < l->nreq && l->reqs[i].fd != fd) i++;
  int found = i < l->nreq && (seq < 0 || l->reqs[i].seq == seq);
  if (found) {
    l->reqs[i] = l->reqs[--l->nreq];
    changed(l);
  }
  pthread_mutex_unlock(&l->mu);
  if (found) set_changed(l);
  return found;
}

static void vsync_reached(Looper *l, int64_t time);

static int64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

// One poll and the callbacks it calls for: Android's Looper::pollInner. Only the owner thread calls it.
static int poll_inner(Looper *l, int timeout_ms) {
  l->nresp = l->iresp = 0;
  int64_t end = timeout_ms > 0 ? now_ms() + timeout_ms : 0;
  int result;
  for (;;) {
    pthread_mutex_lock(&l->mu);
    int n = l->nreq + 1;
    struct pollfd *fds = malloc(n * sizeof *fds);
    Req *snap = malloc(n * sizeof *snap);
    if (!fds || !snap) {
      pthread_mutex_unlock(&l->mu);
      free(fds);
      free(snap);
      return POLL_ERROR;
    }
    fds[0] = (struct pollfd){l->wake_rd, POLLIN, 0};
    for (int i = 0; i < l->nreq; i++) {
      snap[i + 1] = l->reqs[i];
      fds[i + 1] = (struct pollfd){l->reqs[i].fd, to_poll(l->reqs[i].events), 0};
    }
    int64_t vsync_at = l->vsync_at;
    pthread_mutex_unlock(&l->mu);
    int before_timeout = vsync_at && (timeout_ms < 0 || vsync_at < now_ns() + (int64_t)timeout_ms * 1000000);
    int r = before_timeout ? poll_until(fds, (nfds_t)n, vsync_at) : poll(fds, (nfds_t)n, timeout_ms);
    int only_set_change = 0, vsync = r >= 0 && vsync_at && now_ns() >= vsync_at;
    result = POLL_WAKE;
    if (r < 0) {
      result = errno == EINTR ? POLL_WAKE : POLL_ERROR;
    } else if (r == 0) {
      result = POLL_TIMEOUT;
    } else {
      if (fds[0].revents) {
        drain(l->wake_rd);
        pthread_mutex_lock(&l->mu);
        only_set_change = !l->woken && r == 1;
        l->woken = 0;
        pthread_mutex_unlock(&l->mu);
      }
      for (int i = 1; i < n; i++) {
        if (!fds[i].revents) continue;
        if (fds[i].revents & POLLNVAL) {  // closed without removeFd: epoll would forget it, so do we
          looper_remove(l, snap[i].fd, snap[i].seq);
          continue;
        }
        if (l->nresp == l->resp_cap) {
          int cap = l->resp_cap ? l->resp_cap * 2 : 8;
          Resp *p = realloc(l->resp, cap * sizeof *p);
          if (!p) break;
          l->resp = p;
          l->resp_cap = cap;
        }
        l->resp[l->nresp++] = (Resp){snap[i], from_poll(fds[i].revents)};
      }
    }
    free(fds);
    free(snap);
    if (vsync) {
      vsync_reached(l, vsync_at);
      result = POLL_CALLBACK;
    }
    if (!only_set_change || vsync) break;
    // Only the fd set changed: poll the new one for the time left.
    if (timeout_ms > 0) {
      int64_t left = end - now_ms();
      if (left <= 0) {
        result = POLL_TIMEOUT;
        break;
      }
      timeout_ms = (int)left;
    } else if (timeout_ms == 0) {
      result = POLL_TIMEOUT;
      break;
    }
  }
  for (int i = 0; i < l->nresp; i++) {
    Resp *p = &l->resp[i];
    if (p->req.ident != POLL_CALLBACK) continue;
    if (!p->req.cb(p->req.fd, p->events, p->req.data)) looper_remove(l, p->req.fd, p->req.seq);
    result = POLL_CALLBACK;
  }
  return result;
}

// Android's Looper::pollOnce.
static int poll_once(Looper *l, int timeout_ms, int *out_fd, int *out_events, void **out_data) {
  int result = 0;
  for (;;) {
    while (l->iresp < l->nresp) {
      Resp *p = &l->resp[l->iresp++];
      if (p->req.ident >= 0) {
        if (out_fd) *out_fd = p->req.fd;
        if (out_events) *out_events = p->events;
        if (out_data) *out_data = p->req.data;
        return p->req.ident;
      }
    }
    if (result) {
      if (out_fd) *out_fd = 0;
      if (out_events) *out_events = 0;
      if (out_data) *out_data = NULL;
      return result;
    }
    result = poll_inner(l, timeout_ms);
  }
}

// ---------------------------------------------------------------- AChoreographer
// One for each thread with a looper. The main thread's vsyncs are Host's loop's, with the frames of the app's own
// Choreographer (dev.apksim.NativeVsync). Any other thread's looper waits for them itself, on the same grid: in
// poll_inner, or for a Java looper (and the main one's in a test run, which has no such loop) on its watcher thread.

// The time between two frames, which `maxfps` lengthens; the one the app is told is the display's; the time between two
// vsyncs, those of a window's or a viewer's display when frames follow one; and a vsync, as last heard from Java.
static _Atomic int64_t period_ns = 1000000000 / 120, display_ns = 1000000000 / 120, step_ns = 1000000000 / 120, some_vsync;

// This thread's JNIEnv, attached until it ends when it was not: a thread of the engine's own, which asks for every frame.
static pthread_key_t attached_key;
static pthread_once_t attached_once = PTHREAD_ONCE_INIT;
static void detach_thread(void *unused) {
  (void)unused;
  (*vm)->DetachCurrentThread(vm);
}
static void make_attached_key(void) { pthread_key_create(&attached_key, detach_thread); }
static JNIEnv *env_until_it_ends(void) {
  int attached;
  JNIEnv *env = env_for_thread(&attached);
  if (env || !vm) return env;
  pthread_once(&attached_once, make_attached_key);
  if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&env, NULL) != JNI_OK) return NULL;
  pthread_setspecific(attached_key, (void *)1);
  return env;
}

static int64_t java_long(JNIEnv *env, jmethodID m, int64_t or_else) {
  jlong v = (*env)->CallStaticLongMethodA(env, helper, m, NULL);
  if (!(*env)->ExceptionCheck(env)) return v;
  (*env)->ExceptionClear(env);
  return or_else;
}
static void read_periods(JNIEnv *env) {
  period_ns = java_long(env, m_period, period_ns);
  display_ns = java_long(env, m_display_period, display_ns);
  int64_t step = java_long(env, m_step, step_ns);
  if (step > 0) step_ns = step;
}

// A time of Java's System.nanoTime() on now_ns' clock. On Linux and on a device they are one; on a Mac nanoTime stands
// still while the Mac sleeps. The two are read again when the thread lost its processor between them.
static int64_t from_java_time(int64_t t) {
#ifdef __APPLE__
  int64_t before, now;
  int tries = 0;
  do {
    before = (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    now = now_ns();
  } while ((int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - before > 20000 && ++tries < 10);
  return t + now - before;
#else
  return t;
#endif
}

// The next vsync at or after `from`.
static int64_t next_vsync(Looper *l, int64_t from) {
  JNIEnv *env = helper && m_step ? env_until_it_ends() : NULL;
  if (env) {
    read_periods(env);
    some_vsync = from_java_time(java_long(env, m_next_vsync, 0));
  }
  int64_t step = step_ns, at = some_vsync;
  if (from < l->last_vsync + step / 2) from = l->last_vsync + step / 2;  // once a vsync
  if (at < from) at += (from - at + step - 1) / step * step;
  else at -= (at - from) / step * step;
  // A display faster than frames are drawn: a vsync before the next frame's time is skipped, as Host.vsyncFrameAt does.
  if (step < period_ns - 20000) {
    while (at < l->budget - 500000) at += step;
  }
  return at;
}

// Whether Host's loop gives a Java looper's vsyncs; it is asked for the next one with `now`.
static int host_vsync(Looper *l, int now) {
  if (!l->jlooper) return 0;
  JNIEnv *env = env_until_it_ends();
  if (!env) return 0;
  jvalue a[3] = {{.l = l->jlooper}, {.j = (jlong)(intptr_t)l}, {.z = now != 0}};
  jboolean hosted = (*env)->CallStaticBooleanMethodA(env, helper, m_post_frame, a);
  if ((*env)->ExceptionCheck(env)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    hosted = JNI_FALSE;
  }
  return hosted;
}

// Asks for the vsync the first of the waiting callbacks is due at. Not under l->mu.
static void frames_ask(Looper *l) {
  int64_t now = now_ns(), first = INT64_MAX;
  pthread_mutex_lock(&l->mu);
  for (int i = 0; i < l->nframe; i++) {
    if (l->frames[i].due < first) first = l->frames[i].due;
  }
  if (l->rates_told < l->nrate) first = now;
  pthread_mutex_unlock(&l->mu);
  if (first == INT64_MAX) return;
  int hosted = host_vsync(l, first <= now);
  if (hosted && first <= now) return;
  int64_t at = hosted ? first : next_vsync(l, first > now ? first : now);
  pthread_mutex_lock(&l->mu);
  l->hosted = hosted;
  if (!l->vsync_at || at < l->vsync_at) l->vsync_at = at;
  changed(l);
  pthread_mutex_unlock(&l->mu);
  set_changed(l);
}

// A vsync at `time`, on the looper's own thread: the callbacks waiting for it, once each, in the order they were posted.
static void frames_run(Looper *l, int64_t time) {
  static _Atomic int64_t vsync_ids;
  if (time <= l->last_vsync) time = l->last_vsync + 1;  // never backwards
  l->last_vsync = time;
  int64_t frame_ns = period_ns, idle = time - frame_ns;
  l->budget = (l->budget > idle ? l->budget : idle) + frame_ns;  // after a pause it starts again
  int64_t now = now_ns(), period = display_ns;
  pthread_mutex_lock(&l->mu);
  l->vsync_at = 0;
  int n = 0, left = 0, nrate = 0;
  Frame *due = l->nframe ? malloc(l->nframe * sizeof *due) : NULL;
  Rate *rates = l->rates_told < l->nrate ? malloc(l->nrate * sizeof *rates) : NULL;
  for (int i = 0; due && i < l->nframe; i++) {
    if (l->frames[i].due <= now) due[n++] = l->frames[i];
    else l->frames[left++] = l->frames[i];
  }
  if (due) l->nframe = left;
  if (rates) {
    nrate = l->nrate - l->rates_told;
    memcpy(rates, l->rates + l->rates_told, nrate * sizeof *rates);
    l->rates_told = l->nrate;
  }
  pthread_mutex_unlock(&l->mu);
  if (left) frames_ask(l);
  for (int i = 0; i < nrate; i++) rates[i].cb(period, rates[i].data);
  // What is drawn now is on the screen from the next vsync on, if it is there by then.
  FrameData frame = {time, n ? ++vsync_ids : 0, time + period - period / 8, time + period};
  for (int i = 0; i < n; i++) {
    if (due[i].vsync) due[i].vsync(&frame, due[i].data);
    else due[i].frame(time, due[i].data);
  }
  free(due);
  free(rates);
}

// vsync_at has come, on the looper's own thread.
static void vsync_reached(Looper *l, int64_t time) {
  pthread_mutex_lock(&l->mu);
  int hosted = l->hosted;
  if (hosted) l->vsync_at = 0;
  pthread_mutex_unlock(&l->mu);
  if (hosted) frames_ask(l);  // a delay is over: the callback runs at Host's next vsync
  else frames_run(l, time);
}

static void frame_post(Looper *l, FrameCallback frame, VsyncCallback vsync, void *data, uint32_t delay_ms) {
  if (!l || !(frame || vsync)) return;
  pthread_mutex_lock(&l->mu);
  if (l->nframe == l->frame_cap) {
    int cap = l->frame_cap ? l->frame_cap * 2 : 4;
    Frame *f = realloc(l->frames, cap * sizeof *f);
    if (!f) {
      pthread_mutex_unlock(&l->mu);
      return;
    }
    l->frames = f;
    l->frame_cap = cap;
  }
  l->frames[l->nframe++] = (Frame){frame, vsync, data, delay_ms ? now_ns() + (int64_t)delay_ms * 1000000 : 0};
  pthread_mutex_unlock(&l->mu);
  frames_ask(l);
}

static void c_post(void *c, FrameCallback cb, void *data) { frame_post(c, cb, NULL, data, 0); }
static void c_post_delayed(void *c, FrameCallback cb, void *data, uint32_t delay_ms) { frame_post(c, cb, NULL, data, delay_ms); }
static void c_post_delayed_long(void *c, FrameCallback cb, void *data, long delay_ms) {
  frame_post(c, cb, NULL, data, delay_ms < 0 ? 0 : (uint32_t)delay_ms);
}
static void c_post_vsync(void *c, VsyncCallback cb, void *data) { frame_post(c, NULL, cb, data, 0); }

// Called once, soon: the display has one mode, so its rate never changes.
static void c_register_rate(void *c, RateCallback cb, void *data) {
  Looper *l = c;
  if (!l || !cb) return;
  pthread_mutex_lock(&l->mu);
  if (l->nrate == l->rate_cap) {
    int cap = l->rate_cap ? l->rate_cap * 2 : 2;
    Rate *r = realloc(l->rates, cap * sizeof *r);
    if (r) l->rates = r, l->rate_cap = cap;
  }
  if (l->nrate < l->rate_cap) l->rates[l->nrate++] = (Rate){cb, data};
  pthread_mutex_unlock(&l->mu);
  frames_ask(l);
}
static void c_unregister_rate(void *c, RateCallback cb, void *data) {
  Looper *l = c;
  if (!l) return;
  pthread_mutex_lock(&l->mu);
  int left = 0, told = 0;
  for (int i = 0; i < l->nrate; i++) {
    if (l->rates[i].cb == cb && l->rates[i].data == data) continue;
    told += i < l->rates_told;
    l->rates[left++] = l->rates[i];
  }
  l->nrate = left;
  l->rates_told = told;
  pthread_mutex_unlock(&l->mu);
}

static int64_t d_time(const FrameData *d) { return d->frame_time; }
static size_t d_timelines(const FrameData *d) { return 1; }
static size_t d_preferred(const FrameData *d) { return 0; }
static int64_t d_vsync_id(const FrameData *d, size_t i) { return i ? -1 : d->vsync_id; }
static int64_t d_presentation(const FrameData *d, size_t i) { return i ? -1 : d->presentation; }
static int64_t d_deadline(const FrameData *d, size_t i) { return i ? -1 : d->deadline; }

// From NativeVsync, on the main thread: a vsync at `java_time` of System.nanoTime().
static void JNICALL frame(JNIEnv *env, jclass c, jlong ptr, jlong java_time) {
  read_periods(env);
  int64_t time = from_java_time(java_time), now = now_ns();
  some_vsync = time;
  if (time > now) time = now;
  frames_run((Looper *)(intptr_t)ptr, time);
}

// ---------------------------------------------------------------- the NDK functions

static Looper *for_thread(int create_native, int opts) {
  pthread_once(&tls_once, make_tls);
  Looper *l = pthread_getspecific(tls);
  if (l) return l;
  // A Java thread with a Looper has a native one already, on a device.
  int attached = 0;
  JNIEnv *env = env_for_thread(&attached);
  jobject jl = NULL;
  if (env && helper) {
    jl = (*env)->CallStaticObjectMethodA(env, helper, m_my_looper, NULL);
    if ((*env)->ExceptionCheck(env)) {
      (*env)->ExceptionClear(env);
      jl = NULL;
    }
  }
  if (!jl && !create_native) return NULL;
  l = looper_new(jl ? 0 : (opts & PREPARE_ALLOW_NON_CALLBACKS), jl, env);
  if (jl) (*env)->DeleteLocalRef(env, jl);
  if (l) pthread_setspecific(tls, l);
  return l;
}

static void *a_for_thread(void) { return for_thread(0, 0); }
static void *a_prepare(int opts) { return for_thread(1, opts); }
static void a_acquire(void *l) {
  if (l) looper_acquire(l);
}
static void a_release(void *l) { looper_release(l); }
static int a_poll_once(int timeout, int *fd, int *events, void **data) {
  Looper *l = for_thread(0, 0);
  if (!l) return POLL_ERROR;
  return poll_once(l, timeout, fd, events, data);
}
static int a_poll_all(int timeout, int *fd, int *events, void **data) {
  Looper *l = for_thread(0, 0);
  if (!l) return POLL_ERROR;
  if (timeout <= 0) {
    int r;
    do r = poll_once(l, timeout, fd, events, data);
    while (r == POLL_CALLBACK);
    return r;
  }
  int64_t end = now_ms() + timeout;
  for (;;) {
    int r = poll_once(l, timeout, fd, events, data);
    if (r != POLL_CALLBACK) return r;
    int64_t left = end - now_ms();
    if (left <= 0) return POLL_TIMEOUT;
    timeout = (int)left;
  }
}
static void a_wake(void *p) {
  Looper *l = p;
  if (!l) return;
  pthread_mutex_lock(&l->mu);
  l->woken = 1;
  pthread_mutex_unlock(&l->mu);
  poke(l->wake_wr);
}
static int a_add_fd(void *l, int fd, int ident, int events, Callback cb, void *data) {
  return l ? looper_add(l, fd, ident, events, cb, data) : -1;
}
static int a_remove_fd(void *l, int fd) { return l ? looper_remove(l, fd, -1) : -1; }

// From NativeLoopers' message on the Java looper's own thread: run the callbacks of the fds that are ready.
static void JNICALL pump(JNIEnv *env, jclass c, jlong ptr, jint token) {
  Looper *l = (Looper *)(intptr_t)ptr;
  pthread_mutex_lock(&l->mu);
  // Only the latest message holds the reference; a stale one (reposted after a second) touches nothing.
  int current = l->pump_pending && l->token == token;
  pthread_mutex_unlock(&l->mu);
  if (!current) return;
  if (!l->closing) {
    poll_inner(l, 0);
    l->nresp = l->iresp = 0;  // no idents on a Java looper: nobody would ask for them
  }
  pthread_mutex_lock(&l->mu);
  l->pump_pending = 0;
  pthread_cond_broadcast(&l->cv);
  pthread_mutex_unlock(&l->mu);
  looper_release(l);
}

void alooper_init(void *jenv) {
  JNIEnv *env = jenv;
  if (helper) return;
  (*env)->GetJavaVM(env, &vm);
  jclass c = (*env)->FindClass(env, "dev/apksim/NativeLoopers");
  if (!c) {
    (*env)->ExceptionClear(env);
    fprintf(stderr, "[apksim] no dev.apksim.NativeLoopers: ALooper works only on native threads\n");
    return;
  }
  m_my_looper = (*env)->GetStaticMethodID(env, c, "myLooper", "()Ljava/lang/Object;");
  m_post = (*env)->GetStaticMethodID(env, c, "post", "(Ljava/lang/Object;JI)Z");
  m_post_frame = (*env)->GetStaticMethodID(env, c, "postFrame", "(Ljava/lang/Object;JZ)Z");
  m_next_vsync = !m_post_frame ? NULL : (*env)->GetStaticMethodID(env, c, "nextVsync", "()J");
  m_period = !m_next_vsync ? NULL : (*env)->GetStaticMethodID(env, c, "framePeriod", "()J");
  m_display_period = !m_period ? NULL : (*env)->GetStaticMethodID(env, c, "displayPeriod", "()J");
  m_step = !m_display_period ? NULL : (*env)->GetStaticMethodID(env, c, "vsyncStep", "()J");
  JNINativeMethod natives[] = {{"pump", "(JI)V", (void *)pump}, {"frame", "(JJ)V", (void *)frame}};
  if ((*env)->ExceptionCheck(env) || (*env)->RegisterNatives(env, c, natives, 2)) {
    (*env)->ExceptionDescribe(env);
    (*env)->ExceptionClear(env);
    return;
  }
  helper = (*env)->NewGlobalRef(env, c);
}

static void *choreographer_lookup(const char *name) {
  static const struct {
    const char *name;
    void *fn;
  } table[] = {
      {"_getInstance", (void *)a_for_thread},  // NULL on a thread with no looper, as a device's
      {"_postFrameCallback", (void *)c_post}, {"_postFrameCallback64", (void *)c_post},
      {"_postFrameCallbackDelayed", (void *)c_post_delayed_long}, {"_postFrameCallbackDelayed64", (void *)c_post_delayed},
      {"_postVsyncCallback", (void *)c_post_vsync}, {"_registerRefreshRateCallback", (void *)c_register_rate},
      {"_unregisterRefreshRateCallback", (void *)c_unregister_rate}, {"FrameCallbackData_getFrameTimeNanos", (void *)d_time},
      {"FrameCallbackData_getFrameTimelinesLength", (void *)d_timelines},
      {"FrameCallbackData_getPreferredFrameTimelineIndex", (void *)d_preferred},
      {"FrameCallbackData_getFrameTimelineVsyncId", (void *)d_vsync_id},
      {"FrameCallbackData_getFrameTimelineExpectedPresentationTimeNanos", (void *)d_presentation},
      {"FrameCallbackData_getFrameTimelineDeadlineNanos", (void *)d_deadline},
  };
  if (strncmp(name, "AChoreographer", 14)) return NULL;
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name + 14, table[i].name)) return table[i].fn;
  }
  return NULL;
}

void *alooper_lookup(const char *name) {
  static const struct {
    const char *name;
    void *fn;
  } table[] = {
      {"forThread", (void *)a_for_thread}, {"prepare", (void *)a_prepare},     {"acquire", (void *)a_acquire},
      {"release", (void *)a_release},      {"pollOnce", (void *)a_poll_once},  {"pollAll", (void *)a_poll_all},
      {"wake", (void *)a_wake},            {"addFd", (void *)a_add_fd},        {"removeFd", (void *)a_remove_fd},
  };
  if (strncmp(name, "ALooper_", 8)) return choreographer_lookup(name);
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(name + 8, table[i].name)) return table[i].fn;
  }
  return NULL;
}

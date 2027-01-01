// External storage at a device's path (dev.apksim.DevicePaths). An app reads where its external storage is from the
// framework (Environment.getExternalStorageDirectory, Context.getExternalFilesDir) and shows it, writes it in files and
// hands it to libraries: it used to be the host folder of the instance's data slot
// (/Users/NAME/.apksim/cache/data/PKG/crawl-0.device/sdcard), which differs between instances and names the host's
// user. Now the framework answers /storage/emulated/0, as on a device, and this library, in every apksim JVM
// (DYLD_INSERT_LIBRARIES on macOS, LD_PRELOAD on Linux, for an instance's JVM: the launcher), rewrites a path under /storage/emulated/0,
// /storage/self/primary, /sdcard or /mnt/sdcard to that host folder in each file call the process makes, whoever makes
// it (the JDK's java.io and java.nio, Robolectric's SQLite, the ELF loader's bionic shim for the app's own native code).
// realpath given a device path answers a device path, so getCanonicalPath shows nothing of the host either, and getcwd
// in external storage answers its device path. A device path is folded lexically (".." included) first, as the device's
// kernel would resolve it, and /storage, /storage/emulated and /storage/self exist: a skeleton folder Java makes.
//
// Nothing is rewritten until Java names the folders (DevicePaths.map, once the data slot is taken): until then, and for
// every path outside /storage, /sdcard and /mnt/sdcard, each call is passed on unchanged. Not mapped: a relative path
// that climbs out of external storage after a chdir into it (".." from its top reaches the slot's host folder), symlink targets (readlink of a link made with a device
// target answers the host path it was written as), a descriptor's path (fcntl F_GETPATH; /proc/self/fd on Linux), the entries
// the host's fts_read walks (its root is mapped, its entries keep host paths; the app's own fts is bionic_fts.c, whose
// entries keep device paths), and child processes (exec'd programs start without the mapping).
//
// The same calls serve the files of /proc an app reads about itself ("/proc" below): a Mac has none, and Linux's
// describe the JVM. And, on a Mac, those under /sys/devices/system/cpu ("The processors" below), the program every app
// process runs (/system/bin/app_process64, where /proc/self/exe leads), and Android's fonts (/system/fonts and
// /system/etc/fonts.xml, nativeFonts), certificate authorities (ca_path) and time zones (tz_path), which native code reads by path.
#include <jni.h>
#include <errno.h>
#include <limits.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <unistd.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/types.h>
#ifdef __APPLE__
#include <sys/attr.h>
#include <sys/mount.h>
#include <sys/clonefile.h>
#include <copyfile.h>
#include <sys/xattr.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include "elfmaps.h"
#include <sys/mman.h>
#include <sys/resource.h>
#include <time.h>
#else
#include <sys/mman.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <sys/syscall.h>
#include <sys/xattr.h>
#include <utime.h>
#include <stdint.h>
#include <sys/inotify.h>
#include <sys/prctl.h>
#endif

// Device paths that name external storage itself (aliases of DEVICE_ROOT on a device), and the root they all live under.
static const char *const ALIASES[] = {"/storage/self/primary", "/sdcard", "/mnt/sdcard"};
#define DEVICE_ROOT "/storage/emulated/0"

static char host[PATH_MAX];      // the slot's sdcard folder, as Java named it
static size_t host_len;
static char host_real[PATH_MAX]; // the same, as realpath gives it (/tmp is /private/tmp on macOS)
static size_t host_real_len;
static char skel[PATH_MAX];      // a folder holding storage/emulated/0, storage/self/primary: /storage's ancestors on the host
static size_t skel_len;
static char skel_real[PATH_MAX];
static size_t skel_real_len;
static volatile int active;

// /proc on a Mac: a folder with proc/self and its files, empty, for what only looks (map_proc), and beside it
// sys/devices/system/cpu and system/bin; "" before the first look.
static volatile int proc_on;
#ifdef __APPLE__
static char proc_root[PATH_MAX];
static size_t proc_root_len;
static char proc_root_real[PATH_MAX];
static _Atomic size_t proc_root_real_len;
#endif

// The system's fonts, which every device has: /system/fonts and their list, /system/etc/fonts.xml, are the runtime's
// fonts folder. Native code reads them itself (Skia's Android font manager, in a Flutter engine: the list, then each
// file). Set at the first native library an app loads (DevicePaths.fonts). Only these exact prefixes, not folded.
#define FONTS "/system/fonts"
#define FONTS_XML "/system/etc/fonts.xml"
static volatile int fonts_on;
static char fonts[PATH_MAX];
static size_t fonts_len;
static char fonts_real[PATH_MAX];
static size_t fonts_real_len;

/** Whether [p] is [root] or below it. */
static int under(const char *p, const char *root) {
  size_t n = strlen(root);
  return strncmp(p, root, n) == 0 && (p[n] == 0 || p[n] == '/');
}

/** Whether this call's path may be a device one: /storage, /sdcard or /mnt/sdcard, or below them. */
static int device_path(const char *p) {
  return p && p[0] == '/' && (under(p, "/storage") || under(p, "/sdcard") || under(p, "/mnt/sdcard"));
}

#define CPU_DIR "/sys/devices/system/cpu"
#define BIN_DIR "/system/bin"  // a device's folder of programs; here with one, the app's own
#define APP_PROCESS BIN_DIR "/app_process64"
#ifdef __APPLE__
/** Whether [p] is in one of the folders a Mac lacks and this library has beside each other: the kernel's /proc and processors', and BIN_DIR. */
static int kernels(const char *p) { return under(p, "/proc") || under(p, CPU_DIR) || under(p, BIN_DIR); }
#endif

/** Whether this call's path is one of the kernel's that is served or mapped here. */
static int proc_path(const char *p) {
#ifdef __APPLE__
  return proc_on && p && p[0] == '/' && kernels(p);
#else
  return proc_on && p && p[0] == '/' && p[1] == 'p' && under(p, "/proc") && (strstr(p, "task") || strstr(p, "thread-self"));
#endif
}
static const char *map_proc(const char *p, char *buf);
#ifndef __APPLE__
static int linux_unmap_proc(char *out);
static const char *map_proc_relative(int fd, const char *p, char *buf, char *virt, const char **vp);
#endif

/** Whether [p] is one of the system's fonts, or their list. */
static int font_path(const char *p) { return fonts_on && p && p[0] == '/' && p[1] == 's' && (under(p, FONTS) || !strcmp(p, FONTS_XML)); }

// The certificate authorities a device trusts, a PEM file each named by the hash of its subject: native TLS code looks
// them up there itself (dart:io's in every Flutter app, curl, Go). The folder is made at the first call on either path
// (DevicePaths.cacerts, asked on the calling thread), so a launch that never looks pays nothing.
#define CACERTS "/apex/com.android.conscrypt/cacerts"
#define CACERTS_OLD "/system/etc/security/cacerts"
static JavaVM *ca_vm;
static jclass ca_class;
static jmethodID ca_method;
// Each name and its realpath are immutable once published. A maps reader may have interrupted
// set_folder itself, so it must neither wait for the writer nor look at either name until then.
typedef struct {
  pthread_mutex_t once;
  atomic_int state;  // 0 until Java answered, then 1 for a usable path or -1 for a failed setup
  char name[PATH_MAX], real[PATH_MAX];
  size_t len, real_len;
} LazyPath;
_Static_assert(ATOMIC_INT_LOCK_FREE == 2, "signal handlers read lazy paths");
static int path_state(const LazyPath *path) { return atomic_load_explicit(&path->state, memory_order_acquire); }
static int made_ready(jmethodID method, LazyPath *path);
static LazyPath ca = {.once = PTHREAD_MUTEX_INITIALIZER};
static int ca_path(const char *p) { return ca_vm && p && p[0] == '/' && (p[1] == 's' || p[1] == 'a') && (under(p, CACERTS) || under(p, CACERTS_OLD)); }

// The time zones a device has, all in one file: bionic's, Go's, Rust's and Swift's own time zone code reads it by path, not a
// host's folder with a file for each. Made at the first call on either path too (DevicePaths.tzdata). Only the files: the
// folders they are in are not there.
#define TZDATA "/apex/com.android.tzdata/etc/tz/tzdata"
#define TZDATA_SYSTEM "/system/usr/share/zoneinfo/tzdata"
static jmethodID tz_method;
static LazyPath tz = {.once = PTHREAD_MUTEX_INITIALIZER};
static int tz_path(const char *p) { return tz_method && p && p[0] == '/' && (p[1] == 's' || p[1] == 'a') && (!strcmp(p, TZDATA) || !strcmp(p, TZDATA_SYSTEM)); }

/** Whether the answer to a call on [p] has to be turned back into a device path. */
static int answers_device(const char *p) { return (active && device_path(p)) || proc_path(p) || font_path(p) || ca_path(p) || tz_path(p); }

/** [in] (absolute) folded lexically into [out]: "//", "." and ".." taken out, a trailing '/' kept. 0 when too long. */
static int fold(const char *in, char *out) {
  size_t o = 0;
  const char *s = in;
  while (*s) {
    while (*s == '/') s++;
    if (!*s) break;
    const char *e = s;
    while (*e && *e != '/') e++;
    size_t n = (size_t)(e - s);
    if (n == 2 && s[0] == '.' && s[1] == '.') {
      while (o > 0 && out[o - 1] != '/') o--;
      if (o > 0) o--;
    } else if (!(n == 1 && s[0] == '.')) {
      if (o + 1 + n + 2 > PATH_MAX) return 0;
      out[o++] = '/';
      memcpy(out + o, s, n);
      o += n;
    }
    s = e;
  }
  size_t len = strlen(in);
  if (o == 0) out[o++] = '/';
  else if (in[len - 1] == '/') out[o++] = '/';
  out[o] = 0;
  return 1;
}

/** [base] followed by [rest] into [buf]; 0 when too long. */
static int join(char *buf, const char *base, size_t base_len, const char *rest) {
  size_t r = strlen(rest);
  if (base_len + r + 1 > PATH_MAX) return 0;
  memcpy(buf, base, base_len);
  memcpy(buf + base_len, rest, r + 1);
  return 1;
}

/**
 * [p] on the host, in [buf], or [p] unchanged. A device path is taken to DEVICE_ROOT's form (an alias's prefix replaced)
 * and folded lexically, as the device's kernel would resolve it through its folders: what is then under DEVICE_ROOT is
 * in the slot's sdcard folder, the rest of /storage (its ancestors, /storage/self) in the skeleton folder, and a path
 * that climbed out of /storage is that host path, as on a device.
 */
static const char *map(const char *p, char *buf) {
  if (proc_path(p)) return map_proc(p, buf);
#ifndef __APPLE__
  if (proc_on && p && *p && p[0] != '/') {
    char virt[PATH_MAX];
    const char *vp = NULL;
    return map_proc_relative(AT_FDCWD, p, buf, virt, &vp);
  }
#endif
  if (font_path(p)) return join(buf, fonts, fonts_len, under(p, FONTS) ? p + strlen(FONTS) : "/fonts.xml") ? buf : p;
  if (ca_path(p)) return made_ready(ca_method, &ca) && join(buf, ca.name, ca.len, p + strlen(under(p, CACERTS) ? CACERTS : CACERTS_OLD)) ? buf : p;
  if (tz_path(p)) return made_ready(tz_method, &tz) && join(buf, tz.name, tz.len, "") ? buf : p;
  if (!active || !device_path(p)) return p;
  char d[PATH_MAX], f[PATH_MAX];
  const char *src = p;
  for (size_t i = 0; i < sizeof ALIASES / sizeof ALIASES[0]; i++) {
    if (under(p, ALIASES[i])) {
      if (!join(d, DEVICE_ROOT, strlen(DEVICE_ROOT), p + strlen(ALIASES[i]))) return p;
      src = d;
      break;
    }
  }
  if (!fold(src, f)) return p;  // too long to map: the call fails on the device path, as it would
  if (under(f, DEVICE_ROOT)) return join(buf, host, host_len, f + strlen(DEVICE_ROOT)) ? buf : p;
  if (under(f, "/storage")) return skel_len && join(buf, skel, skel_len, f) ? buf : p;
  memcpy(buf, f, strlen(f) + 1);
  return buf;
}

/** [out] starting with [base] (len) gets [put] in its place; whether it did. */
static int swap_prefix(char *out, const char *base, size_t len, const char *put) {
  if (!len || strncmp(out, base, len) != 0 || (out[len] != 0 && out[len] != '/')) return 0;
  size_t pl = strlen(put), rest = strlen(out + len);
  if (pl + rest + 1 > PATH_MAX) return 1;
  memmove(out + pl, out + len, rest + 1);
  memcpy(out, put, pl);
  if (!out[0]) out[0] = '/', out[1] = 0;
  return 1;
}

/** A host path a call answered ([out], PATH_MAX long) back as the device path it stands for, when it is one. */
static void unmap(char *out) {
  if (!out) return;
#ifdef __APPLE__
  if (proc_on && (swap_prefix(out, proc_root_real, proc_root_real_len, "") || swap_prefix(out, proc_root, proc_root_len, ""))) return;
#else
  if (proc_on && out[0] == '/' && out[1] == 'p' && linux_unmap_proc(out)) return;
#endif
  if (fonts_on && (swap_prefix(out, fonts_real, fonts_real_len, FONTS) || swap_prefix(out, fonts, fonts_len, FONTS))) return;
  if (path_state(&ca) > 0 && (swap_prefix(out, ca.real, ca.real_len, CACERTS) || swap_prefix(out, ca.name, ca.len, CACERTS))) return;
  if (path_state(&tz) > 0 && (swap_prefix(out, tz.real, tz.real_len, TZDATA) || swap_prefix(out, tz.name, tz.len, TZDATA))) return;
  if (!active) return;
  if (swap_prefix(out, host_real, host_real_len, DEVICE_ROOT) || swap_prefix(out, host, host_len, DEVICE_ROOT)) return;
  if (swap_prefix(out, skel_real, skel_real_len, "") || swap_prefix(out, skel, skel_len, "")) return;
}

/** After mkstemp and the like on a mapped template: the X's (in the last [tail] bytes) copied back into [t]. */
static void filled(char *t, const char *b, size_t tail) {
  size_t tl = strlen(t), bl = strlen(b);
  if (tail > tl) tail = tl;
  if (tail > bl) tail = bl;
  memcpy(t + tl - tail, b + bl - tail, tail);
}

#include <glob.h>
#include <ftw.h>
#include <fts.h>

/** glob's matches back at their device paths (each a fresh string: globfree frees them one by one). */
static void unmap_glob(glob_t *g) {
  for (size_t i = 0; i < g->gl_pathc; i++) {
    char *e = g->gl_pathv[g->gl_offs + i];
    if (!e) continue;
    char t[PATH_MAX];
    size_t n = strlen(e);
    if (n + 1 > PATH_MAX) continue;
    memcpy(t, e, n + 1);
    unmap(t);
    if (strcmp(t, e) == 0) continue;
    char *c = strdup(t);
    if (!c) continue;
    free(e);
    g->gl_pathv[g->gl_offs + i] = c;
  }
}

// nftw's and ftw's callbacks see device paths: the caller's callback is called through these (one walk per thread).
static __thread int (*nftw_fn)(const char *, const struct stat *, int, struct FTW *);
static __thread int (*ftw_fn)(const char *, const struct stat *, int);
static int nftw_tramp(const char *p, const struct stat *s, int flag, struct FTW *f) {
  char t[PATH_MAX];
  size_t n = strlen(p);
  if (n + 1 > PATH_MAX) return nftw_fn(p, s, flag, f);
  memcpy(t, p, n + 1);
  unmap(t);
  struct FTW g = *f;
  g.base += (int)strlen(t) - (int)n;
  return nftw_fn(t, s, flag, &g);
}
static int ftw_tramp(const char *p, const struct stat *s, int flag) {
  char t[PATH_MAX];
  size_t n = strlen(p);
  if (n + 1 > PATH_MAX) return ftw_fn(p, s, flag);
  memcpy(t, p, n + 1);
  unmap(t);
  return ftw_fn(t, s, flag);
}

/** The host's fts_open: its paths mapped into [store] (the caller's array when nothing changes); its entries' stay host ones. */
static char *const *fts_paths(char *const *argv, char **store, char (*bufs)[PATH_MAX], size_t max) {
  size_t i = 0;
  int changed = 0;
  for (; argv && argv[i]; i++) {
    if (i + 1 >= max) return argv;
    const char *m = map(argv[i], bufs[i]);
    changed |= m != argv[i];
    store[i] = (char *)m;
  }
  store[i] = NULL;
  return changed ? store : argv;
}
#define FTS_MAX 16

#ifdef __APPLE__
// dyld's interposing: calls from every other image go to the replacement; calls made here reach the original.
#define INTERPOSE(replacement, replacee)                                                                          \
  __attribute__((used)) static struct { const void *r; const void *e; } interpose_##replacee                       \
      __attribute__((section("__DATA,__interpose"))) = {(const void *)(unsigned long)&replacement,               \
                                                        (const void *)(unsigned long)&replacee};
#define REAL(name) name
#else
// LD_PRELOAD: these definitions come first in the global scope; the originals are the next ones (RTLD_NEXT).
#define REAL(name) real_##name()
#define NEXT(ret, name, ...)                                                                                       \
  static ret (*real_##name(void))(__VA_ARGS__) {                                                                \
    static ret (*f)(__VA_ARGS__);                                                                               \
    if (!f) f = (ret(*)(__VA_ARGS__))dlsym(RTLD_NEXT, #name);                                                   \
    return f;                                                                                                   \
  }
#endif

// ---------------------------------------------------------------- /proc
//
// Startup metrics take the process's start from /proc/self/stat in Application.onCreate, CPU meters its times, crash
// reporters its status (issue 1057). Linux has the files, but they are the JVM's: its name, the host's user, and a start
// in ticks since the host's boot, where the app's clock (SystemClock) starts with the instance. A Mac has none, and the
// open threw. Java names the process (DevicePaths.processStarts) before the app's first code runs, its Application's static
// initializer included.
//
// The files, written afresh at each open: stat, status and comm of this process on both, and on a Mac statm, cmdline,
// limits, io, maps, smaps, and /proc/meminfo (its figures are those at the process's start) and cpuinfo, and the folders
// task and fd ("Threads" and "Open files" below). Asking about a file (stat, access, opendir) reaches an empty one, as
// long as a device says they are. Nothing there can be written, made, renamed or deleted (proc_refuses). Everything else
// under /proc is not found on a Mac, among it what a device refuses an app (/proc/stat, uptime, loadavg: SELinux).
// maps and smaps have a part of their own below.
//
// Two clocks: Java's SystemClock is Robolectric's, the app's native code reads the host's. The start is on the clock of
// whoever opens the file, the JDK's file calls or anybody else (from_java). So on Linux only the JDK's opens are served:
// native code has the kernel's file, whose start fits its clock, and so has the JVM; the JDK's own ProcessHandle, which
// must also see the kernel's start, reads it with fopen.

static pthread_mutex_t proc_lock = PTHREAD_MUTEX_INITIALIZER;
static char app_name[256], app_comm[16];
static long long proc_start;         // ticks (100 a second) on SystemClock.elapsedRealtime
static int app_uid;
#ifdef __APPLE__
static long long proc_start_native;  // the same moment on the clock the app's native code reads (bionic.c clock_a2d)
static long long mem_total_kb, mem_available_kb, mem_free_kb;
static int proc_cpus;                // Runtime.availableProcessors()
static volatile uint64_t main_thread;  // macOS's id of the Android main thread, whose Linux id is the process's
#else
// On Linux the JVM's initial thread has real kernel tid == pid while Robolectric's Android main thread is a child
// thread (real kernel tid == apksim_main_thread != pid). Swap the two tids as an involution (apksim_main_thread <-> pid)
// across Java, bionic, and /proc so the Android main thread reports pid without colliding with or losing the initial thread.
// A forked child has it too: a crash reporter there names its parent's threads by the numbers the app gave it (ptrace,
// wait4, tgkill, /proc/<parent>/task). No thread of the child's own has either number, so nothing else changes there.
__attribute__((visibility("default"))) volatile long apksim_main_thread;
static volatile pid_t main_pid;

static int linux_swap_active(pid_t *out_pid, long *out_main) {
  long m = __atomic_load_n(&apksim_main_thread, __ATOMIC_ACQUIRE);
  pid_t p = __atomic_load_n(&main_pid, __ATOMIC_ACQUIRE);
  if (!m || m == p) return 0;
  if (out_pid) *out_pid = p;
  if (out_main) *out_main = m;
  return 1;
}
static long swap_tid(long t) {
  pid_t p;
  long m;
  if (!linux_swap_active(&p, &m)) return t;
  if (t == m) return (long)p;
  if (t == (long)p) return m;
  return t;
}
/** Involution mapping between kernel tid and app-visible tid on Linux (apksim_main_thread <-> pid). */
__attribute__((visibility("default"))) long apksim_tid_swap(long tid) {
  return swap_tid(tid);
}
#endif
#define PROC_MAX 32768
#ifdef __APPLE__
static char proc_buf[PROC_MAX];  // under proc_lock: on the stack it would be in the frame of every open
#endif

/** Whether a call that returns to [caller] is one of java.io's or java.nio's. */
static int from_java(const void *caller) {
  Dl_info d;
  return dladdr(caller, &d) && d.dli_fname && (strstr(d.dli_fname, "/libjava.") || strstr(d.dli_fname, "/libnio."));
}

/** [name] as a thread or process has it in the kernel ([out]: 16 bytes): of a long one with a dot in it the end, which tells more than the start, as the runtime does. */
static void comm_of(const char *name, char *out) {
  size_t n = strlen(name);
  snprintf(out, 16, "%s", n > 15 && strchr(name, '.') && !strchr(name, '@') ? name + n - 15 : name);
}

#ifdef __APPLE__
// macOS lets a thread name only itself, where Android lets any thread of the process name another (a creator its worker):
// the names given that way are kept here, by macOS's id, until the thread names itself or has ended. Java's
// Thread.setName does not pass here: a name counts while the thread's own ([host]) is the one it had when this one was given.
static struct named { uint64_t id; struct named *next; char name[16], host[MAXTHREADNAMESIZE]; } *named;  // under proc_lock

/** Keeps [name] for thread [id], NULL for none, and forgets those of threads that have ended. */
static void keep_name(uint64_t id, const char *name) {
  for (struct named **at = &named, *n; (n = *at);) {
    struct proc_threadinfo t;
    if (n->id != id && proc_pidinfo(getpid(), PROC_PIDTHREADID64INFO, n->id, &t, sizeof t) == (int)sizeof t) at = &n->next;
    else *at = n->next, free(n);
  }
  struct proc_threadinfo now;
  if (!name || proc_pidinfo(getpid(), PROC_PIDTHREADID64INFO, id, &now, sizeof now) != (int)sizeof now) return;
  struct named *n = malloc(sizeof *n);
  if (!n) return;
  memcpy(n->host, now.pth_name, sizeof n->host);
  n->id = id, n->next = named;
  snprintf(n->name, sizeof n->name, "%s", name);
  named = n;
}
/** Native code names thread [t] of the process ([name]: at most 15 characters). The main thread's name is the process's, as in the kernel. An errno. */
__attribute__((visibility("default"))) int apksim_name_thread(pthread_t t, const char *name) {
  uint64_t id = 0;
  int bad = pthread_threadid_np(t, &id), self = !bad && pthread_equal(t, pthread_self());
  if (bad) return bad;
  if (self) pthread_setname_np(name);
  pthread_mutex_lock(&proc_lock);
  if (id == main_thread) snprintf(app_comm, sizeof app_comm, "%s", name);
  else keep_name(id, self ? NULL : name);
  pthread_mutex_unlock(&proc_lock);
  return 0;
}
#endif

#ifdef __APPLE__
// A thread's number on Linux is below PID_MAX_LIMIT, 2^22, and protected code counts on it: obfuscators write a zero as
// Process.myTid() >> 22. macOS counts every thread since it started, past that within days, so a higher id wraps to a
// number from TID_WRAP up, which macOS gives no process: no thread has the main one's number by it. Two threads have the
// same one only if some 4 million others were started between them.
enum { TID_END = 1 << 22, TID_WRAP = 100000 };
/** The number the app has for the thread with macOS's [id]. */
static long app_tid(uint64_t id) {
  if (id == main_thread) return (long)getpid();
  return id < TID_END ? (long)id : (long)(TID_WRAP + (id - TID_WRAP) % (TID_END - TID_WRAP));
}
#endif

/** The number the calling thread has for the app, in gettid, Process.myTid and /proc/self/task. */
__attribute__((visibility("default"))) long apksim_thread_id(void) {
#ifdef __APPLE__
  uint64_t id = 0;
  pthread_threadid_np(NULL, &id);
  return app_tid(id);
#else
  return swap_tid(syscall(SYS_gettid));
#endif
}
#ifdef __APPLE__
/** The same of thread [t]; -1 when there is none. */
__attribute__((visibility("default"))) long apksim_thread_id_of(pthread_t t) {
  uint64_t id = 0;
  if (pthread_threadid_np(t, &id)) return -1;
  return app_tid(id);
}
#endif

// P_OWN_STAT: /proc/TID/stat, which has the thread's id, name and state with the process's times, as /proc/self/task/TID/stat has not.
enum { P_NONE, P_STAT, P_OWN_STAT, P_STATUS, P_COMM, P_STATM, P_CMDLINE, P_MEMINFO, P_CPUINFO, P_LIMITS, P_IO, P_MAPS, P_SMAPS };

/** [s] as a number written the way the kernel names a folder by it, up to its end or a '/' ([rest]); -1 when it is none. */
static long long folder_number(const char *s, const char **rest) {
  if (*s < '0' || *s > '9' || (*s == '0' && s[1] >= '0' && s[1] <= '9')) return -1;
  long long n = 0;
  for (; *s >= '0' && *s <= '9'; s++) if ((n = n * 10 + (*s - '0')) > UINT32_MAX) return -1;
  *rest = s;
  return *s && *s != '/' ? -1 : n;
}

#ifdef __APPLE__
/** [n] in [base] (10 or 16), written so that it ends just before [end], with a 0 there; its first digit. For a signal handler, as maps_open is. */
static char *digits(char *end, uint64_t n, unsigned base) {
  *end = 0;
  do *--end = "0123456789abcdef"[n % base]; while (n /= base);
  return end;
}
/** "/proc/PID" in [me]; its length. */
static size_t proc_me(char me[32]) {
  char t[24];
  strlcpy(me, "/proc/", 32);
  return strlcat(me, digits(t + sizeof t - 1, (uint64_t)getpid(), 10), 32);
}
/** What follows /proc/self/ or /proc/PID/ in [f] (folded), or NULL. */
static const char *proc_own(const char *f) {
  if (!strncmp(f, "/proc/self/", 11)) return f + 11;
  char me[32];
  size_t n = proc_me(me);
  return strncmp(f, me, n) || f[n] != '/' ? NULL : f + n + 1;
}

// Threads. /proc/self/task has a folder for each of the process's threads, the JVM's and apksim's own among them, as a
// device's has ART's: their CPU time is the process's. A folder's name is the thread's id as gettid and Process.myTid
// say it (apksim_thread_id): macOS's, within Linux's range (app_tid), but for the main thread, whose is the process's.

/** What macOS says of the thread with its own [id]; 0 when there is none. */
static int thread_info_at(uint64_t id, struct proc_threadinfo *t) {
  return id && proc_pidinfo(getpid(), PROC_PIDTHREADID64INFO, id, t, sizeof *t) == (int)sizeof *t;
}
/**
 * What macOS says of the thread the app knows as [tid], and macOS's id of it; 0 when there is none. Only calls that a
 * signal handler may make: the ids app_tid gives this number for are tried, from the newest a thread can have. That is
 * about the caller's own, and some millions past it for the threads started since.
 */
static uint64_t thread_info_of(long long tid, struct proc_threadinfo *t) {
  if (tid == getpid()) return thread_info_at(main_thread, t) ? main_thread : 0;
  if (tid <= 0 || tid >= TID_END) return 0;
  if (tid >= TID_WRAP) {
    const uint64_t turn = TID_END - TID_WRAP;
    uint64_t me = 0;
    pthread_threadid_np(NULL, &me);
    for (uint64_t k = me / turn + 1; k; k--) {
      uint64_t id = (uint64_t)tid + k * turn;
      if (id != main_thread && thread_info_at(id, t)) return id;
    }
  }
  return (uint64_t)tid != main_thread && thread_info_at((uint64_t)tid, t) ? (uint64_t)tid : 0;
}
/** Whether a thread of the process has the number [tid] for the app. */
__attribute__((visibility("default"))) int apksim_has_thread(long tid) {
  struct proc_threadinfo t;
  return thread_info_of(tid, &t) != 0;
}
/** The name of the thread with macOS's [id] ([out]: 16 bytes). One without a name has the process's, as a new thread does on Linux. */
static void thread_comm(uint64_t id, const struct proc_threadinfo *t, char *out) {
  char name[MAXTHREADNAMESIZE + 1];
  snprintf(name, sizeof name, "%.*s", MAXTHREADNAMESIZE, t->pth_name);
  const char *n = strncmp(name, "Java: ", 6) ? name : name + 6;  // HotSpot's, for a debugger
  for (const struct named *k = named; k; k = k->next) if (k->id == id && !strncmp(k->host, t->pth_name, sizeof k->host)) n = k->name;
  if (id == main_thread || !*n) snprintf(out, 16, "%s", app_comm);
  else comm_of(n, out);
}
/** The name of thread [t] of the process, as its comm has it, in [out] (16 bytes). An errno. */
__attribute__((visibility("default"))) int apksim_thread_name(pthread_t t, char *out) {
  uint64_t id = 0;
  int bad = pthread_threadid_np(t, &id);
  if (bad) return bad;
  struct proc_threadinfo i = {0};
  pthread_mutex_lock(&proc_lock);
  if (thread_info_at(id, &i)) thread_comm(id, &i, out);
  else bad = ESRCH;
  pthread_mutex_unlock(&proc_lock);
  return bad;
}

/**
 * [p] folded into [f]. Linux finds a thread's folder in /proc too, though it does not list it: /proc/TID holds what the
 * process's own does, but for its stat, status and comm. It is written as the process's here, and [tid] says whose it was (else 0).
 */
static int fold_proc(const char *p, char *f, long long *tid) {
  *tid = 0;
  if (!fold(p, f)) return 0;
  const char *rest;
  struct proc_threadinfo t;
  long long n = strncmp(f, "/proc/", 6) ? -1 : folder_number(f + 6, &rest);
  if (n <= 0 || n == getpid() || !thread_info_of(n, &t)) return 1;
  char me[32];
  proc_me(me);
  swap_prefix(f, f, (size_t)(rest - f), me);
  *tid = n;
  return 1;
}
#endif

#ifdef __APPLE__
/** Which served file [p] is. [tid] is the thread it is about, 0 for the whole process. */
static int proc_file(const char *p, long long *tid) {
  *tid = 0;
  if (!proc_on || !p || strncmp(p, "/proc", 5) != 0) return P_NONE;
  char f[PATH_MAX];
  if (!fold_proc(p, f, tid)) return P_NONE;
  const char *r = proc_own(f);
  if (r) {
    if (!strcmp(r, "stat")) return *tid ? P_OWN_STAT : P_STAT;
    if (!strcmp(r, "status")) return P_STATUS;
    if (!strcmp(r, "comm")) return P_COMM;
    if (!strcmp(r, "statm")) return P_STATM;
    if (!strcmp(r, "cmdline")) return P_CMDLINE;
    if (!strcmp(r, "limits")) return P_LIMITS;
    if (!strcmp(r, "io")) return P_IO;
    if (!strcmp(r, "maps")) return P_MAPS;
    if (!strcmp(r, "smaps")) return P_SMAPS;
    if (!strncmp(r, "task/", 5) && (*tid = folder_number(r + 5, &r)) > 0) {
      return !strcmp(r, "/stat") ? P_STAT : !strcmp(r, "/status") ? P_STATUS : !strcmp(r, "/comm") ? P_COMM : P_NONE;
    }
  } else if (!strcmp(f, "/proc/meminfo")) {
    return P_MEMINFO;
  } else if (!strcmp(f, "/proc/cpuinfo")) {
    return P_CPUINFO;
  }
  return P_NONE;
}
#endif

#ifdef __APPLE__
/** The limits as Linux prints them, and bionic_sys.c's getrlimit answers them: those macOS lacks have none. */
static int limits_text(char *o) {
  static const struct { const char *name, *unit; int resource; } rows[] = {
      {"Max cpu time", "seconds", RLIMIT_CPU}, {"Max file size", "bytes", RLIMIT_FSIZE}, {"Max data size", "bytes", RLIMIT_DATA},
      {"Max stack size", "bytes", RLIMIT_STACK}, {"Max core file size", "bytes", RLIMIT_CORE}, {"Max resident set", "bytes", RLIMIT_RSS},
      {"Max processes", "processes", RLIMIT_NPROC}, {"Max open files", "files", RLIMIT_NOFILE}, {"Max locked memory", "bytes", RLIMIT_MEMLOCK},
      {"Max address space", "bytes", RLIMIT_AS}, {"Max file locks", "locks", -1}, {"Max pending signals", "signals", -1},
      {"Max msgqueue size", "bytes", -1}, {"Max nice priority", NULL, -1}, {"Max realtime priority", NULL, -1}, {"Max realtime timeout", "us", -1}};
  int n = snprintf(o, PROC_MAX, "%-25s %-20s %-20s %-10s\n", "Limit", "Soft Limit", "Hard Limit", "Units");
  for (size_t i = 0; i < sizeof rows / sizeof rows[0]; i++) {
    struct rlimit r = {RLIM_INFINITY, RLIM_INFINITY};
    if (rows[i].resource >= 0) getrlimit(rows[i].resource, &r);
    n += snprintf(o + n, (size_t)(PROC_MAX - n), "%-25s ", rows[i].name);
    for (int k = 0; k < 2; k++) {
      rlim_t v = k ? r.rlim_max : r.rlim_cur;
      n += v == RLIM_INFINITY ? snprintf(o + n, (size_t)(PROC_MAX - n), "%-20s ", "unlimited")
                              : snprintf(o + n, (size_t)(PROC_MAX - n), "%-20llu ", (unsigned long long)v);
    }
    n += rows[i].unit ? snprintf(o + n, (size_t)(PROC_MAX - n), "%-10s\n", rows[i].unit) : snprintf(o + n, (size_t)(PROC_MAX - n), "\n");
  }
  return n;
}

/** The served file's text into [o] (PROC_MAX); its length, 0 for a thread that has ended. [java]: for the JDK, not native code. */
static size_t proc_text(int file, long long tid, int java, char *o) {
  struct proc_taskinfo t = {0};
  struct rusage u = {0};
  struct proc_threadinfo th = {0};
  uint64_t id = tid ? thread_info_of(tid, &th) : 0;
  if (tid && !id) return 0;
  int threads = 1;
  if (file == P_STAT || file == P_OWN_STAT || file == P_STATUS || file == P_STATM) {
    if (proc_pidinfo(getpid(), PROC_PIDTASKINFO, 0, &t, sizeof t) == sizeof t && t.pti_threadnum > 0) threads = t.pti_threadnum;
    getrusage(RUSAGE_SELF, &u);
  }
  long page = sysconf(_SC_PAGESIZE);
  unsigned long long vsize = t.pti_virtual_size, rss = t.pti_resident_size;
  int pid = (int)getpid(), ppid = (int)getppid(), n = 0;
  char comm[16];
  if (tid) thread_comm(id, &th, comm);
  else snprintf(comm, sizeof comm, "%s", app_comm);
  int run = tid ? th.pth_run_state : TH_STATE_RUNNING;
  const char *state = run == TH_STATE_RUNNING ? "R (running)" : run == TH_STATE_STOPPED ? "T (stopped)" : run == TH_STATE_UNINTERRUPTIBLE ? "D (disk sleep)" : "S (sleeping)";
  switch (file) {
    case P_STAT: case P_OWN_STAT: {
      errno = 0;
      int nice = getpriority(PRIO_PROCESS, 0);
      long long user = u.ru_utime.tv_sec * 100LL + u.ru_utime.tv_usec / 10000, sys = u.ru_stime.tv_sec * 100LL + u.ru_stime.tv_usec / 10000;
      long long start = java ? proc_start : proc_start_native;
      if (tid && tid != pid) start = 0;  // not known, as its faults are not
      if (tid && file == P_STAT) {
        user = (long long)(th.pth_user_time / 10000000), sys = (long long)(th.pth_system_time / 10000000);
        u.ru_minflt = u.ru_majflt = 0;
      }
      n = snprintf(o, PROC_MAX,
          "%lld (%s) %c %d %d 0 0 -1 1077936448 %ld 0 %ld 0 %lld %lld 0 0 %d %d %d 0 %lld %llu %llu 18446744073709551615 "
          "1 1 0 0 0 0 0 0 0 0 0 0 17 0 0 0 0 0 0 0 0 0 0 0 0 0 0\n",
          tid ? tid : pid, comm, state[0], ppid, ppid, u.ru_minflt, u.ru_majflt, user, sys, 20 + nice, nice, threads, start, vsize, rss / (unsigned long long)page);
      break;
    }
    case P_STATUS: {
      unsigned long long peak = (unsigned long long)u.ru_maxrss > rss ? (unsigned long long)u.ru_maxrss : rss;
      n = snprintf(o, PROC_MAX,
          "Name:\t%s\nUmask:\t0077\nState:\t%s\nTgid:\t%d\nNgid:\t0\nPid:\t%lld\nPPid:\t%d\nTracerPid:\t0\n"
          "Uid:\t%d\t%d\t%d\t%d\nGid:\t%d\t%d\t%d\t%d\nVmPeak:\t%8llu kB\nVmSize:\t%8llu kB\nVmLck:\t%8d kB\n"
          "VmPin:\t%8d kB\nVmHWM:\t%8llu kB\nVmRSS:\t%8llu kB\nVmSwap:\t%8d kB\nThreads:\t%d\n",
          comm, state, pid, tid ? tid : pid, ppid, app_uid, app_uid, app_uid, app_uid, app_uid, app_uid, app_uid, app_uid,
          vsize >> 10, vsize >> 10, 0, 0, peak >> 10, rss >> 10, 0, threads);
      break;
    }
    case P_COMM: n = snprintf(o, PROC_MAX, "%s\n", comm); break;
    case P_LIMITS: n = limits_text(o); break;
    case P_IO: {  // macOS counts what reached the disk, not the calls and their bytes
      struct rusage_info_v2 d = {0};
      proc_pid_rusage(getpid(), RUSAGE_INFO_V2, (rusage_info_t *)&d);
      n = snprintf(o, PROC_MAX, "rchar: 0\nwchar: 0\nsyscr: 0\nsyscw: 0\nread_bytes: %llu\nwrite_bytes: %llu\ncancelled_write_bytes: 0\n",
          (unsigned long long)d.ri_diskio_bytesread, (unsigned long long)d.ri_diskio_byteswritten);
      break;
    }
    case P_STATM: n = snprintf(o, PROC_MAX, "%llu %llu 0 0 0 0 0\n", vsize / (unsigned long long)page, rss / (unsigned long long)page); break;
    case P_CMDLINE:
      n = (int)strlen(app_name) + 1;
      memcpy(o, app_name, (size_t)n);
      break;
    case P_MEMINFO:
      n = snprintf(o, PROC_MAX,
          "MemTotal:       %8lld kB\nMemFree:        %8lld kB\nMemAvailable:   %8lld kB\nBuffers:        %8d kB\n"
          "Cached:         %8lld kB\nSwapCached:     %8d kB\nSwapTotal:      %8d kB\nSwapFree:       %8d kB\n",
          mem_total_kb, mem_free_kb, mem_available_kb, 0, mem_available_kb - mem_free_kb, 0, 0, 0);
      break;
    case P_CPUINFO:
      // What Linux says on this processor (in a VM: no part number), with the features getauxval's HWCAP has (bionic.c open_auxv).
      for (int i = 0; i < proc_cpus && n < PROC_MAX - 512; i++) {
        n += snprintf(o + n, (size_t)(PROC_MAX - n),
            "processor\t: %d\nBogoMIPS\t: 48.00\nFeatures\t: fp asimd aes pmull sha1 sha2 crc32 atomics fphp asimdhp jscvt "
            "fcma lrcpc sha3 asimddp sha512 asimdfhm dit\nCPU implementer\t: 0x61\nCPU architecture: 8\nCPU variant\t: 0x0\n"
            "CPU part\t: 0x000\nCPU revision\t: 0\n\n", i);
      }
      break;
  }
  return n < 0 ? 0 : n >= PROC_MAX ? PROC_MAX - 1 : (size_t)n;
}

/** A descriptor to read [n] bytes of [text] from: a file of this process's scratch folder, already unlinked. */
static int text_fd(const char *text, size_t n, int flags) {
  char t[PATH_MAX];
  if (!join(t, proc_root, proc_root_len, "/open.XXXXXX")) return -1;
  int w = mkstemp(t);
  if (w < 0) return -1;
  int fd = write(w, text, n) == (ssize_t)n ? open(t, O_RDONLY | (flags & (O_CLOEXEC | O_NONBLOCK))) : -1;
  close(w);
  unlink(t);
  return fd;
}

/** Empties the folder [d], of files, links and folders of files: a process that started its JVM again in place finds the last one's. */
static void empty_folder(const char *d, int deep) {
  DIR *o = opendir(d);
  if (!o) return;
  char b[PATH_MAX * 2];
  for (struct dirent *e; (e = readdir(o));) {
    if (!strcmp(e->d_name, ".") || !strcmp(e->d_name, "..")) continue;
    snprintf(b, sizeof b, "%s/%s", d, e->d_name);
    if (e->d_type != DT_DIR) unlink(b);
    else if (deep) empty_folder(b, 0), rmdir(b);
  }
  closedir(o);
}

// /proc/self/exe, which every app process has, on a device a link to APP_PROCESS: an app may read the link (the Dart VM
// does as it starts, and where there was none copied -1 bytes) and the program (AOSP's sepolicy, app.te: appdomain
// zygote_exec:file rx_file_perms). Swift's Foundation makes its main bundle of the folder the link names, and traps
// where that is none (issue 1135). Here the link leads to the stand-in beside proc/, so that what follows links finds it.
#define EXE_LINK "../.." APP_PROCESS
/** readlink of [p] from the folder [fd], [mapped] on the host: for the exe link, what a device's says. realpath, which reads links by the host's path, gets the link itself. */
static ssize_t exe_readlink(int fd, const char *p, const char *mapped, char *o, size_t n) {
  size_t end = p ? strlen(p) : 0, k = strlen(EXE_LINK);
  char t[sizeof EXE_LINK + 1];  // the link's text goes here first: of a longer one than the answer the rest would stay in the caller's memory
  if (n && end >= 3 && (p[0] != '/' || proc_path(p)) && !strcmp(p + end - 3, "exe") && readlinkat(fd, mapped, t, sizeof t) == (ssize_t)k && !memcmp(t, EXE_LINK, k)) {
    k = strlen(APP_PROCESS);
    memcpy(o, APP_PROCESS, n < k ? n : k);
    return (ssize_t)(n < k ? n : k);
  }
  return readlinkat(fd, mapped, o, n);
}
/** The stand-in: the header of an arm64 program with nothing in it. */
static void app_process_file(void) {
  static const unsigned char elf[64] = {0x7f, 'E', 'L', 'F', 2, 1, 1, [16] = 3 /* ET_DYN */, [18] = 183 /* EM_AARCH64 */, [20] = 1, [52] = 64, [54] = 56, [58] = 64};
  char f[PATH_MAX + 64];
  snprintf(f, sizeof f, "%s/system", proc_root);
  mkdir(f, 0755);
  snprintf(f, sizeof f, "%s" BIN_DIR, proc_root);
  mkdir(f, 0755);
  snprintf(f, sizeof f, "%s" APP_PROCESS, proc_root);
  int fd = open(f, O_CREAT | O_WRONLY | O_CLOEXEC, 0755);
  (void)!write(fd, elf, sizeof elf);
  close(fd);
}

/** The folder behind /proc, made at the first look: proc/PID with the served names and exe, proc/self a link to it. */
static int proc_folder(void) {
  static int made;
  pthread_mutex_lock(&proc_lock);
  if (!made) {
    static const char *const OWN[] = {"task", "fd", "stat", "status", "comm", "statm", "cmdline", "limits", "io", "maps", "smaps"};
    char d[PATH_MAX + 64], f[PATH_MAX + 96], me[16];
    snprintf(me, sizeof me, "%d", (int)getpid());
    mkdir(proc_root, 0700);
    snprintf(d, sizeof d, "%s/proc", proc_root);
    mkdir(d, 0755);
    snprintf(f, sizeof f, "%s/self", d);
    symlink(me, f);
    for (int i = 0; i < 2; i++) {
      snprintf(f, sizeof f, "%s/%s", d, i ? "meminfo" : "cpuinfo");
      close(open(f, O_CREAT | O_WRONLY, 0444));
    }
    snprintf(d, sizeof d, "%s/proc/%s", proc_root, me);
    mkdir(d, 0755);
    for (size_t i = 0; i < sizeof OWN / sizeof OWN[0]; i++) {
      snprintf(f, sizeof f, "%s/%s", d, OWN[i]);
      if (i > 1) close(open(f, O_CREAT | O_WRONLY, 0444));
      else if (mkdir(f, 0755) && errno == EEXIST) empty_folder(f, 1);
    }
    snprintf(f, sizeof f, "%s/exe", d);
    symlink(EXE_LINK, f);
    app_process_file();
    if (realpath(proc_root, proc_root_real)) proc_root_real_len = strlen(proc_root_real);
    snprintf(f, sizeof f, "%s/cmdline", d);
    made = access(f, F_OK) == 0;
  }
  int ok = made;
  pthread_mutex_unlock(&proc_lock);
  return ok;
}

// The processors. Native libraries count on Linux's lists of them in /sys/devices/system/cpu: cpuinfo (in ONNX Runtime,
// XNNPACK, PyTorch) gives up without the possible and present ones or without /proc/cpuinfo, and ONNX Runtime 1.22's
// static initializer then ended the process (issue 1045). They never change, so unlike /proc's these files hold their
// text, in the same folder, written at the first look at one of them. Possible and present are all the processors sysconf
// and sched_getcpu have here, one package, no hyperthreads; online are those /proc/cpuinfo has, fewer only under
// -XX:ActiveProcessorCount. Not there: cpufreq (Apple Silicon has no such numbers to give), caches, cpuidle.

/** The file [path] with [text]. A process that started its JVM again in place (standby.c nativeExec) finds the last one's. */
static int cpu_file(const char *path, const char *text) {
  char b[PATH_MAX];
  if (!join(b, proc_root, proc_root_len, path)) return 0;
  unlink(b);
  int fd = open(b, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC, 0444);
  if (fd < 0) return 0;
  size_t n = strlen(text);
  int ok = write(fd, text, n) == (ssize_t)n;
  return close(fd) == 0 && ok;
}
static int cpu_subfolder(const char *path) {
  char b[PATH_MAX];
  return join(b, proc_root, proc_root_len, path) && (mkdir(b, 0755) == 0 || errno == EEXIST);
}
/** Processors [from] to [to] as the kernel lists them: "0-7", "0" for one, an empty line for none. */
static void cpu_list(char *out, size_t size, long from, long to) {
  if (to > from) snprintf(out, size, "%ld-%ld\n", from, to);
  else if (to == from) snprintf(out, size, "%ld\n", from);
  else snprintf(out, size, "\n");
}
static int cpu_files(void) {
  long on = proc_cpus > 0 ? proc_cpus : 1, n = sysconf(_SC_NPROCESSORS_CONF);
  if (n < on) n = on;
  char all[48], online[48], offline[48], last[24], own[24], path[128];
  cpu_list(all, sizeof all, 0, n - 1);
  cpu_list(online, sizeof online, 0, on - 1);
  cpu_list(offline, sizeof offline, on, n - 1);
  snprintf(last, sizeof last, "%ld\n", n - 1);
  int ok = cpu_subfolder("/sys") && cpu_subfolder("/sys/devices") && cpu_subfolder("/sys/devices/system") && cpu_subfolder(CPU_DIR) &&
           cpu_file(CPU_DIR "/possible", all) && cpu_file(CPU_DIR "/present", all) && cpu_file(CPU_DIR "/online", online) &&
           cpu_file(CPU_DIR "/offline", offline) && cpu_file(CPU_DIR "/kernel_max", last);
  for (long i = 0; ok && i < n; i++) {
    size_t dir = (size_t)snprintf(path, sizeof path, CPU_DIR "/cpu%ld", i);
    ok = cpu_subfolder(path);
    snprintf(path + dir, sizeof path - dir, "/topology");
    ok = ok && cpu_subfolder(path);
    snprintf(own, sizeof own, "%ld\n", i);
    const char *const files[][2] = {{"physical_package_id", "0\n"}, {"core_id", own}, {"core_siblings_list", all},
                                    {"package_cpus_list", all}, {"thread_siblings_list", own}, {"core_cpus_list", own}};
    for (size_t k = 0; ok && k < sizeof files / sizeof files[0]; k++) {
      snprintf(path + dir, sizeof path - dir, "/topology/%s", files[k][0]);
      ok = cpu_file(path, files[k][1]);
    }
  }
  if (!ok) fprintf(stderr, "[apksim] could not write the processors' files (" CPU_DIR ") in %s\n", proc_root);
  return ok;
}
/** Whether they are there: made once, below proc_folder's. */
static int cpu_folder(void) {
  static int tried, made;
  pthread_mutex_lock(&proc_lock);
  if (!tried) tried = 1, made = cpu_files();
  int ok = made;
  pthread_mutex_unlock(&proc_lock);
  return ok;
}

// The folder of a thread is made in the one behind /proc when it is listed or looked into, and goes when the thread has.
static pthread_mutex_t list_lock = PTHREAD_MUTEX_INITIALIZER;
static const char *const THREAD_FILES[] = {"stat", "status", "comm"};

static void thread_path(char *b, size_t size, long long tid, const char *file) {
  snprintf(b, size, "%s/proc/%d/task/%lld%s%s", proc_root, (int)getpid(), tid, file ? "/" : "", file ? file : "");
}
static void drop_thread(long long tid) {
  char b[PATH_MAX + 64];
  for (size_t i = 0; i < sizeof THREAD_FILES / sizeof THREAD_FILES[0]; i++) thread_path(b, sizeof b, tid, THREAD_FILES[i]), unlink(b);
  thread_path(b, sizeof b, tid, NULL);
  rmdir(b);
}
/** The folder of thread [tid] with its files, or no such folder once the thread has ended. */
static void show_thread(long long tid) {
  struct proc_threadinfo t;
  char b[PATH_MAX + 64];
  pthread_mutex_lock(&list_lock);
  if (!thread_info_of(tid, &t)) drop_thread(tid);
  else {
    thread_path(b, sizeof b, tid, THREAD_FILES[2]);
    if (access(b, F_OK)) {
      thread_path(b, sizeof b, tid, NULL);
      mkdir(b, 0755);
      for (size_t i = 0; i < sizeof THREAD_FILES / sizeof THREAD_FILES[0]; i++) {
        thread_path(b, sizeof b, tid, THREAD_FILES[i]);
        close(open(b, O_CREAT | O_WRONLY | O_CLOEXEC, 0444));
      }
    }
  }
  pthread_mutex_unlock(&list_lock);
}
/** A folder for each thread there is now, none for the others; [deep]: with its files, for what walks into them. */
static void list_threads(int deep) {
  thread_act_array_t threads;
  mach_msg_type_number_t n = 0;
  if (task_threads(mach_task_self(), &threads, &n) != KERN_SUCCESS) return;
  char b[PATH_MAX + 64];
  long long *ids = malloc((n + 1) * sizeof *ids);
  size_t live = 0;
  for (mach_msg_type_number_t i = 0; i < n; i++) {
    thread_identifier_info_data_t id;
    mach_msg_type_number_t count = THREAD_IDENTIFIER_INFO_COUNT;
    if (ids && thread_info(threads[i], THREAD_IDENTIFIER_INFO, (thread_info_t)&id, &count) == KERN_SUCCESS && id.thread_id) {
      ids[live++] = app_tid(id.thread_id);
    }
    mach_port_deallocate(mach_task_self(), threads[i]);
  }
  vm_deallocate(mach_task_self(), (vm_address_t)threads, n * sizeof *threads);
  if (!ids) return;
  pthread_mutex_lock(&list_lock);
  snprintf(b, sizeof b, "%s/proc/%d/task", proc_root, (int)getpid());
  DIR *d = opendir(b);
  for (struct dirent *e; d && (e = readdir(d));) {
    const char *rest;
    long long tid = folder_number(e->d_name, &rest);
    size_t i = 0;
    while (i < live && ids[i] != tid) i++;
    if (i < live) ids[i] = -ids[i];  // it has its folder
    else if (tid >= 0) drop_thread(tid);
  }
  if (d) closedir(d);
  for (size_t i = 0; i < live; i++) if (ids[i] > 0) thread_path(b, sizeof b, ids[i], NULL), mkdir(b, 0755);
  pthread_mutex_unlock(&list_lock);
  for (size_t i = 0; deep && i < live; i++) show_thread(llabs(ids[i]));
  free(ids);
}

// Open files. A descriptor's number as a path, /proc/self/fd/N, is what an app hands a library that takes a file name,
// and leads to what it has open: read back, looked at and opened again (a new open file, from its start), whoever opened
// it. The folder's listing, by which leak monitors count and close files, names only the app's: this is one process with
// the JVM's jars, apksim's logs, sockets and the lock on the data slot in it. Those are the files in the folders the app
// was told of (its data, the files Robolectric makes for it, java.io.tmpdir) and in external storage. Pipes, sockets and
// the like cannot be told from apksim's, so the listing leaves them out; by their number they are there. A file that is
// none of the app's is not named (EACCES), as its path is the host's.

enum { OWN_TREES = 2, OWN_FILES = 14, OWN_MAX = OWN_TREES + 1 + OWN_FILES };
typedef struct { char shown[OWN_MAX][PATH_MAX], real[OWN_MAX][PATH_MAX]; } Folders;

// The app's data folder, the folder of the test or instance, java.io.tmpdir, then its APKs, "" for none. Read without a
// lock, as a signal handler may have interrupted who holds it (maps_open): of two copies the one readers have is
// [own_turn] / 2 % 2, and an odd [own_turn] says that the other is being written.
// A second publication can reuse the copy a reader is still taking. Its bytes must be atomic too.
_Static_assert(ATOMIC_CHAR_LOCK_FREE == 2 && ATOMIC_LLONG_LOCK_FREE == 2, "signal handlers read the folder names");
static _Atomic char own[2][OWN_MAX][PATH_MAX];
static _Atomic unsigned long long own_turn;

/** Names the folders, under proc_lock. */
static void own_set(char *const now[OWN_MAX]) {
  unsigned long long t = atomic_load_explicit(&own_turn, memory_order_relaxed);
  atomic_store_explicit(&own_turn, t + 1, memory_order_relaxed);
  atomic_thread_fence(memory_order_release);
  for (int i = 0; i < OWN_MAX; i++) {
    const char *name = now[i] ? now[i] : "";
    _Atomic char *out = own[(t / 2 + 1) % 2][i];
    size_t n = strnlen(name, PATH_MAX - 1);
    for (size_t j = 0; j < n; j++) atomic_store_explicit(&out[j], name[j], memory_order_relaxed);
    atomic_store_explicit(&out[n], 0, memory_order_relaxed);
  }
  atomic_store_explicit(&own_turn, t + 2, memory_order_release);
}

/** The host path of the file or folder [path], links followed, in [out] (PATH_MAX), "" when it is not there: realpath in one system call. */
static void full_path(const char *path, char *out) {
  struct attrlist want = {.bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_FULLPATH};
  struct { uint32_t size; attrreference_t at; char text[PATH_MAX]; } got;
  out[0] = 0;
  if (path[0] && !getattrlist(path, &want, &got, sizeof got, 0)) strlcpy(out, (char *)&got.at + got.at.attr_dataoffset, PATH_MAX);
}

/** The app's folders as it knows them and as they are now, in [w]: its data folder is a link, which a launch points at its slot. No lock, no malloc. */
static void own_now(Folders *w) {
  unsigned long long t;
  do {
    t = atomic_load_explicit(&own_turn, memory_order_acquire) & ~1ULL;
    for (int i = 0; i < OWN_MAX; i++) {
      const _Atomic char *in = own[t / 2 % 2][i];
      for (int j = 0; j < PATH_MAX; j++) {
        w->shown[i][j] = atomic_load_explicit(&in[j], memory_order_relaxed);
        if (!w->shown[i][j]) break;
      }
    }
    // Seeing even one reused byte pairs this with own_set's release fence, so the check sees the reuse too.
    atomic_thread_fence(memory_order_acquire);
  } while (atomic_load_explicit(&own_turn, memory_order_relaxed) - t > 2);  // named twice meanwhile: this copy was written to
  for (int i = 0; i < OWN_MAX; i++) full_path(w->shown[i], w->real[i]);
}
static Folders *own_folders(void) {
  Folders *w = malloc(sizeof *w);
  if (w) own_now(w);
  return w;
}

enum { NOT_OPEN, A_FILE, DELETED, A_PIPE, A_SOCKET, A_QUEUE, OTHER };
/** What descriptor [fd] is, with the host path of a file in [path] (PATH_MAX). */
static int fd_kind(long long fd, char *path) {
  struct stat s;
  path[0] = 0;
  if (fd < 0 || fd > INT_MAX || fstat((int)fd, &s)) return NOT_OPEN;
  if (S_ISSOCK(s.st_mode)) return A_SOCKET;
  if (fcntl((int)fd, F_GETPATH, path) == 0) return s.st_nlink ? A_FILE : DELETED;
  path[0] = 0;
  if (!S_ISFIFO(s.st_mode)) return S_ISREG(s.st_mode) ? DELETED : OTHER;
  struct kqueue_fdinfo q;
  return proc_pidfdinfo(getpid(), (int)fd, PROC_PIDFDKQUEUEINFO, &q, sizeof q) > 0 ? A_QUEUE : A_PIPE;
}
/** The host path [path] as the app knows it, in [out] (PATH_MAX): 1 for one of its files, 2 for one it can know but not call its own, 0 for neither. */
static int fd_shown(const Folders *w, const char *path, char *out) {
  snprintf(out, PATH_MAX, "%s", path);
  if (active && swap_prefix(out, host_real, host_real_len, DEVICE_ROOT)) return 1;
  if (proc_root_real_len && under(path, proc_root_real) && under(path + proc_root_real_len, BIN_DIR)) return swap_prefix(out, proc_root_real, proc_root_real_len, "") ? 2 : 0;
  for (int i = 0; i < OWN_MAX; i++) {
    size_t n = strlen(w->real[i]);
    if (!n || !under(path, w->real[i])) continue;
    const char *rest = path + n;
    if (i > OWN_TREES) return swap_prefix(out, w->real[i], n, w->shown[i]) ? 2 : 0;
    if (i == 0 && !strcmp(rest, "/.lock")) return 0;  // the slot's (Storage.dataDir): closing it would let another instance in
    // The scratch folder has apksim's own folders and files beside the temporary files an app makes there.
    if (i == OWN_TREES && (!*rest || strchr(rest + 1, '/') || !strncmp(rest, "/apksim-", 8))) continue;
    return swap_prefix(out, w->real[i], n, w->shown[i]);
  }
  return under(path, "/dev") ? 2 : 0;
}

/** The descriptor whose path in /proc is [p], -1 when it is none. [rest] (PATH_MAX): what follows its number. */
static long long proc_fd(const char *p, char *rest) {
  if (!proc_on || !p || strncmp(p, "/proc", 5)) return -1;
  char f[PATH_MAX];
  long long tid;
  if (!fold_proc(p, f, &tid)) return -1;
  const char *r = proc_own(f);
  if (!r || strncmp(r, "fd/", 3)) return -1;
  long long n = folder_number(r + 3, &r);
  if (n >= 0) snprintf(rest, PATH_MAX, "%s", r);
  return n;
}
/** What reading the link of descriptor [fd] says, in [out] (PATH_MAX); 0, or -1 with errno. */
static int fd_link(long long fd, char *out) {
  char path[PATH_MAX];
  int kind = fd_kind(fd, path);
  switch (kind) {
    case NOT_OPEN: return errno = ENOENT, -1;
    case A_FILE: case DELETED: {
      Folders *w = own_folders();
      int known = w && fd_shown(w, path, out);
      free(w);
      if (!known) return errno = EACCES, -1;
      if (kind == DELETED) snprintf(out + strlen(out), PATH_MAX - strlen(out), " (deleted)");
      return 0;
    }
    case A_PIPE: {  // both ends have the pipe's number
      struct pipe_fdinfo i;
      uint64_t id = proc_pidfdinfo(getpid(), (int)fd, PROC_PIDFDPIPEINFO, &i, sizeof i) > 0 ? i.pipeinfo.pipe_handle ^ i.pipeinfo.pipe_peerhandle : 0;
      return snprintf(out, PATH_MAX, "pipe:[%u]", (uint32_t)(id ^ id >> 32)), 0;
    }
    case A_SOCKET: {
      struct socket_fdinfo i;
      uint64_t id = proc_pidfdinfo(getpid(), (int)fd, PROC_PIDFDSOCKETINFO, &i, sizeof i) > 0 ? i.psi.soi_so : 0;
      return snprintf(out, PATH_MAX, "socket:[%u]", (uint32_t)(id ^ id >> 32)), 0;
    }
    default: return snprintf(out, PATH_MAX, "anon_inode:[%s]", kind == A_QUEUE ? "eventpoll" : "apksim"), 0;
  }
}
/** Whether descriptor [fd] may be written to by its path: one of the app's files, or one that was opened for it. */
static int fd_writable(long long fd) {
  int flags = fcntl((int)fd, F_GETFL);
  if (flags >= 0 && (flags & O_ACCMODE) != O_RDONLY) return 1;
  char path[PATH_MAX], shown[PATH_MAX];
  if (fd_kind(fd, path) != A_FILE) return 0;
  Folders *w = own_folders();
  int mine = w && fd_shown(w, path, shown) == 1;
  free(w);
  return mine;
}
/**
 * Whether [p] is a descriptor's path, which opening it opens again; the answer in [out], -1 with errno. A file that has
 * been deleted, and a pipe, are the same open file as before (macOS has no way to another), with its offset.
 */
static int fd_open(const char *p, int flags, int *out) {
  char path[PATH_MAX], rest[PATH_MAX];
  long long fd = proc_fd(p, rest);
  if (fd < 0 || rest[0]) return 0;
  int kind = fd_kind(fd, path);
  *out = -1;
  if (kind == NOT_OPEN) errno = ENOENT;
  else if ((flags & (O_CREAT | O_EXCL)) == (O_CREAT | O_EXCL)) errno = EEXIST;
  else if (flags & O_NOFOLLOW) errno = ELOOP;
  else if (kind == A_SOCKET || kind == A_QUEUE) errno = ENXIO;
  else if (((flags & O_ACCMODE) != O_RDONLY || (flags & O_TRUNC)) && !fd_writable(fd)) errno = EACCES;
  else {
    if (kind != A_FILE) snprintf(path, sizeof path, "/dev/fd/%lld", fd);
    *out = open(path, flags & ~O_CREAT);
  }
  return 1;
}
/** Whether [p] is a descriptor's path, and what stat ([link]: lstat) says of it, in [s]; the answer in [out]. */
static int fd_stat(const char *p, int link, struct stat *s, int *out) {
  char rest[PATH_MAX];
  long long fd = proc_fd(p, rest);
  if (fd < 0 || (rest[0] && (link || strcmp(rest, "/")))) return 0;
  if ((*out = fd > INT_MAX ? -1 : fstat((int)fd, s))) errno = ENOENT;
  else if (link) {
    int flags = fcntl((int)fd, F_GETFL) & O_ACCMODE;
    s->st_mode = S_IFLNK | S_IXUSR | (flags == O_WRONLY ? 0 : S_IRUSR) | (flags == O_RDONLY ? 0 : S_IWUSR);
    s->st_size = 64, s->st_nlink = 1, s->st_blocks = 0, s->st_rdev = 0;
  }
  return 1;
}
/** Whether [p] is a descriptor's path, and what readlink says of it, in [o] ([n] bytes); the answer in [out]. */
static int fd_readlink(const char *p, char *o, size_t n, ssize_t *out) {
  char rest[PATH_MAX], t[PATH_MAX];
  long long fd = proc_fd(p, rest);
  if (fd < 0 || rest[0]) return 0;
  if ((*out = fd_link(fd, t)) == 0) {
    size_t k = strlen(t);
    *out = (ssize_t)(k < n ? k : n);
    memcpy(o, t, (size_t)*out);
  }
  return 1;
}
/** Where a call on the path of descriptor [fd], followed by [rest], goes, in [buf]: its file if it is one of the app's, else the descriptor. */
static const char *map_fd(long long fd, const char *rest, const char *p, char *buf) {
  char path[PATH_MAX], shown[PATH_MAX];
  int kind = fd_kind(fd, path);
  if (kind == A_FILE) {
    Folders *w = own_folders();
    int mine = w && fd_shown(w, path, shown);
    free(w);
    if (mine) return join(buf, path, strlen(path), rest) ? buf : p;
  }
  if (kind == NOT_OPEN || rest[0]) snprintf(buf, PATH_MAX, "%s/none", proc_root);  // nothing is there
  else snprintf(buf, PATH_MAX, "/dev/fd/%lld", fd);
  return buf;
}

static char **fd_links;  // under list_lock: the links in the folder behind /proc/self/fd by number, NULL for none
static int fd_links_n;
/** A link for each file of the app's that is open now. Only what changed since the last look is written. */
static void list_fds(void) {
  int size = proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, NULL, 0);
  if (size <= 0) return;
  size += 64 * (int)sizeof(struct proc_fdinfo);  // those opened meanwhile
  struct proc_fdinfo *fds = malloc((size_t)size);
  Folders *w = own_folders();
  pthread_mutex_lock(&list_lock);
  int n = fds && w ? proc_pidinfo(getpid(), PROC_PIDLISTFDS, 0, fds, size) / (int)sizeof *fds : 0, most = fd_links_n;
  for (int i = 0; i < n; i++) if (fds[i].proc_fd >= most) most = fds[i].proc_fd + 1;
  char **now = n > 0 ? calloc((size_t)most, sizeof *now) : NULL;
  if (now) {
    char path[PATH_MAX], shown[PATH_MAX], b[PATH_MAX + 64];
    for (int i = 0; i < n; i++) {
      int kind = fds[i].proc_fdtype == PROX_FDTYPE_VNODE ? fd_kind(fds[i].proc_fd, path) : OTHER;
      if ((kind != A_FILE && kind != DELETED) || fd_shown(w, path, shown) != 1) continue;
      if (kind == DELETED) snprintf(shown + strlen(shown), sizeof shown - strlen(shown), " (deleted)");
      now[fds[i].proc_fd] = strdup(shown);
    }
    for (int i = 0; i < most; i++) {
      char *was = i < fd_links_n ? fd_links[i] : NULL;
      if (was == now[i] || (was && now[i] && !strcmp(was, now[i]))) continue;
      snprintf(b, sizeof b, "%s/proc/%d/fd/%d", proc_root, (int)getpid(), i);
      if (was) unlink(b);
      if (now[i]) symlink(now[i], b);
    }
    for (int i = 0; i < fd_links_n; i++) free(fd_links[i]);
    free(fd_links);
    fd_links = now, fd_links_n = most;
  }
  pthread_mutex_unlock(&list_lock);
  free(w);
  free(fds);
}

/** Before a call that lists the folder [p] ([walk]: that goes into folders, or takes a pattern): what changes there as it is now. */
static void proc_look(const char *p, int walk) {
  char f[PATH_MAX];
  long long tid;
  if (!proc_on || !p || strncmp(p, "/proc", 5) || !fold_proc(p, f, &tid) || !under(f, "/proc") || !proc_folder()) return;
  const char *r = proc_own(f);
  if (walk || (r && (!strcmp(r, "fd") || !strcmp(r, "fd/")))) list_fds();
  if (walk || (r && (!strcmp(r, "task") || !strcmp(r, "task/")))) list_threads(walk);
}

/** [p], a proc_path, in the folder that stands for it. */
static const char *map_proc(const char *p, char *buf) {
  char f[PATH_MAX];
  long long folder;
  if (!fold_proc(p, f, &folder)) return p;
  const char *own_file = proc_own(f), *rest;
  if (own_file && !strncmp(own_file, "fd/", 3)) {
    long long fd = folder_number(own_file + 3, &rest);
    if (fd >= 0) return map_fd(fd, rest, p, buf);
  } else if (own_file && !strncmp(own_file, "task/", 5) && proc_folder()) {
    long long tid = folder_number(own_file + 5, &rest);
    if (tid > 0) show_thread(tid);
  }
  if (!kernels(f)) {  // climbed out
    memcpy(buf, f, strlen(f) + 1);
    return buf;
  }
  return proc_folder() && (!under(f, CPU_DIR) || cpu_folder()) && join(buf, proc_root, proc_root_len, f) ? buf : p;
}

/** The path of [p], a relative one, from the folder [fd] (AT_FDCWD: the working folder) in [out] when that is in one of the folders served here, as the app names it. */
static int served_relative(int fd, const char *p, char *out) {
  if (!p || !*p || p[0] == '/' || !(proc_root_real_len || fonts_on || path_state(&ca) > 0)) return 0;
  char d[PATH_MAX];
  if (fd == AT_FDCWD ? !getcwd(d, sizeof d) : fcntl(fd, F_GETPATH, d) != 0) return 0;
  if (!swap_prefix(d, proc_root_real, proc_root_real_len, "") && !(fonts_on && swap_prefix(d, fonts_real, fonts_real_len, FONTS)) &&
      !(path_state(&ca) > 0 && swap_prefix(d, ca.real, ca.real_len, CACERTS))) return 0;
  size_t n = strlen(d);
  if (n + 2 > sizeof d) return 0;
  d[n] = '/', d[n + 1] = 0;
  return join(out, d, n + 1, p);
}
/**
 * Whether [p], from the folder [fd] when it is relative, is one of the kernel's files or folders or in BIN_DIR (proc_path), a system font, a certificate authority or the time zones,
 * where a call that would change something is refused: 1 with errno set.
 */
static int proc_refuses_at(int fd, const char *p) {
  char f[PATH_MAX], from[PATH_MAX];
  if (served_relative(fd, p, f)) {
    if (!fold(f, from)) return 0;
    p = from;
  }
  if (font_path(p) || ca_path(p) || tz_path(p)) return errno = EROFS, 1;
  if (!proc_path(p) || !fold(p, f) || !kernels(f)) return 0;
  errno = under(f, BIN_DIR) ? EROFS : EACCES;
  return 1;
}
static int proc_refuses(const char *p) { return proc_refuses_at(AT_FDCWD, p); }
/** [p], or in [buf] its path from the root when it is a relative name, from the folder [fd], of a descriptor (N in /proc/self/fd): opened as that is. */
static const char *descriptor_name(int fd, const char *p, char *buf) {
  char f[PATH_MAX], rest[PATH_MAX];
  size_t n = p ? strlen(p) : 0;
  if (!n || p[n - 1] < '0' || p[n - 1] > '9' || !served_relative(fd, p, f) || !fold(f, buf)) return p;
  return proc_fd(buf, rest) >= 0 && !rest[0] ? buf : p;
}
/** Relative opens from a proc dirfd or cwd. Keep ordinary names off the getcwd/F_GETPATH path. */
static const char *proc_relative(int fd, const char *p, char *buf) {
  if (!p || p[0] == '/' || !proc_root_real_len) return p;
  size_t n = strlen(p);
  if (n < 4 || strcmp(p + n - 4, "maps")) return descriptor_name(fd, p, buf);
  char f[PATH_MAX];
  return served_relative(fd, p, f) && fold(f, buf) && under(buf, "/proc") ? buf : p;
}
/** Whether opening [p] with [flags] would write to or make a file there. A served file opened to be read is no longer here. */
static int proc_refuses_open(int fd, const char *p, int flags) {
  return ((flags & O_ACCMODE) != O_RDONLY || (flags & (O_CREAT | O_TRUNC))) && proc_refuses_at(fd, p);
}
/** Exclusive creation checks existence before write permission, through both descriptors and stdio. */
static int maps_exclusive(int file, int flags) {
  if ((file != P_MAPS && file != P_SMAPS) || (flags & (O_CREAT | O_EXCL)) != (O_CREAT | O_EXCL)) return 0;
  errno = EEXIST;
  return 1;
}
static int proc_refuses_mode(const char *p, const char *mode) {
  if (!mode || !strpbrk(mode, "wa+")) return 0;
  if ((*mode == 'w' || *mode == 'a') && strchr(mode, 'x')) {
    long long tid;
    if (maps_exclusive(proc_file(p, &tid), O_CREAT | O_EXCL)) return 1;
  }
  return proc_refuses(p);
}
/** Whether access(W_OK) is refused: everything there but the path of a descriptor that may be written to. */
static int proc_unwritable(int at, const char *p) {
  char rest[PATH_MAX];
  long long fd = proc_fd(p, rest);
  return fd >= 0 && !rest[0] && fd_writable(fd) ? 0 : proc_refuses_at(at, p);
}

// /proc/self/maps and smaps (issue 1095). Each open walks the process's regions in address order and writes them
// to an unlinked file. Other threads can change mappings during the walk. Check the kernel's path and offset answers
// against the region, leaving the file unnamed when the offset is lost (maps_place). The loader names its libraries
// from its own list (ElfMap), including data and patched code it put in anonymous memory.
//
// A crash reporter can use open or openat with an absolute path in its signal handler, even on a thread interrupted
// inside malloc or with a lock held. So this path must avoid malloc, locks (proc_lock too) and what uses them: stdio,
// realpath, mkstemp (its random numbers have a lock). What an open needs is in memory it maps for itself.
__attribute__((visibility("default"))) ElfMaps apksim_elf_maps;

typedef struct {
  uint64_t start, end;
  vm_prot_t prot, max_prot;
  int shared;
  uint64_t offset, ino;
  uint32_t dev;  // stat's number, written in the two parts Linux's makedev puts together to the same
  uint64_t rss, shared_clean, shared_dirty, private_clean, private_dirty, pss, anon, swap, locked;  // smaps: kB
  char path[PATH_MAX];  // "": no name
} MapLine;

/** A region as the kernel has it. */
typedef struct {
  uint64_t start, end, offset;
  vm_prot_t prot, max_prot;
  vm32_object_id_t backing;  // VM object when the kernel cannot supply a file offset
  int shared, file, placed;  // placed: [offset] is the file's
  uint64_t resident, dirty, swapped, copied;  // smaps: pages
  unsigned refs, wired;
} Region;

typedef struct {
  int fd, err;
  size_t used, column;  // column: how much of the line is written
  char buf[16384];
  int smaps, has_line;
  uint64_t page_kb;
  Folders own;
  char temp[PATH_MAX];
  const ElfMap *elfs;
  struct { uint64_t start, next; vm32_object_id_t object; } told;  // maps_place: the region whose page told the last offset, and what follows those it told it for
  MapLine line, next;  // the line not written yet, which the next region may continue; the one being made
  struct proc_regionwithpathinfo info;
} Maps;

static void maps_flush(Maps *c) {
  for (size_t at = 0; at < c->used && !c->err;) {
    ssize_t n = write(c->fd, c->buf + at, c->used - at);
    if (n > 0) at += (size_t)n;
    else if (n == 0 || errno != EINTR) c->err = n ? errno : EIO;
  }
  c->used = 0;
}
static void maps_put(Maps *c, const char *s, size_t n) {
  c->column += n;
  while (n) {
    if (c->used == sizeof c->buf) maps_flush(c);
    size_t k = sizeof c->buf - c->used < n ? sizeof c->buf - c->used : n;
    memcpy(c->buf + c->used, s, k);
    c->used += k, s += k, n -= k;
  }
}

static void maps_text(Maps *c, const char *s) { maps_put(c, s, strlen(s)); }
/** [n] in [base], at least [width] wide, with [fill] before it. */
static void maps_number(Maps *c, uint64_t n, unsigned base, size_t width, char fill) {
  char t[32];
  char *s = digits(t + sizeof t - 1, n, base);
  while ((size_t)(t + sizeof t - 1 - s) < width) *--s = fill;
  maps_text(c, s);
}

/** The host path [path] as the app knows it, in [out] (PATH_MAX); one it has no other name for stays as it is. */
static void maps_path(const Maps *c, const char *path, char *out) {
  strlcpy(out, path, PATH_MAX);
  unmap(out);
  if (strcmp(out, path)) return;
  for (int i = 0; i < OWN_MAX; i++) if (swap_prefix(out, c->own.real[i], strlen(c->own.real[i]), c->own.shown[i])) return;
}

/** Writes the line that waits, if any. */
static void maps_write(Maps *c) {
  const MapLine *e = &c->line;
  if (!c->has_line) return;
  c->has_line = 0;
  c->column = 0;
  maps_number(c, e->start, 16, 8, '0');
  maps_text(c, "-");
  maps_number(c, e->end, 16, 8, '0');
  const char perms[] = {' ', e->prot & VM_PROT_READ ? 'r' : '-', e->prot & VM_PROT_WRITE ? 'w' : '-', e->prot & VM_PROT_EXECUTE ? 'x' : '-', e->shared ? 's' : 'p', ' '};
  maps_put(c, perms, sizeof perms);
  maps_number(c, e->offset, 16, 8, '0');
  maps_text(c, " ");
  maps_number(c, e->dev >> 8 & 0xfff, 16, 2, '0');
  maps_text(c, ":");
  maps_number(c, (e->dev >> 12 & 0xfff00) | (e->dev & 0xff), 16, 2, '0');
  maps_text(c, " ");
  maps_number(c, e->ino, 10, 1, ' ');
  if (e->path[0]) {
    do maps_text(c, " "); while (c->column < 73);
    for (const char *p = e->path; *p; p++) *p == '\n' ? maps_text(c, "\\012") : maps_put(c, p, 1);
  }
  maps_text(c, "\n");
  if (!c->smaps) return;
  const struct { const char *name; uint64_t kb; } rows[] = {
      {"Size:           ", (e->end - e->start) >> 10}, {"KernelPageSize: ", c->page_kb}, {"MMUPageSize:    ", c->page_kb}, {"Rss:            ", e->rss},
      {"Pss:            ", e->pss}, {"Shared_Clean:   ", e->shared_clean}, {"Shared_Dirty:   ", e->shared_dirty}, {"Private_Clean:  ", e->private_clean},
      {"Private_Dirty:  ", e->private_dirty}, {"Referenced:     ", e->rss}, {"Anonymous:      ", e->anon}, {"AnonHugePages:  ", 0},
      {"Swap:           ", e->swap}, {"SwapPss:        ", e->swap}, {"Locked:         ", e->locked}};
  for (size_t i = 0; i < sizeof rows / sizeof rows[0]; i++) {
    maps_text(c, rows[i].name);
    maps_number(c, rows[i].kb, 10, 8, ' ');
    maps_text(c, " kB\n");
  }
  maps_text(c, "VmFlags:");
  if (e->prot & VM_PROT_READ) maps_text(c, " rd");
  if (e->prot & VM_PROT_WRITE) maps_text(c, " wr");
  if (e->prot & VM_PROT_EXECUTE) maps_text(c, " ex");
  if (e->shared) maps_text(c, " sh");
  if (e->max_prot & VM_PROT_READ) maps_text(c, " mr");
  if (e->max_prot & VM_PROT_WRITE) maps_text(c, " mw");
  if (e->max_prot & VM_PROT_EXECUTE) maps_text(c, " me");
  if (e->shared) maps_text(c, " ms");
  maps_text(c, "\n");
}

/** Takes c->next. One mapping of a file, which the kernel keeps in pieces (code the loader changed is one), is one line, as on Linux. */
static void maps_add(Maps *c) {
  MapLine *a = &c->line, *b = &c->next;
  if (c->has_line && a->path[0] && a->end == b->start && a->prot == b->prot && a->max_prot == b->max_prot && a->shared == b->shared && a->dev == b->dev &&
      a->ino == b->ino && b->offset == a->offset + (a->end - a->start) && !strcmp(a->path, b->path)) {
    a->end = b->end;
    a->rss += b->rss, a->pss += b->pss, a->anon += b->anon, a->swap += b->swap, a->locked += b->locked;
    a->shared_clean += b->shared_clean, a->shared_dirty += b->shared_dirty, a->private_clean += b->private_clean, a->private_dirty += b->private_dirty;
    return;
  }
  maps_write(c);
  *a = *b;
  c->has_line = 1;
}

/** The memory of c->next, the part of [r] it is: for all of a region what the kernel counted, for a piece its own pages. */
static void maps_count(Maps *c, const Region *r) {
  MapLine *e = &c->next;
  uint64_t page = c->page_kb << 10;
  uint64_t rss = r->resident * page, dirty = r->dirty * page, swap = r->swapped * page, copied = r->copied * page;
  if (e->start != r->start || e->end != r->end) {
    rss = dirty = swap = copied = 0;
    // One Mac page may span several 4 KB ELF segments. Count only the bytes of it on this line.
    for (uint64_t at = e->start & ~(page - 1); at < e->end;) {
      int bits[256];
      mach_vm_size_t count = (e->end - at + page - 1) / page;
      if (count > 256) count = 256;
      if (mach_vm_page_range_query(mach_task_self(), at, count * page, (mach_vm_address_t)bits, &count) != KERN_SUCCESS || !count) break;
      for (mach_vm_size_t i = 0; i < count; i++, at += page) {
        uint64_t bytes = (at + page < e->end ? at + page : e->end) - (at < e->start ? e->start : at);
        if (bits[i] & VM_PAGE_QUERY_PAGE_PRESENT) {
          rss += bytes;
          if (bits[i] & VM_PAGE_QUERY_PAGE_DIRTY) dirty += bytes;
          if (bits[i] & VM_PAGE_QUERY_PAGE_COPIED) copied += bytes;
        }
        if (bits[i] & VM_PAGE_QUERY_PAGE_PAGED_OUT) swap += bytes;
      }
    }
  }
  uint64_t size = e->end - e->start;
  e->rss = (rss < size ? rss : size) >> 10;
  e->swap = (swap < size ? swap : size) >> 10;
  e->locked = r->wired ? e->rss : 0;
  e->anon = !r->file || copied >= rss ? e->rss : copied >> 10;
  dirty = (dirty >> 10) < e->rss ? dirty >> 10 : e->rss;
  int shared = r->shared || (r->file && r->refs > 1 && !copied);
  if (shared) {
    e->shared_clean = e->rss - dirty;
    e->shared_dirty = dirty;
  } else {
    e->private_clean = e->rss - dirty;
    e->private_dirty = dirty;
  }
  e->pss = shared && r->refs > 1 ? e->rss / r->refs : e->rss;
}

/** c->next for [from, to) of [r], with no name yet. */
static MapLine *maps_line(Maps *c, const Region *r, uint64_t from, uint64_t to) {
  MapLine *e = &c->next;
  memset(e, 0, offsetof(MapLine, path) + 1);
  e->start = from, e->end = to, e->prot = r->prot, e->max_prot = r->max_prot, e->shared = r->shared;
  if (c->smaps) maps_count(c, r);
  return e;
}

/** The part [from, to) of [r] that belongs to no library of the loader's. */
static void maps_plain(Maps *c, const Region *r, uint64_t from, uint64_t to) {
  MapLine *e = maps_line(c, r, from, to);
  if (r->file && r->placed) {
    const struct vinfo_stat *s = &c->info.prp_vip.vip_vi.vi_stat;
    e->offset = r->offset + (from - r->start), e->dev = s->vst_dev, e->ino = s->vst_ino;
    c->info.prp_vip.vip_path[sizeof c->info.prp_vip.vip_path - 1] = 0;
    if (c->info.prp_vip.vip_path[0]) {
      maps_path(c, c->info.prp_vip.vip_path, e->path);
      if (!s->vst_nlink) strlcat(e->path, " (deleted)", sizeof e->path);
    }
  }
  maps_add(c);
}

/** Split at ELF page boundaries, even inside a host page. Permissions still come from the whole Mach region. */
static int maps_segment(const Maps *c, const ElfMap *m, uint64_t at, uint64_t *to, uint64_t *offset) {
  int found = 0;
  for (int i = 0; i < m->phnum; i++) {
    const ElfPhdr *p = &m->phdr[i];
    if (p->type != 1 /* PT_LOAD */ || !p->filesz) continue;
    uint64_t page = c->page_kb << 10;
    if (p->align < page) page = 4096;
    uint64_t addr = m->base + p->vaddr, start = addr & ~(page - 1);
    uint64_t end = (addr + p->filesz + page - 1) & ~(page - 1);
    if (addr - start > p->offset) start = addr - p->offset;
    if (at < start) {
      if (start < *to) *to = start;
    } else if (at < end) {
      if (end < *to) *to = end;
      *offset = p->offset + at - addr;
      found = 1;
    }
  }
  return found;
}

// A protection change can split or join regions. Compare positions inside the object,
// stopping at each original boundary even if the kernel no longer splits there.
static int maps_original(const ElfMap *m, const Region *r, uint64_t from, uint64_t *to) {
  if (!r->backing) return 0;
  for (const ElfBacking *s = m->backings; s; s = s->next) {
    if (from < s->start) {
      if (s->start < *to) *to = s->start;
    } else if (from < s->end) {
      if (s->end < *to) *to = s->end;
      return s->file == r->file && s->object == r->backing &&
             s->offset + (from - s->start) == r->offset + (from - r->start);
    }
  }
  return 0;
}

static void maps_region(Maps *c, const Region *r, uint64_t from, uint64_t end) {
  while (from < end) {
    const ElfMap *m = NULL;  // the first library that ends after [from]
    for (const ElfMap *i = c->elfs; i; i = i->next) if (i->end > from && (!m || i->base < m->base)) m = i;
    if (!m || m->base >= end) {
      maps_plain(c, r, from, end);
      return;
    }
    if (from < m->base) {
      maps_plain(c, r, from, m->base);
      from = m->base;
    }
    uint64_t to = end < m->end ? end : m->end, offset;
    const struct vinfo_stat *s = &c->info.prp_vip.vip_vi.vi_stat;
    // MAP_FIXED can replace a page with another of the same file or a fresh anonymous page.
    int same = !r->file || ((r->placed || r->backing) && s->vst_ino == m->ino && s->vst_dev == (uint32_t)m->dev);
    if (same && maps_segment(c, m, from, &to, &offset) &&
        (r->placed ? r->offset + (from - r->start) == offset : maps_original(m, r, from, &to))) {
      MapLine *e = maps_line(c, r, from, to);
      e->offset = offset, e->dev = (uint32_t)m->dev, e->ino = m->ino;
      maps_path(c, m->path, e->path);
      maps_add(c);
    } else {
      maps_plain(c, r, from, to);  // zeroed data, or what the loader put after the library
    }
    from = to;
  }
}

/** What the kernel says of the region at or after [*at], in the shared cache too ([depth] > 0 then); its error. */
static kern_return_t maps_ask(mach_vm_address_t *at, mach_vm_size_t *size, natural_t *depth, vm_region_submap_short_info_data_64_t *i) {
  for (mach_vm_address_t from = *at;; ++*depth) {
    mach_msg_type_number_t n = VM_REGION_SUBMAP_SHORT_INFO_COUNT_64;
    *at = from;
    kern_return_t k = mach_vm_region_recurse(mach_task_self(), at, size, depth, (vm_region_recurse_info_t)i, &n);
    if (k != KERN_SUCCESS || !i->is_submap) return k;
  }
}

/**
 * How far the file's offsets are from the kernel's for the region [start, end), which has [offset]: 1 with it in [shift], or 0 when no page tells.
 * A page nobody wrote to is the file's own, in memory or not, and one answer of the kernel's has that (EXTERNAL), its
 * offset in the file and the number of the file's object. The answer that named c->info's file has that number too, so a
 * page of another file, which another thread mapped there just for this question, is not taken for one of this.
 */
static int maps_shift(const Maps *c, uint64_t start, uint64_t end, uint64_t offset, uint64_t *shift) {
  uint64_t page = c->page_kb << 10;
  for (uint64_t at = start; at < end;) {
    int bits[256];
    mach_vm_size_t n = (end - at) / page;
    if (n > 256) n = 256;
    if (mach_vm_page_range_query(mach_task_self(), at, n * page, (mach_vm_address_t)bits, &n) != KERN_SUCCESS || !n) return 0;
    for (mach_vm_size_t i = 0; i < n; i++, at += page) {
      if (!(bits[i] & VM_PAGE_QUERY_PAGE_EXTERNAL)) continue;
      vm_page_info_basic_data_t p;
      mach_msg_type_number_t count = VM_PAGE_INFO_BASIC_COUNT;
      if (mach_vm_page_info(mach_task_self(), at, VM_PAGE_INFO_BASIC, (vm_page_info_t)&p, &count) != KERN_SUCCESS || !(p.disposition & VM_PAGE_QUERY_PAGE_EXTERNAL) ||
          (uint32_t)p.object_id != c->info.prp_prinfo.pri_obj_id) continue;
      if (p.offset < at - start || p.offset - (at - start) < offset) return 0;
      *shift = p.offset - (at - start) - offset;
      return 1;
    }
  }
  return 0;
}

/** Whether there is a region at [start] with the object [object]; its end and offset. */
static int maps_same(uint64_t start, vm32_object_id_t object, uint64_t *end, uint64_t *offset) {
  mach_vm_address_t at = start;
  mach_vm_size_t size;
  natural_t depth = 0;
  vm_region_submap_short_info_data_64_t i;
  if (maps_ask(&at, &size, &depth, &i) != KERN_SUCCESS || depth || at != start || i.object_id != object) return 0;
  *end = start + size, *offset = i.offset;
  return 1;
}

/**
 * The offset in its file of [r], a private mapping of c->info's file that has the object [object]. The first write to one
 * puts an object for the changed pages before the file, and the region's offset is then one in that object, from 0. Any
 * page not written to has the file's. Where all are, a neighbour that mprotect split off the same mapping since may have
 * one: the same object is as far from the file for both. Else nothing the kernel answers has the offset, and r->placed
 * stays 0: a wrong one would be believed. 0 when the region changed meanwhile.
 */
static int maps_place(Maps *c, Region *r, vm32_object_id_t object) {
  uint64_t shift = 0, from = r->start, to = r->end, end, offset;
  int known = maps_shift(c, from, to, r->offset, &shift);
  if (!known && c->told.next == r->start && c->told.object == object && maps_same(c->told.start, object, &end, &offset)) {
    from = c->told.start, to = end;
    known = maps_shift(c, from, to, offset, &shift);
  }
  for (uint64_t at = r->end, k = 0; !known && k < 64 && maps_same(at, object, &end, &offset); at = end, k++) {
    from = at, to = end;
    known = maps_shift(c, from, to, offset, &shift);
  }
  // A neighbour can be replaced with a different part of the very same file. Its page still names
  // the right file, but its offset no longer tells us anything about this object.
  if (known && from != r->start) {
    uint64_t before = offset;
    if (!maps_same(from, object, &end, &offset) || end != to || offset != before) return 0;
  }
  if (!maps_same(r->start, object, &end, &offset) || end != r->end || offset != r->offset) return 0;
  if (!known) return 1;
  r->offset += shift, r->placed = 1;
  c->told.start = from, c->told.next = r->end, c->told.object = object;
  return 1;
}

/** The region at or after [at] in [r]: 1, 0 when there is none, or -1 with errno. */
static int maps_next(Maps *c, uint64_t at, Region *r) {
  for (int again = 0;; again++) {
    mach_vm_address_t start = at;
    mach_vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_short_info_data_64_t i;
    kern_return_t k = maps_ask(&start, &size, &depth, &i);
    if (k == KERN_INVALID_ADDRESS) return 0;
    if (k != KERN_SUCCESS || !size || start + size <= at) return errno = EIO, -1;
    memset(r, 0, sizeof *r);
    r->start = start, r->end = start + size;
    r->prot = i.protection, r->max_prot = i.max_protection, r->offset = i.offset, r->refs = i.ref_count, r->wired = i.user_wired_count;
    r->shared = i.inheritance == VM_INHERIT_SHARE || i.share_mode == SM_SHARED || i.share_mode == SM_TRUESHARED || i.share_mode == SM_SHARED_ALIASED;
    r->file = i.external_pager && !depth;  // deeper is the shared cache, whose files are not there to be named
    if (c->smaps) {  // the pages. This answer alone does not do: in it a file's region whose every page was written to has no file
      vm_region_submap_info_data_64_t full;
      mach_vm_address_t same = start;
      mach_msg_type_number_t n = VM_REGION_SUBMAP_INFO_COUNT_64;
      if (mach_vm_region_recurse(mach_task_self(), &same, &size, &depth, (vm_region_recurse_info_t)&full, &n) == KERN_SUCCESS && same == start && start + size == r->end && !full.is_submap) {
        r->resident = full.pages_resident, r->dirty = full.pages_dirtied, r->swapped = full.pages_swapped_out, r->copied = full.pages_shared_now_private;
      } else if (again < 16) {
        continue;
      }
    }
    if (!r->file) {
      if (!depth) r->backing = i.object_id;
      return 1;
    }
    // Its file, from a question of its own, whose answer says which region it is about: another thread may have changed what is there.
    const struct proc_regioninfo *f = &c->info.prp_prinfo;
    if (proc_pidinfo(getpid(), PROC_PIDREGIONPATHINFO, start, &c->info, sizeof c->info) == sizeof c->info && f->pri_address == start &&
        f->pri_size == r->end - start && f->pri_offset == r->offset && f->pri_protection == (uint32_t)r->prot && f->pri_inheritance == (uint32_t)i.inheritance) {
      // A write to a replacement private mapping can turn any file offset into the same zero.
      // Only an unshadowed object can be compared directly with the file object in the path answer.
      if (!i.shadow_depth) {
        if (!f->pri_shadow_depth && f->pri_obj_id == i.object_id) return r->placed = 1;
      } else if (maps_place(c, r, i.object_id)) {
        if (!r->placed) r->backing = i.object_id;
        return 1;
      }
    }
    if (again >= 16) return 1;  // still file-backed, but with no verified offset
  }
}

/** A new file for the text, its path in c->temp; -1 with errno. No other process or thread, or handler that interrupts this one, has the name. */
static int maps_temp(Maps *c) {
  static _Atomic unsigned made;
  char name[64], t[32];
  for (int again = 0; again < 1000; again++) {
    strlcpy(name, "/open.", sizeof name);
    strlcat(name, digits(t + sizeof t - 1, (uint64_t)getpid(), 10), sizeof name);
    strlcat(name, ".", sizeof name);
    strlcat(name, digits(t + sizeof t - 1, atomic_fetch_add(&made, 1), 10), sizeof name);
    if (!join(c->temp, proc_root, proc_root_len, name)) return errno = ENAMETOOLONG, -1;
    int fd = open(c->temp, O_RDWR | O_CREAT | O_EXCL | O_CLOEXEC, 0600);
    if (fd >= 0) return fd;
    if (errno == ENOENT && !again) mkdir(proc_root, 0700);  // nothing looked at /proc yet
    else if (errno != EEXIST && errno != EINTR) return -1;
  }
  return -1;
}

/** A descriptor on the text of maps, or smaps, as it is now; -1 with errno. */
static int maps_open(int smaps, int flags) {
  Maps *c = mmap(NULL, sizeof *c, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);  // zeroed
  if (c == MAP_FAILED) return -1;
  int fd = -1, r = 0, saved;
  if ((c->fd = maps_temp(c)) < 0) {
    saved = errno;
  } else {
    fd = open(c->temp, O_RDONLY | (flags & (O_CLOEXEC | O_NONBLOCK)));
    saved = errno;
    unlink(c->temp);
    own_now(&c->own);
    c->smaps = smaps;
    c->page_kb = vm_page_size >> 10;
    c->elfs = atomic_load_explicit(&apksim_elf_maps, memory_order_acquire);
    // The kernel may coalesce our scratch mapping with its neighbours. Keep both sides and count
    // their pages separately for smaps. This open gives back just its own pages before the first read.
    uint64_t at = 0, scratch = (uintptr_t)c, after = scratch + ((sizeof *c + vm_page_size - 1) & ~(vm_page_size - 1));
    Region region;
    while (fd >= 0 && !c->err && (r = maps_next(c, at, &region)) > 0) {
      uint64_t from = region.start > at ? region.start : at;
      if (from < scratch) maps_region(c, &region, from, region.end < scratch ? region.end : scratch);
      if (region.end > after) maps_region(c, &region, from > after ? from : after, region.end);
      at = region.end;
    }
    if (r < 0) saved = errno;
    maps_write(c);
    maps_flush(c);
    if (c->err) saved = c->err, r = -1;
    close(c->fd);
    if (r < 0 && fd >= 0) close(fd), fd = -1;
  }
  munmap(c, sizeof *c);
  if (fd < 0) errno = saved;
  return fd;
}

/** A descriptor on the text of [p] if it is a served file opened to be read; -1 for the call to go on, -2 for it to fail with errno. */
static int proc_open(const char *p, int flags, const void *caller) {
  long long tid;
  int file = proc_file(p, &tid);
  int maps = file == P_MAPS || file == P_SMAPS;
  if (maps_exclusive(file, flags)) return -2;
  if (!file || (flags & O_ACCMODE) != O_RDONLY || (flags & (O_DIRECTORY | O_TRUNC))) return -1;
  if (maps) {  // before anything that takes a lock
    int text = maps_open(file == P_SMAPS, flags);
    return text < 0 ? -2 : text;  // not the empty file that stands for it: a process without memory
  }
  if (!proc_folder()) return -1;
  int java = from_java(caller);
  pthread_mutex_lock(&proc_lock);
  size_t n = proc_text(file, tid, java, proc_buf);
  int fd = n || !tid ? text_fd(proc_buf, n, flags) : -1;  // a thread that has ended: the call finds no file
  pthread_mutex_unlock(&proc_lock);
  return fd;
}
/** Whether fopen of [p] is answered here, a served file opened to be read or a descriptor's path; the answer in [out]. */
static int proc_fopen(const char *p, const char *mode, FILE **out) {
  if (!proc_on || !mode || !p || strncmp(p, "/proc", 5)) return 0;
  int plus = strchr(mode, '+') != NULL, more = (strchr(mode, 'e') ? O_CLOEXEC : 0) | (strchr(mode, 'x') ? O_EXCL : 0);
  int flags = (plus ? O_RDWR : mode[0] == 'r' ? O_RDONLY : O_WRONLY) | (mode[0] == 'w' ? O_TRUNC | O_CREAT : mode[0] == 'a' ? O_APPEND | O_CREAT : 0) | more;
  int fd, descriptor = fd_open(p, flags, &fd);
  if (!descriptor && (fd = mode[0] == 'r' && !plus ? proc_open(p, flags, NULL) : -1) == -1) return 0;
  *out = fd < 0 ? NULL : fdopen(fd, mode);
  if (fd >= 0 && !*out) close(fd);
  return 1;
}
#else
NEXT(int, open, const char *, int, ...)
NEXT(char *, getcwd, char *, size_t)
NEXT(ssize_t, readlink, const char *, char *, size_t)
NEXT(ssize_t, readlinkat, int, const char *, char *, size_t)

/** Swaps the tid component in /proc/{self|<num>}/task/<pid|main>[/...] as an involution; returns 1 when rewritten. */
static int linux_swap_task_path(const char *f, char *out, pid_t pid, long m) {
  if (strncmp(f, "/proc/", 6) != 0) return 0;
  const char *rest = NULL;
  if (!strncmp(f + 6, "self/", 5)) {
    rest = f + 11;
  } else {
    const char *slash = NULL;
    long long dir_num = folder_number(f + 6, &slash);
    if (dir_num <= 0 || !slash || *slash != '/') return 0;
    rest = slash + 1;
  }
  if (strncmp(rest, "task/", 5) != 0) return 0;
  const char *tail = NULL;
  long long tid = folder_number(rest + 5, &tail);
  if ((tid != (long long)pid && tid != m) || !tail) return 0;
  long long swapped = tid == (long long)pid ? m : (long long)pid;
  size_t prefix = (size_t)((rest + 5) - f);
  int r = snprintf(out, PATH_MAX, "%.*s%lld%s", (int)prefix, f, swapped, tail);
  return r > 0 && r < PATH_MAX;
}

static const char *map_proc(const char *p, char *buf) {
  pid_t pid;
  long m;
  if (!linux_swap_active(&pid, &m)) return p;
  char f[PATH_MAX];
  if (!fold(p, f)) return p;
  return linux_swap_task_path(f, buf, pid, m) ? buf : p;
}

static int linux_unmap_proc(char *out) {
  pid_t pid;
  long m;
  char tmp[PATH_MAX];
  if (!linux_swap_active(&pid, &m) || !linux_swap_task_path(out, tmp, pid, m)) return 0;
  memcpy(out, tmp, strlen(tmp) + 1);
  return 1;
}

/**
 * Resolves (fd, p) into a folded virtual /proc path in [virt]; returns 1 when under /proc, 0 otherwise.
 * For relative paths against a dirfd (or AT_FDCWD), queries the kernel path of fd/cwd and unmaps any swapped
 * /proc/<pid>/task/<main_thread> prefix back to virtual tid space before joining [p].
 */
static int linux_resolve_proc_at(int fd, const char *p, char *virt) {
  if (!proc_on || !p || !*p) return 0;
  if (p[0] == '/') {
    if (p[1] != 'p' || !under(p, "/proc")) return 0;
    return fold(p, virt) && under(virt, "/proc");
  }
  int saved = errno;
  char dir[PATH_MAX];
  int ok = 0;
  if (fd == AT_FDCWD) {
    ok = real_getcwd()(dir, sizeof dir) != NULL;
  } else if (fd >= 0) {
    char link[48];
    snprintf(link, sizeof link, "/proc/self/fd/%d", fd);
    ssize_t n = real_readlink()(link, dir, sizeof dir - 1);
    if (n > 0) {
      dir[n] = 0;
      ok = 1;
    }
  }
  errno = saved;
  if (!ok || dir[0] != '/' || dir[1] != 'p' || !under(dir, "/proc")) return 0;
  linux_unmap_proc(dir);
  size_t dlen = strlen(dir), plen = strlen(p);
  if (dlen + 1 + plen + 1 > PATH_MAX) return 0;
  char joined[PATH_MAX];
  memcpy(joined, dir, dlen);
  joined[dlen] = '/';
  memcpy(joined + dlen + 1, p, plen + 1);
  return fold(joined, virt) && under(virt, "/proc");
}

static const char *map_proc_relative(int fd, const char *p, char *buf, char *virt, const char **vp) {
  *vp = NULL;
  if (!linux_resolve_proc_at(fd, p, virt)) return p;
  *vp = virt;
  pid_t pid;
  long m;
  if (linux_swap_active(&pid, &m) && linux_swap_task_path(virt, buf, pid, m)) return buf;
  return p;
}

static const char *map_at_virt(int fd, const char *p, char *buf, char *virt, const char **vp) {
  *vp = NULL;
  if (!p || !*p) return p;
  if (p[0] == '/') {
    if (proc_on && p[1] == 'p' && under(p, "/proc") && fold(p, virt) && under(virt, "/proc")) {
      *vp = virt;
      pid_t pid;
      long m;
      if (linux_swap_active(&pid, &m) && linux_swap_task_path(virt, buf, pid, m)) return buf;
      return p;
    }
    return map(p, buf);
  }
  if (proc_on) return map_proc_relative(fd, p, buf, virt, vp);
  return p;
}

static const char *map_at(int fd, const char *p, char *buf) {
  char virt[PATH_MAX];
  const char *vp = NULL;
  return map_at_virt(fd, p, buf, virt, &vp);
}

/**
 * Classifies a folded virtual Linux /proc path [f] for content rewriting:
 * - tid == 0: process-level /proc/self/{stat,status,comm} or /proc/<pid>/{stat,status,comm} (rewritten for Java only).
 * - tid > 0:  swapped thread-level file (virtual tid is pid or main_thread; rewritten for both Java and native).
 * - reopen_pid_file == 1: /proc/<main_thread>/{stat,status,comm}, backed by /proc/<main_pid>/{stat,status,comm}.
 */
static int proc_file_linux_virt(const char *f, long long *tid, int *reopen_pid_file) {
  *tid = 0;
  *reopen_pid_file = 0;
  if (!proc_on || !f || strncmp(f, "/proc", 5) != 0) return P_NONE;
  pid_t pid = 0;
  long m = 0;
  int swap = linux_swap_active(&pid, &m);
  if (swap && !strncmp(f, "/proc/thread-self/", 18)) {
    long me = syscall(SYS_gettid);
    if (me != m && me != (long)pid) return P_NONE;
    const char *r = f + 18;
    *tid = me == m ? (long long)pid : (long long)m;
    return !strcmp(r, "stat") ? P_STAT : !strcmp(r, "status") ? P_STATUS : P_NONE;
  }
  const char *r = NULL;
  long long dir_num = 0;
  if (!strncmp(f, "/proc/self/", 11)) {
    r = f + 11;
    dir_num = (long long)getpid();
  } else if (!strncmp(f, "/proc/", 6)) {
    const char *slash = NULL;
    long long n = folder_number(f + 6, &slash);
    if (n > 0 && slash && *slash == '/') {
      dir_num = n;
      r = slash + 1;
    }
  }
  if (!r) return P_NONE;
  if (swap && !strncmp(r, "task/", 5)) {
    const char *tail = NULL;
    long long t = folder_number(r + 5, &tail);
    if ((t == (long long)pid || t == m) && tail) {
      *tid = t;
      return !strcmp(tail, "/stat") ? P_STAT : !strcmp(tail, "/status") ? P_STATUS : P_NONE;
    }
    return P_NONE;
  }
  if (dir_num == (long long)getpid()) {
    return !strcmp(r, "stat") ? P_STAT : !strcmp(r, "status") ? P_STATUS : !strcmp(r, "comm") ? P_COMM : P_NONE;
  }
  if (swap && dir_num == m) {
    int kind = !strcmp(r, "stat") ? P_STAT : !strcmp(r, "status") ? P_STATUS : !strcmp(r, "comm") ? P_COMM : P_NONE;
    if (kind != P_NONE) {
      *tid = m;
      *reopen_pid_file = 1;
    }
    return kind;
  }
  return P_NONE;
}

/** What the kernel says in [k] ([n] bytes, ended by a 0) as the app's process or swapped thread has it, into [o] (PROC_MAX); its length. */
static size_t proc_text(int file, long long tid, int java, const char *k, size_t n, char *o) {
  size_t w = 0;
  if (file == P_COMM) return (size_t)snprintf(o, PROC_MAX, "%s\n", app_comm);
  if (file == P_STAT) {
    const char *open = strchr(k, '('), *after = strrchr(k, ')');
    if (!open || !after) return 0;
    if (tid) {
      if (java && tid == (long long)main_pid) {
        const char *at = after;
        for (int field = 2; at && field < 22; field++) at = strchr(at + 1, ' ');
        const char *rest = at ? strchr(at + 1, ' ') : NULL;
        if (!rest) return 0;
        int r = snprintf(o, PROC_MAX, "%lld %.*s%.*s %lld%s", tid, (int)(after - open), open, (int)(at - after), after, proc_start, rest);
        return r < 0 || r >= PROC_MAX ? 0 : (size_t)r;
      }
      int r = snprintf(o, PROC_MAX, "%lld %s", tid, open);
      return r < 0 || r >= PROC_MAX ? 0 : (size_t)r;
    }
    const char *at = after;
    for (int field = 2; at && field < 22; field++) at = strchr(at + 1, ' ');  // at the space before field 22, the start
    const char *rest = at ? strchr(at + 1, ' ') : NULL;
    if (!rest) return 0;
    int r = snprintf(o, PROC_MAX, "%.*s(%s%.*s %lld%s", (int)(open - k), k, app_comm, (int)(at - after), after, proc_start, rest);
    return r < 0 || r >= PROC_MAX ? 0 : (size_t)r;
  }
  for (const char *l = k; l < k + n;) {  // status
    const char *e = strchr(l, '\n');
    size_t len = e ? (size_t)(e - l) + 1 : strlen(l);
    if (!len) break;
    int r;
    if (tid && !strncmp(l, "Pid:", 4)) r = snprintf(o + w, PROC_MAX - w, "Pid:\t%lld\n", tid);
    else if (!tid && !strncmp(l, "Name:", 5)) r = snprintf(o + w, PROC_MAX - w, "Name:\t%s\n", app_comm);
    else if (java && (!strncmp(l, "Uid:", 4) || !strncmp(l, "Gid:", 4)))
      r = snprintf(o + w, PROC_MAX - w, "%.4s\t%d\t%d\t%d\t%d\n", l, app_uid, app_uid, app_uid, app_uid);
    else r = snprintf(o + w, PROC_MAX - w, "%.*s", (int)len, l);
    if (r < 0 || (size_t)r >= PROC_MAX - w) return 0;
    w += (size_t)r;
    l += len;
  }
  return w;
}

/** [fd], the kernel's own answer to opening virtual path [vp], or in its place a memfd on what the app is told. */
static int proc_served_virt(int fd, const char *vp, int flags, const void *caller) {
  if (!proc_on || !vp || fd < 0 || (flags & O_ACCMODE) != O_RDONLY || (flags & (O_DIRECTORY | O_PATH)) != 0) return fd;
  long long tid;
  int reopen = 0;
  int file = proc_file_linux_virt(vp, &tid, &reopen);
  // No lock of ours is taken: a signal's handler may ask while its own thread is in here. A forked child may have been made while
  // another thread was in dladdr, whose lock nobody gives back there: it does not ask (no Java runs in one).
  int child = main_pid && getpid() != main_pid;
  int java = file && !child ? from_java(caller) : 0;
  if (!file || (!tid && !java)) return fd;
  int src = fd;
  if (reopen) {
    char alt[64];
    const char *leaf = file == P_STAT ? "stat" : file == P_STATUS ? "status" : "comm";
    snprintf(alt, sizeof alt, "/proc/%d/%s", (int)main_pid, leaf);
    int pfd = real_open()(alt, O_RDONLY | (flags & O_CLOEXEC), 0);
    if (pfd < 0) return fd;
    if (file == P_COMM) {
      close(fd);
      return pfd;
    }
    src = pfd;
  }
  size_t n = 0;
  char *k = mmap(NULL, 2 * PROC_MAX, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0), *out = k + PROC_MAX;
  if (k == MAP_FAILED) {
    if (src != fd) close(src);
    return fd;
  }
  for (ssize_t r; n < PROC_MAX - 1 && (r = read(src, k + n, PROC_MAX - 1 - n)) > 0;) n += (size_t)r;
  k[n] = 0;
  if (src != fd) close(src);
  size_t len = proc_text(file, tid, java, k, n, out);
  int m = len ? memfd_create("proc", flags & O_CLOEXEC ? MFD_CLOEXEC : 0) : -1;
  int ok = m >= 0 && write(m, out, len) == (ssize_t)len && lseek(m, 0, SEEK_SET) == 0;
  munmap(k, 2 * PROC_MAX);
  if (ok) {
    close(fd);
    return m;
  }
  if (m >= 0) close(m);
  lseek(fd, 0, SEEK_SET);
  return fd;
}

/** Whether fopen of [p] on Linux is answered via proc_served_virt (swapped thread files only, leaving ProcessHandle untouched). */
static int proc_fopen_linux(const char *p, const char *mode, const void *caller, FILE **out) {
  if (!proc_on || !mode || mode[0] != 'r' || strchr(mode, '+') || !p || !*p) return 0;
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  if (!vp) return 0;
  long long tid;
  int reopen = 0;
  int file = proc_file_linux_virt(vp, &tid, &reopen);
  if (!file || !tid) return 0;
  int flags = O_RDONLY | (strchr(mode, 'e') ? O_CLOEXEC : 0);
  int fd = real_open()(mapped, flags, 0);
  if (fd >= 0) fd = proc_served_virt(fd, vp, flags, caller);
  *out = fd < 0 ? NULL : fdopen(fd, mode);
  if (fd >= 0 && !*out) close(fd);
  return 1;
}
#endif

// One path argument, the call's own return type and arguments. W: a call that changes what is there, -1 for the kernel's (proc_refuses).
#ifdef __APPLE__
#define WRAPW1(ret, name, params, args)                                                                            \
  static ret dp_##name params {                                                                                 \
    char b[PATH_MAX];                                                                                           \
    if (proc_refuses(p)) return -1;                                                                             \
    p = map(p, b);                                                                                              \
    return name args;                                                                                           \
  }                                                                                                             \
  INTERPOSE(dp_##name, name)
#define WRAP1(ret, name, params, args)                                                                             \
  static ret dp_##name params {                                                                                 \
    char b[PATH_MAX];                                                                                           \
    p = map(p, b);                                                                                              \
    return name args;                                                                                           \
  }                                                                                                             \
  INTERPOSE(dp_##name, name)
#else
#define WRAP1(ret, name, params, args, ...)                                                                        \
  NEXT(ret, name, __VA_ARGS__)                                                                                  \
  ret name params {                                                                                             \
    char b[PATH_MAX];                                                                                           \
    p = map(p, b);                                                                                              \
    return real_##name() args;                                                                                  \
  }
#define WRAP2(ret, name, params, args, ...)                                                                        \
  NEXT(ret, name, __VA_ARGS__)                                                                                  \
  ret name params {                                                                                             \
    char b1[PATH_MAX], b2[PATH_MAX];                                                                            \
    p = map(p, b1);                                                                                             \
    q = map(q, b2);                                                                                             \
    return real_##name() args;                                                                                  \
  }
#endif

#ifdef __APPLE__
static int dp_open(const char *p, int flags, ...) {
  mode_t mode = 0;
  if (flags & O_CREAT) {
    va_list ap;
    va_start(ap, flags);
    mode = (mode_t)va_arg(ap, int);
    va_end(ap);
  }
  char b[PATH_MAX], d[PATH_MAX];
  int served;
  p = proc_relative(AT_FDCWD, p, d);
  if (proc_path(p)) {
    if (fd_open(p, flags, &served)) return served;
    if ((served = proc_open(p, flags, __builtin_return_address(0))) != -1) return served < 0 ? -1 : served;
    if (proc_refuses_open(AT_FDCWD, p, flags)) return -1;
    proc_look(p, 0);
  } else if (proc_refuses_open(AT_FDCWD, p, flags)) {
    return -1;
  }
  return open(map(p, b), flags, mode);
}
INTERPOSE(dp_open, open)
static int dp_openat(int fd, const char *p, int flags, ...) {
  mode_t mode = 0;
  if (flags & O_CREAT) {
    va_list ap;
    va_start(ap, flags);
    mode = (mode_t)va_arg(ap, int);
    va_end(ap);
  }
  char b[PATH_MAX], d[PATH_MAX];
  int served;
  p = proc_relative(fd, p, d);
  if (proc_path(p)) {
    if (fd_open(p, flags, &served)) return served;
    if ((served = proc_open(p, flags, __builtin_return_address(0))) != -1) return served < 0 ? -1 : served;
    if (proc_refuses_open(fd, p, flags)) return -1;
    proc_look(p, 0);
  } else if (proc_refuses_open(fd, p, flags)) {
    return -1;
  }
  return openat(fd, map(p, b), flags, mode);
}
INTERPOSE(dp_openat, openat)
// realpath of a device path answers a device path; on failure the buffer (the component that failed) too.
static char *realpath_device(char *(*real)(const char *, char *), const char *p, char *out) {
  char b[PATH_MAX], t[PATH_MAX];
  long long fd = proc_fd(p, t);
  if (fd >= 0 && !t[0]) {
    int hidden = fd_link(fd, t);  // closed, or a file whose path is not the app's to know: errno says which
    if (hidden || fd_kind(fd, b) != A_FILE) {
      if (!hidden) errno = ENOENT;
      if (out) snprintf(out, PATH_MAX, "%s", p);
      return NULL;
    }
  }
  int device = answers_device(p);
  char *r = real(map(p, b), out);
  if (r && device && !out) {
    char *big = realloc(r, PATH_MAX);  // allocated to fit the host path: room for the device one
    if (!big) return r;
    r = big;
  }
  if (device) unmap(r ? r : out);
  long long tid = 0;
  if (r && device && proc_path(p) && fold_proc(p, b, &tid) && tid) {  // a thread's own folder is its real path
    char me[32], its[32];
    size_t n = (size_t)snprintf(me, sizeof me, "/proc/%d", (int)getpid());
    snprintf(its, sizeof its, "/proc/%lld", tid);
    swap_prefix(r, me, n, its);
  }
  return r;
}
static char *dp_realpath(const char *p, char *out) { return realpath_device(realpath, p, out); }
INTERPOSE(dp_realpath, realpath)
// The headers name realpath and fopen's UNIX03 variants; code built otherwise (bionic_lookup's dlsym) gets the plain ones.
extern char *realpath_plain(const char *, char *) __asm("_realpath");
static char *dp_realpath_plain(const char *p, char *out) { return realpath_device(realpath_plain, p, out); }
INTERPOSE(dp_realpath_plain, realpath_plain)
extern FILE *fopen_unix03(const char *, const char *) __asm("_fopen$DARWIN_EXTSN");
static FILE *dp_fopen_unix03(const char *p, const char *m) {
  char b[PATH_MAX], d[PATH_MAX];
  FILE *served;
  p = proc_relative(AT_FDCWD, p, d);
  if (proc_fopen(p, m, &served)) return served;
  return proc_refuses_mode(p, m) ? NULL : fopen_unix03(map(p, b), m);
}
INTERPOSE(dp_fopen_unix03, fopen_unix03)
static char *dp_getcwd(char *buf, size_t size) {
  char t[PATH_MAX];
  if (!active || !getcwd(t, sizeof t)) return getcwd(buf, size);
  unmap(t);
  size_t n = strlen(t) + 1;
  if (buf && !size) return errno = EINVAL, (char *)NULL;
  if (size && size < n) return errno = ERANGE, (char *)NULL;
  if (!buf && !(buf = malloc(size ? size : n))) return errno = ENOMEM, (char *)NULL;
  memcpy(buf, t, n);
  return buf;
}
INTERPOSE(dp_getcwd, getcwd)
static int dp_stat(const char *p, struct stat *s) { char b[PATH_MAX]; int r; return proc_path(p) && fd_stat(p, 0, s, &r) ? r : stat(map(p, b), s); }
INTERPOSE(dp_stat, stat)
static int dp_lstat(const char *p, struct stat *s) { char b[PATH_MAX]; int r; return proc_path(p) && fd_stat(p, 1, s, &r) ? r : lstat(map(p, b), s); }
INTERPOSE(dp_lstat, lstat)
static int dp_access(const char *p, int m) {
  char b[PATH_MAX], d[PATH_MAX];
  p = descriptor_name(AT_FDCWD, p, d);
  int r = access(map(p, b), m);
  return !r && (m & W_OK) && proc_unwritable(AT_FDCWD, p) ? -1 : r;
}
INTERPOSE(dp_access, access)
WRAPW1(int, mkdir, (const char *p, mode_t m), (p, m))
WRAPW1(int, rmdir, (const char *p), (p))
WRAPW1(int, unlink, (const char *p), (p))
static DIR *dp_opendir(const char *p) { char b[PATH_MAX]; proc_look(p, 0); return opendir(map(p, b)); }
INTERPOSE(dp_opendir, opendir)
WRAPW1(int, chmod, (const char *p, mode_t m), (p, m))
WRAPW1(int, chown, (const char *p, uid_t u, gid_t g), (p, u, g))
WRAPW1(int, lchown, (const char *p, uid_t u, gid_t g), (p, u, g))
WRAPW1(int, utimes, (const char *p, const struct timeval t[2]), (p, t))
WRAPW1(int, lutimes, (const char *p, const struct timeval t[2]), (p, t))
WRAP1(int, statfs, (const char *p, struct statfs *s), (p, s))
WRAPW1(int, truncate, (const char *p, off_t n), (p, n))
static ssize_t dp_readlink(const char *p, char *o, size_t n) { char b[PATH_MAX]; ssize_t r; return proc_path(p) && fd_readlink(p, o, n, &r) ? r : exe_readlink(AT_FDCWD, p, map(p, b), o, n); }
INTERPOSE(dp_readlink, readlink)
WRAP1(long, pathconf, (const char *p, int n), (p, n))
WRAP1(int, chdir, (const char *p), (p))
WRAPW1(int, mknod, (const char *p, mode_t m, dev_t d), (p, m, d))
WRAPW1(int, mkfifo, (const char *p, mode_t m), (p, m))
static FILE *dp_fopen(const char *p, const char *m) {
  char b[PATH_MAX], d[PATH_MAX];
  FILE *served;
  p = proc_relative(AT_FDCWD, p, d);
  if (proc_fopen(p, m, &served)) return served;
  return proc_refuses_mode(p, m) ? NULL : fopen(map(p, b), m);
}
INTERPOSE(dp_fopen, fopen)
static FILE *dp_freopen(const char *p, const char *m, FILE *f) {
  char b[PATH_MAX], d[PATH_MAX];
  p = proc_relative(AT_FDCWD, p, d);
  if (proc_refuses_mode(p, m)) {
    int saved = errno;
    fclose(f);  // freopen closes the original stream even when the new open fails.
    errno = saved;
    return NULL;
  }
  if (m && *m == 'r' && !strchr(m, '+')) {
    long long tid;
    int file = proc_file(p, &tid);
    if (file == P_MAPS || file == P_SMAPS) {
      // Let libc reset the stream, including buffered input and orientation. On Darwin /dev/fd/N
      // duplicates the read descriptor, so the unlinked snapshot needs no second name.
      int fd = maps_open(file == P_SMAPS, O_CLOEXEC);
      if (fd < 0) {
        int saved = errno;
        fclose(f);
        errno = saved;
        return NULL;
      }
      snprintf(b, sizeof b, "/dev/fd/%d", fd);
      FILE *out = freopen(b, m, f);
      int saved = errno;
      close(fd);
      if (out && strchr(m, 'e')) fcntl(fileno(out), F_SETFD, FD_CLOEXEC);
      errno = saved;
      return out;
    }
  }
  return freopen(map(p, b), m, f);
}
INTERPOSE(dp_freopen, freopen)
WRAP1(int, getattrlist, (const char *p, void *a, void *b2, size_t n, unsigned int o), (p, a, b2, n, o))
WRAPW1(int, setattrlist, (const char *p, void *a, void *b2, size_t n, unsigned int o), (p, a, b2, n, o))
WRAP1(ssize_t, getxattr, (const char *p, const char *k, void *v, size_t n, u_int32_t pos, int o), (p, k, v, n, pos, o))
WRAPW1(int, setxattr, (const char *p, const char *k, const void *v, size_t n, u_int32_t pos, int o), (p, k, v, n, pos, o))
WRAPW1(int, removexattr, (const char *p, const char *k, int o), (p, k, o))
WRAP1(ssize_t, listxattr, (const char *p, char *k, size_t n, int o), (p, k, n, o))
static int dp_fstatat(int fd, const char *p, struct stat *s, int f) {
  char b[PATH_MAX];
  int r;
  return proc_path(p) && fd_stat(p, f & AT_SYMLINK_NOFOLLOW, s, &r) ? r : fstatat(fd, map(p, b), s, f);
}
INTERPOSE(dp_fstatat, fstatat)
static int dp_faccessat(int fd, const char *p, int m, int f) { char b[PATH_MAX], d[PATH_MAX]; p = descriptor_name(fd, p, d); int r = faccessat(fd, map(p, b), m, f); return !r && (m & W_OK) && proc_unwritable(fd, p) ? -1 : r; }
INTERPOSE(dp_faccessat, faccessat)
static int dp_mkdirat(int fd, const char *p, mode_t m) { char b[PATH_MAX]; if (proc_refuses_at(fd, p)) return -1; return mkdirat(fd, map(p, b), m); }
INTERPOSE(dp_mkdirat, mkdirat)
static int dp_unlinkat(int fd, const char *p, int f) { char b[PATH_MAX]; if (proc_refuses_at(fd, p)) return -1; return unlinkat(fd, map(p, b), f); }
INTERPOSE(dp_unlinkat, unlinkat)
static int dp_fchmodat(int fd, const char *p, mode_t m, int f) { char b[PATH_MAX]; if (proc_refuses_at(fd, p)) return -1; return fchmodat(fd, map(p, b), m, f); }
INTERPOSE(dp_fchmodat, fchmodat)
static int dp_fchownat(int fd, const char *p, uid_t u, gid_t g, int f) { char b[PATH_MAX]; if (proc_refuses_at(fd, p)) return -1; return fchownat(fd, map(p, b), u, g, f); }
INTERPOSE(dp_fchownat, fchownat)
static int dp_utimensat(int fd, const char *p, const struct timespec t[2], int f) { char b[PATH_MAX]; if (proc_refuses_at(fd, p)) return -1; return utimensat(fd, map(p, b), t, f); }
INTERPOSE(dp_utimensat, utimensat)
static ssize_t dp_readlinkat(int fd, const char *p, char *o, size_t n) { char b[PATH_MAX]; ssize_t r; return proc_path(p) && fd_readlink(p, o, n, &r) ? r : exe_readlink(fd, p, map(p, b), o, n); }
INTERPOSE(dp_readlinkat, readlinkat)
static int dp_rename(const char *p, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  return proc_refuses(p) || proc_refuses(q) ? -1 : rename(map(p, b1), map(q, b2));
}
INTERPOSE(dp_rename, rename)
static int dp_link(const char *p, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  return proc_refuses(p) || proc_refuses(q) ? -1 : link(map(p, b1), map(q, b2));
}
INTERPOSE(dp_link, link)
/** [p], a new link's target, as it is written: on the host, so that the link leads there, but a program's as given (the folder that stands for BIN_DIR is this process's only, and readlink would show it). */
static const char *map_target(const char *p, char *buf) { return p && under(p, BIN_DIR) ? p : map(p, buf); }
static int dp_symlink(const char *p, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  return proc_refuses(q) ? -1 : symlink(map_target(p, b1), map(q, b2));
}
INTERPOSE(dp_symlink, symlink)
static int dp_renameat(int f1, const char *p, int f2, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses_at(f1, p) || proc_refuses_at(f2, q)) return -1;
  return renameat(f1, map(p, b1), f2, map(q, b2));
}
INTERPOSE(dp_renameat, renameat)
WRAPW1(int, remove, (const char *p), (p))
static int dp_copyfile(const char *p, const char *q, copyfile_state_t st, copyfile_flags_t f) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses(q)) return -1;
  return copyfile(map(p, b1), map(q, b2), st, f);
}
INTERPOSE(dp_copyfile, copyfile)
// Darwin's tmpfile blocks signals around file creation with sigprocmask, which on macOS changes every thread's
// mask. Two overlapping calls (e.g. CursorWindow allocations) can leave even SIGBUS blocked on JVM threads and
// hang the VM at a safepoint. Make the same anonymous stream without touching signal masks.
static FILE *dp_tmpfile(void) {
  const char *dir = getenv("APKSIM_TMPFILE_DIR");
  if (!dir || !*dir) dir = getenv("TMPDIR");
  if (!dir || !*dir) dir = "/tmp";
  char path[PATH_MAX];
  if (!join(path, dir, strlen(dir), "/apksim-tmp.XXXXXX")) {
    errno = ENAMETOOLONG;
    return NULL;
  }
  int fd = mkostemp(path, O_CLOEXEC);
  if (fd < 0) return NULL;
  if (unlink(path) == 0) {
    FILE *file = fdopen(fd, "w+");
    if (file) return file;
  }
  int saved = errno;
  close(fd);
  errno = saved;
  return NULL;
}
INTERPOSE(dp_tmpfile, tmpfile)
static int dp_mkstemp(char *t) {
  char b[PATH_MAX];
  if (proc_refuses(t)) return -1;
  if (map(t, b) == t) return mkstemp(t);
  int fd = mkstemp(b);
  if (fd >= 0) filled(t, b, 6);
  return fd;
}
INTERPOSE(dp_mkstemp, mkstemp)
static int dp_mkstemps(char *t, int sfx) {
  char b[PATH_MAX];
  if (proc_refuses(t)) return -1;
  if (map(t, b) == t) return mkstemps(t, sfx);
  int fd = mkstemps(b, sfx);
  if (fd >= 0) filled(t, b, 6 + (size_t)sfx);
  return fd;
}
INTERPOSE(dp_mkstemps, mkstemps)
static int dp_mkostemp(char *t, int fl) {
  char b[PATH_MAX];
  if (proc_refuses(t)) return -1;
  if (map(t, b) == t) return mkostemp(t, fl);
  int fd = mkostemp(b, fl);
  if (fd >= 0) filled(t, b, 6);
  return fd;
}
INTERPOSE(dp_mkostemp, mkostemp)
static int dp_mkostemps(char *t, int sfx, int fl) {
  char b[PATH_MAX];
  if (proc_refuses(t)) return -1;
  if (map(t, b) == t) return mkostemps(t, sfx, fl);
  int fd = mkostemps(b, sfx, fl);
  if (fd >= 0) filled(t, b, 6 + (size_t)sfx);
  return fd;
}
INTERPOSE(dp_mkostemps, mkostemps)
static char *dp_mkdtemp(char *t) {
  char b[PATH_MAX];
  if (proc_refuses(t)) return NULL;
  if (map(t, b) == t) return mkdtemp(t);
  if (!mkdtemp(b)) return NULL;
  filled(t, b, 6);
  return t;
}
INTERPOSE(dp_mkdtemp, mkdtemp)
// Calls libc makes inside itself (creat's open, scandir's opendir, glob's and fts's walks) never reach the
// replacements above, so these take the path on the way in.
WRAPW1(int, creat, (const char *p, mode_t m), (p, m))
static int dp_scandir(const char *p, struct dirent ***l, int (*sel)(const struct dirent *),
                      int (*cmp)(const struct dirent **, const struct dirent **)) {
  char b[PATH_MAX];
  proc_look(p, 0);
  return scandir(map(p, b), l, sel, cmp);
}
INTERPOSE(dp_scandir, scandir)
static int dp_glob(const char *p, int f, int (*err)(const char *, int), glob_t *g) {
  char b[PATH_MAX];
  proc_look(p, 1);
  const char *m = map(p, b);
  int r = glob(m, f, err, g);
  if (m != p) unmap_glob(g);
  return r;
}
INTERPOSE(dp_glob, glob)
static int dp_nftw(const char *p, int (*fn)(const char *, const struct stat *, int, struct FTW *), int fds, int f) {
  char b[PATH_MAX];
  proc_look(p, 1);
  const char *m = map(p, b);
  if (m == p) return nftw(p, fn, fds, f);
  int (*was)(const char *, const struct stat *, int, struct FTW *) = nftw_fn;
  nftw_fn = fn;
  int r = nftw(m, nftw_tramp, fds, f);
  nftw_fn = was;
  return r;
}
INTERPOSE(dp_nftw, nftw)
static int dp_ftw(const char *p, int (*fn)(const char *, const struct stat *, int), int fds) {
  char b[PATH_MAX];
  proc_look(p, 1);
  const char *m = map(p, b);
  if (m == p) return ftw(p, fn, fds);
  int (*was)(const char *, const struct stat *, int) = ftw_fn;
  ftw_fn = fn;
  int r = ftw(m, ftw_tramp, fds);
  ftw_fn = was;
  return r;
}
INTERPOSE(dp_ftw, ftw)
static FTS *dp_fts_open(char *const *argv, int o, int (*cmp)(const FTSENT **, const FTSENT **)) {
  char *store[FTS_MAX], bufs[FTS_MAX][PATH_MAX];
  for (size_t i = 0; argv && argv[i]; i++) proc_look(argv[i], 1);
  return fts_open(fts_paths(argv, store, bufs, FTS_MAX), o, cmp);
}
INTERPOSE(dp_fts_open, fts_open)
static int dp_linkat(int f1, const char *p, int f2, const char *q, int fl) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses_at(f1, p) || proc_refuses_at(f2, q)) return -1;
  return linkat(f1, map(p, b1), f2, map(q, b2), fl);
}
INTERPOSE(dp_linkat, linkat)
static int dp_symlinkat(const char *p, int fd, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses_at(fd, q)) return -1;
  return symlinkat(map_target(p, b1), fd, map(q, b2));
}
INTERPOSE(dp_symlinkat, symlinkat)
static int dp_renamex_np(const char *p, const char *q, unsigned int fl) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses(p) || proc_refuses(q)) return -1;
  return renamex_np(map(p, b1), map(q, b2), fl);
}
INTERPOSE(dp_renamex_np, renamex_np)
static int dp_renameatx_np(int f1, const char *p, int f2, const char *q, unsigned int fl) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses_at(f1, p) || proc_refuses_at(f2, q)) return -1;
  return renameatx_np(f1, map(p, b1), f2, map(q, b2), fl);
}
INTERPOSE(dp_renameatx_np, renameatx_np)
static int dp_clonefile(const char *p, const char *q, uint32_t f) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (proc_refuses(q)) return -1;
  if (proc_path(p)) return errno = ENOTSUP, -1;  // an empty or a read-only file: the caller then copies what it reads
  return clonefile(map(p, b1), map(q, b2), f);
}
INTERPOSE(dp_clonefile, clonefile)
#else
// Linux (glibc). The 64-bit and fortified variants are separate symbols, and glibc before 2.33 has stat as __xstat.
int open(const char *p, int flags, ...) {
  mode_t mode = 0;
  if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE) {
    va_list ap;
    va_start(ap, flags);
    mode = (mode_t)va_arg(ap, int);
    va_end(ap);
  }
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  return proc_served_virt(real_open()(mapped, flags, mode), vp, flags, __builtin_return_address(0));
}
NEXT(int, open64, const char *, int, ...)
int open64(const char *p, int flags, ...) {
  mode_t mode = 0;
  if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE) {
    va_list ap;
    va_start(ap, flags);
    mode = (mode_t)va_arg(ap, int);
    va_end(ap);
  }
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  return proc_served_virt(real_open64()(mapped, flags, mode), vp, flags, __builtin_return_address(0));
}
NEXT(int, openat, int, const char *, int, ...)
int openat(int fd, const char *p, int flags, ...) {
  mode_t mode = 0;
  if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE) {
    va_list ap;
    va_start(ap, flags);
    mode = (mode_t)va_arg(ap, int);
    va_end(ap);
  }
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(fd, p, b, virt, &vp);
  return proc_served_virt(real_openat()(fd, mapped, flags, mode), vp, flags, __builtin_return_address(0));
}
NEXT(int, openat64, int, const char *, int, ...)
int openat64(int fd, const char *p, int flags, ...) {
  mode_t mode = 0;
  if ((flags & O_CREAT) || (flags & O_TMPFILE) == O_TMPFILE) {
    va_list ap;
    va_start(ap, flags);
    mode = (mode_t)va_arg(ap, int);
    va_end(ap);
  }
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(fd, p, b, virt, &vp);
  return proc_served_virt(real_openat64()(fd, mapped, flags, mode), vp, flags, __builtin_return_address(0));
}
NEXT(int, __open_2, const char *, int)
int __open_2(const char *p, int f) {
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  return proc_served_virt(real___open_2()(mapped, f), vp, f, __builtin_return_address(0));
}
NEXT(int, __open64_2, const char *, int)
int __open64_2(const char *p, int f) {
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  return proc_served_virt(real___open64_2()(mapped, f), vp, f, __builtin_return_address(0));
}
NEXT(int, __openat_2, int, const char *, int)
int __openat_2(int fd, const char *p, int f) {
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(fd, p, b, virt, &vp);
  return proc_served_virt(real___openat_2()(fd, mapped, f), vp, f, __builtin_return_address(0));
}
NEXT(int, __openat64_2, int, const char *, int)
int __openat64_2(int fd, const char *p, int f) {
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(fd, p, b, virt, &vp);
  return proc_served_virt(real___openat64_2()(fd, mapped, f), vp, f, __builtin_return_address(0));
}
NEXT(char *, realpath, const char *, char *)
char *realpath(const char *p, char *out) {
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  int device = answers_device(p) || (vp && proc_path(vp)) || mapped != p;
  char *r = real_realpath()(mapped, out);
  if (r && device && !out) {
    char *big = realloc(r, PATH_MAX);  // allocated to fit the host path: room for the device one
    if (!big) return r;
    r = big;
  }
  if (device) unmap(r ? r : out);
  return r;
}
NEXT(char *, canonicalize_file_name, const char *)
char *canonicalize_file_name(const char *p) {
  char b[PATH_MAX], virt[PATH_MAX];
  const char *vp = NULL;
  const char *mapped = map_at_virt(AT_FDCWD, p, b, virt, &vp);
  int device = answers_device(p) || (vp && proc_path(vp)) || mapped != p;
  char *r = real_canonicalize_file_name()(mapped);
  if (r && device) {
    char *big = realloc(r, PATH_MAX);  // room to put the device prefix back
    if (big) unmap(r = big);
  }
  return r;
}
char *getcwd(char *buf, size_t size) {
  char t[PATH_MAX];
  if ((!active && !proc_on) || !real_getcwd()(t, sizeof t)) return real_getcwd()(buf, size);
  unmap(t);
  size_t n = strlen(t) + 1;
  if (buf && !size) return errno = EINVAL, (char *)NULL;
  if (size && size < n) return errno = ERANGE, (char *)NULL;
  if (!buf && !(buf = malloc(size ? size : n))) return errno = ENOMEM, (char *)NULL;
  memcpy(buf, t, n);
  return buf;
}
char *__getcwd_chk(char *buf, size_t size, size_t buflen) { (void)buflen; return getcwd(buf, size); }
// stat and lstat are exported from glibc 2.33 on; before, only through __xstat (whose version argument is 1 on x86_64,
// 0 on arm64). Without either, ENOSYS rather than a call through NULL.
#if defined(__x86_64__)
#define DP_STAT_VER 1
#else
#define DP_STAT_VER 0
#endif
#define STAT_VIA_XSTAT(name, xname, type)                                                                         \
  static int name##_fallback(const char *p, type *s) {                                                          \
    static int (*x)(int, const char *, type *);                                                                 \
    if (!x) x = (int (*)(int, const char *, type *))dlsym(RTLD_NEXT, #xname);                                   \
    if (!x) return errno = ENOSYS, -1;                                                                          \
    return x(DP_STAT_VER, p, s);                                                                                \
  }                                                                                                             \
  NEXT(int, name, const char *, type *)                                                                         \
  int name(const char *p, type *s) {                                                                            \
    char b[PATH_MAX];                                                                                           \
    p = map(p, b);                                                                                              \
    return real_##name() ? real_##name()(p, s) : name##_fallback(p, s);                                         \
  }
STAT_VIA_XSTAT(stat, __xstat, struct stat)
STAT_VIA_XSTAT(lstat, __lxstat, struct stat)
STAT_VIA_XSTAT(stat64, __xstat64, struct stat64)
STAT_VIA_XSTAT(lstat64, __lxstat64, struct stat64)
// glibc before 2.33 called stat through these; since, they are compat symbols dlsym may not hand out, so they go through
// the exported calls (which map) rather than the next definition.
int __xstat(int v, const char *p, struct stat *s) { (void)v; return stat(p, s); }
int __lxstat(int v, const char *p, struct stat *s) { (void)v; return lstat(p, s); }
int __xstat64(int v, const char *p, struct stat64 *s) { (void)v; return stat64(p, s); }
int __lxstat64(int v, const char *p, struct stat64 *s) { (void)v; return lstat64(p, s); }
NEXT(int, fstatat, int, const char *, struct stat *, int)
int fstatat(int fd, const char *p, struct stat *s, int f) {
  char b[PATH_MAX];
  p = map_at(fd, p, b);
  if (real_fstatat()) return real_fstatat()(fd, p, s, f);
  static int (*x)(int, int, const char *, struct stat *, int);
  if (!x) x = (int (*)(int, int, const char *, struct stat *, int))dlsym(RTLD_NEXT, "__fxstatat");
  return x ? x(DP_STAT_VER, fd, p, s, f) : (errno = ENOSYS, -1);
}
NEXT(int, fstatat64, int, const char *, struct stat64 *, int)
int fstatat64(int fd, const char *p, struct stat64 *s, int f) {
  char b[PATH_MAX];
  p = map_at(fd, p, b);
  if (real_fstatat64()) return real_fstatat64()(fd, p, s, f);
  static int (*x)(int, int, const char *, struct stat64 *, int);
  if (!x) x = (int (*)(int, int, const char *, struct stat64 *, int))dlsym(RTLD_NEXT, "__fxstatat64");
  return x ? x(DP_STAT_VER, fd, p, s, f) : (errno = ENOSYS, -1);
}
int __fxstatat(int v, int fd, const char *p, struct stat *s, int f) { (void)v; return fstatat(fd, p, s, f); }
int __fxstatat64(int v, int fd, const char *p, struct stat64 *s, int f) { (void)v; return fstatat64(fd, p, s, f); }
NEXT(int, statx, int, const char *, int, unsigned int, struct statx *)
int statx(int fd, const char *p, int f, unsigned int m, struct statx *s) {
  char b[PATH_MAX];
  return real_statx() ? real_statx()(fd, map_at(fd, p, b), f, m, s) : (errno = ENOSYS, -1);  // glibc 2.28 on
}
WRAP1(int, access, (const char *p, int m), (p, m), const char *, int)
NEXT(int, faccessat, int, const char *, int, int)
int faccessat(int fd, const char *p, int m, int f) { char b[PATH_MAX]; return real_faccessat()(fd, map_at(fd, p, b), m, f); }
WRAP1(int, euidaccess, (const char *p, int m), (p, m), const char *, int)
WRAP1(int, mkdir, (const char *p, mode_t m), (p, m), const char *, mode_t)
NEXT(int, mkdirat, int, const char *, mode_t)
int mkdirat(int fd, const char *p, mode_t m) { char b[PATH_MAX]; return real_mkdirat()(fd, map_at(fd, p, b), m); }
WRAP1(int, rmdir, (const char *p), (p), const char *)
WRAP1(int, unlink, (const char *p), (p), const char *)
NEXT(int, unlinkat, int, const char *, int)
int unlinkat(int fd, const char *p, int f) { char b[PATH_MAX]; return real_unlinkat()(fd, map_at(fd, p, b), f); }
WRAP1(DIR *, opendir, (const char *p), (p), const char *)
WRAP1(int, chmod, (const char *p, mode_t m), (p, m), const char *, mode_t)
NEXT(int, fchmodat, int, const char *, mode_t, int)
int fchmodat(int fd, const char *p, mode_t m, int f) { char b[PATH_MAX]; return real_fchmodat()(fd, map_at(fd, p, b), m, f); }
WRAP1(int, chown, (const char *p, uid_t u, gid_t g), (p, u, g), const char *, uid_t, gid_t)
WRAP1(int, lchown, (const char *p, uid_t u, gid_t g), (p, u, g), const char *, uid_t, gid_t)
NEXT(int, fchownat, int, const char *, uid_t, gid_t, int)
int fchownat(int fd, const char *p, uid_t u, gid_t g, int f) { char b[PATH_MAX]; return real_fchownat()(fd, map_at(fd, p, b), u, g, f); }
WRAP1(int, utime, (const char *p, const struct utimbuf *t), (p, t), const char *, const struct utimbuf *)
WRAP1(int, utimes, (const char *p, const struct timeval t[2]), (p, t), const char *, const struct timeval *)
WRAP1(int, lutimes, (const char *p, const struct timeval t[2]), (p, t), const char *, const struct timeval *)
NEXT(int, utimensat, int, const char *, const struct timespec *, int)
int utimensat(int fd, const char *p, const struct timespec t[2], int f) { char b[PATH_MAX]; return real_utimensat()(fd, map_at(fd, p, b), t, f); }
WRAP1(int, statfs, (const char *p, struct statfs *s), (p, s), const char *, struct statfs *)
WRAP1(int, statfs64, (const char *p, struct statfs64 *s), (p, s), const char *, struct statfs64 *)
WRAP1(int, statvfs, (const char *p, struct statvfs *s), (p, s), const char *, struct statvfs *)
WRAP1(int, statvfs64, (const char *p, struct statvfs64 *s), (p, s), const char *, struct statvfs64 *)
WRAP1(int, truncate, (const char *p, off_t n), (p, n), const char *, off_t)
WRAP1(int, truncate64, (const char *p, off64_t n), (p, n), const char *, off64_t)
/**
 * Reads symlink (fd, p) on Linux, rewriting /proc/thread-self via main_thread <-> pid into a stack buffer first
 * so the caller's output buffer is never written past the returned byte count (e.g. when pid has fewer digits than main_thread).
 */
static ssize_t linux_readlink_at(int fd, const char *p, char *o, size_t n) {
  pid_t pid;
  long m;
  char virt[PATH_MAX];
  if (proc_on && o && n > 0 && linux_swap_active(&pid, &m) && linux_resolve_proc_at(fd, p, virt) && !strcmp(virt, "/proc/thread-self")) {
    char raw[64], a[64], b[64];
    ssize_t full = real_readlink()("/proc/thread-self", raw, sizeof raw - 1);
    if (full <= 0) return full;
    raw[full] = 0;
    snprintf(a, sizeof a, "%d/task/%ld", (int)pid, m);
    snprintf(b, sizeof b, "%d/task/%d", (int)pid, (int)pid);
    const char *ans = !strcmp(raw, a) ? b : !strcmp(raw, b) ? a : raw;
    size_t len = strlen(ans), copy = len < n ? len : n;
    memcpy(o, ans, copy);
    return (ssize_t)copy;
  }
  char b[PATH_MAX];
  const char *mapped = map_at(fd, p, b);
  return fd == AT_FDCWD ? real_readlink()(mapped, o, n) : real_readlinkat()(fd, mapped, o, n);
}
ssize_t readlink(const char *p, char *o, size_t n) {
  return linux_readlink_at(AT_FDCWD, p, o, n);
}
ssize_t readlinkat(int fd, const char *p, char *o, size_t n) {
  return linux_readlink_at(fd, p, o, n);
}
NEXT(ssize_t, __readlinkat_chk, int, const char *, char *, size_t, size_t)
ssize_t __readlinkat_chk(int fd, const char *p, char *o, size_t n, size_t buflen) {
  if (n > buflen) return real___readlinkat_chk()(fd, p, o, n, buflen);
  return readlinkat(fd, p, o, n);
}
WRAP1(long, pathconf, (const char *p, int n), (p, n), const char *, int)
WRAP1(int, chdir, (const char *p), (p), const char *)
WRAP1(int, mknod, (const char *p, mode_t m, dev_t d), (p, m, d), const char *, mode_t, dev_t)
WRAP1(int, mkfifo, (const char *p, mode_t m), (p, m), const char *, mode_t)
WRAP1(int, creat, (const char *p, mode_t m), (p, m), const char *, mode_t)
WRAP1(int, creat64, (const char *p, mode_t m), (p, m), const char *, mode_t)
NEXT(FILE *, fopen, const char *, const char *)
FILE *fopen(const char *p, const char *m) {
  char b[PATH_MAX];
  FILE *served;
  if (proc_fopen_linux(p, m, __builtin_return_address(0), &served)) return served;
  return real_fopen()(map(p, b), m);
}
NEXT(FILE *, fopen64, const char *, const char *)
FILE *fopen64(const char *p, const char *m) {
  char b[PATH_MAX];
  FILE *served;
  if (proc_fopen_linux(p, m, __builtin_return_address(0), &served)) return served;
  return real_fopen64()(map(p, b), m);
}
WRAP1(FILE *, freopen, (const char *p, const char *m, FILE *f), (p, m, f), const char *, const char *, FILE *)
WRAP1(FILE *, freopen64, (const char *p, const char *m, FILE *f), (p, m, f), const char *, const char *, FILE *)
WRAP1(ssize_t, getxattr, (const char *p, const char *k, void *v, size_t n), (p, k, v, n), const char *, const char *, void *, size_t)
WRAP1(ssize_t, lgetxattr, (const char *p, const char *k, void *v, size_t n), (p, k, v, n), const char *, const char *, void *, size_t)
WRAP1(int, setxattr, (const char *p, const char *k, const void *v, size_t n, int f), (p, k, v, n, f), const char *, const char *, const void *, size_t, int)
WRAP1(int, lsetxattr, (const char *p, const char *k, const void *v, size_t n, int f), (p, k, v, n, f), const char *, const char *, const void *, size_t, int)
WRAP1(int, removexattr, (const char *p, const char *k), (p, k), const char *, const char *)
WRAP1(int, lremovexattr, (const char *p, const char *k), (p, k), const char *, const char *)
WRAP1(ssize_t, listxattr, (const char *p, char *k, size_t n), (p, k, n), const char *, char *, size_t)
WRAP1(ssize_t, llistxattr, (const char *p, char *k, size_t n), (p, k, n), const char *, char *, size_t)
WRAP1(int, remove, (const char *p), (p), const char *)
// mkstemp and the like: [tail] is how many of the template's last bytes the call fills in.
#define TEMPLATE(name, tail, params, args, ...)                                                                    \
  NEXT(int, name, __VA_ARGS__)                                                                                  \
  int name params {                                                                                             \
    char b[PATH_MAX];                                                                                           \
    if (map(t, b) == t) return real_##name() args;                                                              \
    char *t0 = t;                                                                                               \
    t = b;                                                                                                      \
    int fd = real_##name() args;                                                                                \
    if (fd >= 0) filled(t0, b, tail);                                                                           \
    return fd;                                                                                                  \
  }
TEMPLATE(mkstemp, 6, (char *t), (t), char *)
TEMPLATE(mkstemp64, 6, (char *t), (t), char *)
TEMPLATE(mkostemp, 6, (char *t, int fl), (t, fl), char *, int)
TEMPLATE(mkostemp64, 6, (char *t, int fl), (t, fl), char *, int)
TEMPLATE(mkstemps, 6 + (size_t)sfx, (char *t, int sfx), (t, sfx), char *, int)
TEMPLATE(mkstemps64, 6 + (size_t)sfx, (char *t, int sfx), (t, sfx), char *, int)
TEMPLATE(mkostemps, 6 + (size_t)sfx, (char *t, int sfx, int fl), (t, sfx, fl), char *, int, int)
TEMPLATE(mkostemps64, 6 + (size_t)sfx, (char *t, int sfx, int fl), (t, sfx, fl), char *, int, int)
NEXT(char *, mkdtemp, char *)
char *mkdtemp(char *t) {
  char b[PATH_MAX];
  if (map(t, b) == t) return real_mkdtemp()(t);
  if (!real_mkdtemp()(b)) return NULL;
  filled(t, b, 6);
  return t;
}
// glibc's own calls inside these (scandir's opendir, glob's and the walks' lstat) do not go through a preload.
typedef int (*scan_sel)(const struct dirent *);
typedef int (*scan_cmp)(const struct dirent **, const struct dirent **);
typedef int (*scan_sel64)(const struct dirent64 *);
typedef int (*scan_cmp64)(const struct dirent64 **, const struct dirent64 **);
WRAP1(int, scandir, (const char *p, struct dirent ***l, scan_sel s, scan_cmp c), (p, l, s, c), const char *, struct dirent ***, scan_sel, scan_cmp)
WRAP1(int, scandir64, (const char *p, struct dirent64 ***l, scan_sel64 s, scan_cmp64 c), (p, l, s, c), const char *, struct dirent64 ***, scan_sel64, scan_cmp64)
typedef int (*glob_err)(const char *, int);
NEXT(int, glob, const char *, int, glob_err, glob_t *)
int glob(const char *p, int f, glob_err e, glob_t *g) {
  char b[PATH_MAX];
  const char *m = map(p, b);
  int r = real_glob()(m, f, e, g);
  if (m != p) unmap_glob(g);
  return r;
}
typedef int (*nftw_cb)(const char *, const struct stat *, int, struct FTW *);
typedef int (*ftw_cb)(const char *, const struct stat *, int);
NEXT(int, nftw, const char *, nftw_cb, int, int)
int nftw(const char *p, nftw_cb fn, int fds, int f) {
  char b[PATH_MAX];
  const char *m = map(p, b);
  if (m == p) return real_nftw()(p, fn, fds, f);
  nftw_cb was = nftw_fn;
  nftw_fn = fn;
  int r = real_nftw()(m, nftw_tramp, fds, f);
  nftw_fn = was;
  return r;
}
NEXT(int, ftw, const char *, ftw_cb, int)
int ftw(const char *p, ftw_cb fn, int fds) {
  char b[PATH_MAX];
  const char *m = map(p, b);
  if (m == p) return real_ftw()(p, fn, fds);
  ftw_cb was = ftw_fn;
  ftw_fn = fn;
  int r = real_ftw()(m, ftw_tramp, fds);
  ftw_fn = was;
  return r;
}
typedef int (*fts_cmp)(const FTSENT **, const FTSENT **);
NEXT(FTS *, fts_open, char *const *, int, fts_cmp)
FTS *fts_open(char *const *argv, int o, fts_cmp c) {
  char *store[FTS_MAX], bufs[FTS_MAX][PATH_MAX];
  return real_fts_open()(fts_paths(argv, store, bufs, FTS_MAX), o, c);
}
NEXT(int, inotify_add_watch, int, const char *, uint32_t)
int inotify_add_watch(int fd, const char *p, uint32_t m) { char b[PATH_MAX]; return real_inotify_add_watch()(fd, map(p, b), m); }
WRAP2(int, rename, (const char *p, const char *q), (p, q), const char *, const char *)
WRAP2(int, link, (const char *p, const char *q), (p, q), const char *, const char *)
WRAP2(int, symlink, (const char *p, const char *q), (p, q), const char *, const char *)
NEXT(int, renameat, int, const char *, int, const char *)
int renameat(int f1, const char *p, int f2, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  return real_renameat()(f1, map_at(f1, p, b1), f2, map_at(f2, q, b2));
}
NEXT(int, renameat2, int, const char *, int, const char *, unsigned int)
int renameat2(int f1, const char *p, int f2, const char *q, unsigned int fl) {
  char b1[PATH_MAX], b2[PATH_MAX];
  if (!real_renameat2()) return errno = ENOSYS, -1;  // glibc 2.28 on
  return real_renameat2()(f1, map_at(f1, p, b1), f2, map_at(f2, q, b2), fl);
}
NEXT(int, linkat, int, const char *, int, const char *, int)
int linkat(int f1, const char *p, int f2, const char *q, int fl) {
  char b1[PATH_MAX], b2[PATH_MAX];
  return real_linkat()(f1, map_at(f1, p, b1), f2, map_at(f2, q, b2), fl);
}
NEXT(int, symlinkat, const char *, int, const char *)
int symlinkat(const char *p, int fd, const char *q) {
  char b1[PATH_MAX], b2[PATH_MAX];
  return real_symlinkat()(map(p, b1), fd, map_at(fd, q, b2));
}
#endif

// --- dev.apksim.DevicePaths

/** Whether this library was put in front of libc at the process's start (only then are calls rewritten). */
#ifdef __APPLE__
// Read once, then taken out of the environment: dyld has loaded what it names, and a child process must not inherit it.
// Where macOS passes DYLD_* on (System Integrity Protection off, as on GitHub's Mac runners), dyld ends every arm64e
// system command started with it: the JVM's -XX:OnError shell, so a native crash had no summary, or an app's own exec.
static int was_preloaded;
__attribute__((constructor)) static void take_preload_variable(void) {
  const char *v = getenv("DYLD_INSERT_LIBRARIES");
  was_preloaded = v && strstr(v, "devicepaths") != NULL;
  if (!was_preloaded) return;
  setenv("APKSIM_PRELOADED", v, 1);  // for a cold restart, which execs the next JVM itself (standby.c nativeExec)
  unsetenv("DYLD_INSERT_LIBRARIES");
}
static int preloaded(void) { return was_preloaded; }
#else
static int preloaded(void) {
  const char *v = getenv("LD_PRELOAD");
  return v && strstr(v, "devicepaths") != NULL;
}
#endif

JNIEXPORT jboolean JNICALL Java_dev_apksim_DevicePaths_nativePreloaded(JNIEnv *env, jclass c) {
  (void)env, (void)c;
  return preloaded() ? JNI_TRUE : JNI_FALSE;
}

/** The original realpath (calls made in this file are not rewritten on macOS; on Linux, the next definition). */
static char *real_path(const char *p, char *out) {
#ifdef __APPLE__
  return realpath(p, out);
#else
  return real_realpath()(p, out);
#endif
}

/** [f] (absolute) into [dst] without trailing slashes, and its realpath into [dst_real]; 0 if it is not usable. */
static int set_folder(const char *f, char *dst, size_t *len, char *dst_real, size_t *real_len) {
  size_t n = strlen(f);
  if (f[0] != '/' || n < 2 || n + 1 >= PATH_MAX) return 0;
  memcpy(dst, f, n + 1);
  while (*len = strlen(dst), *len > 1 && dst[*len - 1] == '/') dst[*len - 1] = 0;
  char r[PATH_MAX];
  if (real_path(dst, r)) {
    memcpy(dst_real, r, strlen(r) + 1);
    *real_len = strlen(dst_real);
  } else {
    dst_real[0] = 0;
    *real_len = 0;
  }
  return 1;
}

// DevicePaths, for made_ready's calls into it.
static void remember(JNIEnv *env, jclass c) {
  if (ca_vm) return;
  ca_method = (*env)->GetStaticMethodID(env, c, "cacerts", "()Ljava/lang/String;");
  ca_class = ca_method ? (*env)->NewGlobalRef(env, c) : NULL;
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  jmethodID zones = (*env)->GetStaticMethodID(env, c, "tzdata", "()Ljava/lang/String;");
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
  JavaVM *vm = NULL;
  if (ca_class && !(*env)->GetJavaVM(env, &vm)) {
    __sync_synchronize();
    ca_vm = vm;
    __sync_synchronize();
    tz_method = zones;
  }
}

static void publish_path(LazyPath *path, const char *f) {
  int ok = f && set_folder(f, path->name, &path->len, path->real, &path->real_len);
  atomic_store_explicit(&path->state, ok ? 1 : -1, memory_order_release);
}

/** Whether the folder or file [method] of DevicePaths makes is there. Only a lookup by device name asks Java to make it. */
static int made_ready(jmethodID method, LazyPath *path) {
  int state = path_state(path);
  if (state) return state > 0;
  int saved = errno, attached = 0;
  pthread_mutex_lock(&path->once);
  JNIEnv *env = NULL;
  if (!path_state(path) && (*ca_vm)->GetEnv(ca_vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
    attached = (*ca_vm)->AttachCurrentThreadAsDaemon(ca_vm, (void **)&env, NULL) == JNI_OK;
    if (!attached) env = NULL;
  }
  if (env && !(*env)->ExceptionCheck(env)) {
    jstring made = (*env)->CallStaticObjectMethodA(env, ca_class, method, NULL);
    if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env);
    const char *f = made ? (*env)->GetStringUTFChars(env, made, NULL) : NULL;
    publish_path(path, f);
    if (f) (*env)->ReleaseStringUTFChars(env, made, f);
    if (made) (*env)->DeleteLocalRef(env, made);
  }
  if (attached) (*ca_vm)->DetachCurrentThread(ca_vm);
  pthread_mutex_unlock(&path->once);
  errno = saved;
  return path_state(path) > 0;
}

/**
 * Map DEVICE_ROOT and its aliases to [folder] (absolute, existing), the rest of /storage to [skeleton]/storage (a folder
 * holding storage/emulated/0 and storage/self/primary, empty, so the ancestors exist), or stop mapping with null.
 */
JNIEXPORT jboolean JNICALL Java_dev_apksim_DevicePaths_nativeMap(JNIEnv *env, jclass c, jstring folder, jstring skeleton) {
  remember(env, c);
  if (!folder) {
    active = 0;
    return JNI_TRUE;
  }
  const char *f = (*env)->GetStringUTFChars(env, folder, NULL);
  if (!f) return JNI_FALSE;
  const char *k = skeleton ? (*env)->GetStringUTFChars(env, skeleton, NULL) : NULL;
  active = 0;
  jboolean ok = JNI_FALSE;
  if (set_folder(f, host, &host_len, host_real, &host_real_len)) {
    if (!k || !set_folder(k, skel, &skel_len, skel_real, &skel_real_len)) skel_len = skel_real_len = 0;
    __sync_synchronize();
    active = 1;
    ok = JNI_TRUE;
  }
  if (k) (*env)->ReleaseStringUTFChars(env, skeleton, k);
  (*env)->ReleaseStringUTFChars(env, folder, f);
  return ok;
}

/**
 * The app's process, for /proc: its name, uid and start ([startMs] on SystemClock.elapsedRealtime), and on a Mac (for
 * the processors' files in /sys too) the memory and processors the app is told of and [folder] (absolute, its parent exists) for the files. [starts]: it starts
 * now, before an app's first code and at each test's setup; else only what is known of it changed.
 */
JNIEXPORT void JNICALL Java_dev_apksim_DevicePaths_nativeProcess(JNIEnv *env, jclass c, jstring folder, jstring name, jint uid, jboolean starts,
                                                                 jlong startMs, jlong total, jlong available, jlong mfree, jint cpus) {
  remember(env, c);
  const char *f = (*env)->GetStringUTFChars(env, folder, NULL);
  const char *s = f ? (*env)->GetStringUTFChars(env, name, NULL) : NULL;
  if (s) {
    pthread_mutex_lock(&proc_lock);
    snprintf(app_name, sizeof app_name, "%s", s);
    comm_of(s, app_comm);
    app_uid = uid;
    proc_start = startMs / 10;
#ifdef __APPLE__
    if (starts || !proc_on) {
      struct timespec now = {0};
      clock_gettime(CLOCK_MONOTONIC, &now);
      proc_start_native = now.tv_sec * 100LL + now.tv_nsec / 10000000;
      uint64_t me = 0;  // the calling thread is the Android main thread
      pthread_threadid_np(NULL, &me);
      main_thread = me;
    }
    mem_total_kb = total >> 10, mem_available_kb = available >> 10, mem_free_kb = mfree >> 10;
    proc_cpus = cpus;
    if (!proc_root_len && strlen(f) + 64 < PATH_MAX) {
      snprintf(proc_root, sizeof proc_root, "%s", f);
      proc_root_len = strlen(proc_root);
    }
    int ready = proc_root_len > 0;
#else
    (void)total, (void)available, (void)mfree, (void)cpus;
    long me = syscall(SYS_gettid);
    pid_t pid = getpid();
    if (starts || !apksim_main_thread || main_pid != pid) {
      __atomic_store_n(&main_pid, pid, __ATOMIC_RELEASE);
      __atomic_store_n(&apksim_main_thread, me, __ATOMIC_RELEASE);
    }
    if (me == apksim_main_thread && pid == main_pid) {
      prctl(PR_SET_NAME, app_comm, 0, 0, 0);
    }
    int ready = 1;
#endif
    pthread_mutex_unlock(&proc_lock);
    __sync_synchronize();
    proc_on = ready;
    (*env)->ReleaseStringUTFChars(env, name, s);
  }
  if (f) (*env)->ReleaseStringUTFChars(env, folder, f);
}

JNIEXPORT jint JNICALL Java_dev_apksim_DevicePaths_nativeThreadId(JNIEnv *env, jclass c) {
  (void)env, (void)c;
  return (jint)apksim_thread_id();
}

/**
 * The folders whose files are the app's, for /proc/self/fd on a Mac, as the app knows them: [data], its data folder; [made],
 * where the files Robolectric makes for it are; [tmp], java.io.tmpdir; and its [apks], which it can know but not call its own.
 */
JNIEXPORT void JNICALL Java_dev_apksim_DevicePaths_nativeFolders(JNIEnv *env, jclass c, jstring data, jstring made, jstring tmp, jobjectArray apks) {
  (void)c;
#ifdef __APPLE__
  jsize n = apks ? (*env)->GetArrayLength(env, apks) : 0;
  char *now[OWN_MAX] = {0};
  for (int i = 0; i < OWN_MAX && i < OWN_TREES + 1 + n; i++) {
    jstring s = i == 0 ? data : i == 1 ? made : i == 2 ? tmp : (jstring)(*env)->GetObjectArrayElement(env, apks, i - OWN_TREES - 1);
    const char *t = s ? (*env)->GetStringUTFChars(env, s, NULL) : NULL;
    if (!t) continue;
    now[i] = strdup(t);
    (*env)->ReleaseStringUTFChars(env, s, t);
  }
  pthread_mutex_lock(&proc_lock);
  own_set(now);
  pthread_mutex_unlock(&proc_lock);
  for (int i = 0; i < OWN_MAX; i++) free(now[i]);
#else
  (void)env, (void)data, (void)made, (void)tmp, (void)apks;
#endif
}

/** The system's fonts are the files of [folder] (absolute, existing, with fonts.xml in it) from now on. */
JNIEXPORT jboolean JNICALL Java_dev_apksim_DevicePaths_nativeFonts(JNIEnv *env, jclass c, jstring folder) {
  remember(env, c);
  const char *f = (*env)->GetStringUTFChars(env, folder, NULL);
  if (!f) return JNI_FALSE;
  int ok = set_folder(f, fonts, &fonts_len, fonts_real, &fonts_real_len);
  (*env)->ReleaseStringUTFChars(env, folder, f);
  __sync_synchronize();
  fonts_on = ok;
  return ok ? JNI_TRUE : JNI_FALSE;
}

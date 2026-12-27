// Android x86_64 imports. All guest entry points use the SysV convention, even
// when the target is a CRT function. Never resolve unknown imports in host DLLs.
#define WIN32_LEAN_AND_MEAN
#define _WIN32_WINNT 0x0a00
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
#include <windows.h>
#include <bcrypt.h>
#include <jni.h>
#include <direct.h>
#include <io.h>
#include <process.h>
#include <errno.h>
#include <semaphore.h>
#include <stdlib.h>
#include <fcntl.h>
#include <math.h>
#include <fenv.h>
#include <time.h>
#include <sys/stat.h>
#include <wctype.h>
#include "../elfloader.h"
#define GUEST __attribute__((sysv_abi))
#define B(name) b_##name

extern JNIEnv *win_env(void);
static __thread int guest_errno;
static int *GUEST B(__errno)(void) { return &guest_errno; }
static int failure(int code) { guest_errno = code; return -1; }
static int result(int rc) { return rc < 0 ? failure(errno) : rc; }
static void GUEST B(abort)(void) { abort(); }
static void GUEST B(_exit)(int status) { _exit(status); }
static void GUEST B(exit)(int status) { _exit(status); }
static void GUEST B(__stack_chk_fail)(void) { fprintf(stderr, "[apksim] Android stack guard failure\n"); abort(); }
static void GUEST B(__assert2)(const char *file, int line, const char *fn, const char *what) {
  fprintf(stderr, "[apksim] %s:%d: %s: %s\n", file, line, fn, what);
  abort();
}
static void GUEST B(android_set_abort_message)(const char *s) { fprintf(stderr, "[apksim] Android abort: %s\n", s); }
// Modules live for the lifetime of the JVM. The simulator never forks.
static int GUEST B(__cxa_atexit)(void *fn, void *arg, void *dso) { return 0; }
static void GUEST B(__cxa_finalize)(void *dso) {}
static int GUEST B(__register_atfork)(void *a, void *b, void *c, void *dso) { return 0; }
static int GUEST B(pthread_atfork)(void *a, void *b, void *c) { return 0; }
static int GUEST B(__system_property_get)(const char *key, char *out) {
  if (!strcmp(key, "ro.build.version.sdk")) { strcpy(out, "37"); return 2; }
  if (!strcmp(key, "ro.product.cpu.abi")) { strcpy(out, "x86_64"); return 6; }
  *out = 0;
  return 0;
}
static void *GUEST B(__system_property_find)(const char *key) { return NULL; }

static char system_handle;
static __thread char dl_failure[512];
static __thread int dl_failed;
static void *GUEST B(dlopen)(const char *name, int flags) {
  if (!name) return &system_handle;
  const char *base = strrchr(name, '/');
  base = base ? base + 1 : name;
  if (elf_system_lib(base) == ELF_SYSTEM) return &system_handle;
  Module *m = elf_loaded(base);
  if (!m && !(flags & 4)) {
    Module *caller = elf_module_for(__builtin_return_address(0));
    if (caller && caller->path) {
      char path[2048];
      strlcpy(path, caller->path, sizeof path);
      char *last = strrchr(path, '/');
      if (last) {
        last[1] = 0;
        strlcat(path, base, sizeof path);
        m = elf_load(path, dl_failure, sizeof dl_failure);
      }
    }
  }
  if (!m) {
    snprintf(dl_failure, sizeof dl_failure, "library %s is unavailable", base);
    dl_failed = 1;
  }
  return m;
}
static void *GUEST B(dlsym)(void *handle, const char *name) {
  void *p = NULL;
  if (!handle) p = elf_find_global(name);
  else if (handle == (void *)-1) p = elf_find_next(__builtin_return_address(0), name);
  else if (handle != &system_handle) p = elf_find_in_group(handle, name);
  if (!p) p = bionic_lookup(name);
  if (!p) { snprintf(dl_failure, sizeof dl_failure, "undefined symbol %s", name); dl_failed = 1; }
  return p;
}
static int GUEST B(dlclose)(void *unused) { return 0; }
static char *GUEST B(dlerror)(void) { if (!dl_failed) return NULL; dl_failed = 0; return dl_failure; }
static int GUEST B(dladdr)(const void *address, void **info) {
  Module *m = elf_module_for(address);
  if (!m) return 0;
  info[0] = m->path;
  info[1] = (void *)m->base;
  info[2] = info[3] = NULL;
  return 1;
}
typedef struct { uintptr_t base; const char *name; const void *headers; uint16_t count; } PhdrInfo;
static int GUEST B(dl_iterate_phdr)(int (GUEST *cb)(PhdrInfo *, size_t, void *), void *data) {
  for (Module *m = elf_modules(); m; m = m->next) {
    PhdrInfo info = {m->base, m->path, m->phdr, (uint16_t)m->phnum};
    int rc = cb(&info, sizeof info, data);
    if (rc) return rc;
  }
  return 0;
}

#include "threads.h"
#include "memory.h"
#include "process.h"
#include "eventfd.h"
#include "files.h"
#include "network.h"
#include "stdio.h"
#include "text.h"
#include "android.h"
#include "imports.h"

void *bionic_lookup(const char *name) {
  extern void guest_setjmp(void), guest_longjmp(void);
  if (!strcmp(name,"_setjmp") || !strcmp(name,"setjmp")) return guest_setjmp;
  if (!strcmp(name,"_longjmp") || !strcmp(name,"longjmp")) return guest_longjmp;
  if (!strcmp(name, "__sF")) return android_streams;
  if (!strcmp(name, "stdin")) return &standard[0];
  if (!strcmp(name, "stdout")) return &standard[1];
  if (!strcmp(name, "stderr")) return &standard[2];
  if (!strcmp(name, "environ")) return &_environ;
  size_t lo = 0, hi = sizeof imports / sizeof imports[0];
  while (lo < hi) {
    size_t mid = lo + (hi - lo) / 2;
    int cmp = strcmp(name, imports[mid].name);
    if (!cmp) return imports[mid].address;
    if (cmp < 0) hi = mid; else lo = mid + 1;
  }
#define alias(sym,fn) if (!strcmp(name,sym)) return (void *)b_##fn
  alias("lstat64",lstat);
  alias("fstat64",fstat);
  alias("fstatat64",fstatat);
  alias("fseeko",fseek);
  alias("ftello",ftell);
  alias("getc",fgetc);
  alias("wcstol",wcstoll);
  alias("wcstoul",wcstoull);
  alias("AAsset_getLength64",AAsset_getLength);
#undef alias
  // The corresponding POSIX operations cannot be performed by the Windows CRT.
  static const char *const unsupported[] = {
    "fchmod", "fchmodat", "link", "sendfile", "sendfile64", "symlink", "utimensat",
    "fork", "execv", "execvp", "execl", "waitpid", "wait", "setsid", "kill", "ptrace",
    "raise", "nice", "sched_setaffinity", "sched_getaffinity", "setrlimit", "setitimer",
    "getitimer", "sigaction", "sigaltstack", "pclose", "statvfs", "symlinkat", "readlinkat",
    "faccessat", "renameat", "dirfd", "mkstemp", "inotify_add_watch", "inotify_init1", "inotify_rm_watch",
  };
  for (size_t i=0; i<sizeof unsupported/sizeof *unsupported; i++)
    if (!strcmp(name,unsupported[i])) return unavailable;
  return gles_symbol(name);
}
int bionic_host_has(const char *name) { return 0; }
void *missing_stub(const char *name) { return NULL; }
void crash_notes_install(void) {}

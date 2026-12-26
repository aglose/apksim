// What the two bionic shims (bionic.c on macOS, linux/bionic_linux.c) share: imports nothing implements and the dynamic
// loader's calls (and bionic_signals.c, which common_lookup asks).
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef __APPLE__
#include <crt_externs.h>
#else
#include <sys/syscall.h>
#endif
#include <time.h>
#include <unistd.h>

#include "elfloader.h"
#include "ndk_returns.h"

// TODO (December 2026): remove it, its reader (ElfLoader, the launcher's list) and bionic_host_has one release after the
// first that has the census.
volatile int native_fallthrough;
int bionic_host_has(const char *name) {
#ifdef __APPLE__
  // Never bound, census or not: the desktop's OpenGL needs a CGL context, and glGetString crashed without (issue 811).
  if (!strncmp(name, "gl", 2) && name[2] >= 'A' && name[2] <= 'Z') return 0;
#endif
  return dlsym(RTLD_DEFAULT, name) != NULL;
}

#define A_ENOSYS 38  // Linux's and Android's number, whatever the host's is
#define A_ENOMEM 12
#define A_EINVAL 22

// A failed host call's errno, also where Android code keeps a pointer to it (bionic.c's set_errno).
static int fail(int host_errno) {
  bionic_set_errno(host_errno);
  return -1;
}

// ---------------------------------------------------------------- missing imports
// An import nobody provides gets a stub: calling it prints the function's name and returns what that function's failure
// is (ndk_returns.h): NULL from one that returns a pointer, 0 as GL's and EGL's false, an error number from pthread_*,
// else -1 with errno ENOSYS. One slot per name for the whole process; past the last slot each kind of failure has one
// stub all further names share. A gl* or egl* stub is that only where nothing answers the call: with a real GLES context
// current on the thread, or for EGL a GLES library to load, it calls the real function (gles_target, jnigraphics.c).
enum { STUBS = 1024, KINDS = 3 };
static const char kinds[KINDS] = {'-', '0', 'E'};

// What a failing call leaves in variables a caller reads without looking at the result first (GL calls return
// nothing): zeros, as a GL without objects, extensions or a compiled shader would answer. count: 0 is one element, N
// the number in argument N - 1, -N one element if argument N - 1 (a buffer's size) is above 0.
// Each name's entries are together.
typedef struct { const char *name; signed char arg, size, count; } Out;
static const Out outs[] = {
    {"eglChooseConfig", 4, 4, 0}, {"eglGetConfigAttrib", 3, 4, 0}, {"eglGetConfigs", 3, 4, 0}, {"eglInitialize", 1, 4, 0},
    {"eglInitialize", 2, 4, 0}, {"eglQueryContext", 3, 4, 0}, {"eglQuerySurface", 3, 4, 0},
    {"glGetActiveAttrib", 3, 4, 0}, {"glGetActiveAttrib", 4, 4, 0}, {"glGetActiveAttrib", 5, 4, 0}, {"glGetActiveAttrib", 6, 1, -3},
    {"glGetActiveUniform", 3, 4, 0}, {"glGetActiveUniform", 4, 4, 0}, {"glGetActiveUniform", 5, 4, 0}, {"glGetActiveUniform", 6, 1, -3},
    {"glGetBooleani_v", 2, 1, 0}, {"glGetBooleanv", 1, 1, 0}, {"glGetBufferParameteriv", 2, 4, 0}, {"glGetBufferPointerv", 2, 8, 0},
    {"glGetFloatv", 1, 4, 0}, {"glGetFramebufferAttachmentParameteriv", 3, 4, 0}, {"glGetInteger64i_v", 2, 8, 0}, {"glGetInteger64v", 1, 8, 0},
    {"glGetIntegeri_v", 2, 4, 0}, {"glGetIntegerv", 1, 4, 0}, {"glGetInternalformativ", 4, 4, -4}, {"glGetProgramInfoLog", 2, 4, 0},
    {"glGetProgramInfoLog", 3, 1, -2}, {"glGetProgramiv", 2, 4, 0}, {"glGetQueryObjectuiv", 2, 4, 0}, {"glGetQueryiv", 2, 4, 0},
    {"glGetRenderbufferParameteriv", 2, 4, 0}, {"glGetShaderInfoLog", 2, 4, 0}, {"glGetShaderInfoLog", 3, 1, -2},
    {"glGetShaderPrecisionFormat", 2, 8, 0}, {"glGetShaderPrecisionFormat", 3, 4, 0}, {"glGetShaderiv", 2, 4, 0}, {"glGetSynciv", 3, 4, 0},
    {"glGetSynciv", 4, 4, -3}, {"glGetTexParameterfv", 2, 4, 0}, {"glGetTexParameteriv", 2, 4, 0},
    {"glGenBuffers", 1, 4, 1}, {"glGenFramebuffers", 1, 4, 1}, {"glGenFramebuffersOES", 1, 4, 1}, {"glGenProgramPipelines", 1, 4, 1},
    {"glGenQueries", 1, 4, 1}, {"glGenRenderbuffers", 1, 4, 1}, {"glGenRenderbuffersOES", 1, 4, 1}, {"glGenSamplers", 1, 4, 1},
    {"glGenTextures", 1, 4, 1}, {"glGenTransformFeedbacks", 1, 4, 1}, {"glGenVertexArrays", 1, 4, 1}, {"glGenVertexArraysOES", 1, 4, 1},
};

enum { OUTS = sizeof outs / sizeof outs[0] };

// out: its entries in outs. gl: a gl* or egl* function ('g'), or eglGetProcAddress ('e').
typedef struct { const char *name; char kind, gl; unsigned char out, out_end; _Atomic int calls; GlesCall real; } Stub;
_Static_assert(OUTS < 256, "Stub's out");
static Stub stubs[STUBS + KINDS];
static int stub_count;

// eglGetError is a loop's condition (until EGL_SUCCESS), and the reason for the call that failed before it.
static __thread int egl_failed;

// What stub_common (below) saves a call in: the arguments in registers, then the caller's stack with the rest. A real
// function is called from the same frame: with x and d back in the registers, and stack arguments from out.
typedef struct {
  uint64_t out[GLES_STACK];
  uint64_t x[STUB_REGISTERS], d[8];
  uint64_t locked, pad;
  uint64_t fp, ret, stack[];
} Frame;
_Static_assert(offsetof(Frame, fp) == (STUB_REGISTERS == 8 ? 224 : 208) && offsetof(Frame, x) == 80, "stub_common's frame");

typedef struct { uint64_t result; void *call; } Hit;  // both in registers; call, if any, is the function to call for the result

Hit stub_hit(int i, Frame *f) {
  Stub *s = &stubs[i];
  if (s->gl == 'e') {
    const char *wanted = (const char *)f->x[0];
    void *p = gles_symbol(wanted);
    // NULL is an answer, not a failure, where there is a GLES that lacks the function.
    if (p || (wanted && is_gl(wanted) && gles_has(NULL))) return (Hit){(uint64_t)p, NULL};
  } else if (s->gl) {
    void *real = gles_target(s->name, &s->real);
    if (real) {
      f->locked = (uint64_t)gles_enter(&s->real, f->x, f->stack, f->out);
      return (Hit){0, real};
    }
  }
  int calls = atomic_fetch_add(&s->calls, 1);
  // A GL call that only lacks its context: a device logs it too.
  int no_context = s->gl && is_gl(s->name) && !gles_current() && nativegl_available();
  if (calls < 20) {
    dprintf(bionic_log_fd(), no_context && gles_stand_in() ? "[apksim] native code called %s in a context of Java's EGL, which is a stand-in without --gles on%s\n"
                    : no_context ? "[apksim] native code called %s with no GLES context current on its thread%s\n"
                               : "[apksim] native code called unsupported function: %s%s\n",
            s->name ? s->name : "one of those past the first 1024 with no implementation (named as their library loaded)",
            calls == 19 ? " (further calls are not logged)" : "");
  }
  if (s->name) {
    if (!no_context) crash_note_called(s->name);  // for a crash's summary
    if (s->gl && !nativegl_available()) crash_note_gles(nativegl_problem());
    for (const Out *out = &outs[s->out]; out < &outs[s->out_end]; out++) {
      int n = out->count > 0 ? (int)f->x[out->count - 1] : out->count < 0 ? (int)f->x[-out->count - 1] > 0 : 1;
      uint64_t to = out->arg < STUB_REGISTERS ? f->x[out->arg] : f->stack[out->arg - STUB_REGISTERS];
      if (to && n > 0) memset((void *)to, 0, (size_t)n * (size_t)out->size);
    }
    if (!strcmp(s->name, "eglGetError")) {
      int failed = egl_failed;
      egl_failed = 0;
      return (Hit){failed ? 0x3001 /* EGL_NOT_INITIALIZED */ : 0x3000 /* EGL_SUCCESS */, NULL};
    }
    if (is_egl(s->name)) egl_failed = 1;
  }
  if (s->kind == 'E') return (Hit){A_ENOSYS, NULL};
  fail(ENOSYS);
  return (Hit){s->kind == '0' ? 0 : (uint64_t)-1, NULL};
}
void stub_left(Frame *f) { if (f->locked) gles_unlock(); }  // the real function has returned

// The stubs: each loads its number and jumps to stub_common, which hands stub_hit the argument registers (Frame), calls
// the real function if that names one, and zeroes the other result registers (a floating-point function's failure is
// 0, a struct's is zeros; no GL function returns either).
extern char stub_table[];
#define STR_(x) #x
#define STR(x) STR_(x)
#define STUB_TOTAL 1027  // STUBS + KINDS, for the assembler
_Static_assert(STUB_TOTAL == STUBS + KINDS, "stub_table's size");
#ifdef __APPLE__
#define SYM(x) "_" #x
#else
#define SYM(x) #x
#endif
#ifdef __x86_64__
#define STUB_SIZE 16
#define EACH(xs, ds) xs("rdi", 80) xs("rsi", 88) xs("rdx", 96) xs("rcx", 104) xs("r8", 112) xs("r9", 120) \
  ds("xmm0", 128) ds("xmm1", 136) ds("xmm2", 144) ds("xmm3", 152) ds("xmm4", 160) ds("xmm5", 168) ds("xmm6", 176) ds("xmm7", 184)
#define SAVE_X(r, at) "  mov %" r ", " #at "(%rsp)\n"
#define SAVE_D(r, at) "  movsd %" r ", " #at "(%rsp)\n"
#define LOAD_X(r, at) "  mov " #at "(%rsp), %" r "\n"
#define LOAD_D(r, at) "  movsd " #at "(%rsp), %" r "\n"
__asm__(".text\nstub_common:\n  push %rbp\n  mov %rsp, %rbp\n  sub $208, %rsp\n" EACH(SAVE_X, SAVE_D)
        "  mov %eax, %edi\n  mov %rsp, %rsi\n  call stub_hit@PLT\n  test %rdx, %rdx\n  je 1f\n  mov %rdx, %r11\n" EACH(LOAD_X, LOAD_D)
        "  call *%r11\n  mov %rax, 80(%rsp)\n  mov %rsp, %rdi\n  call stub_left@PLT\n  mov 80(%rsp), %rax\n"
        "1:\n  xor %edx, %edx\n  xorps %xmm0, %xmm0\n  xorps %xmm1, %xmm1\n"
        "  leave\n  ret\n.balign 16\n.globl stub_table\nstub_table:\n"
        ".set i, 0\n.rept " STR(STUB_TOTAL) "\n  .balign 16\n  mov $i, %eax\n  jmp stub_common\n.set i, i+1\n.endr\n");
#else
#define STUB_SIZE 8
#define EACH(op) "  " op " x0, x1, [sp, #80]\n  " op " x2, x3, [sp, #96]\n  " op " x4, x5, [sp, #112]\n  " op " x6, x7, [sp, #128]\n" \
  "  " op " d0, d1, [sp, #144]\n  " op " d2, d3, [sp, #160]\n  " op " d4, d5, [sp, #176]\n  " op " d6, d7, [sp, #192]\n"
__asm__(".text\n.p2align 2\n" SYM(stub_common) ":\n  stp x29, x30, [sp, #-16]!\n  mov x29, sp\n  sub sp, sp, #224\n" EACH("stp")
        "  mov x0, x16\n  mov x1, sp\n  bl " SYM(stub_hit) "\n  cbz x1, 1f\n  mov x16, x1\n" EACH("ldp")
        "  blr x16\n  str x0, [sp, #80]\n  mov x0, sp\n  bl " SYM(stub_left) "\n  ldr x0, [sp, #80]\n"
        "1:\n  mov x1, #0\n  movi v0.2d, #0\n  movi v1.2d, #0\n  movi v2.2d, #0\n  movi v3.2d, #0\n  mov sp, x29\n  ldp x29, x30, [sp], #16\n  ret\n"
        ".p2align 2\n.globl " SYM(stub_table) "\n" SYM(stub_table) ":\n"
        ".set i, 0\n.rept " STR(STUB_TOTAL) "\n  mov x16, #i\n  b " SYM(stub_common) "\n.set i, i+1\n.endr\n");
#endif

// What an imported variable nothing defines (SL_IID_ENGINE, AMEDIAFORMAT_KEY_MIME) reads as: NULL.
static char no_data[4096];

// Never NULL: a call through it would crash with nothing to say what was missing.
static void *stub_for(const char *name) {
  char kind = ndk_failure(name);
  if (kind == 'D') return no_data;
  // Extensions and functions the NDK does not declare: GL and EGL functions fail with 0.
  if (!kind) kind = is_gl(name) || is_egl(name) ? '0' : '-';
  for (int i = 0; i < stub_count; i++) {
    if (!strcmp(stubs[i].name, name)) return stub_table + STUB_SIZE * i;
  }
  if (stub_count < STUBS) {
    char *copy = strdup(name);
    if (copy) {
      stubs[stub_count].name = copy;
      stubs[stub_count].kind = kind;
      stubs[stub_count].gl = !strcmp(name, "eglGetProcAddress") ? 'e' : is_gl(name) || is_egl(name) ? 'g' : 0;
      int out = 0;
      while (out < OUTS && strcmp(outs[out].name, name)) out++;
      stubs[stub_count].out = stubs[stub_count].out_end = (unsigned char)out;
      while (out < OUTS && !strcmp(outs[out].name, name)) stubs[stub_count].out_end = (unsigned char)++out;
      return stub_table + STUB_SIZE * stub_count++;
    }
  }
  int k = 0;
  while (kinds[k] != kind) k++;
  stubs[STUBS + k].kind = kind;
  return stub_table + STUB_SIZE * (STUBS + k);
}
static pthread_mutex_t stub_lock = PTHREAD_MUTEX_INITIALIZER;
void *missing_stub(const char *name) {
  pthread_mutex_lock(&stub_lock);
  void *p = stub_for(name);
  pthread_mutex_unlock(&stub_lock);
  return p;
}

// A GL or EGL function for dlsym and eglGetProcAddress: its stub if the real GLES library has it, which this loads if
// there is one for native code, else NULL (an app that finds none takes another path). Without native EGL its functions
// are not there, but for eglGetProcAddress once Java has loaded a real GLES, for a loader that looks that up first.
// NULL too past the last slot, whose stubs do not know which function they are.
void *gles_symbol(const char *name) {
  if (!name) return NULL;
  int there = is_gl(name) || (is_egl(name) && nativegl_available()) ? gles_has(name)
                                                                    : !strcmp(name, "eglGetProcAddress") && gles_has(NULL);
  if (!there) {
    // On a Mac without the library. The names were not imported, so nothing was said as the app's library loaded.
    if ((is_gl(name) || is_egl(name)) && !nativegl_available() && nativegl_problem()[0]) {
      static _Atomic int said;
      if (!atomic_exchange(&said, 1)) {
        dprintf(bionic_log_fd(), "[apksim] dlsym(\"%s\") fails: it is a function of OpenGL ES%s\n", name, nativegl_problem());
      }
      crash_note_gles(nativegl_problem());
    }
    return NULL;
  }
  char *stub = missing_stub(name);
  return stub < stub_table + STUB_SIZE * STUBS ? stub : NULL;
}

// ---------------------------------------------------------------- dynamic loader, for libraries that look things up

const char *elf_search_dir(void);
static __thread char dl_error[512];
static __thread int dl_failed;
#define DL_FAIL(...) (snprintf(dl_error, sizeof dl_error, __VA_ARGS__), dl_failed = 1, (void *)NULL)

// dlopen's handles for what is not a library of the APK: everything loaded (dlopen(NULL)), and a system library, whose
// symbols the shim has.
static char all_libraries, system_library;
#define A_RTLD_NOLOAD 4
#define A_RTLD_NEXT ((void *)-1L)  // LP64 bionic: RTLD_DEFAULT is 0 and RTLD_NEXT -1, whatever the host's are

static void *s_dlopen(const char *name, int flags) {
  if (!name) return &all_libraries;
  const char *base = strrchr(name, '/');
  base = base ? base + 1 : name;
  Module *m;
  // From a library of a class loader the app made (a plugin's): the file it names, or its neighbour, before the app's.
  Module *caller = elf_module_for(__builtin_return_address(0));
  const char *sysdir = elf_syslib_dir();
  size_t syslen = sysdir ? strlen(sysdir) : 0;
  int in_syslib = syslen > 0 && !strncmp(name, sysdir, syslen) && name[syslen] == '/' && !strchr(name + syslen + 1, '/');
  if (caller && caller->space && elf_system_lib(base) != ELF_SYSTEM) {
    if (base == name) {
      if ((m = elf_loaded_in(caller->space, base))) return m;
    } else if (!in_syslib && (m = elf_loaded_file(caller->space, name))) {
      return m;
    }
    char own[1200], why[400] = "";
    if (base != name) strlcpy(own, name, sizeof own);
    else snprintf(own, sizeof own, "%s/%s", caller->dir, base);
    if (!in_syslib && !access(own, F_OK)) {
      if (flags & A_RTLD_NOLOAD) return DL_FAIL("dlopen failed: library \"%s\" wasn't loaded and RTLD_NOLOAD prevented it", name);
      if ((m = elf_load_for(caller->space, own, why, sizeof why))) return m;
      return DL_FAIL("dlopen failed: %s", why);
    }
  }
  if (base == name) {
    if ((m = elf_loaded(base))) return m;
  } else if (!in_syslib) {
    if ((m = elf_loaded_file(0, name))) return m;
    if (access(name, F_OK) == 0) {
      if (flags & A_RTLD_NOLOAD) return DL_FAIL("dlopen failed: library \"%s\" wasn't loaded and RTLD_NOLOAD prevented it", name);
      char err[400] = "";
      if ((m = elf_load(name, err, sizeof err))) return m;
      return DL_FAIL("dlopen failed: %s", err);
    }
  }
  // A system library, by name or from where a device keeps them. One apksim has nothing of is not there: an app that
  // asks for libvulkan.so or libaaudio.so this way takes another path when it gets NULL (Oboe: OpenSL ES), where a
  // handle without one working function left it calling NULL.
  int system = elf_system_lib(base);
  char path[1200], err[2000] = "";
  snprintf(path, sizeof path, "%s/%s", elf_search_dir(), base);
  int packaged = !access(path, F_OK);  // in the APK, whose own copy goes ahead of a system library, as on a device
  if (base != name && !in_syslib && packaged && (m = elf_loaded_file(0, path))) return m;
  if (system && !packaged && (base == name || in_syslib || !strncmp(name, "/system/", 8) || !strncmp(name, "/apex/", 6))) {
    if (system == ELF_SYSTEM || in_syslib) return &system_library;
    static _Atomic int said;
    if (atomic_fetch_add(&said, 1) < 20) dprintf(bionic_log_fd(), "[apksim] dlopen(\"%s\") fails: apksim has no implementation of it\n", name);
    return DL_FAIL("dlopen failed: library \"%s\" not found", name);
  }
  if (flags & A_RTLD_NOLOAD) return DL_FAIL("dlopen failed: library \"%s\" wasn't loaded and RTLD_NOLOAD prevented it", name);
  if (!packaged) return DL_FAIL("dlopen failed: library \"%s\" not found", name);
  if ((m = elf_load(path, err, sizeof err))) return m;
  return DL_FAIL("dlopen failed: %s", err);
}

static void *symbol(void *handle, const char *name, const void *caller) {
  void *p = NULL;
#if defined(__linux__) && defined(__x86_64__)
  if (bionic_is_go_asking(name, caller)) return DL_FAIL("undefined symbol: %s", name);
#endif
  if (handle == A_RTLD_NEXT) {
    // Only what comes after the caller's library (elf_find_next), never its own definition (issue 875).
    p = elf_find_next(caller, name);
  } else if (handle == &system_library) {
    // The library's own function ahead of one an app's library defines by that name (an interposer looks up libc's).
    p = bionic_lookup(name);
    if (!p) p = elf_find_visible(elf_module_for(caller), name);
  } else {
    if (handle && handle != &all_libraries) p = elf_find_in_group(handle, name);
    if (!p) p = elf_find_visible(elf_module_for(caller), name);
  }
  if (!p) p = bionic_lookup(name);
  if (!p) p = gles_symbol(name);
  return p ? p : DL_FAIL("undefined symbol: %s", name);
}

static void *s_dlsym(void *handle, const char *name) { return symbol(handle, name, __builtin_return_address(0)); }
// The libraries' version definitions are not read. The host's own would take apksim's handles for its.
static void *s_dlvsym(void *handle, const char *name, const char *version) { return symbol(handle, name, __builtin_return_address(0)); }

static int s_dlclose(void *handle) { return 0; }

// The message is good until the next dl* call of the thread, as bionic's.
static const char *s_dlerror(void) {
  if (!dl_failed) return NULL;
  dl_failed = 0;
  return dl_error;
}

// ---------------------------------------------------------------- standard output
// A library that sends its stdout and stderr to the log (gomobile, many an app's JNI_OnLoad) puts a pipe over 1 and 2
// and logs what a thread reads from it. On a device the two are /dev/null and the log is elsewhere; here they are
// apksim's and the JVM's own, and the log is written to 2: every line went into the pipe it had come from, and once that
// was full, whoever printed next (the main thread) waited for ever. So they stay where they are, and what the library
// prints shows there without the detour.
int bionic_keeps_output(int oldfd, int newfd) { return (newfd == 1 || newfd == 2) && oldfd != newfd && fcntl(oldfd, F_GETFD) >= 0; }

// ---------------------------------------------------------------- liblog's levels
// With no log.tag property set: the app's own minimum if it set one, else the caller's default. Answering yes to
// everything made native code format (and print) every verbose and debug line.
enum { LOG_UNSET = 1 };  // ANDROID_LOG_DEFAULT
static _Atomic int log_minimum = LOG_UNSET;
static int s_log_set_minimum(int priority) { return atomic_exchange(&log_minimum, priority); }
static int s_log_get_minimum(void) { return atomic_load(&log_minimum); }
static int s_log_is_loggable(int priority, const char *tag, int otherwise) {
  int minimum = atomic_load(&log_minimum);
  return priority >= (minimum == LOG_UNSET ? otherwise : minimum);
}
static int s_log_is_loggable_len(int priority, const char *tag, size_t n, int otherwise) { return s_log_is_loggable(priority, tag, otherwise); }

// ---------------------------------------------------------------- the environment
// App-scoped process environment shared by loaded ELF code (getenv, setenv, unsetenv, putenv, clearenv, environ) and
// Java's android.system.Os (OsEnv via ElfLoader JNI). Once initialized from Java's startup snapshot (ElfLoader.extracted
// -> OsEnv.attachNative), this never reads or mutates the host's live environ, so app changes stay away from simulator
// settings and cannot race with host threads calling setenv (such as native/linux/webview_linux.c's GTK thread).
// Defaults match what init gives every app process, which native code reads with no fallback (Skia's Android font
// manager opens getenv("ANDROID_ROOT") + "/fonts/" + each file of fonts.xml; DevicePaths maps /system/fonts).
typedef struct {
  char *kv;  // "NAME=VALUE"
  size_t name_len;
  int owned;  // 1 if heap-allocated by us, 0 if caller-owned (putenv)
} EnvEntry;

static pthread_mutex_t env_lock = PTHREAD_MUTEX_INITIALIZER;
static int env_initialized;
static EnvEntry *env_entries;
static char **app_environ;  // NULL-terminated table exposed as bionic's `environ`
static size_t env_len, env_cap;

// Keep recently retired heap entries and older app_environ pointer tables so concurrent native readers holding a
// pointer returned by getenv() or environ do not observe a freed buffer while keeping memory bounded under churn.
enum { ENV_RETIRED_CAP = 256 };
static char *env_retired[ENV_RETIRED_CAP];
static size_t env_retired_pos;
typedef struct RetiredEnvTable {
  struct RetiredEnvTable *next;
  char **table;
} RetiredEnvTable;
static RetiredEnvTable *env_retired_tables;

static void env_retire_kv(char *kv) {
  free(env_retired[env_retired_pos]);
  env_retired[env_retired_pos] = kv;
  env_retired_pos = (env_retired_pos + 1) % ENV_RETIRED_CAP;
}

static int env_grow_locked(size_t need) {
  if (need <= env_cap && app_environ) return 0;
  size_t cap = env_cap ? env_cap : 64;
  while (cap < need) cap *= 2;
  EnvEntry *ne = realloc(env_entries, cap * sizeof *ne);
  if (!ne) return -1;
  env_entries = ne;
  char **nt = malloc((cap + 1) * sizeof *nt);
  if (!nt) return -1;
  for (size_t i = 0; i < env_len; i++) nt[i] = env_entries[i].kv;
  nt[env_len] = NULL;
  if (app_environ) {
    RetiredEnvTable *rt = malloc(sizeof *rt);
    if (rt) {
      rt->table = app_environ;
      rt->next = env_retired_tables;
      env_retired_tables = rt;
    }
  }
  app_environ = nt;
  env_cap = cap;
  return 0;
}

static ssize_t env_find_locked(const char *name, size_t nlen) {
  for (size_t i = 0; i < env_len; i++) {
    if (env_entries[i].name_len == nlen && !memcmp(env_entries[i].kv, name, nlen)) return (ssize_t)i;
  }
  return -1;
}

static int env_put_raw_locked(char *entry, size_t nlen, int owned) {
  ssize_t idx = env_find_locked(entry, nlen);
  if (idx >= 0) {
    if (env_entries[idx].owned) env_retire_kv(env_entries[idx].kv);
    env_entries[idx] = (EnvEntry){entry, nlen, owned};
    app_environ[idx] = entry;
    return 0;
  }
  if (env_grow_locked(env_len + 1)) return -1;
  env_entries[env_len] = (EnvEntry){entry, nlen, owned};
  app_environ[env_len] = entry;
  app_environ[++env_len] = NULL;
  return 0;
}

static int env_put_locked(const char *name, size_t nlen, const char *value, int overwrite) {
  ssize_t idx = env_find_locked(name, nlen);
  if (idx >= 0 && !overwrite) return 0;
  size_t vlen = strlen(value);
  char *kv = malloc(nlen + 1 + vlen + 1);
  if (!kv) return -1;
  memcpy(kv, name, nlen);
  kv[nlen] = '=';
  memcpy(kv + nlen + 1, value, vlen + 1);
  if (idx >= 0) {
    if (env_entries[idx].owned) env_retire_kv(env_entries[idx].kv);
    env_entries[idx] = (EnvEntry){kv, nlen, 1};
    app_environ[idx] = kv;
    return 0;
  }
  if (env_grow_locked(env_len + 1)) {
    free(kv);
    return -1;
  }
  env_entries[env_len] = (EnvEntry){kv, nlen, 1};
  app_environ[env_len] = kv;
  app_environ[++env_len] = NULL;
  return 0;
}

static void env_remove_locked(const char *name, size_t nlen) {
  ssize_t idx = env_find_locked(name, nlen);
  if (idx < 0) return;
  if (env_entries[idx].owned) env_retire_kv(env_entries[idx].kv);
  size_t last = --env_len;
  if ((size_t)idx < last) {
    memmove(&env_entries[idx], &env_entries[idx + 1], (last - (size_t)idx) * sizeof *env_entries);
    memmove(&app_environ[idx], &app_environ[idx + 1], (last - (size_t)idx) * sizeof *app_environ);
  }
  app_environ[last] = NULL;
}

static void env_clear_locked(void) {
  for (size_t i = 0; i < env_len; i++) {
    if (env_entries[i].owned) env_retire_kv(env_entries[i].kv);
  }
  env_len = 0;
  if (app_environ) app_environ[0] = NULL;
}

// Standalone fallback when libelfloader is loaded outside the JVM (e.g. native-stubs-check.py). Inside apksim,
// ElfLoader.extracted calls OsEnv.attachNative -> nativeEnvInit first, so this never walks the host's live environ.
static void env_ensure_init_locked(void) {
  if (env_initialized) return;
  env_initialized = 1;
  if (env_grow_locked(64)) return;
#ifdef __APPLE__
  char ***ep = _NSGetEnviron();
  char **host = ep ? *ep : NULL;
#else
  extern char **environ;
  char **host = environ;
#endif
  if (host) {
    for (size_t i = 0; host[i]; i++) {
      const char *eq = strchr(host[i], '=');
      if (!eq || eq == host[i]) continue;
      char *copy = strdup(host[i]);
      if (!copy) break;
      if (env_put_raw_locked(copy, (size_t)(eq - host[i]), 1)) {
        free(copy);
        break;
      }
    }
  }
  env_put_locked("ANDROID_ROOT", 12, "/system", 1);
  env_put_locked("ANDROID_DATA", 12, "/data", 1);
  env_put_locked("ANDROID_STORAGE", 15, "/storage", 1);
}

static char *s_getenv(const char *name) {
  if (!name || !*name || strchr(name, '=')) return NULL;
  size_t nlen = strlen(name);
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  ssize_t idx = env_find_locked(name, nlen);
  char *val = idx >= 0 ? env_entries[idx].kv + nlen + 1 : NULL;
  pthread_mutex_unlock(&env_lock);
  return val;
}

static int s_setenv(const char *name, const char *value, int overwrite) {
  if (!name || !*name || strchr(name, '=') || !value) return fail(EINVAL);
  size_t nlen = strlen(name);
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  int r = env_put_locked(name, nlen, value, overwrite);
  pthread_mutex_unlock(&env_lock);
  return r ? fail(ENOMEM) : 0;
}

static int s_unsetenv(const char *name) {
  if (!name || !*name || strchr(name, '=')) return fail(EINVAL);
  size_t nlen = strlen(name);
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  env_remove_locked(name, nlen);
  pthread_mutex_unlock(&env_lock);
  return 0;
}

static int s_putenv(char *str) {
  if (!str || !*str || *str == '=') return fail(EINVAL);
  char *eq = strchr(str, '=');
  if (!eq) return s_unsetenv(str);
  size_t nlen = (size_t)(eq - str);
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  int r = env_put_raw_locked(str, nlen, 0);
  pthread_mutex_unlock(&env_lock);
  return r ? fail(ENOMEM) : 0;
}

static int s_clearenv(void) {
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  env_clear_locked();
  pthread_mutex_unlock(&env_lock);
  return 0;
}

static char *bytes_to_cstr(JNIEnv *env, jbyteArray arr) {
  jsize n = (*env)->GetArrayLength(env, arr);
  char *buf = malloc((size_t)n + 1);
  if (!buf) return NULL;
  if (n > 0) (*env)->GetByteArrayRegion(env, arr, 0, n, (jbyte *)buf);
  buf[n] = '\0';
  return buf;
}

JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeEnvInit(JNIEnv *env, jclass c, jbyteArray jpacked) {
  (void)c;
  jsize n = jpacked ? (*env)->GetArrayLength(env, jpacked) : 0;
  char *buf = n > 0 ? malloc((size_t)n) : NULL;
  if (n > 0 && !buf) return;
  if (n > 0) (*env)->GetByteArrayRegion(env, jpacked, 0, n, (jbyte *)buf);
  pthread_mutex_lock(&env_lock);
  env_initialized = 1;
  env_clear_locked();
  size_t count = 0;
  for (jsize i = 0; i < n; i++) {
    if (buf[i] == '\0') count++;
  }
  if (!env_grow_locked(count ? count : 1)) {
    jsize start = 0;
    for (jsize i = 0; i < n; i++) {
      if (buf[i] != '\0') continue;
      const char *entry = buf + start;
      size_t len = (size_t)(i - start);
      start = i + 1;
      const char *eq = memchr(entry, '=', len);
      if (!eq || eq == entry) continue;
      char *copy = malloc(len + 1);
      if (!copy) break;
      memcpy(copy, entry, len);
      copy[len] = '\0';
      if (env_put_raw_locked(copy, (size_t)(eq - entry), 1)) {
        free(copy);
        break;
      }
    }
  }
  pthread_mutex_unlock(&env_lock);
  free(buf);
}

JNIEXPORT jbyteArray JNICALL Java_dev_apksim_ElfLoader_nativeGetenv(JNIEnv *env, jclass c, jbyteArray jname) {
  (void)c;
  char *name = bytes_to_cstr(env, jname);
  if (!name) return NULL;
  if (!*name || strchr(name, '=')) {
    free(name);
    return NULL;
  }
  size_t nlen = strlen(name);
  char *copy = NULL;
  size_t vlen = 0;
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  ssize_t idx = env_find_locked(name, nlen);
  if (idx >= 0) {
    const char *val = env_entries[idx].kv + nlen + 1;
    vlen = strlen(val);
    copy = malloc(vlen ? vlen : 1);
    if (copy && vlen) memcpy(copy, val, vlen);
  }
  pthread_mutex_unlock(&env_lock);
  free(name);
  if (!copy) return NULL;
  jbyteArray out = (*env)->NewByteArray(env, (jsize)vlen);
  if (out && vlen > 0) (*env)->SetByteArrayRegion(env, out, 0, (jsize)vlen, (const jbyte *)copy);
  free(copy);
  return out;
}

JNIEXPORT jint JNICALL Java_dev_apksim_ElfLoader_nativeSetenv(
    JNIEnv *env, jclass c, jbyteArray jname, jbyteArray jvalue, jboolean overwrite) {
  (void)c;
  char *name = bytes_to_cstr(env, jname);
  char *value = bytes_to_cstr(env, jvalue);
  if (!name || !value) {
    free(name);
    free(value);
    return A_ENOMEM;
  }
  if (!*name || strchr(name, '=')) {
    free(name);
    free(value);
    return A_EINVAL;
  }
  size_t nlen = strlen(name);
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  int r = env_put_locked(name, nlen, value, overwrite ? 1 : 0);
  pthread_mutex_unlock(&env_lock);
  free(name);
  free(value);
  return r ? A_ENOMEM : 0;
}

JNIEXPORT jint JNICALL Java_dev_apksim_ElfLoader_nativeUnsetenv(JNIEnv *env, jclass c, jbyteArray jname) {
  (void)c;
  char *name = bytes_to_cstr(env, jname);
  if (!name) return A_ENOMEM;
  if (!*name || strchr(name, '=')) {
    free(name);
    return A_EINVAL;
  }
  size_t nlen = strlen(name);
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  env_remove_locked(name, nlen);
  pthread_mutex_unlock(&env_lock);
  free(name);
  return 0;
}

JNIEXPORT jbyteArray JNICALL Java_dev_apksim_ElfLoader_nativeEnviron(JNIEnv *env, jclass c) {
  (void)c;
  pthread_mutex_lock(&env_lock);
  env_ensure_init_locked();
  size_t total = 0;
  for (size_t i = 0; i < env_len; i++) total += strlen(env_entries[i].kv) + 1;
  char *buf = total ? malloc(total) : NULL;
  if (buf) {
    size_t at = 0;
    for (size_t i = 0; i < env_len; i++) {
      size_t len = strlen(env_entries[i].kv) + 1;
      memcpy(buf + at, env_entries[i].kv, len);
      at += len;
    }
  }
  pthread_mutex_unlock(&env_lock);
  if (!total) return (*env)->NewByteArray(env, 0);
  if (!buf) return NULL;
  jbyteArray out = (*env)->NewByteArray(env, (jsize)total);
  if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)total, (const jbyte *)buf);
  free(buf);
  return out;
}

// ---------------------------------------------------------------- the log
// A line native code logs (liblog, syslog, an abort's last words) goes to stderr at once, as "L/tag: message", and is
// kept for logcat with its time and thread: dev.apksim.AdbLog takes the lines (ElfLoader.nativeTakeLog) before it reads
// or adds one of its own. Kept from the first library on, as a tool reads what the app logged before it looked (Flutter's
// looks for its engine's "The Dart VM service is listening on"); the oldest go when nobody takes them. Nothing here
// calls into the VM: a library logs from threads it does not know, and while it holds what Java code may wait for.
typedef struct LogLine {
  struct LogLine *next;
  size_t size;  // of what follows, in memory and in nativeTakeLog's answer
  struct __attribute__((packed)) { int32_t size, priority; int64_t thread, nanos; int32_t tag, message; } head;
  char text[];  // the tag, the message
} LogLine;
enum { LOG_KEPT = 256 * 1024, LOG_PAYLOAD = 4068 };  // liblog's LOGGER_ENTRY_MAX_PAYLOAD: a longer message is cut
static LogLine *log_first, **log_end = &log_first;
static size_t log_size;
static pthread_mutex_t log_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t log_came = PTHREAD_COND_INITIALIZER;

static int64_t log_thread(void) {
  return bionic_gettid();
}

int bionic_log(int priority, const char *tag, const char *message) {
  int saved = errno;
  if (!tag) tag = "";
  if (!message) message = "";
  FILE *out = stderr;
#if defined(__linux__) && defined(__x86_64__)
  FILE *kept = atomic_load(&bionic_log_output);
  if (kept) out = kept;
#endif
  fprintf(out, "%c/%s: %s\n", priority >= 0 && priority < 8 ? "??VDIWEF"[priority] : '?', tag, message);
  size_t t = strnlen(tag, LOG_PAYLOAD - 3), n = strnlen(message, LOG_PAYLOAD - 3 - t);
  LogLine *l = malloc(sizeof *l + t + n);
  if (l) {
    struct timespec now;
    clock_gettime(CLOCK_REALTIME, &now);
    l->next = NULL;
    l->size = sizeof l->head + t + n;
    l->head.size = (int32_t)l->size;
    l->head.priority = priority;
    l->head.thread = log_thread();
    l->head.nanos = (int64_t)now.tv_sec * 1000000000 + now.tv_nsec;
    l->head.tag = (int32_t)t;
    l->head.message = (int32_t)n;
    memcpy(l->text, tag, t);
    memcpy(l->text + t, message, n);
    pthread_mutex_lock(&log_lock);
    *log_end = l;
    log_end = &l->next;
    log_size += l->size;
    while (log_size > LOG_KEPT) {
      LogLine *old = log_first;
      log_first = old->next;
      log_size -= old->size;
      free(old);
    }
    pthread_cond_signal(&log_came);
    pthread_mutex_unlock(&log_lock);
  }
  errno = saved;
  return 1;
}

// Every line kept, each as `head` and its text in this machine's byte order, or NULL. They are no longer kept.
JNIEXPORT jbyteArray JNICALL Java_dev_apksim_ElfLoader_nativeTakeLog(JNIEnv *env, jclass c) {
  (void)c;
  pthread_mutex_lock(&log_lock);
  LogLine *l = log_first;
  size_t size = log_size;
  log_first = NULL;
  log_end = &log_first;
  log_size = 0;
  pthread_mutex_unlock(&log_lock);
  if (!l) return NULL;
  jbyteArray out = (*env)->NewByteArray(env, (jsize)size);
  jsize at = 0;
  while (l) {
    LogLine *next = l->next;
    if (out) {
      (*env)->SetByteArrayRegion(env, out, at, sizeof l->head, (const jbyte *)&l->head);
      (*env)->SetByteArrayRegion(env, out, at + (jsize)sizeof l->head, (jsize)(l->size - sizeof l->head), (const jbyte *)l->text);
    }
    at += (jsize)l->size;
    free(l);
    l = next;
  }
  return out;
}

// Returns once a line is kept: AdbLog's thread waits here, so that a `logcat` that follows the log gets it at once.
JNIEXPORT void JNICALL Java_dev_apksim_ElfLoader_nativeAwaitLog(JNIEnv *env, jclass c) {
  (void)env;
  (void)c;
  pthread_mutex_lock(&log_lock);
  while (!log_first) pthread_cond_wait(&log_came, &log_lock);
  pthread_mutex_unlock(&log_lock);
}

// ---------------------------------------------------------------- the end of a thread
// pthread_cleanup_push and pop are calls in bionic's <pthread.h> (glibc's and macOS's are code of their own, whose handlers
// their pthread_exit runs). Android cannot cancel a thread, so a handler runs when pop says so, or when its thread ends by
// pthread_exit with it still pushed.
typedef struct Cleanup {  // __pthread_cleanup_t, in the caller's frame
  struct Cleanup *previous;
  void (*routine)(void *);
  void *arg;
} Cleanup;
static __thread Cleanup *cleanups;

static void s_cleanup_push(Cleanup *c, void (*routine)(void *), void *arg) {
  *c = (Cleanup){cleanups, routine, arg};
  cleanups = c;
}
static void s_cleanup_pop(Cleanup *c, int execute) {
  cleanups = c->previous;
  if (execute) c->routine(c->arg);
}
void bionic_pthread_exit(void *value) {
  while (cleanups) {
    Cleanup *c = cleanups;
    cleanups = c->previous;
    c->routine(c->arg);
  }
#ifdef __linux__
  leave_thread(value);
#endif
  pthread_exit(value);
}

// The number of another thread, as gettid gives it there; -1 when there is none.
static int s_pthread_gettid_np(pthread_t t) {
  if (!t) return -1;
#ifdef __APPLE__
  return (int)bionic_gettid_of(t);
#else
  if (pthread_equal(t, pthread_self())) return (int)bionic_gettid();
  // The kernel's clock of a thread has its number in it: ~number << 3, and the kind of clock.
  clockid_t clock;
  return pthread_getcpuclockid(t, &clock) ? -1 : (int)bionic_tid_swap((pid_t)~(clock >> 3));
#endif
}

// System properties. Native code has two here. The API level, which android_get_device_api_level also gives: a library
// that finds none may refuse to load (MapLibre's JNI_OnLoad then registers no methods). And a release's codename: without
// it the NDK's __builtin_available takes the device for a preview, which has every version. Any other name is
// absent: "" from __system_property_get, NULL from __system_property_find. The readers also take that NULL, which a
// caller should not pass them.
typedef struct { const char *name, *value; } Property;
static const Property properties[] = {{"ro.build.version.sdk", "37"}, {"ro.build.version.codename", "REL"}};
static const Property *s_system_property_find(const char *name) {
  for (size_t i = 0; name && i < sizeof properties / sizeof properties[0]; i++) {
    if (!strcmp(properties[i].name, name)) return &properties[i];
  }
  return NULL;
}
static int s_system_property_read(const Property *p, char *name, char *value) {
  const char *text = p ? p->value : "";
  if (name) strcpy(name, p ? p->name : "");  // the caller's PROP_NAME_MAX (32) and PROP_VALUE_MAX (92) bytes
  if (value) strcpy(value, text);
  return (int)strlen(text);
}
static int s_system_property_get(const char *name, char *value) {
  return s_system_property_read(s_system_property_find(name), NULL, value);
}
static void s_system_property_read_callback(const Property *p, void (*callback)(void *, const char *, const char *, uint32_t), void *cookie) {
  if (p && callback) callback(cookie, p->name, p->value, 0);
}

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
void *common_lookup(const char *name) {
  void *signals = signals_lookup(name);
  if (signals) return signals;
  if (!strcmp(name, "environ")) {
    pthread_mutex_lock(&env_lock);
    env_ensure_init_locked();
    pthread_mutex_unlock(&env_lock);
    return &app_environ;
  }
  static const Entry table[] = {
      E("dlopen", s_dlopen), E("dlsym", s_dlsym), E("dlvsym", s_dlvsym), E("dlclose", s_dlclose), E("dlerror", s_dlerror),
      E("__android_log_is_loggable", s_log_is_loggable), E("__android_log_is_loggable_len", s_log_is_loggable_len),
      E("__android_log_set_minimum_priority", s_log_set_minimum), E("__android_log_get_minimum_priority", s_log_get_minimum),
      E("getenv", s_getenv), E("setenv", s_setenv), E("unsetenv", s_unsetenv), E("putenv", s_putenv), E("clearenv", s_clearenv),
      E("__pthread_cleanup_push", s_cleanup_push), E("__pthread_cleanup_pop", s_cleanup_pop),
      E("pthread_exit", bionic_pthread_exit), E("pthread_gettid_np", s_pthread_gettid_np),
      E("__system_property_get", s_system_property_get), E("__system_property_find", s_system_property_find),
      E("__system_property_read", s_system_property_read), E("__system_property_read_callback", s_system_property_read_callback),
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  return NULL;
}

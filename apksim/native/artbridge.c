// The Android ELF loader and C library for the ART engine on a Mac (`--engine art --allow-native`): what jnibridge.c is
// for the other engine. The engine's own Java answers JNI, not HotSpot: its objects are not HotSpot's. So the JNIEnv that
// native code gets is a table of the stubs below, as are the functions of Android's that the engine keeps for itself
// (files, sockets, windows, GL: HostImports.java has the list). A stub saves the argument registers as AAPCS64 has them,
// which is also where a variadic function's are, and Java reads them there (ArmHost.enter). Everything else is bionic.c's.
//
// Each guest VM loads a copy of this library, so what is static here belongs to one VM. native.md "The ART engine".
#include <errno.h>
#include <jni.h>
#include <setjmp.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <malloc/malloc.h>
#include <sys/stat.h>
#include <unistd.h>

#include "elfloader.h"
#include "altstack.h"

static JavaVM *vm;
static jclass bridge;
static jmethodID enter_method, resolve_method, died_method, ended_method, tid_method, name_method;
static char search[1024];
const char *elf_search_dir(void) { return search; }

// ---------------------------------------------------------------- the calling thread

static __thread JNIEnv *t_env;
static __thread int t_tid;
static pthread_key_t end_key;
static pthread_once_t end_once = PTHREAD_ONCE_INIT;

// What is known of threads: the engine's number, which Java and /proc have too, once the thread has asked for its own; a
// name that another gave it before that.
typedef struct { pthread_t thread; long tid; char name[16]; } Known;
static Known *known, nobody;
static int known_count;
static pthread_mutex_t known_lock = PTHREAD_MUTEX_INITIALIZER;
static int known_at(pthread_t t) {  // with the lock
  for (int i = 0; i < known_count; i++) if (known[i].thread == t) return i;
  return -1;
}
static Known *known_make(pthread_t t) {
  int i = known_at(t);
  if (i >= 0) return known + i;
  if ((i = known_at(0)) < 0) {  // the place of one that has ended
    int count = known_count ? known_count * 2 : 64;
    Known *more = realloc(known, count * sizeof *more);
    if (!more) return &nobody;
    memset(more + known_count, 0, (count - known_count) * sizeof *more);
    i = known_count, known = more, known_count = count;
  }
  known[i] = (Known){.thread = t};
  return known + i;
}
// For a futex with priority inheritance (rawsyscalls.c): whether the thread whose number is in it is there.
int art_tid_lives(long tid) {
  int found = 0;
  pthread_mutex_lock(&known_lock);
  for (int i = 0; i < known_count && !found; i++) found = known[i].thread && known[i].tid == tid;
  pthread_mutex_unlock(&known_lock);
  return found;
}

// The thread's other destructors may still call JNI, so this one lets them go first: a key set again gets another round.
static __thread int t_attached;
static void thread_end(void *count) {
  if ((intptr_t)count < 3) {
    pthread_setspecific(end_key, (void *)((intptr_t)count + 1));
    return;
  }
  pthread_mutex_lock(&known_lock);
  int i = known_at(pthread_self());
  if (i >= 0) known[i].thread = 0;
  pthread_mutex_unlock(&known_lock);
  if (!t_attached) return;
  (*t_env)->CallStaticVoidMethod(t_env, bridge, ended_method);
  (*t_env)->ExceptionClear(t_env);
  (*vm)->DetachCurrentThread(vm);
  t_env = NULL;
}
static int end_key_error;
static void make_end_key(void) { end_key_error = pthread_key_create(&end_key, thread_end); }

// A thread native code made is attached at its first call into the engine, as a daemon: the VM does not wait for it.
static JNIEnv *env_here(void) {
  if (t_env) return t_env;
  if ((*vm)->GetEnv(vm, (void **)&t_env, JNI_VERSION_1_8) == JNI_OK) return t_env;
  pthread_once(&end_once, make_end_key);
  pthread_setspecific(end_key, (void *)1);
  char name[64] = "";
  pthread_getname_np(pthread_self(), name, sizeof name);
  pthread_mutex_lock(&known_lock);
  int i = known_at(pthread_self());
  if (i >= 0 && known[i].name[0]) strlcpy(name, known[i].name, sizeof name);
  pthread_mutex_unlock(&known_lock);
  JavaVMAttachArgs args = {JNI_VERSION_1_8, name[0] ? name : "Thread-native", NULL};
  t_env = NULL;
  if ((*vm)->AttachCurrentThreadAsDaemon(vm, (void **)&t_env, &args) != JNI_OK) {
    for (;;) pause();  // the VM is exiting: as HotSpot does with a thread that comes back from native code then
  }
  t_attached = 1;
  return t_env;
}

// Java checks its stack pointer against the thread's stack. What calls it from another (a coroutine's, or the small one
// that rawsyscalls.c answers an `svc` on) goes on to the thread's own: below the `svc`, or else half way down from where
// Java called native code, as what lies above may be the frames that switched to the coroutine.
typedef struct Pad { struct Pad *outer; jmp_buf at; } Pad;
static __thread Pad *t_pad;
static __thread uintptr_t t_svc;
void art_on_stack(void *argument, void (*fn)(void *), uintptr_t sp);
__asm__(
    ".text\n.p2align 2\n.private_extern _art_on_stack\n_art_on_stack:\n"
    "  stp x29, x30, [sp, #-16]!\n  mov x29, sp\n  mov sp, x2\n  blr x1\n  mov sp, x29\n  ldp x29, x30, [sp], #16\n  ret\n");
// A thread that the app gave a stack of its own: the code runs on that, and Java, which may need more, on the thread's.
void *art_run_on(void *(*fn)(void *), void *argument, uintptr_t sp) {
  return ((void *(*)(void *, void *(*)(void *), uintptr_t))art_on_stack)(argument, fn, sp & ~(uintptr_t)15);
}
static void on_java_stack(void (*fn)(void *), void *argument) {
  pthread_t self = pthread_self();
  uintptr_t here = (uintptr_t)__builtin_frame_address(0), top = (uintptr_t)pthread_get_stackaddr_np(self);
  uintptr_t low = top - pthread_get_stacksize_np(self), from = t_pad ? (uintptr_t)t_pad : top;
  if (here <= top && here > low) fn(argument);
  else art_on_stack(argument, fn, (t_svc <= top && t_svc > low ? t_svc - 256 : low + (from - low) / 2) & ~(uintptr_t)15);
}

static void ask_tid(void *unused) {
  JNIEnv *env = env_here();
  pthread_once(&end_once, make_end_key);
  if (!pthread_getspecific(end_key)) pthread_setspecific(end_key, (void *)1);
  t_tid = (*env)->CallStaticIntMethod(env, bridge, tid_method);
  pthread_mutex_lock(&known_lock);
  known_make(pthread_self())->tid = t_tid;
  pthread_mutex_unlock(&known_lock);
}
long art_gettid(void) {
  if (!t_tid) on_java_stack(ask_tid, NULL);
  return t_tid;
}
long art_gettid_of(pthread_t t) {
  if (pthread_equal(t, pthread_self())) return art_gettid();
  pthread_mutex_lock(&known_lock);
  int i = known_at(t);
  long found = i >= 0 && known[i].tid ? known[i].tid : -1;
  pthread_mutex_unlock(&known_lock);
  return found;
}

// A thread's name, which is the engine's too: Thread.setName and /proc have the same one. 0 or the host's errno.
typedef struct { long tid; const char *set; char *get; } Name;
static void ask_name(void *p) {
  Name *n = p;
  JNIEnv *env = env_here();
  jstring to = n->set ? (*env)->NewStringUTF(env, n->set) : NULL;
  jstring is = (*env)->CallStaticObjectMethod(env, bridge, name_method, (jint)n->tid, to);
  const char *text = is ? (*env)->GetStringUTFChars(env, is, NULL) : NULL;
  if (text && n->get) strlcpy(n->get, text, 16);
  if (text) (*env)->ReleaseStringUTFChars(env, is, text);
  (*env)->ExceptionClear(env);
  (*env)->DeleteLocalRef(env, is), (*env)->DeleteLocalRef(env, to);
}
int art_name_thread(pthread_t t, const char *name) {
  Name n = {art_gettid_of(t), name, NULL};
  if (pthread_equal(t, pthread_self())) pthread_setname_np(name);
  if (n.tid > 0) return on_java_stack(ask_name, &n), 0;
  pthread_mutex_lock(&known_lock);
  strlcpy(known_make(t)->name, name, 16);
  pthread_mutex_unlock(&known_lock);
  return 0;
}
int art_thread_name(pthread_t t, char *name) {
  Name n = {art_gettid_of(t), NULL, name};
  name[0] = 0;
  if (n.tid > 0) return on_java_stack(ask_name, &n), 0;
  pthread_mutex_lock(&known_lock);
  int i = known_at(t);
  if (i >= 0) strlcpy(name, known[i].name, 16);
  pthread_mutex_unlock(&known_lock);
  return name[0] ? 0 : pthread_getname_np(t, name, 16);
}

// ---------------------------------------------------------------- Java calling native code

// Where a call of Java's into native code began. A Java exception that must end native code (the app exits, or did what a
// phone ends the process for) goes back there: between it and here are frames of the app's libraries only.

uint64_t art_invoke(void *fn, const uint64_t *x, uint64_t *v, const uint64_t *stack, long words);
__asm__(
    ".text\n.p2align 2\n.private_extern _art_invoke\n_art_invoke:\n"
    "  stp x29, x30, [sp, #-32]!\n  mov x29, sp\n  str x2, [sp, #16]\n"
    "  mov x16, x0\n  mov x17, x1\n  mov x9, x2\n"
    "  cbz x4, 2f\n  add x10, x4, #1\n  and x10, x10, #~1\n  sub sp, sp, x10, lsl #3\n  mov x11, sp\n"
    "1:\n  ldr x12, [x3], #8\n  str x12, [x11], #8\n  subs x4, x4, #1\n  b.ne 1b\n"
    "2:\n  ldp d0, d1, [x9]\n  ldp d2, d3, [x9, #16]\n  ldp d4, d5, [x9, #32]\n  ldp d6, d7, [x9, #48]\n"
    "  ldp x0, x1, [x17]\n  ldp x2, x3, [x17, #16]\n  ldp x4, x5, [x17, #32]\n  ldp x6, x7, [x17, #48]\n"
    "  blr x16\n"
    "  mov sp, x29\n  ldr x9, [sp, #16]\n  str d0, [x9]\n  ldp x29, x30, [sp], #32\n  ret\n");

// registers: x0 to x7, then the low halves of v0 to v7. The floating result is left in v0's place.
JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_call0(JNIEnv *env, jclass c, jlong fn, jlong registers, jlong stack, jint words) {
  if (!jt_alt_ready) jt_alt_install();
  t_env = env;
  Pad pad;
  pad.outer = t_pad;
  if (_setjmp(pad.at)) {
    t_pad = pad.outer;
    return 0;  // with the exception pending
  }
  t_pad = &pad;
  uint64_t *r = (uint64_t *)registers;
  uint64_t result = art_invoke((void *)fn, r, r + 8, (const uint64_t *)stack, words);
  t_pad = pad.outer;
  return (jlong)result;
}

// ---------------------------------------------------------------- native code calling Java

// As the stubs lay it out. HostBridge's constants are these offsets.
typedef struct {
  uint64_t x[8];       // 0
  uint8_t q[8][16];    // 64
  uint64_t x29, x30;   // 192
  uint64_t x8, error;  // 208: a system call's number; Android's errno, in and out
  uint64_t sp, pad;    // 224: the caller's stack pointer, where arguments past the registers are
} Frame;
_Static_assert(sizeof(Frame) == 240, "the stubs' frame");
enum { STUBS = 4608, SYSCALL = 264 };  // 0: JNIEnv's 234 functions; 256: JavaVM's 8; 264: a system call; 512: imports

static void leave_native(JNIEnv *env) __attribute__((noreturn));
static void leave_native(JNIEnv *env) {
  if (t_pad) _longjmp(t_pad->at, 1);
  // A thread of native code's own: there is no Java to go back to. The engine reports it as the thread's uncaught exception.
  jthrowable error = (*env)->ExceptionOccurred(env);
  (*env)->ExceptionClear(env);
  (*env)->CallStaticVoidMethod(env, bridge, died_method, error);
  (*env)->ExceptionClear(env);
  (*env)->DeleteLocalRef(env, error);
  pthread_exit(NULL);
}

typedef struct Upcall { long index; Frame *frame; } Upcall;
static void upcall(void *p) {
  Upcall *u = p;
  long index = u->index;
  Frame *f = u->frame;
  JNIEnv *env = env_here();
  f->error = (uint64_t)*bionic_errno_location();
  (*env)->CallStaticVoidMethod(env, bridge, enter_method, (jint)index, (jlong)f);
  if ((*env)->ExceptionCheck(env)) leave_native(env);
  bionic_errno_restore(bionic_errno_to_host((int)f->error), (int)f->error);
}

__attribute__((used)) void art_upcall(long index, Frame *f) {
  Upcall u = {index, f};
  on_java_stack(upcall, &u);
}

#define STR_IMPL(x) #x
#define STR(x) STR_IMPL(x)
__asm__(
    ".text\n.p2align 2\n_art_common:\n"
    "  sub sp, sp, #240\n"
    "  stp x0, x1, [sp, #0]\n  stp x2, x3, [sp, #16]\n  stp x4, x5, [sp, #32]\n  stp x6, x7, [sp, #48]\n"
    "  stp q0, q1, [sp, #64]\n  stp q2, q3, [sp, #96]\n  stp q4, q5, [sp, #128]\n  stp q6, q7, [sp, #160]\n"
    "  stp x29, x30, [sp, #192]\n  str x8, [sp, #208]\n  add x9, sp, #240\n  str x9, [sp, #224]\n"
    "  add x29, sp, #192\n  mov x0, x16\n  mov x1, sp\n  bl _art_upcall\n"
    "  ldp x0, x1, [sp, #0]\n  ldr q0, [sp, #64]\n  ldp x29, x30, [sp, #192]\n  add sp, sp, #240\n  ret\n"
    ".p2align 2\n.private_extern _art_stubs\n_art_stubs:\n"
    ".set i, 0\n.rept 4608\n  mov x16, #i\n  b _art_common\n.set i, i+1\n.endr\n");
extern char art_stubs[];

JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_stub0(JNIEnv *env, jclass c, jint index) {
  return index >= 0 && index < STUBS ? (jlong)(art_stubs + 8 * (long)index) : 0;
}

// ---------------------------------------------------------------- what an import is

// ask: ART_FIRST, before bionic.c is asked: the engine's own function or variable, NULL if bionic.c should answer, or
// ART_NONE if nothing may; ART_LAST, after it: the engine's, or NULL.
enum { ART_FIRST, ART_LAST };
#define ART_NONE ((void *)-1L)
typedef struct { const char *name; int ask; void *found; } Import;
static void ask_import(void *p) {
  Import *i = p;
  JNIEnv *env = env_here();
  // An import may be looked up while an exception is on its way (a constructor's): JNI allows no call then.
  jthrowable before = (*env)->ExceptionOccurred(env);
  if (before) (*env)->ExceptionClear(env);
  jstring text = (*env)->NewStringUTF(env, i->name);
  jlong found = text ? (*env)->CallStaticLongMethod(env, bridge, resolve_method, text, (jint)i->ask) : 0;
  if ((*env)->ExceptionCheck(env)) (*env)->ExceptionClear(env), found = 0;
  (*env)->DeleteLocalRef(env, text);
  if (before) (*env)->Throw(env, before), (*env)->DeleteLocalRef(env, before);
  i->found = (void *)found;
}
static void *resolve(const char *name, int ask) {
  Import i = {name, ask, NULL};
  on_java_stack(ask_import, &i);
  return i.found;
}

typedef void *(*Mmap)(void *, size_t, int, int, int, off_t);
typedef int (*Range)(void *, size_t, int);
static _Atomic(Mmap) engine_mmap, own_mmap;
static _Atomic(Range) engine_munmap, engine_msync;

// Mappings of what the engine keeps in Java arrays (files, shared memory). Their end and msync go to it.
enum { SHARED = 1024 };
static struct { uintptr_t at; size_t size; } shared_maps[SHARED];
static _Atomic int shared_count;
static pthread_mutex_t shared_lock = PTHREAD_MUTEX_INITIALIZER;
// Which of them [at, at + n) has something of: none, all of one, a part of one, or something outside as well.
enum { APART, WHOLE, PART, ACROSS };
static int in_shared(void *at, size_t n) {
  if (!atomic_load(&shared_count)) return APART;
  uintptr_t from = (uintptr_t)at, page = (uintptr_t)getpagesize() - 1, to = from + n;
  if (to < from) to = UINTPTR_MAX;
  int found = APART;
  pthread_mutex_lock(&shared_lock);
  for (int i = 0; i < SHARED && !found; i++) {
    uintptr_t base = shared_maps[i].at, used = base + ((shared_maps[i].size + 4095) & ~4095UL), end = (base + shared_maps[i].size + page) & ~page;
    if (!base || to <= base || from >= end) continue;
    found = from == base && to >= used && to <= end ? WHOLE : from >= base && to <= end ? PART : ACROSS;
  }
  pthread_mutex_unlock(&shared_lock);
  return found;
}
JNIEXPORT jboolean JNICALL Java_dev_apksim_art_HostBridge_shared0(JNIEnv *env, jclass c, jlong base, jlong size) {
  int on = size > 0;
  int done = 0;
  pthread_mutex_lock(&shared_lock);
  for (int i = 0; i < SHARED && !done; i++) {
    if (shared_maps[i].at != (on ? 0 : (uintptr_t)base)) continue;
    shared_maps[i].at = on ? (uintptr_t)base : 0;
    shared_maps[i].size = (size_t)size;
    atomic_fetch_add(&shared_count, on ? 1 : -1);
    done = 1;
  }
  pthread_mutex_unlock(&shared_lock);
  return (jboolean)done;
}

static int fail_with(int host) { bionic_set_errno(host); return -1; }
static void *art_mmap(void *a, size_t n, int prot, int flags, int fd, off_t off) {
  if (flags & 0x10 && in_shared(a, n)) return fail_with(ENOMEM), MAP_FAILED;  // MAP_FIXED over one
  return (flags & 0x20 ? atomic_load(&own_mmap) : atomic_load(&engine_mmap))(a, n, prot, flags, flags & 0x20 ? -1 : fd, off);
}
// The engine copies a whole mapping at each call, so all of it stays readable and writable until all of it goes: a part
// that the app unmaps or protects stays as it is.
static int art_munmap(void *a, size_t n) {
  switch (in_shared(a, n)) {
    case WHOLE: return atomic_load(&engine_munmap)(a, n, 0);
    case PART: return (uintptr_t)a & 4095 || !n ? fail_with(EINVAL) : 0;
    case ACROSS: return fail_with(EINVAL);
  }
  return munmap(a, n) ? fail_with(errno) : 0;
}
static int art_msync(void *a, size_t n, int flags) {
  return in_shared(a, n) ? atomic_load(&engine_msync)(a, n, flags) : 0;
}
static _Atomic(Range) own_mprotect, own_madvise;
static int art_mprotect(void *a, size_t n, int prot) {
  if (!in_shared(a, n)) return atomic_load(&own_mprotect)(a, n, prot);
  return prot & PROT_EXEC ? fail_with(EACCES) : (uintptr_t)a & 4095 ? fail_with(EINVAL) : 0;
}
static int art_madvise(void *a, size_t n, int advice) { return in_shared(a, n) ? 0 : atomic_load(&own_madvise)(a, n, advice); }

void *bionic_own_lookup(const char *name);  // bionic.c's, with its errno
void *bionic_lookup(const char *name) {
  if (!strcmp(name, "mmap") || !strcmp(name, "mmap64")) {
    if (!atomic_load(&own_mmap)) atomic_store(&own_mmap, (Mmap)bionic_own_lookup("mmap"));
    if (!atomic_load(&engine_mmap)) atomic_store(&engine_mmap, (Mmap)resolve("mmap", ART_LAST));
    return (void *)art_mmap;
  }
  if (!strcmp(name, "munmap")) {
    if (!atomic_load(&engine_munmap)) atomic_store(&engine_munmap, (Range)resolve(name, ART_LAST));
    return (void *)art_munmap;
  }
  if (!strcmp(name, "msync")) {
    if (!atomic_load(&engine_msync)) atomic_store(&engine_msync, (Range)resolve(name, ART_LAST));
    return (void *)art_msync;
  }
  if (!strcmp(name, "mprotect")) {
    if (!atomic_load(&own_mprotect)) atomic_store(&own_mprotect, (Range)bionic_own_lookup(name));
    return (void *)art_mprotect;
  }
  if (!strcmp(name, "madvise")) {
    if (!atomic_load(&own_madvise)) atomic_store(&own_madvise, (Range)bionic_own_lookup(name));
    return (void *)art_madvise;
  }
  void *p = resolve(name, ART_FIRST);
  if (p == ART_NONE) return NULL;
  if (!p) p = bionic_own_lookup(name);
  return p ? p : resolve(name, ART_LAST);
}

// A system call that code makes itself, by arm64 Linux's number. What has to do with memory, threads, time and signals is
// rawsyscalls.c's (0 here); the rest is the engine's, as the C library's function of that name is.
int art_syscall(long n, const long *arguments, long *answer) {
  switch (n) {
    case 93: case 94: case 96: case 98: case 99: case 101: case 113: case 114: case 115: case 122: case 123: case 124:
    case 129: case 130: case 131: case 132: case 133: case 134: case 135: case 136: case 137: case 138: case 139: case 165: case 167: case 168:
    case 172: case 178: case 215: case 216: case 220: case 226: case 227: case 228: case 229: case 232: case 233: case 240:
    case 270: case 271: case 278: case 283: case 435: return 0;
    case 222: if (arguments[3] & 0x20) return 0;
  }
  Frame f = {.x8 = (uint64_t)n};
  for (int i = 0; i < 6; i++) f.x[i] = (uint64_t)arguments[i];
  int android = *bionic_errno_location(), host = errno;
  art_upcall(SYSCALL, &f);
  bionic_errno_restore(host, android);
  *answer = (long)f.x[0];
  return 1;
}

// The same for an `svc`, made with its stack pointer at sp. After it art_raw_done.
int art_raw_syscall(long n, long *x, uintptr_t sp) {
  t_svc = sp;
  long answer;
  if (!art_syscall(n, x, &answer)) return 0;
  x[0] = answer;
  return 1;
}
void art_raw_done(void) { t_svc = 0; }

// ---------------------------------------------------------------- what this library leaves out

// GL, EGL, windows, bitmaps, assets and loopers are the engine's, and shared memory's maps too.
int nativegl_available(void) { return 0; }
int nativegl_binds(const char *name) { return 0; }
int nativegl_load(void) { return 1; }  // libflutter.so is not refused: it draws with the engine's EGL
const char *nativegl_problem(void) { return ""; }
int gles_has(const char *name) { return 0; }
int gles_current(void) { return 0; }
int gles_stand_in(void) { return 0; }
void *gles_target(const char *name, GlesCall *call) { return NULL; }
int gles_enter(const GlesCall *call, uint64_t *x, const uint64_t *stack, uint64_t *out) { return 0; }
void gles_unlock(void) {}
int sharedmem_limit(int fd, size_t length, int prot) { return PROT_READ | PROT_WRITE | PROT_EXEC; }
int sharedmem_seals(int fd) { return -EINVAL; }
int aaudio_enabled(void) { return 0; }

// ---------------------------------------------------------------- the engine's other questions

// This copy of the library, its app's libraries and the app itself make thread keys, of which a process has about 500, and
// a closed VM's stay. Android lets an app have 128.
enum { KEYS = 160 };
static int keys_left(void) {
  pthread_key_t keys[KEYS];
  int n = 0;
  while (n < KEYS && !pthread_key_create(&keys[n], NULL)) n++;
  for (int i = 0; i < n; i++) pthread_key_delete(keys[i]);
  return n == KEYS;
}

JNIEXPORT void JNICALL Java_dev_apksim_art_HostBridge_start0(JNIEnv *env, jclass c, jstring dir, jboolean move) {
  if (keys_left()) pthread_once(&end_once, make_end_key);
  else end_key_error = EAGAIN;
  if (end_key_error) {
    jclass type = (*env)->FindClass(env, "java/lang/IllegalStateException");
    if (type) (*env)->ThrowNew(env, type, "this process has too few thread keys left");
    return;
  }
  (*env)->GetJavaVM(env, &vm);
  bridge = (*env)->NewGlobalRef(env, c);
  if (!(enter_method = (*env)->GetStaticMethodID(env, c, "enter", "(IJ)V")) ||
      !(resolve_method = (*env)->GetStaticMethodID(env, c, "resolve", "(Ljava/lang/String;I)J")) ||
      !(died_method = (*env)->GetStaticMethodID(env, c, "died", "(Ljava/lang/Throwable;)V")) ||
      !(ended_method = (*env)->GetStaticMethodID(env, c, "ended", "()V")) ||
      !(tid_method = (*env)->GetStaticMethodID(env, c, "tid", "()I")) ||
      !(name_method = (*env)->GetStaticMethodID(env, c, "name", "(ILjava/lang/String;)Ljava/lang/String;"))) return;
  const char *text = (*env)->GetStringUTFChars(env, dir, NULL);
  strlcpy(search, text, sizeof search);
  elf_set_search_dir(text);
  (*env)->ReleaseStringUTFChars(env, dir, text);
  elf_set_move_shared_data(move);
}

// One loader per guest. Like its modules, names passed to dladdr stay valid for the process lifetime.
// Populated before the first load, then read-only even on a library's own threads.
typedef struct SplitLibrary { struct SplitLibrary *next; const char *file; char path[]; } SplitLibrary;
static SplitLibrary *splits;
JNIEXPORT void JNICALL Java_dev_apksim_art_HostBridge_splitLibrary(JNIEnv *env, jobject self, jstring path) {
  const char *text = (*env)->GetStringUTFChars(env, path, NULL);
  if (!text) return;
  size_t n = strlen(text) + 1;
  SplitLibrary *lib = malloc(sizeof *lib + n);
  if (lib) {
    memcpy(lib->path, text, n);
    const char *slash = strrchr(lib->path, '/');
    lib->file = slash ? slash + 1 : lib->path;
    lib->next = splits;
    splits = lib;
  }
  (*env)->ReleaseStringUTFChars(env, path, text);
}
const char *art_library_path(const char *file) {
  for (SplitLibrary *lib = splits; lib; lib = lib->next) if (!strcmp(file, lib->file)) return lib->path;
  return file;
}

// Called as native code is (call0): a library's initializers run in here.
static Module *load_here(const char *path, char *error, size_t size) { return elf_load(path, error, size); }
JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_loader0(JNIEnv *env, jclass c) { return (jlong)load_here; }

JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_symbol0(JNIEnv *env, jclass c, jlong module, jstring name) {
  const char *text = (*env)->GetStringUTFChars(env, name, NULL);
  void *p = module == -1 ? bionic_lookup(text) : module ? elf_find_in_group((Module *)module, text) : elf_find_global(text);
  (*env)->ReleaseStringUTFChars(env, name, text);
  return (jlong)p;
}

// "libname.so+0x123 (symbol+4)" for an address in a library, else null.
JNIEXPORT jstring JNICALL Java_dev_apksim_art_HostBridge_where0(JNIEnv *env, jclass c, jlong address) {
  Module *m = elf_module_for((const void *)address);
  if (!m) return NULL;
  struct { const char *file; void *base; const char *symbol; void *at; } info = {0};
  static int (*_Atomic find)(const void *, void *);
  if (!atomic_load(&find)) atomic_store(&find, bionic_own_lookup("dladdr"));
  if (find) find((const void *)address, &info);
  char text[600];
  int n = snprintf(text, sizeof text, "%.127s+0x%lx", m->name, (unsigned long)((uintptr_t)address - m->base));
  if (info.symbol) snprintf(text + n, sizeof text - (size_t)n, " (%.400s+%ld)", info.symbol, (long)((char *)address - (char *)info.at));
  return (*env)->NewStringUTF(env, text);
}

// For /proc/self/maps: a line of "start end rwx name offset fileEnd" for each segment.
JNIEXPORT jstring JNICALL Java_dev_apksim_art_HostBridge_maps0(JNIEnv *env, jclass c) {
  typedef struct { uint32_t type, flags; uint64_t offset, vaddr, paddr, filesz, memsz, align; } Phdr;
  size_t room = 65536, n = 0;
  char *out = malloc(room);
  if (!out) return NULL;
  out[0] = 0;
  for (Module *m = elf_modules(); m; m = m->next) {
    const Phdr *ph = m->phdr;
    for (int i = 0; i < m->phnum; i++) {
      if (ph[i].type != 1) continue;
      if (room - n < 300) {
        char *more = realloc(out, room * 2);
        if (!more) break;
        out = more, room *= 2;
      }
      uintptr_t from = (m->base + ph[i].vaddr) & ~4095UL, to = (m->base + ph[i].vaddr + ph[i].memsz + 4095) & ~4095UL;
      uintptr_t backed = ph[i].filesz ? (m->base + ph[i].vaddr + ph[i].filesz + 4095) & ~4095UL : from;
      n += (size_t)snprintf(out + n, room - n, "%lx %lx %c%c%c %.127s %lx %lx\n", from, to, ph[i].flags & 4 ? 'r' : '-',
                            ph[i].flags & 2 ? 'w' : '-', ph[i].flags & 1 ? 'x' : '-', m->name, (uintptr_t)ph[i].offset & ~4095UL, backed);
    }
  }
  jstring r = (*env)->NewStringUTF(env, out);
  free(out);
  return r;
}

// Why the loader would refuse a library, or NULL. Asked for every one of an APK's before any of its code runs.
int elf_refuses(const char *path, char *why, size_t size);
JNIEXPORT jstring JNICALL Java_dev_apksim_art_HostBridge_refuses0(JNIEnv *env, jclass c, jstring path) {
  char why[1000] = "";
  const char *text = (*env)->GetStringUTFChars(env, path, NULL);
  int refused = elf_refuses(text, why, sizeof why);
  (*env)->ReleaseStringUTFChars(env, path, text);
  return refused ? (*env)->NewStringUTF(env, why) : NULL;
}

// Memory that native code may free, and the other way about.
JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_malloc0(JNIEnv *env, jclass c, jlong size, jlong alignment) {
  void *p = NULL;
  size_t n = size ? (size_t)size : 1;
  // Zeroed, as the interpreter's memory is: the engine writes strings and structures without their last zeros.
  if (alignment <= 16) p = calloc(1, n);
  else if (posix_memalign(&p, (size_t)alignment, n)) p = NULL;
  else memset(p, 0, n);
  return (jlong)p;
}
JNIEXPORT void JNICALL Java_dev_apksim_art_HostBridge_free0(JNIEnv *env, jclass c, jlong p) { free((void *)p); }
JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_size0(JNIEnv *env, jclass c, jlong p) { return (jlong)malloc_size((void *)p); }

JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_map0(JNIEnv *env, jclass c, jlong hint, jlong size, jboolean fixed) {
  void *p = mmap((void *)hint, (size_t)size, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON | (fixed ? MAP_FIXED : 0), -1, 0);
  return p == MAP_FAILED ? -1 : (jlong)p;
}
JNIEXPORT jboolean JNICALL Java_dev_apksim_art_HostBridge_protect0(JNIEnv *env, jclass c, jlong base, jlong size, jint prot) {
  return !mprotect((void *)base, (size_t)size, prot);
}
JNIEXPORT jboolean JNICALL Java_dev_apksim_art_HostBridge_unmap0(JNIEnv *env, jclass c, jlong base, jlong size) {
  return !munmap((void *)base, (size_t)size);
}
JNIEXPORT jlong JNICALL Java_dev_apksim_art_HostBridge_address0(JNIEnv *env, jclass c, jobject buffer) {
  return (jlong)(*env)->GetDirectBufferAddress(env, buffer);
}
JNIEXPORT jobject JNICALL Java_dev_apksim_art_HostBridge_buffer0(JNIEnv *env, jclass c, jlong address, jlong size) {
  return (*env)->NewDirectByteBuffer(env, (void *)address, size);
}

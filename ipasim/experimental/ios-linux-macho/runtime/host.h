// The ELF host's own declarations.
#ifndef HOST_H
#define HOST_H
#include <pthread.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#include "apx.h"

// ---- Host symbol tables: names as a Mach-O import spells them (leading underscore) ----
typedef struct { const char *name; void *addr; } ApxSym;
#define X(n) {"_" #n, (void *)n},
extern const ApxSym apx_syms_objc[], apx_syms_libc[], apx_syms_dispatch[], apx_syms_eh[], apx_syms_system[], apx_syms_cxx[],
    apx_syms_sockets[], apx_syms_kqueue[], apx_syms_terminal[], apx_syms_libs[];

// A Darwin va_list is a pointer to 8-byte slots, which is AAPCS64's stack area with no registers left.
#ifdef __aarch64__
static inline void apx_to_va(va_list *out, char *ap) {
  struct { void *stack, *gr_top, *vr_top; int gr_offs, vr_offs; } v = {ap, NULL, NULL, 0, 0};
  _Static_assert(sizeof v == sizeof(va_list), "AAPCS64 va_list");
  memcpy(out, &v, sizeof v);
}
#endif

// ---- Mach-O images (macho.c) ----
typedef struct { uint8_t *addr; size_t size; } ApxSect;
typedef struct ApxImage {
  char *path;
  const char *name;           // last component of path
  bool is_app;                // from the app's bundle, not ours
  uint8_t *base;              // where min_vm is mapped
  uint64_t min_vm, vm_size;
  intptr_t slide;             // address = vmaddr + slide
  const uint8_t *exports;     // export trie
  size_t exports_size;
  uint64_t entryoff;
  uint8_t *text;              // __TEXT (entryoff and init offsets are relative to it)
  uint64_t text_size;
  const uint8_t *symtab, *strtab;  // in the file mapping, for backtraces
  uint32_t nsyms, strsize, first_ext, next_ext;  // next_ext: how many others can see, from first_ext on
  const uint8_t *indirect;    // which symbol each stub stands for
  uint32_t nindirect;
  struct { uint32_t first, count; } stubs[4];
  int nstubs;
  struct ApxImage *deps[256];
  const char *dep_names[256]; // as the image spells them; for messages
  int ndeps, gnu_cxx;         // gnu_cxx: libstdc++ is dependency number..., 0: not needed
  ApxSect classlist, nlclslist, catlist, catlist2, nlcatlist, protolist, protorefs, selrefs, imageinfo;
  ApxSect mod_init, init_offsets, tlv, tlv_data, tlv_bss;
  ApxSect unwind_info, eh_frame;
  size_t tlv_size;
  pthread_key_t tlv_key;
  bool initialized;
} ApxImage;

extern ApxImage *apx_images[256];
extern int apx_image_count;
extern ApxImage *apx_main_image;  // the app's executable, once loaded

// Loads a dylib or executable and what it needs; exits the process with a message when it cannot run here.
ApxImage *apx_image_load(const char *path, bool is_app);
void apx_image_run_initializers(ApxImage *img);
void apx_kit_open(const char *framework);  // /System/Library/Frameworks/NAME.framework/NAME, where it is a library of its own
ApxImage *apx_image_open(const char *path, bool load, char *why, size_t cap);  // dlopen; NULL and the reason
ApxImage *apx_image_at(const void *pc, const char **symbol, const uint8_t **start);  // dladdr
void *apx_image_section(ApxImage *img, const char *segment, const char *section, unsigned long *size);  // getsectiondata
void *apx_image_export(ApxImage *img, const char *symbol);
void *apx_sqlite(const char *name);  // libs.c
bool apx_metal_class(const char *name);  // whether Metal's library was loaded now because of this name
void *apx_gl_stub(const char *name);  // gles.c
void *apx_find_symbol(const char *symbol);  // frameworks, host, then the app; NULL if nowhere
bool apx_swift_keys_in_place(void);  // libc.c
void apx_fail(int code, const char *fmt, ...) __attribute__((noreturn, format(printf, 2, 3)));
extern int apx_argc;
extern char **apx_argv;
extern char **environ;

// ---- Objective-C (objc.c) ----
typedef struct ObjcClass ObjcClass;
typedef void *id;
typedef const char *SEL;
void apx_objc_init(void);
void apx_objc_add_image(ApxImage *img);   // registers classes, categories, protocols and selectors
void apx_objc_run_loads(ApxImage *img);   // +load
SEL sel_registerName(const char *name);
ObjcClass *objc_lookUpClass(const char *name);
// A class of Objective-C that is part of a type's name in Swift: a stand-in if it is not here, since Swift makes no such type without it,
// and what needs one, as the continuation of a call with a completion handler, ends without a word.
ObjcClass *apx_class_in_type(const char *name);
void *apx_class_symbol(const char *name, bool meta);  // a class the frameworks lack: a stand-in that logs its use
id objc_retain(id obj);
void objc_release(id obj);
int apx_try_retain(id obj);  // 0: its last reference is gone. Whoever calls it keeps the memory from going meanwhile
id objc_autorelease(id obj);
void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *token);
void *_Block_copy(const void *block);
void _Block_release(const void *block);
id class_createInstance(ObjcClass *cls, size_t extra);
ObjcClass *objc_allocateClassPair(ObjcClass *super, const char *name, size_t extra);
void objc_registerClassPair(ObjcClass *cls);
int class_addMethod(ObjcClass *cls, SEL sel, void *imp, const char *types);
int class_respondsToSelector(ObjcClass *cls, SEL sel);
ObjcClass *class_getSuperclass(ObjcClass *cls);
ObjcClass *object_getClass(id obj);
const char *object_getClassName(id obj);
id object_dispose(id obj);
extern void *objc_msgSend(id self, SEL sel, ...);
typedef struct { void *isa; int flags, reserved; void (*invoke)(void *, ...); void *descriptor; } ApxBlock;
#define CALL_BLOCK(b) ((void (*)(void *))((ApxBlock *)(b))->invoke)(b)

// ---- Exceptions (eh.c) ----
void *apx_ehtype_symbol(const char *name);  // _OBJC_EHTYPE_$_NAME, for an image that expects it of the frameworks
// Calls fn(a, b), which may not throw past here: such an exception ends the process, as libdispatch does on iOS.
void apx_callout(void *fn, void *a, size_t b);  // msgsend.S
void apx_eh_use_cxx(ApxImage *lib);  // libc++ was loaded: exceptions are its own from here on

// ---- What C++ needs of the system (cxx.c) ----
void apx_exit_begins(int code);  // the first half of exit(); apx_exit() is the other
void apx_exit_handlers(void);  // what a normal exit runs first: thread_local destructors, then atexit's, newest first
void apx_images_added(void);   // tells _dyld_register_func_for_add_image's callbacks
ApxImage *apx_image_by_index(uint32_t i);  // in dyld's order, the app's executable first
int apx_wide_mask(int c, unsigned long mask);   // the ctype bits of a character past ASCII, in the current locale
int apx_wide_lower(int c), apx_wide_upper(int c);

// ---- Signals (system.c) ----
void apx_signals_init(void);  // on the main thread, which gets a stack for handlers here
// pthread_create for the app's threads, which get their maker's signal mask and may be sent signals from the start.
int apx_thread_create(pthread_t *thread, const pthread_attr_t *attr, void *(*fn)(void *), void *arg);

// ---- The app's wall clock (clock.c) ----
int64_t apx_wall_ns(void);      // since 1970; may stand still, and may go back
struct timespec apx_wall(void);  // the same
bool apx_clock_moved(void);     // it is not the machine's
char *apx_clock_option(const char *words);
char *apx_clock_command(int argc, char **argv);
void apx_clock_resume(void);
// After a change: what waits for a date looks at the clock again.
void apx_dispatch_clock_changed(void);  // dispatch.c
void apx_queues_clock_changed(void);    // kqueue.c

// ---- Main loop and GCD (dispatch.c) ----
enum ApxPending { APX_IDLE, APX_QUEUED, APX_TIMER_DUE };
enum ApxPending apx_loop_pending(double horizon);
void apx_dispatch_init(void);  // after the frameworks are loaded: needs NSObject
void apx_watch_again(void);    // a socket was asked to connect or to listen, so its sources wait for it now

// ---- Sockets (sockets.c) ----
int apx_queue_copied(int fd, int copy);  // kqueue.c, likewise
void apx_queue_closing(int fd);  // kqueue.c, before a close
int sh_close(int fd);            // libc.c
int apx_socket_copied(int fd, int copy);  // after a dup of fd: the limit of its datagrams goes for the copy too, which it returns

// ---- Thunks (thunks.c): executable stubs that carry one pointer ----
void *apx_thunk_block(void *block);        // an IMP that calls the block with (self, args...)
void *apx_thunk_block_get(void *imp);      // the block of such an IMP, or NULL
void *apx_thunk_block_take(void *imp);     // the same, and the IMP must not be called again
void *apx_thunk_missing(const char *name);  // a function that logs name as a gap and returns 0
void apx_missing_called(const char *name);  // what such a function does

// ---- The system that apps are told they are on ----
#define APX_IOS_VERSION "17.0"
enum { APX_IOS_MAJOR = 17, APX_IOS_MINOR = 0 };  // or, by the parameter iosVersion, the least that the app is for

// ---- What an app in Swift lacks (macho.c) ----
const char *apx_absent_at(const void *slot);  // the Swift symbol for which this pointer of an app is 0, or NULL
const char *apx_constant_called(const void *pc);  // the name of a missing constant that is called as a function, or NULL
const char *apx_missing_at(const void *address);  // the symbol that has this address for want of a real one, or NULL
char *apx_swift_name(const char *symbol);         // as it is in the source, malloc'd

// ---- Gaps, crashes (main.c) ----
// uitest.c, beside what apx.h has of it
void apx_target_add(const char *identifier, const char *path);  // before the tests start, both strings live through the run
// The side of the app under test: `answer` gives what a command says, malloc'd, and `over` ends the process. fd: the channel, lock: of the folder
// `data`, which the tests keep. 0, or it cannot be.
int apx_under_test(int fd, int lock, const char *data, char *(*answer)(const char *line, bool *over), void (*over)(const char *why));
// results.c, beside what apx.h has of it
int apx_report_running(void);  // a test began, and has not ended
char *apx_find_tests(const char *dir);  // the one NAME.xctest that this is or that is in it, malloc'd, or NULL
char *apx_gaps_text(void);  // malloc'd, one per line
void apx_install_crash_handler(void);
// As the app sees them.
typedef struct {
  int32_t dev; uint16_t mode, nlink; uint64_t ino; uint32_t uid, gid; int32_t rdev;
  struct timespec atime, mtime, ctime, birth;
  int64_t size, blocks; int32_t blksize; uint32_t flags, gen; int32_t spare; int64_t qspare[2];
} DarwinStat;
typedef struct { uint64_t ino, seekoff; uint16_t reclen, namlen; uint8_t type; char name[1024]; } DarwinDirent;
// Whether that file is marked as one that must not change, with errno set for it. grows: it is only written to at its end. dir -2: the current folder.
bool apx_locked(int dir, const char *path, bool grows);
#endif

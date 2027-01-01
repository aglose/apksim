// What the checks of tests/host.py share: the kit's root class (MiniKit.m) and CHECK.
#include <dispatch/dispatch.h>
#include <objc/NSObject.h>
#include <objc/message.h>
#include <objc/objc-internal.h>
#include <objc/runtime.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

@interface NSString : NSObject - (const char *)UTF8String; - (unsigned long)length; @end
#define SOURCE(kind) ((dispatch_source_type_t)&_dispatch_source_type_##kind)

static _Atomic int failed, passed;
#define CHECK(...) do { if (__VA_ARGS__) passed++; else { failed++; printf("FAIL %s:%d %s\n", __func__, __LINE__, #__VA_ARGS__); } } while (0)
static inline double now_ms(void) { return (double)clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e6; }
static inline void done(void) {
  printf("host check: %d passed, %d failed\n", passed, failed);
  fflush(stdout);
  exit(failed ? 1 : 0);
}
static inline BOOL crash_wanted(const char *kind) { const char *v = getenv("HOSTCHECK_CRASH"); return v && !strcmp(v, kind); }

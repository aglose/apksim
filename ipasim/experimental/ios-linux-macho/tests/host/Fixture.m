// A UIApplicationMain that runs the methods of an app built by Xcode (../../fixtures) and throws out of each at its first
// message, then its second, and so on: exceptions through code whose unwind information Apple's compiler and linker wrote.
#include <objc/objc-internal.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "apx.h"
@interface NSObject { Class isa; } + (id)new; - (id)autorelease; @end
__attribute__((objc_exception)) @interface NSException : NSObject @end
static int left;
static int answer(id self, SEL sel, ApxCallFrame *f) {
  if (!left--) @throw [[NSException new] autorelease];
  memset(f->x, 0, 16);
  return 1;
}
// Whether the method returned (0) or threw (1); 2 when it threw and a register that it had saved was not restored.
static __attribute__((noinline)) int attempt(void *imp, id object, SEL sel, long a, double p) {
  long b = a, c = a, d = a, e = a, f = a, g = a, h = a;
  double q = p, r = p, s = p, t = p, u = p, v = p, w = p;
  int threw = 0;
  __asm__ volatile("" : "+r"(b), "+r"(c), "+r"(d), "+r"(e), "+r"(f), "+r"(g), "+r"(h), "+w"(q), "+w"(r), "+w"(s), "+w"(t), "+w"(u), "+w"(v), "+w"(w));
  ApxCallFrame frame = {.x = {(uint64_t)object, (uint64_t)sel_getName(sel)}};
  @try { apx_invoke(imp, &frame, 0); } @catch (NSException *x) { threw = 1; }
  return threw && (b != a || c != a || d != a || e != a || f != a || g != a || h != a || q != p || r != p || s != p || t != p || u != p || v != p || w != p) ? 2 : threw;
}
int UIApplicationMain(int argc, char **argv, id principal, id delegate) {
  unsigned classes, methods, threw = 0, returned = 0, bad = 0;
  Class *all = objc_copyClassList(&classes);
  apx_set_forward_handler(answer);
  for (unsigned i = 0; i < classes; i++) {
    const char *name = class_getName(all[i]);
    if (!strstr(name, "Delegate") && !strstr(name, "Controller")) continue;
    Method *list = class_copyMethodList(all[i], &methods);
    for (unsigned k = 0; k < methods; k++) {
      const char *sel = sel_getName(method_getName(list[k]));
      if (*sel == '.') continue;
      for (int n = 0, r = 1; r && n < 5000; n++) {
        left = 1 << 30;
        id object = [all[i] new];
        left = n;
        r = attempt((void *)method_getImplementation(list[k]), object, method_getName(list[k]), n * 77, n * 0.5);
        threw += r == 1;
        bad += r == 2;
        returned += !r;
      }
    }
  }
  printf("fixture: %u exceptions, %u methods returned, %u lost a register\n", threw, returned, bad);
  fflush(stdout);
  exit(0);
}

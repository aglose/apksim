#ifndef APX_OBJC_OBJC_AUTO_H
#define APX_OBJC_OBJC_AUTO_H
#include <objc/objc.h>
// The garbage collector that the Mac had once: its functions do nothing, as in Apple's header.
enum {
  OBJC_RATIO_COLLECTION = 0,
  OBJC_GENERATIONAL_COLLECTION = 1,
  OBJC_FULL_COLLECTION = 2,
  OBJC_EXHAUSTIVE_COLLECTION = 3
};
static __inline__ void objc_collect(unsigned long options) {}
static __inline__ BOOL objc_collectingEnabled(void) { return NO; }
static __inline__ void objc_startCollectorThread(void) {}
static __inline__ void objc_clear_stack(unsigned long options) {}
static __inline__ BOOL objc_is_finalized(void *ptr) { return NO; }
static __inline__ void objc_finalizeOnMainThread(Class cls) {}
#endif

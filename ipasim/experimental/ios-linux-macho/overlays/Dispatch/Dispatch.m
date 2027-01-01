// The protocols of dispatch sources: Swift casts a source to the one of its kind, so the class has to have them all.
#include <objc/NSObject.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>

#define KINDS(X) X(_mach_send) X(_mach_recv) X(_memorypressure) X(_proc) X(_read) X(_signal) X(_timer) X(_data_add) X(_data_or) \
  X(_data_replace) X(_vnode) X(_write)
@protocol OS_dispatch_source <NSObject> @end
#define DECLARE(kind) @protocol OS_dispatch_source##kind <OS_dispatch_source> @end
KINDS(DECLARE)

__attribute__((constructor)) static void adopt(void) {
  Class source = objc_lookUpClass("OS_dispatch_source");
  if (!source) return;
  class_addProtocol(source, @protocol(OS_dispatch_source));
#define ADOPT(kind) class_addProtocol(source, @protocol(OS_dispatch_source##kind));
  KINDS(ADOPT)
}

void _swift_dispatch_source_create_abort(void) {
  fprintf(stderr, "Fatal error: dispatch_source_create returned NULL, invalid parameters passed to dispatch_source_create\n");
  abort();
}

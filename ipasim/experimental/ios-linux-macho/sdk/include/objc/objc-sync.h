#ifndef APX_OBJC_OBJC_SYNC_H
#define APX_OBJC_OBJC_SYNC_H
#include <objc/objc.h>
// What @synchronized calls. Swift's core library was built with these very types.
__BEGIN_DECLS
int objc_sync_enter(id _Nonnull obj);
int objc_sync_exit(id _Nonnull obj);
__END_DECLS
enum { OBJC_SYNC_SUCCESS = 0, OBJC_SYNC_NOT_OWNING_THREAD_ERROR = -1 };
#endif

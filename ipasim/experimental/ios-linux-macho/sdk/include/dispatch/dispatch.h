#ifndef APX_DISPATCH_DISPATCH_H
#define APX_DISPATCH_DISPATCH_H
#include <fcntl.h>
#include <os/object.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <sys/cdefs.h>
#include <sys/qos.h>
#include <sys/types.h>
#include <time.h>
#include <unistd.h>
// Objects: classes for Swift, whose names the overlay's API notes give (DispatchQueue), protocols for Objective-C.
#if OS_OBJECT_SWIFT3
#define APX_DISPATCH_DECL_FROM(name, super) \
  @interface OS_##name : OS_##super \
  - (instancetype)init __attribute__((unavailable)); \
  @end \
  typedef OS_##name *name##_t
APX_DISPATCH_DECL_FROM(dispatch_object, object);
#elif defined(__OBJC__)
#define APX_DISPATCH_DECL_FROM(name, super) @protocol OS_##name <OS_##super> @end typedef id<OS_##name> name##_t
@protocol OS_dispatch_object @end
typedef id<OS_dispatch_object> dispatch_object_t;
#else
#define APX_DISPATCH_DECL_FROM(name, super) typedef struct name##_s *name##_t
typedef void *dispatch_object_t;
#endif
#define APX_DISPATCH_DECL(name) APX_DISPATCH_DECL_FROM(name, dispatch_object)
APX_DISPATCH_DECL(dispatch_queue);
APX_DISPATCH_DECL(dispatch_group);
APX_DISPATCH_DECL(dispatch_semaphore);
APX_DISPATCH_DECL(dispatch_source);
APX_DISPATCH_DECL(dispatch_data);
APX_DISPATCH_DECL(dispatch_queue_attr);
APX_DISPATCH_DECL(dispatch_io);
#if OS_OBJECT_SWIFT3
APX_DISPATCH_DECL_FROM(dispatch_queue_global, dispatch_queue);
APX_DISPATCH_DECL_FROM(dispatch_queue_serial, dispatch_queue);
APX_DISPATCH_DECL_FROM(dispatch_queue_main, dispatch_queue_serial);
APX_DISPATCH_DECL_FROM(dispatch_queue_concurrent, dispatch_queue);
// A source is of the class and, by its type, of one of these protocols.
@protocol OS_dispatch_source <NSObject> @end
@interface OS_dispatch_source () <OS_dispatch_source>
@end
#define APX_DISPATCH_SOURCE(type) \
  @protocol OS_dispatch_source_##type <OS_dispatch_source> @end \
  @interface OS_dispatch_source () <OS_dispatch_source_##type> \
  @end
APX_DISPATCH_SOURCE(data_add)
APX_DISPATCH_SOURCE(data_or)
APX_DISPATCH_SOURCE(data_replace)
APX_DISPATCH_SOURCE(mach_send)
APX_DISPATCH_SOURCE(mach_recv)
APX_DISPATCH_SOURCE(memorypressure)
APX_DISPATCH_SOURCE(proc)
APX_DISPATCH_SOURCE(read)
APX_DISPATCH_SOURCE(signal)
APX_DISPATCH_SOURCE(timer)
APX_DISPATCH_SOURCE(vnode)
APX_DISPATCH_SOURCE(write)
#else
typedef dispatch_queue_t dispatch_queue_global_t, dispatch_queue_main_t, dispatch_queue_serial_t, dispatch_queue_concurrent_t;
#endif
typedef void (^dispatch_block_t)(void);
typedef void (*dispatch_function_t)(void *_Nullable);
typedef uint64_t dispatch_time_t;
typedef intptr_t dispatch_once_t;
typedef qos_class_t dispatch_qos_class_t;
typedef long dispatch_queue_priority_t;
typedef int dispatch_fd_t;
typedef const struct dispatch_source_type_s *dispatch_source_type_t;
#define DISPATCH_TIME_NOW 0ull
#define DISPATCH_TIME_FOREVER (~0ull)
#define NSEC_PER_SEC 1000000000ull
#define NSEC_PER_MSEC 1000000ull
#define NSEC_PER_USEC 1000ull
#define USEC_PER_SEC 1000000ull
#define MSEC_PER_SEC 1000ull
#define DISPATCH_QUEUE_PRIORITY_HIGH 2
#define DISPATCH_QUEUE_PRIORITY_DEFAULT 0
#define DISPATCH_QUEUE_PRIORITY_LOW (-2)
#define DISPATCH_QUEUE_PRIORITY_BACKGROUND (-32768)
#define DISPATCH_QUEUE_SERIAL ((dispatch_queue_attr_t)0)
#ifdef __OBJC__
#define APX_DISPATCH_GLOBAL(type, object) ((__bridge type)(void *)&(object))
#else
#define APX_DISPATCH_GLOBAL(type, object) ((type)(void *)&(object))
#endif
#define DISPATCH_QUEUE_CONCURRENT APX_DISPATCH_GLOBAL(dispatch_queue_attr_t, _dispatch_queue_attr_concurrent)
#define DISPATCH_SOURCE_TYPE_TIMER (&_dispatch_source_type_timer)
#define DISPATCH_SOURCE_TYPE_DATA_ADD (&_dispatch_source_type_data_add)
#define DISPATCH_SOURCE_TYPE_DATA_OR (&_dispatch_source_type_data_or)
#define DISPATCH_SOURCE_TYPE_DATA_REPLACE (&_dispatch_source_type_data_replace)
#define DISPATCH_SOURCE_TYPE_READ (&_dispatch_source_type_read)
#define DISPATCH_SOURCE_TYPE_WRITE (&_dispatch_source_type_write)
#define DISPATCH_SOURCE_TYPE_VNODE (&_dispatch_source_type_vnode)
#define DISPATCH_SOURCE_TYPE_SIGNAL (&_dispatch_source_type_signal)
#define DISPATCH_SOURCE_TYPE_MEMORYPRESSURE (&_dispatch_source_type_memorypressure)
#define DISPATCH_SOURCE_TYPE_PROC (&_dispatch_source_type_proc)
#define DISPATCH_SOURCE_TYPE_MACH_RECV (&_dispatch_source_type_mach_recv)
#define DISPATCH_SOURCE_TYPE_MACH_SEND (&_dispatch_source_type_mach_send)
#define DISPATCH_VNODE_DELETE 0x1
#define DISPATCH_VNODE_WRITE 0x2
#define DISPATCH_VNODE_EXTEND 0x4
#define DISPATCH_VNODE_ATTRIB 0x8
#define DISPATCH_VNODE_LINK 0x10
#define DISPATCH_VNODE_RENAME 0x20
#define DISPATCH_VNODE_REVOKE 0x40
#define DISPATCH_VNODE_FUNLOCK 0x100
#define DISPATCH_MACH_SEND_DEAD 0x1
#define DISPATCH_MEMORYPRESSURE_NORMAL 0x01
#define DISPATCH_MEMORYPRESSURE_WARN 0x02
#define DISPATCH_MEMORYPRESSURE_CRITICAL 0x04
#define DISPATCH_PROC_EXIT 0x80000000
#define DISPATCH_PROC_FORK 0x40000000
#define DISPATCH_PROC_EXEC 0x20000000
#define DISPATCH_PROC_SIGNAL 0x08000000
#define DISPATCH_TIMER_STRICT 0x1
#define DISPATCH_WALLTIME_NOW (~1ull)
#define DISPATCH_TARGET_QUEUE_DEFAULT NULL
#define DISPATCH_CURRENT_QUEUE_LABEL NULL
#define DISPATCH_APPLY_AUTO NULL
#define DISPATCH_QUEUE_SERIAL_WITH_AUTORELEASE_POOL \
  dispatch_queue_attr_make_with_autorelease_frequency(DISPATCH_QUEUE_SERIAL, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM)
#define DISPATCH_QUEUE_CONCURRENT_WITH_AUTORELEASE_POOL \
  dispatch_queue_attr_make_with_autorelease_frequency(DISPATCH_QUEUE_CONCURRENT, DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM)
typedef enum : unsigned long {
  DISPATCH_AUTORELEASE_FREQUENCY_INHERIT = 0,
  DISPATCH_AUTORELEASE_FREQUENCY_WORK_ITEM = 1,
  DISPATCH_AUTORELEASE_FREQUENCY_NEVER = 2,
} dispatch_autorelease_frequency_t;
#if defined(__cplusplus)
typedef unsigned long dispatch_block_flags_t;  // so that flags can be combined without a cast
enum : unsigned long {
#else
typedef enum : unsigned long {
#endif
  DISPATCH_BLOCK_BARRIER = 0x1,
  DISPATCH_BLOCK_DETACHED = 0x2,
  DISPATCH_BLOCK_ASSIGN_CURRENT = 0x4,
  DISPATCH_BLOCK_NO_QOS_CLASS = 0x8,
  DISPATCH_BLOCK_INHERIT_QOS_CLASS = 0x10,
  DISPATCH_BLOCK_ENFORCE_QOS_CLASS = 0x20,
#if defined(__cplusplus)
};
#else
} dispatch_block_flags_t;
#endif
#define DISPATCH_NOESCAPE __attribute__((noescape))
#ifdef __OBJC__
#define DISPATCH_RETURNS_RETAINED __attribute__((ns_returns_retained))
#define APX_DISPATCH_RETURNS_AUTORELEASED __attribute__((ns_returns_autoreleased))
#else
#define DISPATCH_RETURNS_RETAINED
#define APX_DISPATCH_RETURNS_AUTORELEASED
#endif
#pragma clang assume_nonnull begin
__BEGIN_DECLS
extern struct dispatch_queue_s _dispatch_main_q;
extern struct dispatch_queue_attr_s { char apx_opaque[64]; } _dispatch_queue_attr_concurrent;
extern const struct dispatch_source_type_s { char apx_opaque[64]; } _dispatch_source_type_timer, _dispatch_source_type_data_add,
    _dispatch_source_type_data_or, _dispatch_source_type_data_replace, _dispatch_source_type_read, _dispatch_source_type_write,
    _dispatch_source_type_vnode, _dispatch_source_type_signal, _dispatch_source_type_memorypressure, _dispatch_source_type_proc,
    _dispatch_source_type_mach_recv, _dispatch_source_type_mach_send;

// Queues
#define dispatch_get_main_queue() APX_DISPATCH_GLOBAL(dispatch_queue_main_t, _dispatch_main_q)
dispatch_queue_global_t dispatch_get_global_queue(intptr_t identifier, uintptr_t flags) APX_DISPATCH_RETURNS_AUTORELEASED;
dispatch_queue_t dispatch_get_current_queue(void) __attribute__((deprecated)) APX_DISPATCH_RETURNS_AUTORELEASED
    __attribute__((availability(swift, unavailable)));
dispatch_queue_attr_t dispatch_queue_attr_make_with_qos_class(dispatch_queue_attr_t _Nullable attr, dispatch_qos_class_t qos_class,
                                                              int relative_priority);
dispatch_queue_attr_t dispatch_queue_attr_make_initially_inactive(dispatch_queue_attr_t _Nullable attr);
dispatch_queue_attr_t dispatch_queue_attr_make_with_autorelease_frequency(dispatch_queue_attr_t _Nullable attr,
                                                                          dispatch_autorelease_frequency_t frequency);
dispatch_queue_t dispatch_queue_create(const char *_Nullable label, dispatch_queue_attr_t _Nullable attr) DISPATCH_RETURNS_RETAINED;
dispatch_queue_t dispatch_queue_create_with_target(const char *_Nullable label, dispatch_queue_attr_t _Nullable attr,
                                                   dispatch_queue_t _Nullable target)
    __asm__("_dispatch_queue_create_with_target$V2") DISPATCH_RETURNS_RETAINED;
const char *dispatch_queue_get_label(dispatch_queue_t _Nullable queue);
dispatch_qos_class_t dispatch_queue_get_qos_class(dispatch_queue_t queue, int *_Nullable relative_priority_ptr);
void dispatch_queue_set_specific(dispatch_queue_t queue, const void *key, void *_Nullable context,
                                 dispatch_function_t _Nullable destructor);
void *_Nullable dispatch_queue_get_specific(dispatch_queue_t queue, const void *key);
void *_Nullable dispatch_get_specific(const void *key);
void dispatch_async(dispatch_queue_t queue, dispatch_block_t block);
void dispatch_async_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_sync(dispatch_queue_t queue, DISPATCH_NOESCAPE dispatch_block_t block);
void dispatch_sync_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_async_and_wait(dispatch_queue_t queue, DISPATCH_NOESCAPE dispatch_block_t block);
void dispatch_async_and_wait_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_barrier_async(dispatch_queue_t queue, dispatch_block_t block);
void dispatch_barrier_async_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_barrier_sync(dispatch_queue_t queue, DISPATCH_NOESCAPE dispatch_block_t block);
void dispatch_barrier_sync_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_barrier_async_and_wait(dispatch_queue_t queue, DISPATCH_NOESCAPE dispatch_block_t block);
void dispatch_barrier_async_and_wait_f(dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_after(dispatch_time_t when, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_after_f(dispatch_time_t when, dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_apply(size_t iterations, dispatch_queue_t _Nullable queue, DISPATCH_NOESCAPE void (^block)(size_t iteration));
void dispatch_apply_f(size_t iterations, dispatch_queue_t _Nullable queue, void *_Nullable context,
                      void (*work)(void *_Nullable context, size_t iteration));
void dispatch_assert_queue(dispatch_queue_t queue) __asm__("_dispatch_assert_queue$V2");
void dispatch_assert_queue_not(dispatch_queue_t queue) __asm__("_dispatch_assert_queue_not$V2");
void dispatch_assert_queue_barrier(dispatch_queue_t queue);
void dispatch_main(void) __attribute__((noreturn));
void dispatch_once(dispatch_once_t *predicate, DISPATCH_NOESCAPE dispatch_block_t block)
    __attribute__((availability(swift, unavailable, message = "Use lazily initialized globals instead")));
void dispatch_once_f(dispatch_once_t *predicate, void *_Nullable context, dispatch_function_t function)
    __attribute__((availability(swift, unavailable, message = "Use lazily initialized globals instead")));
dispatch_time_t dispatch_time(dispatch_time_t when, int64_t delta);
dispatch_time_t dispatch_walltime(const struct timespec *_Nullable when, int64_t delta);

// Any object
void dispatch_resume(dispatch_object_t object);
void dispatch_suspend(dispatch_object_t object);
void dispatch_activate(dispatch_object_t object);
void dispatch_set_target_queue(dispatch_object_t object, dispatch_queue_t _Nullable queue);
void dispatch_set_context(dispatch_object_t object, void *_Nullable context);
void *_Nullable dispatch_get_context(dispatch_object_t object);
void dispatch_set_finalizer_f(dispatch_object_t object, dispatch_function_t _Nullable finalizer);

// Groups and semaphores
dispatch_group_t dispatch_group_create(void) DISPATCH_RETURNS_RETAINED;
void dispatch_group_async(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_group_async_f(dispatch_group_t group, dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
void dispatch_group_enter(dispatch_group_t group);
void dispatch_group_leave(dispatch_group_t group);
void dispatch_group_notify(dispatch_group_t group, dispatch_queue_t queue, dispatch_block_t block);
void dispatch_group_notify_f(dispatch_group_t group, dispatch_queue_t queue, void *_Nullable context, dispatch_function_t work);
intptr_t dispatch_group_wait(dispatch_group_t group, dispatch_time_t timeout);
dispatch_semaphore_t dispatch_semaphore_create(intptr_t value) DISPATCH_RETURNS_RETAINED;
intptr_t dispatch_semaphore_wait(dispatch_semaphore_t dsema, dispatch_time_t timeout);
intptr_t dispatch_semaphore_signal(dispatch_semaphore_t dsema);

// Sources
dispatch_source_t dispatch_source_create(dispatch_source_type_t type, uintptr_t handle, uintptr_t mask,
                                         dispatch_queue_t _Nullable queue) DISPATCH_RETURNS_RETAINED;
void dispatch_source_set_timer(dispatch_source_t source, dispatch_time_t start, uint64_t interval, uint64_t leeway);
void dispatch_source_set_event_handler(dispatch_source_t source, dispatch_block_t _Nullable handler);
void dispatch_source_set_event_handler_f(dispatch_source_t source, dispatch_function_t _Nullable handler);
void dispatch_source_set_cancel_handler(dispatch_source_t source, dispatch_block_t _Nullable handler);
void dispatch_source_set_cancel_handler_f(dispatch_source_t source, dispatch_function_t _Nullable handler);
void dispatch_source_set_registration_handler(dispatch_source_t source, dispatch_block_t _Nullable handler);
void dispatch_source_cancel(dispatch_source_t source);
intptr_t dispatch_source_testcancel(dispatch_source_t source);
void dispatch_source_merge_data(dispatch_source_t source, uintptr_t value);
uintptr_t dispatch_source_get_data(dispatch_source_t source);
uintptr_t dispatch_source_get_handle(dispatch_source_t source);
uintptr_t dispatch_source_get_mask(dispatch_source_t source);

// Blocks that can be cancelled and waited for
dispatch_block_t dispatch_block_create(dispatch_block_flags_t flags, dispatch_block_t block) DISPATCH_RETURNS_RETAINED;
dispatch_block_t dispatch_block_create_with_qos_class(dispatch_block_flags_t flags, dispatch_qos_class_t qos_class,
                                                      int relative_priority, dispatch_block_t block) DISPATCH_RETURNS_RETAINED;
void dispatch_block_perform(dispatch_block_flags_t flags, DISPATCH_NOESCAPE dispatch_block_t block);
void dispatch_block_cancel(dispatch_block_t block);
void dispatch_block_notify(dispatch_block_t block, dispatch_queue_t queue, dispatch_block_t notification_block);
intptr_t dispatch_block_testcancel(dispatch_block_t block);
intptr_t dispatch_block_wait(dispatch_block_t block, dispatch_time_t timeout);

// Bytes in pieces
typedef bool (^dispatch_data_applier_t)(dispatch_data_t region, size_t offset, const void *buffer, size_t size);
extern struct dispatch_data_s { char apx_opaque[64]; } _dispatch_data_empty;
extern const dispatch_block_t _dispatch_data_destructor_free, _dispatch_data_destructor_munmap;
#define dispatch_data_empty APX_DISPATCH_GLOBAL(dispatch_data_t, _dispatch_data_empty)
#define DISPATCH_DATA_DESTRUCTOR_DEFAULT NULL
#define DISPATCH_DATA_DESTRUCTOR_FREE (_dispatch_data_destructor_free)
#define DISPATCH_DATA_DESTRUCTOR_MUNMAP (_dispatch_data_destructor_munmap)
dispatch_data_t dispatch_data_create(const void *buffer, size_t size, dispatch_queue_t _Nullable queue,
                                     dispatch_block_t _Nullable destructor) DISPATCH_RETURNS_RETAINED;
size_t dispatch_data_get_size(dispatch_data_t data);
dispatch_data_t dispatch_data_create_map(dispatch_data_t data, const void *_Nullable *_Nullable buffer_ptr, size_t *_Nullable size_ptr)
    DISPATCH_RETURNS_RETAINED;
dispatch_data_t dispatch_data_create_concat(dispatch_data_t data1, dispatch_data_t data2) DISPATCH_RETURNS_RETAINED;
dispatch_data_t dispatch_data_create_subrange(dispatch_data_t data, size_t offset, size_t length) DISPATCH_RETURNS_RETAINED;
dispatch_data_t dispatch_data_copy_region(dispatch_data_t data, size_t location, size_t *offset_ptr) DISPATCH_RETURNS_RETAINED;
bool dispatch_data_apply(dispatch_data_t data, DISPATCH_NOESCAPE dispatch_data_applier_t applier);

// Reading and writing files and sockets
typedef unsigned long dispatch_io_type_t, dispatch_io_close_flags_t, dispatch_io_interval_flags_t;
typedef void (^dispatch_io_handler_t)(bool done, dispatch_data_t _Nullable data, int error);
#define DISPATCH_IO_STREAM 0
#define DISPATCH_IO_RANDOM 1
#define DISPATCH_IO_STOP 0x1
#define DISPATCH_IO_STRICT_INTERVAL 0x1
void dispatch_read(dispatch_fd_t fd, size_t length, dispatch_queue_t queue, void (^handler)(dispatch_data_t data, int error));
void dispatch_write(dispatch_fd_t fd, dispatch_data_t data, dispatch_queue_t queue,
                    void (^handler)(dispatch_data_t _Nullable data, int error));
dispatch_io_t dispatch_io_create(dispatch_io_type_t type, dispatch_fd_t fd, dispatch_queue_t queue,
                                 void (^cleanup_handler)(int error)) DISPATCH_RETURNS_RETAINED;
dispatch_io_t dispatch_io_create_with_path(dispatch_io_type_t type, const char *path, int oflag, mode_t mode,
                                                     dispatch_queue_t queue, void (^cleanup_handler)(int error))
    DISPATCH_RETURNS_RETAINED;
dispatch_io_t dispatch_io_create_with_io(dispatch_io_type_t type, dispatch_io_t io, dispatch_queue_t queue,
                                                   void (^cleanup_handler)(int error)) DISPATCH_RETURNS_RETAINED;
void dispatch_io_read(dispatch_io_t channel, off_t offset, size_t length, dispatch_queue_t queue, dispatch_io_handler_t io_handler);
void dispatch_io_write(dispatch_io_t channel, off_t offset, dispatch_data_t data, dispatch_queue_t queue,
                       dispatch_io_handler_t io_handler);
void dispatch_io_close(dispatch_io_t channel, dispatch_io_close_flags_t flags);
void dispatch_io_barrier(dispatch_io_t channel, dispatch_block_t barrier);
dispatch_fd_t dispatch_io_get_descriptor(dispatch_io_t channel);
void dispatch_io_set_high_water(dispatch_io_t channel, size_t high_water);
void dispatch_io_set_low_water(dispatch_io_t channel, size_t low_water);
void dispatch_io_set_interval(dispatch_io_t channel, uint64_t interval, dispatch_io_interval_flags_t flags);
#if defined(__OBJC__) && !OS_OBJECT_SWIFT3  // the overlay's own shims call them
#if __has_feature(objc_arc)
#define APX_DISPATCH_COUNTED __attribute__((unavailable("ARC counts dispatch objects")))
#endif
#endif
#ifndef APX_DISPATCH_COUNTED
#define APX_DISPATCH_COUNTED
#endif
void dispatch_retain(dispatch_object_t object) APX_DISPATCH_COUNTED;
void dispatch_release(dispatch_object_t object) APX_DISPATCH_COUNTED;
__END_DECLS
#pragma clang assume_nonnull end
#endif

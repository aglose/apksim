#ifndef APX_OS_LOG_H
#define APX_OS_LOG_H
#include <os/object.h>
#include <stdbool.h>
#include <stdint.h>
#include <sys/cdefs.h>
#if OS_OBJECT_SWIFT3
OS_OBJECT_DECL_CLASS(os_log);
#elif defined(__OBJC__)
@protocol OS_os_log @end
typedef id<OS_os_log> os_log_t;
#else
typedef struct os_log_s *os_log_t;
#endif
#ifdef __OBJC__
#define APX_OS_LOG_GLOBAL(object) ((__bridge os_log_t)(void *)&(object))
#else
#define APX_OS_LOG_GLOBAL(object) ((os_log_t)(void *)&(object))
#endif
#define OS_LOG_DEFAULT APX_OS_LOG_GLOBAL(_os_log_default)
#define OS_LOG_DISABLED APX_OS_LOG_GLOBAL(_os_log_disabled)
typedef enum : uint8_t {
  OS_LOG_TYPE_DEFAULT = 0x00,
  OS_LOG_TYPE_INFO = 0x01,
  OS_LOG_TYPE_DEBUG = 0x02,
  OS_LOG_TYPE_ERROR = 0x10,
  OS_LOG_TYPE_FAULT = 0x11,
} os_log_type_t;
#define OS_LOG_CATEGORY_POINTS_OF_INTEREST "PointsOfInterest"
#define OS_LOG_CATEGORY_DYNAMIC_TRACING "DynamicTracing"
#define OS_LOG_CATEGORY_DYNAMIC_STACK_TRACING "DynamicStackTracing"
#define os_log_with_type(log, type, format, ...) \
  __extension__({ \
    os_log_t log_ = (log); \
    os_log_type_t type_ = (os_log_type_t)(type); \
    if (os_log_type_enabled(log_, type_)) { \
      __attribute__((aligned(16))) uint8_t buf_[__builtin_os_log_format_buffer_size(format, ##__VA_ARGS__)]; \
      _os_log_impl(&__dso_handle, log_, type_, format, (uint8_t *)__builtin_os_log_format(buf_, format, ##__VA_ARGS__), (uint32_t)sizeof(buf_)); \
    } \
  })
#define os_log(log, ...) os_log_with_type(log, OS_LOG_TYPE_DEFAULT, __VA_ARGS__)
#define os_log_info(log, ...) os_log_with_type(log, OS_LOG_TYPE_INFO, __VA_ARGS__)
#define os_log_debug(log, ...) os_log_with_type(log, OS_LOG_TYPE_DEBUG, __VA_ARGS__)
#define os_log_error(log, ...) os_log_with_type(log, OS_LOG_TYPE_ERROR, __VA_ARGS__)
#define os_log_fault(log, ...) os_log_with_type(log, OS_LOG_TYPE_FAULT, __VA_ARGS__)
__BEGIN_DECLS
extern int __dso_handle;
extern struct { char apx_opaque[64]; } _os_log_default, _os_log_disabled;
#ifdef __OBJC__
__attribute__((ns_returns_retained))
#endif
os_log_t _Nonnull os_log_create(const char *_Nonnull subsystem, const char *_Nonnull category);
bool os_log_type_enabled(os_log_t _Nonnull oslog, os_log_type_t type);
void _os_log_impl(void *_Nonnull dso, os_log_t _Nonnull log, os_log_type_t type, const char *_Nonnull format, uint8_t *_Nonnull buf,
                  uint32_t size);
__END_DECLS
#endif

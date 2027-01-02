#ifndef APX_OS_BASE_H
#define APX_OS_BASE_H
#include <sys/cdefs.h>
#define OS_EXPORT extern __attribute__((visibility("default")))
#define OS_EXTERN extern
#define OS_INLINE static inline
#define OS_ALWAYS_INLINE __attribute__((always_inline))
#define OS_NOINLINE __attribute__((noinline))
#define OS_NOTHROW __attribute__((nothrow))
#define OS_NORETURN __attribute__((noreturn))
#define OS_CONST __attribute__((const))
#define OS_PURE __attribute__((pure))
#define OS_MALLOC __attribute__((malloc))
#define OS_WARN_RESULT __attribute__((warn_unused_result))
#define OS_SENTINEL __attribute__((sentinel))
#define OS_PACKED __attribute__((packed))
#define OS_FORMAT_PRINTF(string, first) __attribute__((format(printf, string, first)))
#define OS_NONNULL1 __attribute__((nonnull(1)))
#define OS_NONNULL_ALL __attribute__((nonnull))
#define OS_NOESCAPE __attribute__((noescape))
#define OS_EXPECT(x, v) __builtin_expect((x), (v))
#define OS_LIKELY(x) __builtin_expect(!!(x), 1)
#define OS_UNLIKELY(x) __builtin_expect(!!(x), 0)
#define OS_ENUM(name, type, ...) typedef enum : type { __VA_ARGS__ } name##_t
#define OS_OPTIONS(name, type, ...) typedef enum __attribute__((flag_enum)) : type { __VA_ARGS__ } name##_t
#endif

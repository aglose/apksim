#ifndef APX_SYS_CDEFS_H
#define APX_SYS_CDEFS_H
#ifdef __cplusplus
#define __BEGIN_DECLS extern "C" {
#define __END_DECLS }
#else
#define __BEGIN_DECLS
#define __END_DECLS
#endif
#define __unused __attribute__((__unused__))
#define __used __attribute__((__used__))
#define __deprecated __attribute__((__deprecated__))
#define __deprecated_msg(message) __attribute__((__deprecated__(message)))
#define __deprecated_enum_msg(message) __deprecated_msg(message)
#define __unavailable __attribute__((__unavailable__))
#define __cold __attribute__((__cold__))
#define __result_use_check __attribute__((__warn_unused_result__))
#define __dead2 __attribute__((__noreturn__))
#define __pure2 __attribute__((__const__))
#define __printflike(format, first) __attribute__((__format__(__printf__, format, first)))
#define __scanflike(format, first) __attribute__((__format__(__scanf__, format, first)))
#endif

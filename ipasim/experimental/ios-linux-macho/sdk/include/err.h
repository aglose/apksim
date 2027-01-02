#ifndef APX_ERR_H
#define APX_ERR_H
#include <sys/cdefs.h>
#include <stdarg.h>
__BEGIN_DECLS
void err(int, const char *, ...) __attribute__((noreturn, format(printf, 2, 3))), errx(int, const char *, ...) __attribute__((noreturn, format(printf, 2, 3))), errc(int, int, const char *, ...) __attribute__((noreturn, format(printf, 3, 4)));
void warn(const char *, ...) __attribute__((format(printf, 1, 2))), warnx(const char *, ...) __attribute__((format(printf, 1, 2))), warnc(int, const char *, ...) __attribute__((format(printf, 2, 3)));
void verr(int, const char *, va_list) __attribute__((noreturn)), verrx(int, const char *, va_list) __attribute__((noreturn)), verrc(int, int, const char *, va_list) __attribute__((noreturn));
void vwarn(const char *, va_list), vwarnx(const char *, va_list), vwarnc(int, const char *, va_list);
void err_set_file(void *), err_set_exit(void (*)(int));
__END_DECLS
#endif

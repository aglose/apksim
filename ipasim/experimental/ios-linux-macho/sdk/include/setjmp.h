#ifndef APX_SETJMP_H
#define APX_SETJMP_H
#include <sys/cdefs.h>
#include <sys/types.h>
typedef int jmp_buf[(14 + 8 + 2) * 2], sigjmp_buf[(14 + 8 + 2) * 2 + 1];
__BEGIN_DECLS
int setjmp(jmp_buf) __attribute__((returns_twice)), _setjmp(jmp_buf) __attribute__((returns_twice)), sigsetjmp(sigjmp_buf, int) __attribute__((returns_twice));
void longjmp(jmp_buf, int) __attribute__((noreturn)), _longjmp(jmp_buf, int) __attribute__((noreturn)), siglongjmp(sigjmp_buf, int) __attribute__((noreturn));
__END_DECLS
#endif

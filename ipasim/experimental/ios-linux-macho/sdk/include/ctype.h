#ifndef APX_CTYPE_H
#define APX_CTYPE_H
#include <sys/cdefs.h>
#include <sys/types.h>
__BEGIN_DECLS
int isalnum(int), isalpha(int), isascii(int), isblank(int), iscntrl(int), isdigit(int), isgraph(int), islower(int), isprint(int), ispunct(int), isspace(int), isupper(int), isxdigit(int), tolower(int), toupper(int);
int isnumber(int), ishexnumber(int);
static __inline__ int digittoint(int c) {  // 0 for what is no hexadecimal digit
  return c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : 0;
}
int __maskrune(int, unsigned long), __toupper(int), __tolower(int);
__END_DECLS
#define _CTYPE_A 0x100L
#define _CTYPE_C 0x200L
#define _CTYPE_D 0x400L
#define _CTYPE_G 0x800L
#define _CTYPE_L 0x1000L
#define _CTYPE_P 0x2000L
#define _CTYPE_S 0x4000L
#define _CTYPE_U 0x8000L
#define _CTYPE_X 0x10000L
#define _CTYPE_B 0x20000L
#define _CTYPE_R 0x40000L
typedef int __darwin_rune_t;
typedef struct {
  char __magic[8], __encoding[32];
  void *__sgetrune, *__sputrune;
  __darwin_rune_t __invalid_rune;
  __uint32_t __runetype[256];
  __darwin_rune_t __maplower[256], __mapupper[256];
} _RuneLocale;
__BEGIN_DECLS
extern _RuneLocale _DefaultRuneLocale;
__END_DECLS
#endif

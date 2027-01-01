#ifndef APX_WCTYPE_H
#define APX_WCTYPE_H
#include <wchar.h>
typedef __uint32_t wctype_t;
typedef int wctrans_t;
__BEGIN_DECLS
// Inline in Apple's header as well: only the functions below them are in the C library.
static inline int __istype(wint_t c, unsigned long m) { return c >= 0 && c < 128 ? !!(_DefaultRuneLocale.__runetype[c] & m) : !!__maskrune(c, m); }
static inline int iswalpha(wint_t c) { return __istype(c, _CTYPE_A); }
static inline int iswcntrl(wint_t c) { return __istype(c, _CTYPE_C); }
static inline int iswdigit(wint_t c) { return __istype(c, _CTYPE_D); }
static inline int iswgraph(wint_t c) { return __istype(c, _CTYPE_G); }
static inline int iswlower(wint_t c) { return __istype(c, _CTYPE_L); }
static inline int iswpunct(wint_t c) { return __istype(c, _CTYPE_P); }
static inline int iswspace(wint_t c) { return __istype(c, _CTYPE_S); }
static inline int iswupper(wint_t c) { return __istype(c, _CTYPE_U); }
static inline int iswxdigit(wint_t c) { return __istype(c, _CTYPE_X); }
static inline int iswblank(wint_t c) { return __istype(c, _CTYPE_B); }
static inline int iswprint(wint_t c) { return __istype(c, _CTYPE_R); }
static inline int iswalnum(wint_t c) { return __istype(c, _CTYPE_A | _CTYPE_D); }
static inline wint_t towlower(wint_t c) { return __tolower(c); }
static inline wint_t towupper(wint_t c) { return __toupper(c); }
wctype_t wctype(const char *);
int iswctype(wint_t, wctype_t);
wctrans_t wctrans(const char *);
wint_t towctrans(wint_t, wctrans_t);
__END_DECLS
#endif

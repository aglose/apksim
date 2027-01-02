#ifndef APX_XLOCALE_H
#define APX_XLOCALE_H
#include <sys/cdefs.h>
#include <sys/types.h>
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wctype.h>
struct tm;
typedef struct _xlocale *locale_t;
#define LC_GLOBAL_LOCALE ((locale_t)-1)
#define LC_C_LOCALE ((locale_t)0)
#define LC_COLLATE_MASK (1 << 0)
#define LC_CTYPE_MASK (1 << 1)
#define LC_MESSAGES_MASK (1 << 2)
#define LC_MONETARY_MASK (1 << 3)
#define LC_NUMERIC_MASK (1 << 4)
#define LC_TIME_MASK (1 << 5)
#define LC_ALL_MASK 0x3f
__BEGIN_DECLS
locale_t newlocale(int mask, const char *, locale_t base), uselocale(locale_t), duplocale(locale_t);
int freelocale(locale_t), strcoll_l(const char *, const char *, locale_t), strcasecmp_l(const char *, const char *, locale_t), strncasecmp_l(const char *, const char *, size_t, locale_t);
int snprintf_l(char *__restrict, size_t, locale_t, const char *__restrict, ...), sprintf_l(char *__restrict, locale_t, const char *__restrict, ...), fprintf_l(FILE *__restrict, locale_t, const char *__restrict, ...), asprintf_l(char **__restrict, locale_t, const char *__restrict, ...), sscanf_l(const char *__restrict, locale_t, const char *__restrict, ...);
int vsnprintf_l(char *__restrict, size_t, locale_t, const char *__restrict, va_list), vasprintf_l(char **__restrict, locale_t, const char *__restrict, va_list);
struct lconv *localeconv_l(locale_t);
double strtod_l(const char *__restrict, char **__restrict, locale_t), atof_l(const char *, locale_t);
float strtof_l(const char *__restrict, char **__restrict, locale_t);
long strtol_l(const char *__restrict, char **__restrict, int, locale_t);
unsigned long strtoul_l(const char *__restrict, char **__restrict, int, locale_t);
long long strtoll_l(const char *__restrict, char **__restrict, int, locale_t);
unsigned long long strtoull_l(const char *__restrict, char **__restrict, int, locale_t);
size_t strftime_l(char *__restrict, size_t, const char *__restrict, const struct tm *__restrict, locale_t), strxfrm_l(char *__restrict, const char *__restrict, size_t, locale_t);
char *strptime_l(const char *__restrict, const char *__restrict, struct tm *__restrict, locale_t);
int ___mb_cur_max_l(locale_t);
#define MB_CUR_MAX_L(l) (___mb_cur_max_l(l))
int __maskrune_l(int, unsigned long, locale_t), __toupper_l(int, locale_t), __tolower_l(int, locale_t);
static inline int __istype_l(wint_t c, unsigned long m, locale_t l) { return !!__maskrune_l(c, m, l); }
static inline int isdigit_l(int c, locale_t l) { return __istype_l(c, _CTYPE_D, l); }
static inline int isxdigit_l(int c, locale_t l) { return __istype_l(c, _CTYPE_X, l); }
static inline int islower_l(int c, locale_t l) { return __istype_l(c, _CTYPE_L, l); }
static inline int isupper_l(int c, locale_t l) { return __istype_l(c, _CTYPE_U, l); }
static inline int toupper_l(int c, locale_t l) { return __toupper_l(c, l); }
static inline int tolower_l(int c, locale_t l) { return __tolower_l(c, l); }
static inline int iswalpha_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_A, l); }
static inline int iswblank_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_B, l); }
static inline int iswcntrl_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_C, l); }
static inline int iswdigit_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_D, l); }
static inline int iswlower_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_L, l); }
static inline int iswprint_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_R, l); }
static inline int iswpunct_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_P, l); }
static inline int iswspace_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_S, l); }
static inline int iswupper_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_U, l); }
static inline int iswxdigit_l(wint_t c, locale_t l) { return __istype_l(c, _CTYPE_X, l); }
static inline wint_t towupper_l(wint_t c, locale_t l) { return __toupper_l(c, l); }
static inline wint_t towlower_l(wint_t c, locale_t l) { return __tolower_l(c, l); }
wint_t btowc_l(int, locale_t);
int iswctype_l(wint_t, wctype_t, locale_t), wctob_l(wint_t, locale_t), mbtowc_l(wchar_t *, const char *, size_t, locale_t);
size_t mbrtowc_l(wchar_t *, const char *, size_t, mbstate_t *, locale_t), mbrlen_l(const char *, size_t, mbstate_t *, locale_t);
size_t mbsrtowcs_l(wchar_t *, const char **, size_t, mbstate_t *, locale_t), mbsnrtowcs_l(wchar_t *, const char **, size_t, size_t, mbstate_t *, locale_t);
size_t wcrtomb_l(char *, wchar_t, mbstate_t *, locale_t), wcsnrtombs_l(char *, const wchar_t **, size_t, size_t, mbstate_t *, locale_t);
int wcscoll_l(const wchar_t *, const wchar_t *, locale_t);
size_t wcsxfrm_l(wchar_t *, const wchar_t *, size_t, locale_t);
long double strtold_l(const char *, char **, locale_t);
__END_DECLS
#endif

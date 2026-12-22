// Bionic's multibyte, character class and collation functions. Android's locale is always UTF-8 and its mbstate_t 8 bytes. The host's convert by this
// process's locale, and macOS's mbstate_t is 128 bytes: found by name, its functions wrote 120 past the caller's.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <locale.h>
#include <pthread.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <wchar.h>
#include <wctype.h>
#ifdef __APPLE__
#include <xlocale.h>
#endif

#include "elfloader.h"

// Android's mbstate_t. seq holds the bytes of a character not complete yet (the first is its lead byte); kind SURROGATE
// means it holds the second half of a surrogate pair (mbrtoc16) or the first (c16rtomb) instead.
typedef struct { uint8_t seq[3], kind; uint8_t reserved[4]; } State;
enum { SURROGATE = 0xff };
#define ILLEGAL ((size_t)-1)
#define INCOMPLETE ((size_t)-2)
#define FROM_STATE ((size_t)-3)

static size_t illegal(State *st) {
  memset(st, 0, sizeof *st);
  bionic_set_errno(EILSEQ);
  return ILLEGAL;
}

static int a_mbsinit(const State *st) { return !st || (!st->seq[0] && !st->kind); }

// The UTF-8 of c in out (4 bytes), and its length; 0 when c is no character.
int bionic_utf8(char *out, uint32_t c) {
  if (c < 0x80) {
    out[0] = (char)c;
    return 1;
  }
  if (c < 0x800) {
    out[0] = (char)(0xc0 | c >> 6);
    out[1] = (char)(0x80 | (c & 0x3f));
    return 2;
  }
  if (c < 0x10000) {
    if (c >= 0xd800 && c < 0xe000) return 0;
    out[0] = (char)(0xe0 | c >> 12);
    out[1] = (char)(0x80 | (c >> 6 & 0x3f));
    out[2] = (char)(0x80 | (c & 0x3f));
    return 3;
  }
  if (c > 0x10ffff) return 0;
  out[0] = (char)(0xf0 | c >> 18);
  out[1] = (char)(0x80 | (c >> 12 & 0x3f));
  out[2] = (char)(0x80 | (c >> 6 & 0x3f));
  out[3] = (char)(0x80 | (c & 0x3f));
  return 4;
}

// One character of at most n bytes at s: the bytes taken of s, 0 for NUL, INCOMPLETE (kept in st) or ILLEGAL.
static size_t decode(uint32_t *out, const char *s, size_t n, State *st) {
  uint8_t seq[4] = {st->seq[0], st->seq[1], st->seq[2], 0};
  int have = seq[0] ? seq[1] ? seq[2] ? 3 : 2 : 1 : 0;
  size_t used = 0;
  if (n == 0) return INCOMPLETE;
  if (!have) seq[have++] = (uint8_t)s[used++];
  int want = seq[0] < 0x80 ? 1 : (seq[0] & 0xe0) == 0xc0 ? 2 : (seq[0] & 0xf0) == 0xe0 ? 3 : (seq[0] & 0xf8) == 0xf0 ? 4 : 0;
  if (!want) return illegal(st);
  while (have < want && used < n) {
    uint8_t b = (uint8_t)s[used++];
    if ((b & 0xc0) != 0x80) return illegal(st);
    seq[have++] = b;
  }
  if (have < want) {
    memcpy(st->seq, seq, 3);
    return INCOMPLETE;
  }
  uint32_t c = want == 1 ? seq[0] : want == 2 ? (seq[0] & 0x1fu) : want == 3 ? (seq[0] & 0xfu) : (seq[0] & 7u);
  for (int i = 1; i < want; i++) c = c << 6 | (seq[i] & 0x3fu);
  char check[4];
  if (bionic_utf8(check, c) != want) return illegal(st);  // overlong, a surrogate, past Unicode
  memset(st, 0, sizeof *st);
  if (out) *out = c;
  return c ? used : 0;
}

static __thread State own;  // what a NULL state means
#define STATE(st) ((st) ? (st) : &own)

static size_t a_mbrtowc(wchar_t *out, const char *s, size_t n, State *st) {
  uint32_t c = 0;
  size_t r = s ? decode(&c, s, n, STATE(st)) : decode(&c, "", 1, STATE(st));
  if (s && out && r < FROM_STATE) *out = (wchar_t)c;
  return r;
}
static size_t a_mbrlen(const char *s, size_t n, State *st) { return a_mbrtowc(NULL, s, n, st); }

static size_t a_wcrtomb(char *out, wchar_t c, State *st) {
  char unused[4];
  st = STATE(st);
  int n = bionic_utf8(out ? out : unused, out ? (uint32_t)c : 0);
  if (!n) return illegal(st);
  memset(st, 0, sizeof *st);
  return (size_t)n;
}

static size_t a_mbsnrtowcs(wchar_t *out, const char **src, size_t bytes, size_t cap, State *st) {
  State copy = *STATE(st), *use = out ? STATE(st) : &copy;  // only counting changes neither the state nor *src
  const char *s = *src;
  size_t n = 0;
  while (!out || n < cap) {
    uint32_t c = 0;
    size_t r = decode(&c, s, bytes, use);
    if (r == ILLEGAL) {
      if (out) *src = s;
      return r;
    }
    if (r == INCOMPLETE) {
      s += bytes;
      break;
    }
    if (out) out[n] = (wchar_t)c;
    if (r == 0) {
      if (out) *src = NULL;
      return n;
    }
    s += r;
    bytes -= r;
    n++;
  }
  if (out) *src = s;
  return n;
}
static size_t a_mbsrtowcs(wchar_t *out, const char **src, size_t cap, State *st) { return a_mbsnrtowcs(out, src, SIZE_MAX, cap, st); }

static size_t a_wcsnrtombs(char *out, const wchar_t **src, size_t chars, size_t cap, State *st) {
  st = STATE(st);
  const wchar_t *w = *src;
  size_t n = 0;
  for (; chars; chars--, w++) {
    char c[4];
    int k = bionic_utf8(c, (uint32_t)*w);
    if (!k) {
      if (out) *src = w;
      return illegal(st);
    }
    if (out && n + (size_t)k > cap) break;
    if (out) memcpy(out + n, c, (size_t)k);
    if (!*w) {
      if (out) *src = NULL;
      return n;
    }
    n += (size_t)k;
  }
  if (out) *src = w;
  return n;
}
static size_t a_wcsrtombs(char *out, const wchar_t **src, size_t cap, State *st) { return a_wcsnrtombs(out, src, SIZE_MAX, cap, st); }

// <uchar.h>: char32_t is wchar_t here; a character past the BMP is two char16_t, the second from the state.
static size_t a_mbrtoc16(uint16_t *out, const char *s, size_t n, State *st) {
  st = STATE(st);
  if (st->kind == SURROGATE) {
    if (out) memcpy(out, st->seq, 2);
    memset(st, 0, sizeof *st);
    return FROM_STATE;
  }
  uint32_t c = 0;
  size_t r = s ? decode(&c, s, n, st) : decode(&c, "", 1, st);
  if (r >= FROM_STATE || !s) return r;
  if (c >= 0x10000) {
    uint16_t low = (uint16_t)(0xdc00 | ((c - 0x10000) & 0x3ff));
    memcpy(st->seq, &low, 2);
    st->kind = SURROGATE;
    c = 0xd800 | (c - 0x10000) >> 10;
  }
  if (out) *out = (uint16_t)c;
  return r;
}
static size_t a_c16rtomb(char *out, uint16_t c, State *st) {
  st = STATE(st);
  if (!out) return a_wcrtomb(NULL, 0, st);
  if (st->kind == SURROGATE) {
    uint16_t high;
    memcpy(&high, st->seq, 2);
    if ((c & 0xfc00) != 0xdc00) return illegal(st);
    return a_wcrtomb(out, (wchar_t)(0x10000 + ((uint32_t)(high & 0x3ff) << 10) + (c & 0x3ff)), st);
  }
  if ((c & 0xfc00) == 0xd800) {
    memcpy(st->seq, &c, 2);
    st->kind = SURROGATE;
    return 0;
  }
  return a_wcrtomb(out, c, st);
}

static int a_mbtowc(wchar_t *out, const char *s, size_t n) {
  if (!s) return 0;  // UTF-8 has no shift states
  State st = {{0}};
  size_t r = a_mbrtowc(out, s, n, &st);
  return r >= FROM_STATE ? -1 : (int)r;
}
static int a_mblen(const char *s, size_t n) { return a_mbtowc(NULL, s, n); }
static int a_wctomb(char *out, wchar_t c) {
  State st = {{0}};
  return out ? (int)a_wcrtomb(out, c, &st) : 0;
}
static size_t a_mbstowcs(wchar_t *out, const char *s, size_t cap) {
  State st = {{0}};
  return a_mbsrtowcs(out, &s, cap, &st);
}
static size_t a_wcstombs(char *out, const wchar_t *w, size_t cap) {
  State st = {{0}};
  return a_wcsrtombs(out, &w, cap, &st);
}
static wint_t a_btowc(int c) { return c >= 0 && c < 0x80 ? (wint_t)c : WEOF; }
static int a_wctob(wint_t c) { return (uint32_t)c < 0x80 ? (int)c : EOF; }

// For bionic.c's wide formats: a whole string as UTF-8 in memory to free, and back. What is no character is '?'.
char *bionic_narrow(const wchar_t *w) {
  char *out = malloc(wcslen(w) * 4 + 1), *p = out;
  for (; *w; w++) {
    int n = bionic_utf8(p, (uint32_t)*w);
    if (!n) *p = '?', n = 1;
    p += n;
  }
  *p = 0;
  return out;
}
size_t bionic_widen(wchar_t *out, const char *s) {
  size_t n = 0;
  int saved = errno;
  while (*s) {
    State st = {{0}};
    uint32_t c;
    size_t r = decode(&c, s, strnlen(s, 4), &st);
    if (r >= FROM_STATE) c = '?', r = 1;
    if (out) out[n] = (wchar_t)c;
    n++;
    s += r;
  }
  if (out) out[n] = 0;
  errno = saved;
  return n;
}

// ---------------------------------------------------------------- classes, order and dates
// The host's follow this process's locale, which is the user's: on macOS isalpha(0xe9) and isspace(0xa0) are true in a
// UTF-8 one (a byte of some other character to the caller) and towupper knows ASCII only in "C"; strcoll sorts and
// strftime names days its way. Android has one answer whatever is set: bytes are ASCII, wide characters Unicode, the
// order strcmp's, the names English. Its *_l functions ignore the locale, LC_GLOBAL_LOCALE (a crash in glibc) included.
static locale_t c_locale, unicode;
static pthread_once_t locales_once = PTHREAD_ONCE_INIT;
static void make_locales(void) {
  c_locale = newlocale(LC_ALL_MASK, "C", NULL);
  // On top of a "C" one: from NULL macOS takes the rest of the process's locale, whose order glob then sorted by.
#ifdef __APPLE__
  unicode = newlocale(LC_CTYPE_MASK, "UTF-8", newlocale(LC_ALL_MASK, "C", NULL));
#else
  unicode = newlocale(LC_CTYPE_MASK, "C.UTF-8", newlocale(LC_ALL_MASK, "C", NULL));
#endif
  if (!unicode) unicode = c_locale;
}
static locale_t plain_c(void) { pthread_once(&locales_once, make_locales); return c_locale; }
locale_t bionic_locale(void) { pthread_once(&locales_once, make_locales); return unicode; }

#define UPPER(c) ((unsigned)(c) - 'A' < 26)
#define LOWER(c) ((unsigned)(c) - 'a' < 26)
#define DIGIT(c) ((unsigned)(c) - '0' < 10)
#define GRAPH(c) ((unsigned)(c) - 33 < 94)
#define ALNUM(c) (UPPER(c) || LOWER(c) || DIGIT(c))
#define BYTE(name, test) \
  static int a_##name(int c) { return test; } \
  static int a_##name##_l(int c, void *l) { return a_##name(c); }
BYTE(isalnum, ALNUM(c)) BYTE(isalpha, UPPER(c) || LOWER(c)) BYTE(isblank, c == ' ' || c == '\t')
BYTE(iscntrl, (unsigned)c < 32 || c == 127) BYTE(isdigit, DIGIT(c)) BYTE(isgraph, GRAPH(c)) BYTE(islower, LOWER(c))
BYTE(isprint, (unsigned)c - 32 < 95) BYTE(ispunct, GRAPH(c) && !ALNUM(c)) BYTE(isspace, c == ' ' || (unsigned)c - 9 < 5)
BYTE(isupper, UPPER(c)) BYTE(isxdigit, DIGIT(c) || ((unsigned)c | 32) - 'a' < 6)

// ELF consumers load the pointer stored in _ctype_, then index its table with c + 1.
static char ctype_table[257];
static const char *ctype_pointer = ctype_table;
static pthread_once_t ctype_once = PTHREAD_ONCE_INIT;
static void init_ctype(void) {
  for (int c = 0; c < 128; c++) {
    unsigned flags = 0;
    if (a_isupper(c)) flags |= 0x01;
    if (a_islower(c)) flags |= 0x02;
    if (a_isdigit(c)) flags |= 0x04;
    else if (a_isxdigit(c)) flags |= 0x40;
    if (a_isspace(c)) flags |= 0x08;
    if (a_ispunct(c)) flags |= 0x10;
    if (a_iscntrl(c)) flags |= 0x20;
    if (c == ' ') flags |= 0x80;
    ctype_table[c + 1] = (char)flags;
  }
}
BYTE(tolower, UPPER(c) ? c + 32 : c) BYTE(toupper, LOWER(c) ? c - 32 : c)

#define WIDE(T, name) \
  static T a_##name(wint_t c) { return name##_l(c, bionic_locale()); } \
  static T a_##name##_l(wint_t c, void *l) { return a_##name(c); }
WIDE(int, iswalnum) WIDE(int, iswalpha) WIDE(int, iswblank) WIDE(int, iswcntrl) WIDE(int, iswdigit) WIDE(int, iswgraph)
WIDE(int, iswlower) WIDE(int, iswprint) WIDE(int, iswpunct) WIDE(int, iswspace) WIDE(int, iswupper) WIDE(int, iswxdigit)
WIDE(wint_t, towlower) WIDE(wint_t, towupper)
static wctype_t a_wctype(const char *name) { return wctype_l(name, bionic_locale()); }
static wctype_t a_wctype_l(const char *name, void *l) { return a_wctype(name); }
static int a_iswctype(wint_t c, wctype_t t) { return iswctype_l(c, t, bionic_locale()); }
static int a_iswctype_l(wint_t c, wctype_t t, void *l) { return a_iswctype(c, t); }
static wctrans_t a_wctrans(const char *name) { return wctrans_l(name, bionic_locale()); }
static wctrans_t a_wctrans_l(const char *name, void *l) { return a_wctrans(name); }
static wint_t a_towctrans(wint_t c, wctrans_t t) { return towctrans_l(c, t, bionic_locale()); }
static wint_t a_towctrans_l(wint_t c, wctrans_t t, void *l) { return a_towctrans(c, t); }
static int a_wcwidth(wchar_t c) {  // glibc has no wcwidth_l
  locale_t was = uselocale(bionic_locale());
  int n = wcwidth(c);
  uselocale(was);
  return n;
}
static int a_wcswidth(const wchar_t *s, size_t n) {
  locale_t was = uselocale(bionic_locale());
  int w = wcswidth(s, n);
  uselocale(was);
  return w;
}
static int a_wcscasecmp(const wchar_t *a, const wchar_t *b) { return wcscasecmp_l(a, b, bionic_locale()); }
static int a_wcscasecmp_l(const wchar_t *a, const wchar_t *b, void *l) { return a_wcscasecmp(a, b); }
static int a_wcsncasecmp(const wchar_t *a, const wchar_t *b, size_t n) { return wcsncasecmp_l(a, b, n, bionic_locale()); }
static int a_wcsncasecmp_l(const wchar_t *a, const wchar_t *b, size_t n, void *l) { return a_wcsncasecmp(a, b, n); }

static int a_strcasecmp(const char *a, const char *b) { return strcasecmp_l(a, b, plain_c()); }
static int a_strcasecmp_l(const char *a, const char *b, void *l) { return a_strcasecmp(a, b); }
static int a_strncasecmp(const char *a, const char *b, size_t n) { return strncasecmp_l(a, b, n, plain_c()); }
static int a_strncasecmp_l(const char *a, const char *b, size_t n, void *l) { return a_strncasecmp(a, b, n); }
static int a_strcoll(const char *a, const char *b) { return strcmp(a, b); }
static int a_strcoll_l(const char *a, const char *b, void *l) { return strcmp(a, b); }
static int a_wcscoll(const wchar_t *a, const wchar_t *b) { return wcscmp(a, b); }
static int a_wcscoll_l(const wchar_t *a, const wchar_t *b, void *l) { return wcscmp(a, b); }
static size_t a_strxfrm(char *out, const char *s, size_t n) { return strlcpy(out, s, n); }
static size_t a_strxfrm_l(char *out, const char *s, size_t n, void *l) { return strlcpy(out, s, n); }
static size_t a_wcsxfrm(wchar_t *out, const wchar_t *s, size_t n) { return wcslcpy(out, s, n); }
static size_t a_wcsxfrm_l(wchar_t *out, const wchar_t *s, size_t n, void *l) { return wcslcpy(out, s, n); }
static size_t a_strftime(char *out, size_t n, const char *f, const struct tm *t) { return strftime_l(out, n, f, t, plain_c()); }
static size_t a_strftime_l(char *out, size_t n, const char *f, const struct tm *t, void *l) { return a_strftime(out, n, f, t); }
static size_t a_wcsftime(wchar_t *out, size_t n, const wchar_t *f, const struct tm *t) { return wcsftime_l(out, n, f, t, plain_c()); }
static size_t a_wcsftime_l(wchar_t *out, size_t n, const wchar_t *f, const struct tm *t, void *l) { return a_wcsftime(out, n, f, t); }
static char *a_strptime(const char *s, const char *f, struct tm *t) { return strptime_l(s, f, t, plain_c()); }
static char *a_strptime_l(const char *s, const char *f, struct tm *t, void *l) { return a_strptime(s, f, t); }

#define NUMBER(T, C, name) static T a_##name##_l(const C *s, C **end, void *l) { return name(s, end); }
#define INTEGER(T, C, name) static T a_##name##_l(const C *s, C **end, int base, void *l) { return name(s, end, base); }
NUMBER(double, char, strtod) NUMBER(float, char, strtof) NUMBER(double, wchar_t, wcstod) NUMBER(float, wchar_t, wcstof)
INTEGER(long, char, strtol) INTEGER(long long, char, strtoll) INTEGER(unsigned long, char, strtoul) INTEGER(unsigned long long, char, strtoull)
INTEGER(long, wchar_t, wcstol) INTEGER(long long, wchar_t, wcstoll) INTEGER(unsigned long, wchar_t, wcstoul) INTEGER(unsigned long long, wchar_t, wcstoull)
#if defined __linux__ && defined __aarch64__  // the other two hosts' have another long double (bionic_libc.c)
NUMBER(long double, char, strtold) NUMBER(long double, wchar_t, wcstold)
#endif
#ifdef __APPLE__
static char *a_strcasestr(const char *s, const char *find) { return strcasestr_l(s, find, plain_c()); }
#endif
// MB_CUR_MAX: what a caller makes its buffer for wcrtomb of, which writes UTF-8 whatever the host's locale says.
static size_t a_mb_cur_max(void) { return 4; }

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
void *wchar_lookup(const char *name) {
  if (!strcmp(name, "_ctype_")) {
    pthread_once(&ctype_once, init_ctype);
    return &ctype_pointer;
  }
  static const Entry table[] = {
      E("mbsinit", a_mbsinit), E("mbrtowc", a_mbrtowc), E("mbrlen", a_mbrlen), E("wcrtomb", a_wcrtomb),
      E("mbsrtowcs", a_mbsrtowcs), E("mbsnrtowcs", a_mbsnrtowcs), E("wcsrtombs", a_wcsrtombs), E("wcsnrtombs", a_wcsnrtombs),
      E("mbrtoc32", a_mbrtowc), E("c32rtomb", a_wcrtomb), E("mbrtoc16", a_mbrtoc16), E("c16rtomb", a_c16rtomb),
      E("mbtowc", a_mbtowc), E("mblen", a_mblen), E("wctomb", a_wctomb), E("mbstowcs", a_mbstowcs), E("wcstombs", a_wcstombs),
      E("btowc", a_btowc), E("wctob", a_wctob),
      E("isalnum", a_isalnum), E("isalnum_l", a_isalnum_l), E("isalpha", a_isalpha), E("isalpha_l", a_isalpha_l),
      E("isblank", a_isblank), E("isblank_l", a_isblank_l), E("iscntrl", a_iscntrl), E("iscntrl_l", a_iscntrl_l),
      E("isdigit", a_isdigit), E("isdigit_l", a_isdigit_l), E("isgraph", a_isgraph), E("isgraph_l", a_isgraph_l),
      E("islower", a_islower), E("islower_l", a_islower_l), E("isprint", a_isprint), E("isprint_l", a_isprint_l),
      E("ispunct", a_ispunct), E("ispunct_l", a_ispunct_l), E("isspace", a_isspace), E("isspace_l", a_isspace_l),
      E("isupper", a_isupper), E("isupper_l", a_isupper_l), E("isxdigit", a_isxdigit), E("isxdigit_l", a_isxdigit_l),
      E("tolower", a_tolower), E("tolower_l", a_tolower_l), E("toupper", a_toupper), E("toupper_l", a_toupper_l),
      E("iswalnum", a_iswalnum), E("iswalnum_l", a_iswalnum_l), E("iswalpha", a_iswalpha),
      E("iswalpha_l", a_iswalpha_l), E("iswblank", a_iswblank), E("iswblank_l", a_iswblank_l),
      E("iswcntrl", a_iswcntrl), E("iswcntrl_l", a_iswcntrl_l), E("iswdigit", a_iswdigit),
      E("iswdigit_l", a_iswdigit_l), E("iswgraph", a_iswgraph), E("iswgraph_l", a_iswgraph_l),
      E("iswlower", a_iswlower), E("iswlower_l", a_iswlower_l), E("iswprint", a_iswprint),
      E("iswprint_l", a_iswprint_l), E("iswpunct", a_iswpunct), E("iswpunct_l", a_iswpunct_l),
      E("iswspace", a_iswspace), E("iswspace_l", a_iswspace_l), E("iswupper", a_iswupper),
      E("iswupper_l", a_iswupper_l), E("iswxdigit", a_iswxdigit), E("iswxdigit_l", a_iswxdigit_l),
      E("towlower", a_towlower), E("towlower_l", a_towlower_l), E("towupper", a_towupper),
      E("towupper_l", a_towupper_l), E("wctype", a_wctype), E("wctype_l", a_wctype_l), E("iswctype", a_iswctype),
      E("iswctype_l", a_iswctype_l), E("wctrans", a_wctrans), E("wctrans_l", a_wctrans_l), E("towctrans", a_towctrans),
      E("towctrans_l", a_towctrans_l), E("wcscasecmp", a_wcscasecmp), E("wcscasecmp_l", a_wcscasecmp_l),
      E("wcsncasecmp", a_wcsncasecmp), E("wcsncasecmp_l", a_wcsncasecmp_l), E("strcasecmp", a_strcasecmp),
      E("strcasecmp_l", a_strcasecmp_l), E("strncasecmp", a_strncasecmp), E("strncasecmp_l", a_strncasecmp_l),
      E("strcoll", a_strcoll), E("strcoll_l", a_strcoll_l), E("wcscoll", a_wcscoll), E("wcscoll_l", a_wcscoll_l),
      E("strxfrm", a_strxfrm), E("strxfrm_l", a_strxfrm_l), E("wcsxfrm", a_wcsxfrm), E("wcsxfrm_l", a_wcsxfrm_l),
      E("strftime", a_strftime), E("strftime_l", a_strftime_l), E("wcsftime", a_wcsftime),
      E("wcsftime_l", a_wcsftime_l), E("strptime", a_strptime), E("strptime_l", a_strptime_l), E("wcwidth", a_wcwidth),
      E("wcswidth", a_wcswidth), E("strtod_l", a_strtod_l), E("strtof_l", a_strtof_l), E("wcstod_l", a_wcstod_l),
      E("wcstof_l", a_wcstof_l), E("strtol_l", a_strtol_l), E("strtoll_l", a_strtoll_l), E("strtoul_l", a_strtoul_l),
      E("strtoull_l", a_strtoull_l), E("wcstol_l", a_wcstol_l), E("wcstoll_l", a_wcstoll_l),
      E("wcstoul_l", a_wcstoul_l), E("wcstoull_l", a_wcstoull_l), E("__ctype_get_mb_cur_max", a_mb_cur_max),
#if defined __linux__ && defined __aarch64__
      E("strtold_l", a_strtold_l), E("wcstold_l", a_wcstold_l),
#endif
#ifdef __APPLE__
      E("strcasestr", a_strcasestr),
#endif
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  return NULL;
}

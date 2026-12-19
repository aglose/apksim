// Bionic's multibyte functions. Android's locale is always UTF-8 and its mbstate_t 8 bytes. The host's convert by this
// process's locale, and macOS's mbstate_t is 128 bytes: found by name, its functions wrote 120 past the caller's.
#ifndef _GNU_SOURCE
#define _GNU_SOURCE
#endif
#include <errno.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>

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

typedef struct { const char *name; void *fn; } Entry;
#define E(a, b) {a, (void *)b}
void *wchar_lookup(const char *name) {
  static const Entry table[] = {
      E("mbsinit", a_mbsinit), E("mbrtowc", a_mbrtowc), E("mbrlen", a_mbrlen), E("wcrtomb", a_wcrtomb),
      E("mbsrtowcs", a_mbsrtowcs), E("mbsnrtowcs", a_mbsnrtowcs), E("wcsrtombs", a_wcsrtombs), E("wcsnrtombs", a_wcsnrtombs),
      E("mbrtoc32", a_mbrtowc), E("c32rtomb", a_wcrtomb), E("mbrtoc16", a_mbrtoc16), E("c16rtomb", a_c16rtomb),
      E("mbtowc", a_mbtowc), E("mblen", a_mblen), E("wctomb", a_wctomb), E("mbstowcs", a_mbstowcs), E("wcstombs", a_wcstombs),
      E("btowc", a_btowc), E("wctob", a_wctob),
  };
  for (size_t i = 0; i < sizeof table / sizeof table[0]; i++) {
    if (!strcmp(table[i].name, name)) return table[i].fn;
  }
  return NULL;
}

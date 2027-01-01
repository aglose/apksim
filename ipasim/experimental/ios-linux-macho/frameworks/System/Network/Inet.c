// Addresses as text, for <arpa/inet.h>.
#include <arpa/inet.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#ifndef EAFNOSUPPORT
#define EAFNOSUPPORT 47
#endif
static int v4(const char *s, uint8_t *out) {
  for (int i = 0; i < 4; i++) {
    unsigned n = 0, digits = 0;
    while (*s >= '0' && *s <= '9' && digits < 3) n = n * 10 + *s++ - '0', digits++;
    if (!digits || (digits > 1 && s[-(int)digits] == '0') || n > 255 || *s != (i < 3 ? '.' : 0)) return 0;
    if (i < 3) s++;
    out[i] = n;
  }
  return 1;
}
static int v6(const char *s, uint8_t *out) {
  uint8_t head[16], tail[16];
  int h = 0, t = 0, gap = 0;
  if (*s == ':' && *++s != ':') return 0;
  while (*s) {
    if (*s == ':') {
      if (gap) return 0;
      gap = 1;
      if (!*++s) break;
      if (*s == ':') return 0;
    }
    const char *start = s;
    unsigned n = 0, digits = 0;
    for (; digits < 5; s++, digits++) {
      char c = *s | 32;
      if (*s >= '0' && *s <= '9') n = n * 16 + *s - '0';
      else if (c >= 'a' && c <= 'f') n = n * 16 + c - 'a' + 10;
      else break;
    }
    if (!digits || digits > 4 || h + t + 2 > 16) return 0;
    uint8_t *to = gap ? tail + t : head + h;
    if (*s == '.') {
      if (h + t + 4 > 16 || !v4(start, to)) return 0;
      *(gap ? &t : &h) += 4;
      break;
    }
    to[0] = n >> 8;
    to[1] = n;
    *(gap ? &t : &h) += 2;
    if (*s == ':' && !*++s) return 0;
    else if (*s && s[-1] != ':') return 0;
  }
  if (gap ? h + t > 14 : h != 16) return 0;
  memset(out, 0, 16);
  memcpy(out, head, h);
  memcpy(out + 16 - t, tail, t);
  return 1;
}
int inet_pton(int family, const char *text, void *address) {
  uint8_t out[16];
  if (family != AF_INET && family != AF_INET6) {
    errno = EAFNOSUPPORT;
    return -1;
  }
  int ok = family == AF_INET ? v4(text, out) : v6(text, out);
  if (ok) memcpy(address, out, family == AF_INET ? 4 : 16);
  return ok;
}
const char *inet_ntop(int family, const void *address, char *text, socklen_t size) {
  const uint8_t *a = address;
  char out[INET6_ADDRSTRLEN] = "";
  if (family == AF_INET) {
    snprintf(out, sizeof out, "%d.%d.%d.%d", a[0], a[1], a[2], a[3]);
  } else if (family == AF_INET6) {  // RFC 5952: the longest run of zeros is "::"
    int best = -1, length = 1;
    for (int i = 0; i < 8; i++) {
      int j = i;
      while (j < 8 && !a[2 * j] && !a[2 * j + 1]) j++;
      if (j - i > length) best = i, length = j - i;
      if (j > i) i = j;
    }
    char *p = out;
    for (int i = 0; i < 8; i++) {
      if (i == best) {
        p += sprintf(p, "::");
        i += length - 1;
      } else {
        p += sprintf(p, i && p[-1] != ':' ? ":%x" : "%x", a[2 * i] << 8 | a[2 * i + 1]);
      }
    }
  } else {
    errno = EAFNOSUPPORT;
    return NULL;
  }
  if (strlen(out) >= size) {
    errno = ENOSPC;
    return NULL;
  }
  return strcpy(text, out);
}
int inet_aton(const char *text, struct in_addr *address) { return inet_pton(AF_INET, text, address) == 1; }
in_addr_t inet_addr(const char *text) {
  struct in_addr a;
  return inet_aton(text, &a) ? a.s_addr : INADDR_NONE;
}
char *inet_ntoa(struct in_addr address) {
  static __thread char text[INET_ADDRSTRLEN];
  return (char *)inet_ntop(AF_INET, &address, text, sizeof text);
}

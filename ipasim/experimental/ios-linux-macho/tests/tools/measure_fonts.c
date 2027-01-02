// Measures string widths through runtime/gfx.c (apx_font + apx_text_width) for tests/tools/fit_font_widths.py.
// Build inside the Linux dev/build container:
//   cc -O2 -Iruntime tests/tools/measure_fonts.c build/host/*-gfx.c.o \
//      -lcairo -lharfbuzz -lfreetype -ljpeg -lopenjp2 -lpng -lz -lm -lpthread -o /tmp/measure_fonts
#include "apx.h"
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

const char *apx_param(const char *name) {
  (void)name;
  return NULL;
}
void apx_log(const char *msg) { fprintf(stderr, "%s\n", msg); }
void apx_gap(const char *what) { (void)what; }
void apx_count(int what) { (void)what; }

int main(int argc, char **argv) {
  const char *family = argc > 1 ? argv[1] : "system";
  char line[4096];
  while (fgets(line, sizeof line, stdin)) {
    size_t len = strlen(line);
    while (len > 0 && (line[len - 1] == '\n' || line[len - 1] == '\r')) line[--len] = 0;
    char *p = line;
    double size = strtod(p, &p);
    while (*p == ' ') p++;
    int weight = (int)strtol(p, &p, 10);
    if (*p == ' ') p++;
    uint16_t utf16[4096];
    size_t n = 0;
    for (const unsigned char *s = (const unsigned char *)p; *s && n < 4096;) {
      uint32_t cp;
      if (*s < 0x80) cp = *s++;
      else if ((*s & 0xE0) == 0xC0 && s[1]) { cp = (*s & 0x1F) << 6 | (s[1] & 0x3F); s += 2; }
      else if ((*s & 0xF0) == 0xE0 && s[1] && s[2]) { cp = (*s & 0x0F) << 12 | (s[1] & 0x3F) << 6 | (s[2] & 0x3F); s += 3; }
      else if ((*s & 0xF8) == 0xF0 && s[1] && s[2] && s[3]) {
        cp = (*s & 0x07) << 18 | (s[1] & 0x3F) << 12 | (s[2] & 0x3F) << 6 | (s[3] & 0x3F);
        s += 4;
      } else { cp = *s++; }
      if (cp < 0x10000) utf16[n++] = (uint16_t)cp;
      else if (n + 1 < 4096) {
        cp -= 0x10000;
        utf16[n++] = (uint16_t)(0xD800 | (cp >> 10));
        utf16[n++] = (uint16_t)(0xDC00 | (cp & 0x3FF));
      }
    }
    ApxFont *f = apx_font(family, weight, 0);
    double w = apx_text_width(f, size, utf16, n, NULL);
    printf("%.6f\n", w);
  }
  return 0;
}

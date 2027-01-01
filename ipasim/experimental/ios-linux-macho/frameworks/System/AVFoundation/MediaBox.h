// The boxes of MPEG-4 and QuickTime files: for MediaFile.c and MediaSamples.c.
#ifndef APX_MEDIABOX_H
#define APX_MEDIABOX_H
#include <stddef.h>
#include <stdint.h>

typedef struct { const uint8_t *p; size_t n; } Bytes;
static inline uint32_t be16(const uint8_t *p) { return p[0] << 8 | p[1]; }
static inline uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | p[1] << 16 | p[2] << 8 | p[3]; }
static inline uint64_t be64(const uint8_t *p) { return (uint64_t)be32(p) << 32 | be32(p + 4); }
static inline uint32_t at32(Bytes b, size_t at) { return b.n >= 4 && at <= b.n - 4 ? be32(b.p + at) : 0; }

// The next box of `in`, which goes on behind it. 0 at the end, and where no box can be.
static inline int next(Bytes *in, uint32_t *type, Bytes *body) {
  if (in->n < 8) return 0;
  uint64_t n = be32(in->p), head = 8;
  if (n == 1) {
    if (in->n < 16) return 0;
    n = be64(in->p + 8), head = 16;
  } else if (n == 0) {
    n = in->n;
  }
  if (n < head || n > in->n) return 0;
  *type = be32(in->p + 4);
  *body = (Bytes){in->p + head, (size_t)(n - head)};
  *in = (Bytes){in->p + n, in->n - (size_t)n};
  return 1;
}
static inline Bytes find(Bytes in, uint32_t type) {
  uint32_t t;
  Bytes body;
  while (next(&in, &t, &body)) {
    if (t == type) return body;
  }
  return (Bytes){NULL, 0};
}
#endif

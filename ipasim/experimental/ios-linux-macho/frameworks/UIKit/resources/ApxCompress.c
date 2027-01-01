#include "ApxCompress.h"

#include <stdlib.h>
#include <string.h>

static uint32_t rd32(const uint8_t *p) {
  return p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}
static uint64_t rd64(const uint8_t *p) { return rd32(p) | (uint64_t)rd32(p + 4) << 32; }

// Output so far, shared by the blocks of a stream: matches may reach back into earlier blocks.
typedef struct {
  uint8_t *base;
  size_t pos, size;
} Out;

static int put_literals(Out *o, const uint8_t *from, size_t n) {
  if (n > o->size - o->pos) return 0;
  if (n) memcpy(o->base + o->pos, from, n);
  o->pos += n;
  return 1;
}

static int put_match(Out *o, size_t distance, size_t n) {
  if (!n) return 1;
  if (!distance || distance > o->pos || n > o->size - o->pos) return 0;
  uint8_t *to = o->base + o->pos;
  const uint8_t *from = to - distance;
  o->pos += n;
  if (distance >= n) {
    memcpy(to, from, n);
  } else {
    for (size_t i = 0; i < n; i++) to[i] = from[i];
  }
  return 1;
}

// ---- LZVN: an opcode holds a literal count, a match length and a distance, each possibly absent ----

static int lzvn(Out *o, const uint8_t *s, size_t n) {
  size_t p = 0, distance = 0;
  while (p < n) {
    uint8_t op = s[p];
    size_t left = n - p, literals = op >> 6, match = (op >> 3 & 7) + 3, head;
    if (op == 0x06) return 1;
    if (op == 0x0e || op == 0x16) {
      p++;
      continue;
    }
    if (op >= 0xf0) {  // a match at the last distance
      literals = 0;
      if (op == 0xf0) {
        if (left < 2) return 0;
        match = s[p + 1] + 16u;
        head = 2;
      } else {
        match = op & 15;
        head = 1;
      }
    } else if (op >= 0xe0) {  // literals only
      match = 0;
      if (op == 0xe0) {
        if (left < 2) return 0;
        literals = s[p + 1] + 16u;
        head = 2;
      } else {
        literals = op & 15;
        head = 1;
      }
    } else if (op >= 0xa0 && op < 0xc0) {  // 14 bits of distance, 5 of length
      if (left < 3) return 0;
      literals = op >> 3 & 3;
      match = (size_t)((op & 7) << 2 | (s[p + 1] & 3)) + 3;
      distance = (size_t)s[p + 1] >> 2 | (size_t)s[p + 2] << 6;
      head = 3;
    } else if ((op >= 0x70 && op < 0x80) || (op >= 0xd0 && op < 0xe0)) {
      return 0;
    } else if ((op & 7) == 7) {  // 16 bits of distance
      if (left < 3) return 0;
      distance = (size_t)s[p + 1] | (size_t)s[p + 2] << 8;
      head = 3;
    } else if ((op & 7) == 6) {  // the last distance
      if (op < 0x40) return 0;
      head = 1;
    } else {
      if (left < 2) return 0;
      distance = (size_t)(op & 7) << 8 | s[p + 1];
      head = 2;
    }
    p += head;
    if (literals > n - p || !put_literals(o, s + p, literals) || !put_match(o, distance, match)) return 0;
    p += literals;
  }
  return 1;
}

ptrdiff_t apx_lzvn_decode(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size) {
  Out o = {dst, 0, dst_size};
  return lzvn(&o, src, src_size) ? (ptrdiff_t)o.pos : -1;
}

// ---- FSE coded blocks ----

// A bit stream written forwards and read from its end backwards.
typedef struct {
  const uint8_t *s;
  size_t bits;  // unread
  int bad;
} Bits;

static uint32_t take(Bits *b, unsigned n) {
  if (n > b->bits) {
    b->bad = 1;
    return 0;
  }
  if (!n) return 0;
  b->bits -= n;
  size_t at = b->bits >> 3, end = (b->bits + n + 7) >> 3;
  uint64_t v = 0;
  for (size_t i = end; i > at; i--) v = v << 8 | b->s[i - 1];
  return (uint32_t)(v >> (b->bits & 7)) & (uint32_t)((1ull << n) - 1);
}

typedef struct {
  int16_t delta;
  uint8_t bits, extra;
  uint32_t value;
} Entry;

enum { L_SYMBOLS = 20, M_SYMBOLS = 20, D_SYMBOLS = 64, LIT_SYMBOLS = 256 };
enum { L_STATES = 64, M_STATES = 64, D_STATES = 256, LIT_STATES = 1024 };

static const uint8_t l_extra[L_SYMBOLS] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 3, 5, 8};
static const uint8_t m_extra[M_SYMBOLS] = {0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 5, 8, 11};

static int fse_table(Entry *t, int states, const uint16_t *freq, int symbols, const uint8_t *extra) {
  int total = 0, at = 0;
  uint32_t base = 0;
  for (int i = 0; i < symbols; i++) total += freq[i];
  if (total != states) return total == 0 ? 0 : -1;
  for (int i = 0; i < symbols; i++) {
    int f = freq[i], x = extra ? extra[i] : 0, k = 0;
    while (f && f << k < states) k++;
    int split = (2 * states >> k) - f;
    for (int j = 0; j < f; j++, at++) {
      if (j < split) {
        t[at] = (Entry){(int16_t)(((f + j) << k) - states), (uint8_t)k, (uint8_t)x, extra ? base : (uint32_t)i};
      } else {
        t[at] = (Entry){(int16_t)((j - split) << (k - 1)), (uint8_t)(k - 1), (uint8_t)x, extra ? base : (uint32_t)i};
      }
    }
    base += 1u << x;
  }
  return 1;
}

static uint32_t fse_next(Bits *b, const Entry *t, int states, uint32_t *state) {
  const Entry *e = &t[*state];
  uint32_t v = take(b, e->bits + e->extra);
  *state = (uint32_t)(e->delta + (int32_t)(v >> e->extra)) & (uint32_t)(states - 1);
  return e->value + (v & ((1u << e->extra) - 1));
}

typedef struct {
  uint32_t raw, literals, literal_bytes, matches, lmd_bytes, literal_state[4], l, m, d;
  int literal_bits, lmd_bits;  // -7..0: unused bits at the end of the stream
  uint16_t freq[L_SYMBOLS + M_SYMBOLS + D_SYMBOLS + LIT_SYMBOLS];
  size_t size;  // of the header
} Header;

static int header_v1(Header *h, const uint8_t *s, size_t n) {
  // magic, raw, payload, literals, matches, literal bytes, lmd bytes, literal bits, 4 states, lmd bits, 3 states
  h->size = 772;
  if (n < h->size) return 0;
  h->raw = rd32(s + 4);
  h->literals = rd32(s + 12);
  h->matches = rd32(s + 16);
  h->literal_bytes = rd32(s + 20);
  h->lmd_bytes = rd32(s + 24);
  h->literal_bits = (int32_t)rd32(s + 28);
  for (int i = 0; i < 4; i++) h->literal_state[i] = rd32(s + 32 + 2 * i) & 0xffff;
  h->lmd_bits = (int32_t)rd32(s + 40);
  h->l = rd32(s + 44) & 0xffff;
  h->m = rd32(s + 46) & 0xffff;
  h->d = rd32(s + 48) & 0xffff;
  for (size_t i = 0; i < sizeof h->freq / 2; i++) h->freq[i] = (uint16_t)(s[50 + 2 * i] | s[51 + 2 * i] << 8);
  return 1;
}

static int header_v2(Header *h, const uint8_t *s, size_t n) {
  if (n < 32) return 0;
  h->raw = rd32(s + 4);
  uint64_t a = rd64(s + 8), b = rd64(s + 16), c = rd64(s + 24);
  h->literals = a & 0xfffff;
  h->literal_bytes = a >> 20 & 0xfffff;
  h->matches = a >> 40 & 0xfffff;
  h->literal_bits = (int)(a >> 60 & 7) - 7;
  for (int i = 0; i < 4; i++) h->literal_state[i] = b >> 10 * i & 0x3ff;
  h->lmd_bytes = b >> 40 & 0xfffff;
  h->lmd_bits = (int)(b >> 60 & 7) - 7;
  h->size = (uint32_t)c;
  h->l = c >> 32 & 0x3ff;
  h->m = c >> 42 & 0x3ff;
  h->d = c >> 52 & 0x3ff;
  if (h->size < 32 || h->size > n) return 0;
  memset(h->freq, 0, sizeof h->freq);
  if (h->size == 32) return 1;
  // Frequencies: a prefix code, least significant bit first.
  uint32_t acc = 0;
  int have = 0;
  size_t p = 32;
  for (size_t i = 0; i < sizeof h->freq / 2; i++) {
    while (have <= 24 && p < h->size) {
      acc |= (uint32_t)s[p++] << have;
      have += 8;
    }
    int bits, value;
    switch (acc & 7) {
      case 0: case 4: bits = 2; value = 0; break;
      case 2: case 6: bits = 2; value = 1; break;
      case 1: bits = 3; value = 2; break;
      case 5: bits = 3; value = 3; break;
      case 3: bits = 5; value = 4 + (acc >> 3 & 3); break;
      default:
        if (acc & 8) {
          bits = 14;
          value = 24 + (acc >> 4 & 0x3ff);
        } else {
          bits = 8;
          value = 8 + (acc >> 4 & 15);
        }
    }
    if (bits > have) return 0;
    h->freq[i] = (uint16_t)value;
    acc >>= bits;
    have -= bits;
  }
  return have < 8 && p == h->size;
}

typedef struct {
  Entry l[L_STATES], m[M_STATES], d[D_STATES], lit[LIT_STATES];
  uint8_t literals[1 << 20];
} Scratch;

// Returns the block's size in src, 0 for damage.
static size_t fse_block(Out *o, const uint8_t *s, size_t n, int v2, Scratch *t) {
  Header h;
  if (!(v2 ? header_v2(&h, s, n) : header_v1(&h, s, n))) return 0;
  size_t left = n - h.size;
  if (h.literal_bytes > left || h.lmd_bytes > left - h.literal_bytes) return 0;
  if (h.literals > sizeof t->literals || (h.literals & 3) || h.raw > o->size - o->pos) return 0;
  if (h.literal_bits < -7 || h.literal_bits > 0 || h.lmd_bits < -7 || h.lmd_bits > 0) return 0;
  if (h.l >= L_STATES || h.m >= M_STATES || h.d >= D_STATES) return 0;
  uint8_t d_extra[D_SYMBOLS];
  for (int i = 0; i < D_SYMBOLS; i++) d_extra[i] = (uint8_t)(i / 4);
  const uint16_t *f = h.freq;
  int lt = fse_table(t->l, L_STATES, f, L_SYMBOLS, l_extra);
  int mt = fse_table(t->m, M_STATES, f + L_SYMBOLS, M_SYMBOLS, m_extra);
  int dt = fse_table(t->d, D_STATES, f + L_SYMBOLS + M_SYMBOLS, D_SYMBOLS, d_extra);
  int litt = fse_table(t->lit, LIT_STATES, f + L_SYMBOLS + M_SYMBOLS + D_SYMBOLS, LIT_SYMBOLS, NULL);
  if (lt < 0 || mt < 0 || dt < 0 || litt < 0 || (h.matches && (lt != 1 || mt != 1 || dt != 1)) ||
      (h.literals && litt != 1))
    return 0;

  const uint8_t *p = s + h.size;
  Bits b = {p, (size_t)h.literal_bytes * 8, 0};
  take(&b, (unsigned)-h.literal_bits);
  for (int i = 0; i < 4; i++) {
    if (h.literal_state[i] >= LIT_STATES) return 0;
  }
  for (uint32_t i = 0; i < h.literals && !b.bad; i++) {
    t->literals[i] = (uint8_t)fse_next(&b, t->lit, LIT_STATES, &h.literal_state[i & 3]);
  }
  if (b.bad) return 0;

  b = (Bits){p + h.literal_bytes, (size_t)h.lmd_bytes * 8, 0};
  take(&b, (unsigned)-h.lmd_bits);
  size_t distance = 0, used = 0, end = o->pos + h.raw;
  for (uint32_t i = 0; i < h.matches; i++) {
    uint32_t l = fse_next(&b, t->l, L_STATES, &h.l);
    uint32_t m = fse_next(&b, t->m, M_STATES, &h.m);
    uint32_t d = fse_next(&b, t->d, D_STATES, &h.d);
    if (d) distance = d;
    if (b.bad || l > h.literals - used) return 0;
    if (!put_literals(o, t->literals + used, l) || !put_match(o, distance, m) || o->pos > end) return 0;
    used += l;
  }
  return o->pos == end ? h.size + h.literal_bytes + h.lmd_bytes : 0;
}

ptrdiff_t apx_lzfse_decode(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size) {
  Out o = {dst, 0, dst_size};
  Scratch *scratch = NULL;
  size_t p = 0;
  int ok = 0;
  while (src_size - p >= 4) {
    const uint8_t *s = src + p;
    size_t left = src_size - p;
    if (memcmp(s, "bvx", 3)) break;
    if (s[3] == '$') {
      ok = 1;
      break;
    }
    if (s[3] == '-') {
      if (left < 8 || rd32(s + 4) > left - 8 || !put_literals(&o, s + 8, rd32(s + 4))) break;
      p += 8 + (size_t)rd32(s + 4);
    } else if (s[3] == 'n') {
      if (left < 12) break;
      uint32_t raw = rd32(s + 4), size = rd32(s + 8);
      if (size > left - 12 || raw > o.size - o.pos) break;
      Out part = {o.base, o.pos, o.pos + raw};
      if (!lzvn(&part, s + 12, size) || part.pos != part.size) break;
      o.pos = part.pos;
      p += 12 + (size_t)size;
    } else if (s[3] == '1' || s[3] == '2') {
      if (!scratch && !(scratch = malloc(sizeof *scratch))) break;
      size_t used = fse_block(&o, s, left, s[3] == '2', scratch);
      if (!used) break;
      p += used;
    } else {
      break;
    }
  }
  free(scratch);
  return ok ? (ptrdiff_t)o.pos : -1;
}

// ---- Deflate ----

typedef struct {
  const uint8_t *s;
  size_t n, p;
  uint32_t acc;
  int have, bad;
} In;

static uint32_t in_bits(In *in, int n) {
  while (in->have < n) {
    if (in->p >= in->n) {
      in->bad = 1;
      return 0;
    }
    in->acc |= (uint32_t)in->s[in->p++] << in->have;
    in->have += 8;
  }
  uint32_t v = in->acc & ((1u << n) - 1);
  in->acc >>= n;
  in->have -= n;
  return v;
}

typedef struct {
  uint16_t count[16], symbol[288];
} Huffman;

static int huffman(Huffman *h, const uint8_t *lengths, int n) {
  uint16_t offset[16] = {0};
  memset(h->count, 0, sizeof h->count);
  for (int i = 0; i < n; i++) h->count[lengths[i]]++;
  h->count[0] = 0;
  int left = 1;
  for (int i = 1; i < 16; i++) {
    left = left * 2 - h->count[i];
    if (left < 0) return 0;
    if (i < 15) offset[i + 1] = (uint16_t)(offset[i] + h->count[i]);
  }
  for (int i = 0; i < n; i++) {
    if (lengths[i]) h->symbol[offset[lengths[i]]++] = (uint16_t)i;
  }
  return 1;
}

static int symbol(In *in, const Huffman *h) {
  int code = 0, first = 0, index = 0;
  for (int length = 1; length < 16; length++) {
    code |= (int)in_bits(in, 1);
    if (in->bad) return -1;
    int count = h->count[length];
    if (code - count < first) return h->symbol[index + code - first];
    index += count;
    first = (first + count) << 1;
    code <<= 1;
  }
  return -1;
}

static int inflate_codes(Out *o, In *in, const Huffman *literals, const Huffman *distances) {
  static const uint16_t length_base[29] = {3,  4,  5,  6,  7,  8,  9,  10, 11,  13,  15,  17,  19,  23, 27,
                                           31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258};
  static const uint8_t length_extra[29] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2,
                                           2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0};
  for (;;) {
    int s = symbol(in, literals);
    if (s < 0) return 0;
    if (s == 256) return 1;
    if (s < 256) {
      uint8_t c = (uint8_t)s;
      if (!put_literals(o, &c, 1)) return 0;
      continue;
    }
    if ((s -= 257) >= 29) return 0;
    size_t length = length_base[s] + in_bits(in, length_extra[s]);
    int d = symbol(in, distances);
    if (d < 0 || d >= 30) return 0;
    int extra = d < 4 ? 0 : d / 2 - 1;
    size_t distance = d < 4 ? (size_t)d + 1 : ((size_t)(2 + (d & 1)) << extra) + 1;
    distance += in_bits(in, extra);
    if (in->bad || !put_match(o, distance, length)) return 0;
  }
}

static int inflate_block(Out *o, In *in, int dynamic) {
  Huffman literals, distances;
  uint8_t lengths[320];
  if (!dynamic) {
    for (int i = 0; i < 288; i++) lengths[i] = i < 144 ? 8 : i < 256 ? 9 : i < 280 ? 7 : 8;
    huffman(&literals, lengths, 288);
    memset(lengths, 5, 30);
    huffman(&distances, lengths, 30);
    return inflate_codes(o, in, &literals, &distances);
  }
  static const uint8_t order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
  int nlit = (int)in_bits(in, 5) + 257, ndist = (int)in_bits(in, 5) + 1, ncode = (int)in_bits(in, 4) + 4;
  if (in->bad || nlit > 286 || ndist > 30) return 0;
  memset(lengths, 0, 19);
  for (int i = 0; i < ncode; i++) lengths[order[i]] = (uint8_t)in_bits(in, 3);
  if (in->bad || !huffman(&literals, lengths, 19)) return 0;
  for (int i = 0; i < nlit + ndist;) {
    int s = symbol(in, &literals);
    if (s < 0) return 0;
    if (s < 16) {
      lengths[i++] = (uint8_t)s;
      continue;
    }
    if (s == 16 && !i) return 0;
    uint8_t v = s == 16 ? lengths[i - 1] : 0;
    int times = s == 16 ? 3 + (int)in_bits(in, 2) : s == 17 ? 3 + (int)in_bits(in, 3) : 11 + (int)in_bits(in, 7);
    if (in->bad || times > nlit + ndist - i) return 0;
    while (times--) lengths[i++] = v;
  }
  return huffman(&literals, lengths, nlit) && huffman(&distances, lengths + nlit, ndist) &&
         inflate_codes(o, in, &literals, &distances);
}

ptrdiff_t apx_inflate(uint8_t *dst, size_t dst_size, const uint8_t *src, size_t src_size) {
  size_t p = 0;
  if (src_size >= 18 && src[0] == 0x1f && src[1] == 0x8b && src[2] == 8) {
    uint8_t flags = src[3];
    p = 10;
    if (flags & 4) p += 2 + (size_t)(src[10] | src[11] << 8);
    for (int i = 0; i < 2; i++) {
      if (!(flags & (8 << i))) continue;
      while (p < src_size && src[p]) p++;
      p++;
    }
    if (flags & 2) p += 2;
    if (p > src_size) return -1;
  } else if (src_size >= 2 && (src[0] & 15) == 8 && !((src[0] << 8 | src[1]) % 31) && !(src[1] & 32)) {
    p = 2;
  }
  Out o = {dst, 0, dst_size};
  In in = {src, src_size, p, 0, 0, 0};
  for (int last = 0; !last;) {
    last = (int)in_bits(&in, 1);
    uint32_t type = in_bits(&in, 2);
    if (in.bad || type == 3) return -1;
    if (type) {
      if (!inflate_block(&o, &in, type == 2)) return -1;
      continue;
    }
    in.acc = 0;
    in.have = 0;
    if (in.n - in.p < 4) return -1;
    uint32_t v = rd32(in.s + in.p), n = v & 0xffff;
    in.p += 4;
    if ((v >> 16) != (~v & 0xffff) || n > in.n - in.p || !put_literals(&o, in.s + in.p, n)) return -1;
    in.p += n;
  }
  return (ptrdiff_t)o.pos;
}

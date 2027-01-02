// MD5 (RFC 1321), SHA-1 and SHA-2 (FIPS 180-4), HMAC (RFC 2104), PBKDF2 (RFC 8018).
#include <CommonCrypto/CommonCrypto.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "apx.h"

static inline uint32_t rol(uint32_t x, int n) { return x << n | x >> (32 - n); }
static inline uint32_t ror(uint32_t x, int n) { return x >> n | x << (32 - n); }
static inline uint64_t ror64(uint64_t x, int n) { return x >> n | x << (64 - n); }
static inline uint32_t le32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }
static inline uint32_t be32(const uint8_t *p) { return __builtin_bswap32(le32(p)); }
static inline uint64_t be64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return __builtin_bswap64(v); }
static inline void put32(uint8_t *p, uint32_t v) { v = __builtin_bswap32(v); memcpy(p, &v, 4); }
static inline void put64(uint8_t *p, uint64_t v) { v = __builtin_bswap64(v); memcpy(p, &v, 8); }

static void md5_block(uint32_t *h, const uint8_t *p) {
  static const uint32_t K[64] = {
      0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee, 0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
      0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be, 0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
      0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa, 0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
      0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed, 0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
      0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c, 0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
      0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05, 0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
      0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039, 0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
      0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1, 0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391};
  static const uint8_t S[4][4] = {{7, 12, 17, 22}, {5, 9, 14, 20}, {4, 11, 16, 23}, {6, 10, 15, 21}};
  uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
  for (int i = 0; i < 64; i++) {
    uint32_t f;
    int g;
    if (i < 16) f = (b & c) | (~b & d), g = i;
    else if (i < 32) f = (d & b) | (~d & c), g = (5 * i + 1) & 15;
    else if (i < 48) f = b ^ c ^ d, g = (3 * i + 5) & 15;
    else f = c ^ (b | ~d), g = (7 * i) & 15;
    uint32_t t = d;
    d = c;
    c = b;
    b += rol(a + f + K[i] + le32(p + 4 * g), S[i / 16][i & 3]);
    a = t;
  }
  h[0] += a; h[1] += b; h[2] += c; h[3] += d;
}
static void sha1_block(uint32_t *h, const uint8_t *p) {
  uint32_t w[80], a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
  for (int i = 0; i < 16; i++) w[i] = be32(p + 4 * i);
  for (int i = 16; i < 80; i++) w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
  for (int i = 0; i < 80; i++) {
    uint32_t f = i < 20 ? ((b & c) | (~b & d)) + 0x5a827999 : i < 40 ? (b ^ c ^ d) + 0x6ed9eba1
               : i < 60 ? ((b & c) | (b & d) | (c & d)) + 0x8f1bbcdc : (b ^ c ^ d) + 0xca62c1d6;
    uint32_t t = rol(a, 5) + f + e + w[i];
    e = d; d = c; c = rol(b, 30); b = a; a = t;
  }
  h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
}
static void sha256_block(uint32_t *h, const uint8_t *p) {
  static const uint32_t K[64] = {
      0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
      0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
      0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
      0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
      0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
      0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
      0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
      0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2};
  uint32_t w[64], s[8];
  for (int i = 0; i < 16; i++) w[i] = be32(p + 4 * i);
  for (int i = 16; i < 64; i++) {
    uint32_t x = w[i - 15], y = w[i - 2];
    w[i] = w[i - 16] + w[i - 7] + (ror(x, 7) ^ ror(x, 18) ^ x >> 3) + (ror(y, 17) ^ ror(y, 19) ^ y >> 10);
  }
  memcpy(s, h, sizeof s);
#define a s[0]
#define b s[1]
#define c s[2]
#define d s[3]
#define e s[4]
#define f s[5]
#define g s[6]
#define k s[7]
  for (int i = 0; i < 64; i++) {
    uint32_t t = k + (ror(e, 6) ^ ror(e, 11) ^ ror(e, 25)) + ((e & f) ^ (~e & g)) + K[i] + w[i];
    uint32_t u = (ror(a, 2) ^ ror(a, 13) ^ ror(a, 22)) + ((a & b) ^ (a & c) ^ (b & c));
    k = g; g = f; f = e; e = d + t; d = c; c = b; b = a; a = t + u;
  }
  for (int i = 0; i < 8; i++) h[i] += s[i];
}
static void sha512_block(uint64_t *h, const uint8_t *p) {
  static const uint64_t K[80] = {
      0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc, 0x3956c25bf348b538,
      0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118, 0xd807aa98a3030242, 0x12835b0145706fbe,
      0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2, 0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235,
      0xc19bf174cf692694, 0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
      0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5, 0x983e5152ee66dfab,
      0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4, 0xc6e00bf33da88fc2, 0xd5a79147930aa725,
      0x06ca6351e003826f, 0x142929670a0e6e70, 0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed,
      0x53380d139d95b3df, 0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
      0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30, 0xd192e819d6ef5218,
      0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8, 0x19a4c116b8d2d0c8, 0x1e376c085141ab53,
      0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8, 0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373,
      0x682e6ff3d6b2b8a3, 0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
      0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b, 0xca273eceea26619c,
      0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178, 0x06f067aa72176fba, 0x0a637dc5a2c898a6,
      0x113f9804bef90dae, 0x1b710b35131c471b, 0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc,
      0x431d67c49c100d4c, 0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817};
  uint64_t w[80], s[8];
  for (int i = 0; i < 16; i++) w[i] = be64(p + 8 * i);
  for (int i = 16; i < 80; i++) {
    uint64_t x = w[i - 15], y = w[i - 2];
    w[i] = w[i - 16] + w[i - 7] + (ror64(x, 1) ^ ror64(x, 8) ^ x >> 7) + (ror64(y, 19) ^ ror64(y, 61) ^ y >> 6);
  }
  memcpy(s, h, sizeof s);
  for (int i = 0; i < 80; i++) {
    uint64_t t = k + (ror64(e, 14) ^ ror64(e, 18) ^ ror64(e, 41)) + ((e & f) ^ (~e & g)) + K[i] + w[i];
    uint64_t u = (ror64(a, 28) ^ ror64(a, 34) ^ ror64(a, 39)) + ((a & b) ^ (a & c) ^ (b & c));
    k = g; g = f; f = e; e = d + t; d = c; c = b; b = a; a = t + u;
  }
#undef a
#undef b
#undef c
#undef d
#undef e
#undef f
#undef g
#undef k
  for (int i = 0; i < 8; i++) h[i] += s[i];
}

// Feeds bytes through a block buffer: `fill` bytes of it are in use. Returns how many are in use afterwards.
#define FEED(block_size, state, compress) \
  const uint8_t *p = data; \
  size_t n = len; \
  if (fill) { \
    size_t take = n < block_size - fill ? n : block_size - fill; \
    memcpy(buffer + fill, p, take); \
    fill += take; p += take; n -= take; \
    if (fill < block_size) return; \
    compress(state, buffer); \
  } \
  for (; n >= block_size; p += block_size, n -= block_size) compress(state, p); \
  memcpy(buffer, p, n);

// ---- MD2 (RFC 1319) and MD4 (RFC 1320): no protection any more, but keys of caches and parts of old protocols ----
static void md2_block(CC_MD2_CTX *c, const uint8_t *p, bool last) {
  static const uint8_t S[256] = {
      41, 46, 67, 201, 162, 216, 124, 1, 61, 54, 84, 161, 236, 240, 6, 19, 98, 167, 5, 243, 192, 199,
      115, 140, 152, 147, 43, 217, 188, 76, 130, 202, 30, 155, 87, 60, 253, 212, 224, 22, 103, 66, 111, 24,
      138, 23, 229, 18, 190, 78, 196, 214, 218, 158, 222, 73, 160, 251, 245, 142, 187, 47, 238, 122, 169, 104,
      121, 145, 21, 178, 7, 63, 148, 194, 16, 137, 11, 34, 95, 33, 128, 127, 93, 154, 90, 144, 50, 39,
      53, 62, 204, 231, 191, 247, 151, 3, 255, 25, 48, 179, 72, 165, 181, 209, 215, 94, 146, 42, 172, 86,
      170, 198, 79, 184, 56, 210, 150, 164, 125, 182, 118, 252, 107, 226, 156, 116, 4, 241, 69, 157, 112, 89,
      100, 113, 135, 32, 134, 91, 207, 101, 230, 45, 168, 2, 27, 96, 37, 173, 174, 176, 185, 246, 28, 70,
      97, 105, 52, 64, 126, 15, 85, 71, 163, 35, 221, 81, 175, 58, 195, 92, 249, 206, 186, 197, 234, 38,
      44, 83, 13, 110, 133, 40, 132, 9, 211, 223, 205, 244, 65, 129, 77, 82, 106, 220, 55, 200, 108, 193,
      171, 250, 36, 225, 123, 8, 12, 189, 177, 74, 120, 136, 149, 139, 227, 99, 232, 109, 233, 203, 213, 254,
      59, 0, 29, 57, 242, 239, 183, 14, 102, 88, 208, 228, 166, 119, 114, 248, 235, 117, 75, 10, 49, 68,
      80, 180, 143, 237, 31, 26, 219, 153, 141, 51, 159, 17, 131, 20};
  uint8_t *sum = (uint8_t *)c->cksm, *state = (uint8_t *)c->state, x[48], t = 0;
  memcpy(x, state, 16);
  for (int i = 0; i < 16; i++) x[16 + i] = p[i], x[32 + i] = p[i] ^ x[i];
  for (int i = 0; i < 18; t += i++)
    for (int k = 0; k < 48; k++) t = x[k] ^= S[t];
  memcpy(state, x, 16);
  t = sum[15];
  for (int i = 0; !last && i < 16; i++) t = sum[i] ^= S[p[i] ^ t];
}
int CC_MD2_Init(CC_MD2_CTX *c) {
  memset(c, 0, sizeof *c);
  return 1;
}
int CC_MD2_Update(CC_MD2_CTX *c, const void *data, CC_LONG len) {
  for (CC_LONG i = 0; i < len; i++) {
    c->data[c->num++] = ((const uint8_t *)data)[i];
    if (c->num < 16) continue;
    md2_block(c, c->data, false);
    c->num = 0;
  }
  return 1;
}
int CC_MD2_Final(unsigned char *md, CC_MD2_CTX *c) {
  uint8_t pad[16], sum[16];
  memset(pad, 16 - c->num, sizeof pad);
  CC_MD2_Update(c, pad, 16 - c->num);
  memcpy(sum, c->cksm, 16);
  md2_block(c, sum, true);
  if (md) memcpy(md, c->state, 16);
  memset(c, 0, sizeof *c);
  return 1;
}
static void md4_block(uint32_t *h, const uint8_t *p) {
  static const uint8_t S[3][4] = {{3, 7, 11, 19}, {3, 5, 9, 13}, {3, 9, 11, 15}};
  static const uint8_t G[3][16] = {{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
                                   {0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15},
                                   {0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15}};
  uint32_t a = h[0], b = h[1], c = h[2], d = h[3];
  for (int i = 0; i < 48; i++) {
    uint32_t f = i < 16 ? (b & c) | (~b & d)
               : i < 32 ? ((b & c) | (b & d) | (c & d)) + 0x5a827999 : (b ^ c ^ d) + 0x6ed9eba1;
    uint32_t t = rol(a + f + le32(p + 4 * G[i / 16][i & 15]), S[i / 16][i & 3]);
    a = d; d = c; c = b; b = t;
  }
  h[0] += a; h[1] += b; h[2] += c; h[3] += d;
}

// ---- MD5, SHA-1: their contexts have the same shape after the state ----
static void add_bits(uint32_t *low, uint32_t *high, size_t len) {
  uint64_t bits = ((uint64_t)*high << 32 | *low) + ((uint64_t)len << 3);
  *low = (uint32_t)bits;
  *high = (uint32_t)(bits >> 32);
}
static void md5_feed(CC_MD5_CTX *c, const void *data, size_t len) {
  uint8_t *buffer = (uint8_t *)c->data;
  size_t fill = c->num;
  add_bits(&c->Nl, &c->Nh, len);
  c->num = (int)((fill + len) % 64);
  FEED(64, &c->A, md5_block)
}
static void md4_feed(CC_MD4_CTX *c, const void *data, size_t len) {
  uint8_t *buffer = (uint8_t *)c->data;
  size_t fill = c->num;
  add_bits(&c->Nl, &c->Nh, len);
  c->num = (int)((fill + len) % 64);
  FEED(64, &c->A, md4_block)
}
static void sha1_feed(CC_SHA1_CTX *c, const void *data, size_t len) {
  uint8_t *buffer = (uint8_t *)c->data;
  size_t fill = c->num;
  add_bits(&c->Nl, &c->Nh, len);
  c->num = (int)((fill + len) % 64);
  FEED(64, &c->h0, sha1_block)
}
static const uint8_t kPad[128] = {0x80};
int CC_MD4_Init(CC_MD4_CTX *c) {
  memset(c, 0, sizeof *c);
  c->A = 0x67452301; c->B = 0xefcdab89; c->C = 0x98badcfe; c->D = 0x10325476;
  return 1;
}
int CC_MD4_Update(CC_MD4_CTX *c, const void *data, CC_LONG len) {
  md4_feed(c, data, len);
  return 1;
}
int CC_MD4_Final(unsigned char *md, CC_MD4_CTX *c) {
  uint32_t bits[2] = {c->Nl, c->Nh};
  md4_feed(c, kPad, (c->num < 56 ? 56 : 120) - c->num);
  md4_feed(c, bits, 8);
  if (md) memcpy(md, &c->A, 16);
  memset(c, 0, sizeof *c);
  return 1;
}
int CC_MD5_Init(CC_MD5_CTX *c) {
  memset(c, 0, sizeof *c);
  c->A = 0x67452301; c->B = 0xefcdab89; c->C = 0x98badcfe; c->D = 0x10325476;
  return 1;
}
int CC_MD5_Update(CC_MD5_CTX *c, const void *data, CC_LONG len) {
  md5_feed(c, data, len);
  return 1;
}
int CC_MD5_Final(unsigned char *md, CC_MD5_CTX *c) {
  uint32_t bits[2] = {c->Nl, c->Nh};
  md5_feed(c, kPad, (c->num < 56 ? 56 : 120) - c->num);
  md5_feed(c, bits, 8);
  if (md) memcpy(md, &c->A, 16);
  memset(c, 0, sizeof *c);
  return 1;
}
int CC_SHA1_Init(CC_SHA1_CTX *c) {
  memset(c, 0, sizeof *c);
  c->h0 = 0x67452301; c->h1 = 0xefcdab89; c->h2 = 0x98badcfe; c->h3 = 0x10325476; c->h4 = 0xc3d2e1f0;
  return 1;
}
int CC_SHA1_Update(CC_SHA1_CTX *c, const void *data, CC_LONG len) {
  sha1_feed(c, data, len);
  return 1;
}
int CC_SHA1_Final(unsigned char *md, CC_SHA1_CTX *c) {
  uint8_t bits[8];
  put64(bits, (uint64_t)c->Nh << 32 | c->Nl);
  sha1_feed(c, kPad, (c->num < 56 ? 56 : 120) - c->num);
  sha1_feed(c, bits, 8);
  for (int i = 0; md && i < 5; i++) put32(md + 4 * i, (&c->h0)[i]);
  memset(c, 0, sizeof *c);
  return 1;
}

// ---- SHA-2 ----
static void sha256_feed(CC_SHA256_CTX *c, const void *data, size_t len) {
  uint8_t *buffer = (uint8_t *)c->wbuf;
  size_t fill = c->count[0] >> 3 & 63;
  add_bits(&c->count[0], &c->count[1], len);
  FEED(64, c->hash, sha256_block)
}
static void sha512_feed(CC_SHA512_CTX *c, const void *data, size_t len) {
  uint8_t *buffer = (uint8_t *)c->wbuf;
  size_t fill = c->count[0] >> 3 & 127;
  uint64_t bits = c->count[0] + ((uint64_t)len << 3);
  if (bits < c->count[0]) c->count[1]++;
  c->count[1] += (uint64_t)len >> 61;
  c->count[0] = bits;
  FEED(128, c->hash, sha512_block)
}
static int sha256_final(uint8_t *md, CC_SHA256_CTX *c, int words) {
  uint8_t bits[8];
  size_t fill = c->count[0] >> 3 & 63;
  put32(bits, c->count[1]);
  put32(bits + 4, c->count[0]);
  sha256_feed(c, kPad, (fill < 56 ? 56 : 120) - fill);
  sha256_feed(c, bits, 8);
  for (int i = 0; md && i < words; i++) put32(md + 4 * i, c->hash[i]);
  memset(c, 0, sizeof *c);
  return 1;
}
static int sha512_final(uint8_t *md, CC_SHA512_CTX *c, int words) {
  uint8_t bits[16];
  size_t fill = c->count[0] >> 3 & 127;
  put64(bits, c->count[1]);
  put64(bits + 8, c->count[0]);
  sha512_feed(c, kPad, (fill < 112 ? 112 : 240) - fill);
  sha512_feed(c, bits, 16);
  for (int i = 0; md && i < words; i++) put64(md + 8 * i, c->hash[i]);
  memset(c, 0, sizeof *c);
  return 1;
}
int CC_SHA224_Init(CC_SHA256_CTX *c) {
  static const uint32_t start[8] = {0xc1059ed8, 0x367cd507, 0x3070dd17, 0xf70e5939,
                                    0xffc00b31, 0x68581511, 0x64f98fa7, 0xbefa4fa4};
  memset(c, 0, sizeof *c);
  memcpy(c->hash, start, sizeof start);
  return 1;
}
int CC_SHA256_Init(CC_SHA256_CTX *c) {
  static const uint32_t start[8] = {0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
                                    0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19};
  memset(c, 0, sizeof *c);
  memcpy(c->hash, start, sizeof start);
  return 1;
}
int CC_SHA384_Init(CC_SHA512_CTX *c) {
  static const uint64_t start[8] = {0xcbbb9d5dc1059ed8, 0x629a292a367cd507, 0x9159015a3070dd17, 0x152fecd8f70e5939,
                                    0x67332667ffc00b31, 0x8eb44a8768581511, 0xdb0c2e0d64f98fa7, 0x47b5481dbefa4fa4};
  memset(c, 0, sizeof *c);
  memcpy(c->hash, start, sizeof start);
  return 1;
}
int CC_SHA512_Init(CC_SHA512_CTX *c) {
  static const uint64_t start[8] = {0x6a09e667f3bcc908, 0xbb67ae8584caa73b, 0x3c6ef372fe94f82b, 0xa54ff53a5f1d36f1,
                                    0x510e527fade682d1, 0x9b05688c2b3e6c1f, 0x1f83d9abfb41bd6b, 0x5be0cd19137e2179};
  memset(c, 0, sizeof *c);
  memcpy(c->hash, start, sizeof start);
  return 1;
}
int CC_SHA224_Update(CC_SHA256_CTX *c, const void *data, CC_LONG len) { sha256_feed(c, data, len); return 1; }
int CC_SHA256_Update(CC_SHA256_CTX *c, const void *data, CC_LONG len) { sha256_feed(c, data, len); return 1; }
int CC_SHA384_Update(CC_SHA512_CTX *c, const void *data, CC_LONG len) { sha512_feed(c, data, len); return 1; }
int CC_SHA512_Update(CC_SHA512_CTX *c, const void *data, CC_LONG len) { sha512_feed(c, data, len); return 1; }
int CC_SHA224_Final(unsigned char *md, CC_SHA256_CTX *c) { return sha256_final(md, c, 7); }
int CC_SHA256_Final(unsigned char *md, CC_SHA256_CTX *c) { return sha256_final(md, c, 8); }
int CC_SHA384_Final(unsigned char *md, CC_SHA512_CTX *c) { return sha512_final(md, c, 6); }
int CC_SHA512_Final(unsigned char *md, CC_SHA512_CTX *c) { return sha512_final(md, c, 8); }
// Without a buffer for the result nothing is computed.
#define ONE_SHOT(name, context) \
  unsigned char *name(const void *data, CC_LONG len, unsigned char *md) { \
    context c; \
    if (!md) return NULL; \
    name##_Init(&c); \
    if (data) name##_Update(&c, data, len); \
    name##_Final(md, &c); \
    return md; \
  }
ONE_SHOT(CC_MD2, CC_MD2_CTX)
ONE_SHOT(CC_MD4, CC_MD4_CTX)
ONE_SHOT(CC_MD5, CC_MD5_CTX)
ONE_SHOT(CC_SHA1, CC_SHA1_CTX)
ONE_SHOT(CC_SHA224, CC_SHA256_CTX)
ONE_SHOT(CC_SHA256, CC_SHA256_CTX)
ONE_SHOT(CC_SHA384, CC_SHA512_CTX)
ONE_SHOT(CC_SHA512, CC_SHA512_CTX)

// ---- HMAC ----
typedef struct {
  uint32_t algorithm;
  union { CC_MD5_CTX md5; CC_SHA1_CTX sha1; CC_SHA256_CTX sha256; CC_SHA512_CTX sha512; } inner;
  uint64_t outer[8];  // the outer hash's state after its key block
} Hmac;
_Static_assert(sizeof(Hmac) <= sizeof(CCHmacContext), "the HMAC state does not fit into an app's CCHmacContext");
static int hmac_block(uint32_t a) { return a == kCCHmacAlgSHA384 || a == kCCHmacAlgSHA512 ? 128 : 64; }
static int hmac_length(uint32_t a) {
  static const uint8_t n[] = {20, 16, 32, 48, 64, 28};
  return a < sizeof n ? n[a] : 0;
}
static void hash_init(Hmac *h) {
  switch (h->algorithm) {
    case kCCHmacAlgSHA1: CC_SHA1_Init(&h->inner.sha1); break;
    case kCCHmacAlgMD5: CC_MD5_Init(&h->inner.md5); break;
    case kCCHmacAlgSHA224: CC_SHA224_Init(&h->inner.sha256); break;
    case kCCHmacAlgSHA256: CC_SHA256_Init(&h->inner.sha256); break;
    case kCCHmacAlgSHA384: CC_SHA384_Init(&h->inner.sha512); break;
    case kCCHmacAlgSHA512: CC_SHA512_Init(&h->inner.sha512); break;
  }
}
static void hash_feed(Hmac *h, const void *data, size_t n) {
  switch (h->algorithm) {
    case kCCHmacAlgSHA1: sha1_feed(&h->inner.sha1, data, n); break;
    case kCCHmacAlgMD5: md5_feed(&h->inner.md5, data, n); break;
    case kCCHmacAlgSHA224: case kCCHmacAlgSHA256: sha256_feed(&h->inner.sha256, data, n); break;
    case kCCHmacAlgSHA384: case kCCHmacAlgSHA512: sha512_feed(&h->inner.sha512, data, n); break;
  }
}
static void hash_final(Hmac *h, uint8_t *md) {
  switch (h->algorithm) {
    case kCCHmacAlgSHA1: CC_SHA1_Final(md, &h->inner.sha1); break;
    case kCCHmacAlgMD5: CC_MD5_Final(md, &h->inner.md5); break;
    case kCCHmacAlgSHA224: CC_SHA224_Final(md, &h->inner.sha256); break;
    case kCCHmacAlgSHA256: CC_SHA256_Final(md, &h->inner.sha256); break;
    case kCCHmacAlgSHA384: CC_SHA384_Final(md, &h->inner.sha512); break;
    case kCCHmacAlgSHA512: CC_SHA512_Final(md, &h->inner.sha512); break;
  }
}
// The state words of the running hash, and their size.
static void *hash_state(Hmac *h, size_t *size) {
  *size = h->algorithm == kCCHmacAlgMD5 ? 16 : h->algorithm == kCCHmacAlgSHA1 ? 20 : hmac_block(h->algorithm) / 2;
  if (h->algorithm == kCCHmacAlgMD5) return &h->inner.md5.A;
  if (h->algorithm == kCCHmacAlgSHA1) return &h->inner.sha1.h0;
  return hmac_block(h->algorithm) == 64 ? (void *)h->inner.sha256.hash : (void *)h->inner.sha512.hash;
}
void CCHmacInit(CCHmacContext *ctx, CCHmacAlgorithm algorithm, const void *key, size_t keyLength) {
  Hmac *h = (Hmac *)ctx;
  uint8_t pad[128] = {0};
  memset(ctx, 0, sizeof *ctx);
  h->algorithm = algorithm;
  int block = hmac_block(algorithm);
  size_t size;
  if (keyLength > (size_t)block) {
    hash_init(h);
    hash_feed(h, key, keyLength);
    hash_final(h, pad);
  } else if (keyLength) {
    memcpy(pad, key, keyLength);
  }
  for (int i = 0; i < block; i++) pad[i] ^= 0x5c;
  hash_init(h);
  hash_feed(h, pad, block);
  void *state = hash_state(h, &size);
  memcpy(h->outer, state, size);
  for (int i = 0; i < block; i++) pad[i] ^= 0x5c ^ 0x36;
  hash_init(h);
  hash_feed(h, pad, block);
}
void CCHmacUpdate(CCHmacContext *ctx, const void *data, size_t dataLength) { hash_feed((Hmac *)ctx, data, dataLength); }
void CCHmacFinal(CCHmacContext *ctx, void *macOut) {
  Hmac *h = (Hmac *)ctx;
  uint8_t digest[64];
  size_t size;
  hash_final(h, digest);
  hash_init(h);
  void *state = hash_state(h, &size);
  memcpy(state, h->outer, size);  // as after its key block, which only has to be counted
  if (h->algorithm == kCCHmacAlgMD5) h->inner.md5.Nl = 512;
  else if (h->algorithm == kCCHmacAlgSHA1) h->inner.sha1.Nl = 512;
  else if (hmac_block(h->algorithm) == 64) h->inner.sha256.count[0] = 512;
  else h->inner.sha512.count[0] = 1024;
  hash_feed(h, digest, hmac_length(h->algorithm));
  hash_final(h, macOut);
}
void CCHmac(CCHmacAlgorithm algorithm, const void *key, size_t keyLength, const void *data, size_t dataLength,
            void *macOut) {
  CCHmacContext c;
  CCHmacInit(&c, algorithm, key, keyLength);
  if (dataLength) CCHmacUpdate(&c, data, dataLength);
  CCHmacFinal(&c, macOut);
}

// ---- PBKDF2 ----
int CCKeyDerivationPBKDF(CCPBKDFAlgorithm algorithm, const char *password, size_t passwordLen, const uint8_t *salt,
                         size_t saltLen, CCPseudoRandomAlgorithm prf, unsigned rounds, uint8_t *key, size_t keyLen) {
  static const uint8_t hmacs[] = {
      0, kCCHmacAlgSHA1, kCCHmacAlgSHA224, kCCHmacAlgSHA256, kCCHmacAlgSHA384, kCCHmacAlgSHA512};
  if (algorithm != kCCPBKDF2 || !prf || prf >= sizeof hmacs || !rounds || !key || !keyLen ||
      (!password && passwordLen) || (!salt && saltLen))
    return kCCParamError;
  int size = hmac_length(hmacs[prf]);
  CCHmacContext ready, c;
  CCHmacInit(&ready, hmacs[prf], password, passwordLen);
  for (uint32_t block = 1; keyLen; block++) {
    uint8_t u[64], t[64], number[4];
    put32(number, block);
    c = ready;
    CCHmacUpdate(&c, salt, saltLen);
    CCHmacUpdate(&c, number, 4);
    CCHmacFinal(&c, u);
    memcpy(t, u, size);
    for (unsigned i = 1; i < rounds; i++) {
      c = ready;
      CCHmacUpdate(&c, u, size);
      CCHmacFinal(&c, u);
      for (int k = 0; k < size; k++) t[k] ^= u[k];
    }
    size_t take = keyLen < (size_t)size ? keyLen : (size_t)size;
    memcpy(key, t, take);
    key += take;
    keyLen -= take;
  }
  return kCCSuccess;
}
unsigned CCCalibratePBKDF(CCPBKDFAlgorithm algorithm, size_t passwordLen, size_t saltLen, CCPseudoRandomAlgorithm prf,
                          size_t keyLen, uint32_t msec) {
  char password[128] = "password";
  uint8_t salt[128] = "salt", key[256];
  enum { Rounds = 2000 };
  if (keyLen > sizeof key) keyLen = sizeof key;
  double start = apx_now();
  if (CCKeyDerivationPBKDF(algorithm, password, passwordLen < 128 ? passwordLen : 128, salt,
                           saltLen < 128 ? saltLen : 128, prf, Rounds, key, keyLen))
    return 0;
  double took = apx_now() - start, rounds = took > 0 ? msec / 1000.0 / took * Rounds : 1e6;
  return rounds < 10000 ? 10000 : rounds > 4e9 ? 4000000000u : (unsigned)rounds;
}
CCRNGStatus CCRandomGenerateBytes(void *bytes, size_t count) {
  if (!count) return kCCSuccess;
  if (!bytes) return kCCParamError;
  arc4random_buf(bytes, count);
  return kCCSuccess;
}

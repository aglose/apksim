// AES (FIPS 197), DES and 3DES (FIPS 46-3), RC4; ECB, CBC, CFB, CFB8, OFB and CTR (SP 800-38A), XTS (SP 800-38E, IEEE 1619), PKCS7 padding.
// CAST, RC2 and Blowfish are libcrypto's (runtime/keys.c).
// Tables indexed by secret bytes: fine for tests, not hardened against timing attacks.
#include <CommonCrypto/CommonCryptor.h>
#include <dispatch/dispatch.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "apx.h"
#include "keys.h"

// ---- AES ----
static uint8_t sbox[256], inv_sbox[256];
static uint32_t te[256], td[256];  // the round's columns for the first row; the others are rotations
static inline uint8_t xtime(uint8_t x) { return (uint8_t)(x << 1 ^ (x >> 7) * 0x1b); }
static uint8_t mul(uint8_t a, uint8_t b) {
  uint8_t r = 0;
  for (; b; b >>= 1, a = xtime(a)) if (b & 1) r ^= a;
  return r;
}
static inline uint32_t ror(uint32_t x, int n) { return x >> n | x << (32 - n); }
static void aes_tables(void) {
  uint8_t p = 1, q = 1;
  do {  // p runs through all but 0 as powers of 3, q is its inverse
    p ^= xtime(p);
    q ^= q << 1;
    q ^= q << 2;
    q ^= q << 4;
    if (q & 0x80) q ^= 0x09;
    uint8_t x = q ^ (uint8_t)(q << 1 | q >> 7) ^ (uint8_t)(q << 2 | q >> 6) ^ (uint8_t)(q << 3 | q >> 5) ^
                (uint8_t)(q << 4 | q >> 4);
    sbox[p] = x ^ 0x63;
  } while (p != 1);
  sbox[0] = 0x63;
  for (int i = 0; i < 256; i++) inv_sbox[sbox[i]] = (uint8_t)i;
  for (int i = 0; i < 256; i++) {
    uint8_t s = sbox[i], v = inv_sbox[i];
    te[i] = (uint32_t)mul(s, 2) << 24 | (uint32_t)s << 16 | (uint32_t)s << 8 | mul(s, 3);
    td[i] = (uint32_t)mul(v, 14) << 24 | (uint32_t)mul(v, 9) << 16 | (uint32_t)mul(v, 13) << 8 | mul(v, 11);
  }
}
static inline uint32_t be32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return __builtin_bswap32(v); }
static inline void put32(uint8_t *p, uint32_t v) { v = __builtin_bswap32(v); memcpy(p, &v, 4); }
typedef struct { uint32_t enc[60], dec[60]; int rounds; } Aes;
static uint32_t sub_word(uint32_t w) {
  return (uint32_t)sbox[w >> 24] << 24 | (uint32_t)sbox[w >> 16 & 255] << 16 | (uint32_t)sbox[w >> 8 & 255] << 8 |
         sbox[w & 255];
}
static void aes_key(Aes *a, const uint8_t *key, size_t len) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ aes_tables(); });
  int nk = (int)len / 4, n = 4 * (nk + 7);
  uint8_t rcon = 1;
  a->rounds = nk + 6;
  for (int i = 0; i < nk; i++) a->enc[i] = be32(key + 4 * i);
  for (int i = nk; i < n; i++) {
    uint32_t t = a->enc[i - 1];
    if (i % nk == 0) {
      t = sub_word(ror(t, 24)) ^ (uint32_t)rcon << 24;
      rcon = xtime(rcon);
    } else if (nk > 6 && i % nk == 4) {
      t = sub_word(t);
    }
    a->enc[i] = a->enc[i - nk] ^ t;
  }
  for (int r = 0; r <= a->rounds; r++) {
    for (int c = 0; c < 4; c++) {
      uint32_t w = a->enc[4 * (a->rounds - r) + c];
      if (r && r < a->rounds)
        w = td[sbox[w >> 24]] ^ ror(td[sbox[w >> 16 & 255]], 8) ^ ror(td[sbox[w >> 8 & 255]], 16) ^
            ror(td[sbox[w & 255]], 24);
      a->dec[4 * r + c] = w;
    }
  }
}
static void aes_crypt(const Aes *a, int decrypt, const uint8_t *in, uint8_t *out) {
  const uint32_t *k = decrypt ? a->dec : a->enc, *t = decrypt ? td : te;
  const uint8_t *last = decrypt ? inv_sbox : sbox;
  int step = decrypt ? 3 : 1;  // the way the rows shift
  uint32_t s[4], n[4];
  for (int i = 0; i < 4; i++) s[i] = be32(in + 4 * i) ^ k[i];
  for (int r = 1; r < a->rounds; r++) {
    k += 4;
    for (int i = 0; i < 4; i++)
      n[i] = t[s[i] >> 24] ^ ror(t[s[(i + step) & 3] >> 16 & 255], 8) ^ ror(t[s[(i + 2) & 3] >> 8 & 255], 16) ^
             ror(t[s[(i - step) & 3] & 255], 24) ^ k[i];
    memcpy(s, n, sizeof s);
  }
  k += 4;
  for (int i = 0; i < 4; i++)
    put32(out + 4 * i, ((uint32_t)last[s[i] >> 24] << 24 | (uint32_t)last[s[(i + step) & 3] >> 16 & 255] << 16 |
                        (uint32_t)last[s[(i + 2) & 3] >> 8 & 255] << 8 | last[s[(i - step) & 3] & 255]) ^ k[i]);
}

// ---- DES ----
static const uint8_t IP[] = {58, 50, 42, 34, 26, 18, 10, 2, 60, 52, 44, 36, 28, 20, 12, 4, 62, 54, 46, 38, 30, 22,
                             14, 6, 64, 56, 48, 40, 32, 24, 16, 8, 57, 49, 41, 33, 25, 17, 9, 1, 59, 51, 43, 35,
                             27, 19, 11, 3, 61, 53, 45, 37, 29, 21, 13, 5, 63, 55, 47, 39, 31, 23, 15, 7};
static const uint8_t FP[] = {40, 8, 48, 16, 56, 24, 64, 32, 39, 7, 47, 15, 55, 23, 63, 31, 38, 6, 46, 14, 54, 22,
                             62, 30, 37, 5, 45, 13, 53, 21, 61, 29, 36, 4, 44, 12, 52, 20, 60, 28, 35, 3, 43, 11,
                             51, 19, 59, 27, 34, 2, 42, 10, 50, 18, 58, 26, 33, 1, 41, 9, 49, 17, 57, 25};
static const uint8_t P[] = {16, 7, 20, 21, 29, 12, 28, 17, 1, 15, 23, 26, 5, 18, 31, 10,
                            2, 8, 24, 14, 32, 27, 3, 9, 19, 13, 30, 6, 22, 11, 4, 25};
static const uint8_t PC1[] = {57, 49, 41, 33, 25, 17, 9,  1,  58, 50, 42, 34, 26, 18, 10, 2,  59, 51, 43,
                              35, 27, 19, 11, 3,  60, 52, 44, 36, 63, 55, 47, 39, 31, 23, 15, 7,  62, 54,
                              46, 38, 30, 22, 14, 6,  61, 53, 45, 37, 29, 21, 13, 5,  28, 20, 12, 4};
static const uint8_t PC2[] = {14, 17, 11, 24, 1,  5,  3,  28, 15, 6,  21, 10, 23, 19, 12, 4,
                              26, 8,  16, 7,  27, 20, 13, 2,  41, 52, 31, 37, 47, 55, 30, 40,
                              51, 45, 33, 48, 44, 49, 39, 56, 34, 53, 46, 42, 50, 36, 29, 32};
static const uint8_t S[8][64] = {
    {14, 4, 13, 1, 2, 15, 11, 8, 3, 10, 6, 12, 5, 9, 0, 7, 0, 15, 7, 4, 14, 2, 13, 1, 10, 6, 12, 11, 9, 5, 3, 8,
     4, 1, 14, 8, 13, 6, 2, 11, 15, 12, 9, 7, 3, 10, 5, 0, 15, 12, 8, 2, 4, 9, 1, 7, 5, 11, 3, 14, 10, 0, 6, 13},
    {15, 1, 8, 14, 6, 11, 3, 4, 9, 7, 2, 13, 12, 0, 5, 10, 3, 13, 4, 7, 15, 2, 8, 14, 12, 0, 1, 10, 6, 9, 11, 5,
     0, 14, 7, 11, 10, 4, 13, 1, 5, 8, 12, 6, 9, 3, 2, 15, 13, 8, 10, 1, 3, 15, 4, 2, 11, 6, 7, 12, 0, 5, 14, 9},
    {10, 0, 9, 14, 6, 3, 15, 5, 1, 13, 12, 7, 11, 4, 2, 8, 13, 7, 0, 9, 3, 4, 6, 10, 2, 8, 5, 14, 12, 11, 15, 1,
     13, 6, 4, 9, 8, 15, 3, 0, 11, 1, 2, 12, 5, 10, 14, 7, 1, 10, 13, 0, 6, 9, 8, 7, 4, 15, 14, 3, 11, 5, 2, 12},
    {7, 13, 14, 3, 0, 6, 9, 10, 1, 2, 8, 5, 11, 12, 4, 15, 13, 8, 11, 5, 6, 15, 0, 3, 4, 7, 2, 12, 1, 10, 14, 9,
     10, 6, 9, 0, 12, 11, 7, 13, 15, 1, 3, 14, 5, 2, 8, 4, 3, 15, 0, 6, 10, 1, 13, 8, 9, 4, 5, 11, 12, 7, 2, 14},
    {2, 12, 4, 1, 7, 10, 11, 6, 8, 5, 3, 15, 13, 0, 14, 9, 14, 11, 2, 12, 4, 7, 13, 1, 5, 0, 15, 10, 3, 9, 8, 6,
     4, 2, 1, 11, 10, 13, 7, 8, 15, 9, 12, 5, 6, 3, 0, 14, 11, 8, 12, 7, 1, 14, 2, 13, 6, 15, 0, 9, 10, 4, 5, 3},
    {12, 1, 10, 15, 9, 2, 6, 8, 0, 13, 3, 4, 14, 7, 5, 11, 10, 15, 4, 2, 7, 12, 9, 5, 6, 1, 13, 14, 0, 11, 3, 8,
     9, 14, 15, 5, 2, 8, 12, 3, 7, 0, 4, 10, 1, 13, 11, 6, 4, 3, 2, 12, 9, 5, 15, 10, 11, 14, 1, 7, 6, 0, 8, 13},
    {4, 11, 2, 14, 15, 0, 8, 13, 3, 12, 9, 7, 5, 10, 6, 1, 13, 0, 11, 7, 4, 9, 1, 10, 14, 3, 5, 12, 2, 15, 8, 6,
     1, 4, 11, 13, 12, 3, 7, 14, 10, 15, 6, 8, 0, 5, 9, 2, 6, 11, 13, 8, 1, 4, 10, 7, 9, 5, 0, 15, 14, 2, 3, 12},
    {13, 2, 8, 4, 6, 15, 11, 1, 10, 9, 3, 14, 5, 0, 12, 7, 1, 15, 13, 8, 10, 3, 7, 4, 12, 5, 6, 11, 0, 14, 9, 2,
     7, 11, 4, 1, 9, 12, 14, 2, 0, 6, 10, 13, 15, 3, 5, 8, 2, 1, 14, 7, 4, 10, 8, 13, 15, 12, 9, 0, 3, 5, 6, 11}};
static uint64_t permute(uint64_t v, int from, const uint8_t *table, int n) {
  uint64_t r = 0;
  for (int i = 0; i < n; i++) r = r << 1 | (v >> (from - table[i]) & 1);
  return r;
}
static uint32_t sp[8][64];  // an S box and P in one step
static void des_tables(void) {
  for (int b = 0; b < 8; b++)
    for (int i = 0; i < 64; i++) {
      int row = (i >> 4 & 2) | (i & 1), column = i >> 1 & 15;
      sp[b][i] = (uint32_t)permute((uint64_t)S[b][16 * row + column] << (28 - 4 * b), 32, P, 32);
    }
}
typedef struct { uint64_t k[16]; } Des;
static uint64_t be64(const uint8_t *p) { uint64_t v; memcpy(&v, p, 8); return __builtin_bswap64(v); }
static void des_key(Des *d, const uint8_t *key) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ des_tables(); });
  uint64_t cd = permute(be64(key), 64, PC1, 56);
  uint32_t c = (uint32_t)(cd >> 28), e = (uint32_t)cd & 0xfffffff;
  for (int i = 0; i < 16; i++) {
    int by = i < 2 || i == 8 || i == 15 ? 1 : 2;
    c = (c << by | c >> (28 - by)) & 0xfffffff;
    e = (e << by | e >> (28 - by)) & 0xfffffff;
    d->k[i] = permute((uint64_t)c << 28 | e, 56, PC2, 48);
  }
}
static uint64_t des_crypt(const Des *d, int decrypt, uint64_t v) {
  v = permute(v, 64, IP, 64);
  uint32_t l = (uint32_t)(v >> 32), r = (uint32_t)v;
  for (int i = 0; i < 16; i++) {
    uint64_t k = d->k[decrypt ? 15 - i : i];
    uint64_t wide = (uint64_t)r << 32 | r;  // E: each group of four with its neighbours, wrapping around
    uint32_t f = 0;
    for (int b = 0; b < 8; b++) f ^= sp[b][(wide >> (b ? 59 - 4 * b : 27) & 63) ^ (k >> (42 - 6 * b) & 63)];
    uint32_t t = l ^ f;
    l = r;
    r = t;
  }
  return permute((uint64_t)r << 32 | l, 64, FP, 64);
}

// ---- The cryptor ----
struct _CCCryptor {
  CCOperation op;
  CCAlgorithm algorithm;
  CCMode mode;
  bool pad, little;  // little: the counter's lowest byte comes first
  size_t block;
  void *other;       // CAST, RC2 or Blowfish
  Aes tweak;         // the second key of XTS; iv is then the factor of the next block
  union { Aes aes; Des des[3]; struct { uint8_t s[256], i, j; } rc4; } key;
  uint8_t iv[16];      // chaining value, or the counter
  uint8_t stream[16];  // key stream of the stream modes
  size_t used;         // bytes of `stream` that are spent
  uint8_t wait[32];    // input of an incomplete block (or the last one, when it may hold padding; for XTS a whole one and what may follow)
  size_t waiting;
};
static void block_crypt(struct _CCCryptor *c, int decrypt, const uint8_t *in, uint8_t *out) {
  if (c->algorithm == kCCAlgorithmAES) {
    aes_crypt(&c->key.aes, decrypt, in, out);
    return;
  }
  if (c->other) {
    apx_cipher_block(c->other, decrypt, in, out);
    return;
  }
  uint64_t v = be64(in);
  if (c->algorithm == kCCAlgorithmDES) v = des_crypt(&c->key.des[0], decrypt, v);
  else for (int i = 0; i < 3; i++) v = des_crypt(&c->key.des[decrypt ? 2 - i : i], decrypt ^ (i == 1), v);
  v = __builtin_bswap64(v);
  memcpy(out, &v, 8);
}
static void one_block(struct _CCCryptor *c, const uint8_t *in, uint8_t *out) {  // ECB and CBC; in may be out
  uint8_t t[16];
  if (c->mode == kCCModeECB) {
    block_crypt(c, c->op == kCCDecrypt, in, out);
  } else if (c->op == kCCEncrypt) {
    for (size_t i = 0; i < c->block; i++) c->iv[i] ^= in[i];
    block_crypt(c, 0, c->iv, c->iv);
    memcpy(out, c->iv, c->block);
  } else {
    memcpy(t, in, c->block);
    block_crypt(c, 1, in, out);
    for (size_t i = 0; i < c->block; i++) out[i] ^= c->iv[i];
    memcpy(c->iv, t, c->block);
  }
}
static void stream(struct _CCCryptor *c, const uint8_t *in, uint8_t *out, size_t n) {
  if (c->algorithm == kCCAlgorithmRC4) {
    uint8_t *s = c->key.rc4.s, i = c->key.rc4.i, j = c->key.rc4.j;
    while (n--) {
      uint8_t t = s[++i];
      j += t;
      s[i] = s[j];
      s[j] = t;
      *out++ = *in++ ^ s[(uint8_t)(s[i] + t)];
    }
    c->key.rc4.i = i;
    c->key.rc4.j = j;
    return;
  }
  while (n--) {
    uint8_t b = *in++, r;
    if (c->mode == kCCModeCFB8) {
      block_crypt(c, 0, c->iv, c->stream);
      r = b ^ c->stream[0];
      memmove(c->iv, c->iv + 1, c->block - 1);
      c->iv[c->block - 1] = c->op == kCCEncrypt ? r : b;
      *out++ = r;
      continue;
    }
    if (c->used == c->block) {
      block_crypt(c, 0, c->iv, c->stream);
      c->used = 0;
      if (c->mode == kCCModeCTR && c->little) for (size_t i = 0; i < c->block && !++c->iv[i]; i++) {}
      else if (c->mode == kCCModeCTR) for (size_t i = c->block; i-- && !++c->iv[i];) {}
      if (c->mode == kCCModeOFB) memcpy(c->iv, c->stream, c->block);
    }
    r = b ^ c->stream[c->used];
    if (c->mode == kCCModeCFB) c->iv[c->used] = c->op == kCCEncrypt ? r : b;
    c->used++;
    *out++ = r;
  }
}
static bool is_stream(struct _CCCryptor *c) { return c->mode != kCCModeECB && c->mode != kCCModeCBC && c->mode != kCCModeXTS; }

// ---- XTS ----
static void xts_block(struct _CCCryptor *c, const uint8_t *factor, const uint8_t *in, uint8_t *out) {
  uint8_t t[16];
  for (int i = 0; i < 16; i++) t[i] = in[i] ^ factor[i];
  aes_crypt(&c->key.aes, c->op == kCCDecrypt, t, t);
  for (int i = 0; i < 16; i++) out[i] = t[i] ^ factor[i];
}
static void xts_next(uint8_t *factor) {  // times x in GF(2^128), the lowest byte first
  uint8_t carry = 0;
  for (int i = 0; i < 16; i++) {
    uint8_t high = factor[i] >> 7;
    factor[i] = (uint8_t)(factor[i] << 1 | carry);
    carry = high;
  }
  if (carry) factor[0] ^= 0x87;
}
// The last block and what follows it, which borrows the end of that block's output.
static void xts_last(struct _CCCryptor *c, uint8_t *out) {
  size_t more = c->waiting - 16;
  if (!more) {
    xts_block(c, c->iv, c->wait, out);
    return;
  }
  uint8_t after[16], first[16], second[16];
  memcpy(after, c->iv, 16);
  xts_next(after);
  bool decrypt = c->op == kCCDecrypt;
  xts_block(c, decrypt ? after : c->iv, c->wait, first);
  memcpy(second, c->wait + 16, more);
  memcpy(second + more, first + more, 16 - more);
  xts_block(c, decrypt ? c->iv : after, second, out);
  memcpy(out + 16, first, more);
}

CCCryptorStatus CCCryptorCreateWithMode(CCOperation op, CCMode mode, CCAlgorithm alg, CCPadding padding, const void *iv,
                                        const void *key, size_t keyLength, const void *tweak, size_t tweakLength,
                                        int numRounds, CCModeOptions options, CCCryptorRef *cryptorRef) {
  if (!cryptorRef || !key || op > kCCDecrypt || padding > ccPKCS7Padding) return kCCParamError;
  *cryptorRef = NULL;
  size_t block = alg == kCCAlgorithmAES ? 16 : alg == kCCAlgorithmRC4 ? 1 : 8;
  switch (alg) {
    case kCCAlgorithmAES: if (keyLength != 16 && keyLength != 24 && keyLength != 32) return kCCKeySizeError; break;
    case kCCAlgorithmDES: if (keyLength != 8) return kCCKeySizeError; break;
    case kCCAlgorithm3DES: if (keyLength != 24) return kCCKeySizeError; break;
    case kCCAlgorithmRC4: if (keyLength < 1 || keyLength > 512) return kCCKeySizeError; mode = kCCModeRC4; break;
    case kCCAlgorithmCAST: if (keyLength < kCCKeySizeMinCAST || keyLength > kCCKeySizeMaxCAST) return kCCKeySizeError; break;
    case kCCAlgorithmRC2: if (keyLength < kCCKeySizeMinRC2 || keyLength > kCCKeySizeMaxRC2) return kCCKeySizeError; break;
    case kCCAlgorithmBlowfish: if (keyLength < kCCKeySizeMinBlowfish || keyLength > kCCKeySizeMaxBlowfish) return kCCKeySizeError; break;
    default: return kCCParamError;
  }
  if (mode < kCCModeECB || mode > kCCModeCFB8 || mode == 5 || mode == 6) {  // the last two were never there
    apx_gap("CommonCrypto: the mode LRW");
    return kCCUnimplemented;
  }
  if (mode == kCCModeXTS && (alg != kCCAlgorithmAES || !tweak || tweakLength != keyLength || keyLength == 24)) return kCCParamError;
  struct _CCCryptor *c = calloc(1, sizeof *c);
  if (!c) return kCCMemoryFailure;
  c->op = op;
  c->algorithm = alg;
  c->mode = mode;
  c->block = block;
  c->pad = padding == ccPKCS7Padding && !is_stream(c) && mode != kCCModeXTS;
  c->little = options & kCCModeOptionCTR_LE;
  if (mode == kCCModeXTS) aes_key(&c->tweak, tweak, tweakLength);
  if (alg == kCCAlgorithmAES) {
    aes_key(&c->key.aes, key, keyLength);
  } else if (alg == kCCAlgorithmRC4) {
    uint8_t *s = c->key.rc4.s, j = 0;
    for (int i = 0; i < 256; i++) s[i] = (uint8_t)i;
    for (int i = 0; i < 256; i++) {
      uint8_t t = s[i];
      j += t + ((const uint8_t *)key)[i % keyLength];
      s[i] = s[j];
      s[j] = t;
    }
  } else if (alg == kCCAlgorithmCAST || alg == kCCAlgorithmRC2 || alg == kCCAlgorithmBlowfish) {
    c->other = apx_cipher_new(alg == kCCAlgorithmCAST ? APX_CIPHER_CAST : alg == kCCAlgorithmRC2 ? APX_CIPHER_RC2 : APX_CIPHER_BLOWFISH,
                              (ApxBytes){key, keyLength}, 0);
    if (!c->other) {
      free(c);
      return kCCMemoryFailure;
    }
  } else {
    for (size_t i = 0; i < keyLength / 8; i++) des_key(&c->key.des[i], (const uint8_t *)key + 8 * i);
  }
  CCCryptorReset(c, iv);
  *cryptorRef = c;
  return kCCSuccess;
}
CCCryptorStatus CCCryptorCreate(CCOperation op, CCAlgorithm alg, CCOptions options, const void *key, size_t keyLength,
                                const void *iv, CCCryptorRef *cryptorRef) {
  return CCCryptorCreateWithMode(op, options & kCCOptionECBMode ? kCCModeECB : kCCModeCBC, alg,
                                 options & kCCOptionPKCS7Padding ? ccPKCS7Padding : ccNoPadding, iv, key, keyLength,
                                 NULL, 0, 0, 0, cryptorRef);
}
CCCryptorStatus CCCryptorRelease(CCCryptorRef c) {
  if (c) apx_cipher_free(c->other), memset_s(c, sizeof *c, 0, sizeof *c);
  free(c);
  return kCCSuccess;
}
CCCryptorStatus CCCryptorReset(CCCryptorRef c, const void *iv) {
  if (!c) return kCCParamError;
  if (c->mode == kCCModeRC4) return kCCSuccess;
  if (iv) memcpy(c->iv, iv, c->block);
  else memset(c->iv, 0, sizeof c->iv);
  if (c->mode == kCCModeXTS) aes_crypt(&c->tweak, 0, c->iv, c->iv);
  c->waiting = 0;
  c->used = c->block;
  return kCCSuccess;
}
// Whole blocks that n more bytes of input would complete. Decryption with padding holds the last one back for Final.
static size_t ready(CCCryptorRef c, size_t n) {
  size_t all = c->waiting + n;
  if (is_stream(c)) return n;
  if (c->mode == kCCModeXTS) return all < 32 ? 0 : (all / 16 - 1) * 16;  // 16 to 31 bytes stay for Final
  if (c->pad && c->op == kCCDecrypt) return all ? (all - 1) / c->block * c->block : 0;
  return all / c->block * c->block;
}
size_t CCCryptorGetOutputLength(CCCryptorRef c, size_t inputLength, bool final) {
  if (!c) return 0;
  if (is_stream(c)) return inputLength;
  size_t all = c->waiting + inputLength;
  if (!final) return ready(c, inputLength);
  if (c->mode == kCCModeXTS) return all;
  return c->pad && c->op == kCCEncrypt ? (all / c->block + 1) * c->block : (all + c->block - 1) / c->block * c->block;
}
CCCryptorStatus CCCryptorUpdate(CCCryptorRef c, const void *dataIn, size_t n, void *dataOut, size_t available,
                                size_t *moved) {
  if (!c || (!dataIn && n)) return kCCParamError;
  const uint8_t *in = dataIn;
  uint8_t *out = dataOut;
  size_t size = ready(c, n);
  if (moved) *moved = size;
  if (size > available) return kCCBufferTooSmall;
  if (size && !out) return kCCParamError;
  if (is_stream(c)) {
    stream(c, in, out, n);
    return kCCSuccess;
  }
  if (c->mode == kCCModeXTS) {
    for (size_t done = 0; done < size; done += 16) {  // one block after the other: what waits, then the input
      uint8_t block[16];
      size_t old = c->waiting < 16 ? c->waiting : 16, take = 16 - old;
      memcpy(block, c->wait, old);
      memcpy(block + old, in, take);
      memmove(c->wait, c->wait + old, c->waiting -= old);
      // In place, output runs ahead of the input by what waited: the bytes it covers wait instead.
      size_t keep = n - take < old ? n - take : old;
      if (c->waiting + keep <= sizeof c->wait) memcpy(c->wait + c->waiting, in + take, keep), c->waiting += keep, take += keep;
      in += take, n -= take;
      xts_block(c, c->iv, block, out + done);
      xts_next(c->iv);
    }
    memcpy(c->wait + c->waiting, in, n);
    c->waiting += n;
    return kCCSuccess;
  }
  uint8_t *copy = NULL;  // in place: output that is ahead of the input would overwrite it
  if (out < in + n && in < out + size && c->waiting) {
    if (!(copy = malloc(n))) return kCCMemoryFailure;
    memcpy(copy, in, n);
    in = copy;
  }
  for (size_t done = 0; done < size; done += c->block) {
    if (c->waiting) {
      size_t take = c->block - c->waiting;
      memcpy(c->wait + c->waiting, in, take);
      in += take;
      n -= take;
      c->waiting = 0;
      one_block(c, c->wait, out + done);
    } else {
      one_block(c, in, out + done);
      in += c->block;
      n -= c->block;
    }
  }
  memcpy(c->wait + c->waiting, in, n);
  c->waiting += n;
  free(copy);
  return kCCSuccess;
}
CCCryptorStatus CCCryptorFinal(CCCryptorRef c, void *dataOut, size_t available, size_t *moved) {
  if (!c) return kCCParamError;
  if (moved) *moved = 0;
  if (is_stream(c)) return kCCSuccess;
  uint8_t last[16];
  if (c->mode == kCCModeXTS) {
    if (!c->waiting) return kCCSuccess;
    if (c->waiting < 16) return kCCAlignmentError;
    if (moved) *moved = c->waiting;
    if (available < c->waiting) return kCCBufferTooSmall;
    xts_last(c, dataOut);
    c->waiting = 0;
    return kCCSuccess;
  }
  if (!c->pad) {
    if (!c->waiting) return kCCSuccess;
    return kCCAlignmentError;
  }
  if (c->op == kCCEncrypt) {
    if (moved) *moved = c->block;
    if (available < c->block) return kCCBufferTooSmall;
    memset(c->wait + c->waiting, (int)(c->block - c->waiting), c->block - c->waiting);
    one_block(c, c->wait, dataOut);
    if (moved) *moved = c->block;
    c->waiting = 0;
    return kCCSuccess;
  }
  if (!c->waiting) return kCCSuccess;
  if (c->waiting != c->block) return kCCDecodeError;
  uint8_t before[16];
  memcpy(before, c->iv, sizeof before);
  one_block(c, c->wait, last);
  size_t padding = last[c->block - 1], size = c->block - padding;
  if (!padding || padding > c->block) return kCCDecodeError;
  for (size_t i = size; i < c->block; i++) if (last[i] != padding) return kCCDecodeError;
  if (moved) *moved = size;
  if (available < size) {  // may be called again with more room
    memcpy(c->iv, before, sizeof before);
    return kCCBufferTooSmall;
  }
  memcpy(dataOut, last, size);
  c->waiting = 0;
  return kCCSuccess;
}
CCCryptorStatus CCCrypt(CCOperation op, CCAlgorithm alg, CCOptions options, const void *key, size_t keyLength,
                        const void *iv, const void *dataIn, size_t n, void *dataOut, size_t available,
                        size_t *dataOutMoved) {
  CCCryptorRef c;
  CCCryptorStatus status = CCCryptorCreate(op, alg, options, key, keyLength, iv, &c);
  if (status) return status;
  size_t first = 0, last = 0, need = CCCryptorGetOutputLength(c, n, true);
  if (c->pad && op == kCCDecrypt && n % c->block) {
    status = kCCDecodeError;
  } else if (!c->pad && !is_stream(c) && c->mode != kCCModeXTS && n % c->block) {
    status = kCCAlignmentError;
  } else if (available < need && !(c->pad && op == kCCDecrypt)) {
    first = need;  // tells how much it takes
    status = kCCBufferTooSmall;
  } else {
    status = CCCryptorUpdate(c, dataIn, n, dataOut, available, &first);
    if (!status) status = CCCryptorFinal(c, dataOut ? (uint8_t *)dataOut + first : NULL, available - first, &last);
  }
  if (dataOutMoved) *dataOutMoved = first + last;
  CCCryptorRelease(c);
  return status;
}

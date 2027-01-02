// The functions of whole numbers, of every width with and without a sign, against sums in 64 bits.
#include <stdlib.h>
#include <string.h>
#include "test.h"
static const char *source =
    "#include <metal_stdlib>\nusing namespace metal;\n"
    "#define K(t) kernel void k_##t(device const int4 *in [[buffer(0)]], device int *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {"
    " t a = t(in[i].x), b = t(in[i].y), c = t(in[i].z); uint o = uint(in[i].w) & 7, n = (uint(in[i].w) >> 3) % (8 - o + 1); device int *r = out + i * 16;"
    " r[0] = clz(a); r[1] = ctz(a); r[2] = popcount(a); r[3] = reverse_bits(a); r[4] = mulhi(a, b); r[5] = rotate(a, b); r[6] = addsat(a, b); r[7] = subsat(a, b);"
    " r[8] = hadd(a, b); r[9] = rhadd(a, b); r[10] = absdiff(a, b); r[11] = extract_bits(a, o, n); r[12] = insert_bits(a, b, o, n); r[13] = median3(a, b, c); r[14] = clamp(a, min(b, c), max(b, c)); r[15] = madsat(a, b, c); }\n"
    "K(int) K(uint) K(short) K(ushort) K(char) K(uchar)\n"
    "kernel void packs(device const float4 *in [[buffer(0)]], device uint *out [[buffer(1)]], uint i [[thread_position_in_grid]]) {"
    " float4 x = in[i]; device uint *r = out + i * 6; r[0] = pack_float_to_unorm4x8(x); r[1] = pack_float_to_snorm4x8(x); r[2] = pack_half_to_unorm4x8(half4(x));"
    " r[3] = pack_float_to_unorm10a2(x); r[4] = as_type<uint>(unpack_unorm4x8_to_float(r[0]).z); r[5] = as_type<uint>(sinpi(x.x)); }\n";
static int64_t fit(int64_t v, int bits, bool sign) { int64_t lo = sign ? -(1ll << (bits - 1)) : 0, hi = sign ? (1ll << (bits - 1)) - 1 : (1ll << bits) - 1; return v < lo ? lo : v > hi ? hi : v; }
static int64_t cut(int64_t v, int bits, bool sign) { v &= (1ll << bits) - 1; return sign && v >> (bits - 1) ? v - (1ll << bits) : v; }
void whole(void) {
  MtLibrary *l = compile(source);
  if (!l) return;
  static const struct { const char *name; int bits; bool sign; } types[] = {{"k_int", 32, true}, {"k_uint", 32, false}, {"k_short", 16, true}, {"k_ushort", 16, false}, {"k_char", 8, true}, {"k_uchar", 8, false}};
  static const char *const names[] = {"clz", "ctz", "popcount", "reverse_bits", "mulhi", "rotate", "addsat", "subsat", "hadd", "rhadd", "absdiff", "extract_bits", "insert_bits", "median3", "clamp", "madsat"};
  enum { N = 400 };
  int32_t *in = shared(N * 16), *out = shared(N * 64);
  unsigned seed = 7;
  static const int32_t ends[] = {0, 1, -1, INT32_MIN, INT32_MAX, 127, -128, 32767, -32768};
  for (int k = 0; k < N * 4; k++) in[k] = k % 5 ? (int32_t)((uint32_t)rand_r(&seed) << 16 ^ (uint32_t)rand_r(&seed)) : ends[(k / 5) % 9];
  for (size_t t = 0; t < sizeof types / sizeof *types; t++) {
    int w = types[t].bits;
    bool s = types[t].sign;
    GxProgram *p = program(l, types[t].name);
    if (!p) continue;
    run_kernel(p, (void *[]){in, out}, 2, N, 32);
    for (int k = 0; k < N; k++) {
      int64_t a = cut(in[k * 4], w, s), b = cut(in[k * 4 + 1], w, s), c = cut(in[k * 4 + 2], w, s), u = cut(a, w, false), lo = b < c ? b : c, hi = b < c ? c : b, back = 0;
      uint32_t o = (uint32_t)in[k * 4 + 3] & 7, n = ((uint32_t)in[k * 4 + 3] >> 3) % (8 - o + 1), by = (uint32_t)cut(b, w, false) % (uint32_t)w;
      for (int q = 0; q < w; q++) back |= (u >> q & 1) << (w - 1 - q);
      int64_t mask = ((1ll << n) - 1) << o, middle = a < lo ? lo : a > hi ? hi : a;
      __int128 sum = (__int128)a * b + c;
      int64_t want[16] = {u ? __builtin_clzll((uint64_t)u) - (64 - w) : w, u ? __builtin_ctzll((uint64_t)u) : w, __builtin_popcountll((uint64_t)u), cut(back, w, s), cut((int64_t)(((__int128)a * b) >> w), w, s),
                          cut(by ? (u << by | u >> ((uint32_t)w - by)) : u, w, s), fit(a + b, w, s), fit(a - b, w, s), (a + b) >> 1, (a + b + 1) >> 1, a > b ? a - b : b - a, n ? cut(u >> o, (int)n, s) : 0,
                          cut((u & ~mask) | (cut(b, w, false) << o & mask), w, s), middle, middle, sum > INT64_MAX ? fit(INT64_MAX, w, s) : sum < INT64_MIN ? fit(INT64_MIN, w, s) : fit((int64_t)sum, w, s)};
      for (int q = 0; q < 16; q++) if (out[k * 16 + q] != (int32_t)want[q]) { check(false, "%s %s(%lld, %lld, %lld; %u, %u): %d, not %lld", types[t].name, names[q], (long long)a, (long long)b, (long long)c, o, n, out[k * 16 + q], (long long)want[q]); }
      check(true, "%s", names[0]);
    }
    apxg_forget(p); apxg_program_free(p);
  }
  float *f = shared(N * 16);
  for (int k = 0; k < N * 4; k++) f[k] = (float)(rand_r(&seed) % 4001 - 2000) / 1500;
  GxProgram *p = program(l, "packs");
  if (p) {
    run_kernel(p, (void *[]){f, out}, 2, N, 32);
    for (int k = 0; k < N; k++) {
      uint32_t want[4] = {0};
      for (int q = 0; q < 4; q++) {
        float x = f[k * 4 + q], u = x < 0 ? 0 : x > 1 ? 1 : x, s = x < -1 ? -1 : x > 1 ? 1 : x;
        want[0] |= (uint32_t)__builtin_rintf(u * 255) << 8 * q, want[1] |= ((uint32_t)(int32_t)__builtin_rintf(s * 127) & 255) << 8 * q;
        want[3] |= (uint32_t)__builtin_rintf(u * (q < 3 ? 1023 : 3)) << 10 * q;
      }
      uint32_t *r = (uint32_t *)out + k * 6;
      float z, sine;
      memcpy(&z, &r[4], 4), memcpy(&sine, &r[5], 4);
      check(r[0] == want[0] && r[1] == want[1] && r[3] == want[3], "packs %d: %x %x %x, not %x %x %x", k, r[0], r[1], r[3], want[0], want[1], want[3]);
      check(near_(z, (want[0] >> 16 & 255) / 255.0, 1e-6) && near_(sine, __builtin_sin(3.14159265358979 * f[k * 4]), 1e-5), "packs %d: %g %g", k, z, sine);
    }
    apxg_forget(p); apxg_program_free(p);
  }
  unshared(in); unshared(out); unshared(f);
  apxm_release(l);
}

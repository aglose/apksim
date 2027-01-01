// Functions that clang compiles twice: for this machine, and into LLVM's bitcode, which gpu_llvm.c translates. llvm.c runs both on the same
// numbers and compares. Each is what shaders are made of: vectors, matrices, loops, tables, calls, integers of all widths.
#include <stdint.h>
#pragma clang diagnostic ignored "-Wunused-parameter"  // all have the same
typedef float F2 __attribute__((ext_vector_type(2)));
typedef float F3 __attribute__((ext_vector_type(3)));
typedef float F4 __attribute__((ext_vector_type(4)));
typedef int32_t I4 __attribute__((ext_vector_type(4)));
typedef uint8_t B4 __attribute__((ext_vector_type(4)));
typedef uint16_t S4 __attribute__((ext_vector_type(4)));
#define CASE(name) void name(const float *restrict f, const int32_t *restrict i, float *restrict out, int32_t *restrict iout, uint32_t id)
float sinf(float), sqrtf(float), floorf(float), fabsf(float), powf(float, float), fminf(float, float), fmaxf(float, float), fmaf(float, float, float);
float outside(float);  // given by llvm.c

CASE(arithmetic) { out[0] = f[0] * f[1] + f[2]; out[1] = f[0] / f[1] - f[3]; out[2] = -f[2]; out[3] = f[0] > f[1] ? f[2] : f[3]; }
CASE(integers) {
  iout[0] = i[0] * i[1] + i[2]; iout[1] = i[0] / (i[1] | 1); iout[2] = i[0] % (i[1] | 1);
  iout[3] = (int32_t)((uint32_t)i[0] / ((uint32_t)i[1] | 1)); iout[4] = i[0] >> (i[2] & 31); iout[5] = (int32_t)((uint32_t)i[0] >> (i[2] & 31)); iout[6] = i[0] << (i[2] & 31);
  iout[7] = (i[0] & i[1]) ^ (i[2] | ~i[3]);
}
CASE(small_integers) {
  int8_t a = (int8_t)i[0], b = (int8_t)i[1]; uint8_t c = (uint8_t)i[0], d = (uint8_t)i[1]; int16_t e = (int16_t)i[2], g = (int16_t)i[3]; uint16_t h = (uint16_t)i[2];
  iout[0] = (int8_t)(a + b); iout[1] = (uint8_t)(c * d); iout[2] = (int8_t)(a >> 2); iout[3] = c >> 2; iout[4] = e / (g | 1); iout[5] = (int16_t)(e * g); iout[6] = h % (d | 1);
  iout[7] = a < b; iout[8] = c < d; iout[9] = (int8_t)(a / (b | 1)); out[0] = a; out[1] = c; out[2] = e; out[3] = h;
}
CASE(long_integers) {
  int64_t a = (int64_t)i[0] * i[1], b = (int64_t)i[2] << 20 | (uint32_t)i[3]; uint64_t c = (uint64_t)a;
  iout[0] = (int32_t)(a >> 32); iout[1] = (int32_t)a; iout[2] = (int32_t)(b / (a | 1)); iout[3] = (int32_t)(b % (a | 1)); iout[4] = a < b; iout[5] = c < (uint64_t)b;
  iout[6] = (int32_t)(c >> (i[3] & 63)); iout[7] = (int32_t)((a > b ? a : b) >> 7); iout[8] = (int32_t)((a < 0 ? -a : a) >> 3); out[0] = (float)a; out[1] = (float)c;
}
CASE(conversions) { iout[0] = (int32_t)(f[0] * 100); iout[1] = (int32_t)(uint32_t)(fabsf(f[1]) * 100); out[0] = (float)i[0]; out[1] = (float)(uint32_t)i[1]; iout[2] = (int8_t)(f[2]); iout[3] = (uint16_t)fabsf(f[3]); }
CASE(comparisons) {
  int n = 0; float a = f[0], b = i[3] & 1 ? f[1] : i[3] & 2 ? __builtin_nanf("") : a;
  n |= (a < b) << 0 | (a <= b) << 1 | (a > b) << 2 | (a >= b) << 3 | (a == b) << 4 | (a != b) << 5 | !(a < b) << 6 | !(a <= b) << 7 | !(a > b) << 8 | !(a >= b) << 9 | __builtin_isunordered(a, b) << 10 | __builtin_islessgreater(a, b) << 11;
  n |= (i[0] < i[1]) << 12 | (i[0] <= i[1]) << 13 | ((uint32_t)i[0] > (uint32_t)i[1]) << 14 | ((uint32_t)i[0] >= (uint32_t)i[1]) << 15 | (i[0] == i[2]) << 16;
  iout[0] = n;
}
CASE(maths) {
  out[0] = sqrtf(fabsf(f[0])); out[1] = floorf(f[1]); out[2] = fminf(f[0], f[1]); out[3] = fmaxf(f[2], f[3]); out[4] = fmaf(f[0], f[1], f[2]); out[5] = __builtin_ceilf(f[3]);
  out[6] = __builtin_roundf(f[0]); out[7] = __builtin_truncf(f[1]); out[8] = __builtin_copysignf(f[0], f[1]); out[9] = sinf(f[0]); out[10] = powf(fabsf(f[1]), .5f);
}
CASE(bits) {
  uint32_t a = (uint32_t)i[0], b = (uint32_t)i[1];
  iout[0] = __builtin_popcount(a); iout[1] = __builtin_clz(a | 1); iout[2] = __builtin_ctz(a | 1 << 31); iout[3] = (int32_t)__builtin_bswap32(a); iout[4] = (int32_t)__builtin_bitreverse32(a);
  iout[5] = (int32_t)(a << 7 | a >> 25); iout[6] = (int32_t)(a << (b & 31) | a >> (-b & 31)); iout[7] = __builtin_bitreverse8((uint8_t)a); iout[8] = __builtin_bswap16((uint16_t)b);
  iout[9] = i[0] < i[1] ? i[0] : i[1]; iout[10] = (int32_t)(a > b ? a : b); iout[11] = __builtin_popcount((uint8_t)a);
  iout[12] = i[0] < 0 ? -(i[0] | 1) : i[0]; iout[13] = (int32_t)__builtin_elementwise_add_sat(a, b); iout[14] = (int32_t)__builtin_elementwise_sub_sat(a, b);
  iout[15] = __builtin_elementwise_add_sat(i[0], i[1]); iout[16] = __builtin_elementwise_sub_sat(i[0], i[1]); iout[17] = __builtin_elementwise_add_sat((int8_t)i[0], (int8_t)i[1]);
}
CASE(vectors) {
  F4 a = *(const F4 *)f, b = {f[4], f[5], f[6], f[7]}, c = a * b + a.wzyx; F3 n = a.xyz * b.x; F2 h = c.zx;
  *(F4 *)out = c; out[4] = n.x * n.y * n.z; out[5] = h.x - h.y; *(F4 *)(out + 8) = __builtin_elementwise_max(a, b); *(F4 *)(out + 12) = a > b ? a : b;
  out[6] = a[i[0] & 3]; F4 e = b; e[i[1] & 3] = 9; *(F4 *)(out + 16) = e; out[7] = __builtin_reduce_max(a);
}
CASE(vector_memory) {
  B4 b = *(const B4 *)i; F4 c = __builtin_convertvector(b, F4) / 255; *(F4 *)out = c;
  *(B4 *)iout = __builtin_convertvector(__builtin_elementwise_min(__builtin_elementwise_max(*(const F4 *)f, (F4)0), (F4)1) * 255 + .5f, B4);
  S4 s = *(const S4 *)(i + 2); *(I4 *)(iout + 4) = __builtin_convertvector(s, I4) + 1; iout[1] = *(int32_t *)&b ^ 5;
}
CASE(matrix) {
  F4 m[4]; for (int k = 0; k < 4; k++) m[k] = (F4){f[k], f[k + 1], f[k + 2], f[k + 3]};
  F4 v = {f[4], f[5], f[6], 1}, r = 0; for (int k = 0; k < 4; k++) r += m[k] * v[k]; *(F4 *)out = r;
}
CASE(loops) {
  int n = i[0] & 15, sum = 0; float x = f[0] * .01f;
  for (int a = 0; a < n; a++) { if (a == 7) continue; for (int b = 0; b < a; b++) { sum += a * b; if (sum > 200) break; } x = x * x * .5f + f[1] * .01f; if (x > 100) break; }
  iout[0] = sum; out[0] = x;
}
CASE(mandelbrot) { float x = 0, y = 0; int n = 0; while (x * x + y * y < 4 && n < 50) { float t = x * x - y * y + f[0] * .1f; y = 2 * x * y + f[1] * .1f; x = t; n++; } iout[0] = n; }
CASE(rotating) { int a = i[0], b = i[1], c = i[2]; for (int k = 0; k < (i[3] & 7); k++) { int t = a; a = b; b = c; c = t; } iout[0] = a; iout[1] = b; iout[2] = c; }
CASE(choices) {
  int r; switch (i[0] & 7) { case 0: r = 5; break; case 1: r = i[1]; break; case 3: r = i[2] + 1; // fall through
    case 4: r = i[3] * 3; break; case 6: iout[1] = 7; r = 1; break; default: r = -1; }
  iout[0] = r;
}
static const float table[8] = {1, 2.5f, -3, 4, .5f, 6, 7, 8};
static const struct { int8_t a; int32_t b; F4 c; const float *more; } records[3] = {{1, 2, {1, 2, 3, 4}, table}, {3, 4, {5, 6, 7, 8}, table + 3}, {5, 6, {9, 8, 7, 6}, 0}};
CASE(tables) { out[0] = table[i[0] & 7]; int k = i[1] & 1; iout[0] = records[k].a + records[k].b; *(F4 *)(out + 4) = records[k].c; out[1] = records[k].more[i[2] & 3]; }
typedef struct { F4 position; float size; int32_t tag; F2 at; } Vertex;
__attribute__((noinline)) static Vertex made(const float *f, int32_t tag) { Vertex v = {{f[0], f[1], 0, 1}, f[2], tag, {f[3], f[4]}}; if (tag & 1) v.size *= 2; return v; }
__attribute__((noinline)) static float shared(F4 v, float by) { return v.x * by + v.y; }
CASE(structs) { Vertex v = made(f, i[0]), w = made(f + 1, i[1]); out[0] = v.size + w.size; out[1] = shared(v.position, w.at.x) - shared(w.position, 2); iout[0] = v.tag ^ w.tag; ((Vertex *)(out + 4))[0] = w; }
CASE(arrays) { float a[16]; for (int k = 0; k < 16; k++) a[k] = f[k & 7] * (float)k; a[i[0] & 15] = 3; float s = 0; for (int k = 0; k < 16; k++) s += a[(k * 5 + i[1]) & 15] * (float)(k & 3); out[0] = s; iout[0] = (int32_t)id; }
CASE(zeroed) { int32_t a[20] = {0}; a[i[0] & 15] = i[1]; a[i[2] & 15] += 2; for (int k = 0; k < 20; k++) iout[k] = a[k]; }
CASE(called) { out[0] = outside(f[0]) + outside(f[1]); }
CASE(early) { if (i[0] & 1) { out[0] = 1; return; } if (i[1] & 2) { out[1] = 2; return; } out[2] = f[0]; }
CASE(halves) { _Float16 a = (_Float16)f[0], b = (_Float16)f[1]; out[0] = (float)(a * b); out[1] = (float)a; ((_Float16 *)iout)[0] = a; ((_Float16 *)iout)[1] = b; union { _Float16 h; uint16_t u; } x = {.h = a}; iout[1] = x.u; }
// Variables of a shader's own: function constants, which a function computes before anything runs, and memory that a group of threads shares.
static int32_t __attribute__((address_space(2))) chosen, off;
static float __attribute__((address_space(2))) curve[4];
__attribute__((constructor)) static void prepare(void) { chosen = 5; off = chosen > 7; for (int k = 0; k < 4; k++) curve[k] = (float)(k * chosen) + .5f; }
CASE(started) { if (off) out[0] = (float)__builtin_ffsll(i[0]) + outside(3); else out[1] = curve[i[0] & 3]; iout[0] = chosen + i[1]; }
static int32_t __attribute__((address_space(3))) common[64][2];
static float __attribute__((address_space(3))) other[64];
__attribute__((noinline)) static void put(int32_t __attribute__((address_space(3))) *at, int32_t v) { at[1] = v; at[0] = v * 2; }
CASE(grouped) { put(common[id], i[0]); other[id] = f[0]; iout[0] = common[id][0] + common[id][1]; out[0] = other[id] * 2; }

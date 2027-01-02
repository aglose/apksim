// Vectors, matrices of all sizes from 2x2 to 4x4 and quaternions, of floats and doubles, with what Swift's public overlay of this module calls. Everything is inline.
#ifndef APX_SIMD_H
#define APX_SIMD_H
#include <math.h>
#include <stdbool.h>
#define APX_SIMD static inline __attribute__((__always_inline__, __overloadable__, __const__))
#define APX_SIMD_TYPE(T, N) \
  typedef __attribute__((__ext_vector_type__(2))) T simd_##N##2; \
  typedef __attribute__((__ext_vector_type__(3))) T simd_##N##3; \
  typedef __attribute__((__ext_vector_type__(4))) T simd_##N##4; \
  typedef __attribute__((__ext_vector_type__(8))) T simd_##N##8; \
  typedef __attribute__((__ext_vector_type__(16))) T simd_##N##16; \
  typedef simd_##N##2 vector_##N##2; typedef simd_##N##3 vector_##N##3; typedef simd_##N##4 vector_##N##4; \
  typedef simd_##N##8 vector_##N##8; typedef simd_##N##16 vector_##N##16; \
  typedef __attribute__((__ext_vector_type__(2), __aligned__(sizeof(T)))) T simd_packed_##N##2; /* where memory holds them without a gap */ \
  typedef __attribute__((__ext_vector_type__(4), __aligned__(sizeof(T)))) T simd_packed_##N##4; \
  typedef simd_packed_##N##2 packed_##N##2; typedef simd_packed_##N##4 packed_##N##4;
APX_SIMD_TYPE(char, char) APX_SIMD_TYPE(unsigned char, uchar) APX_SIMD_TYPE(short, short) APX_SIMD_TYPE(unsigned short, ushort)
APX_SIMD_TYPE(int, int) APX_SIMD_TYPE(unsigned, uint) APX_SIMD_TYPE(long, long) APX_SIMD_TYPE(unsigned long, ulong)
APX_SIMD_TYPE(float, float) APX_SIMD_TYPE(double, double)
// Matrices are kept by columns; their names have the number of columns first.
#define APX_SIMD_MATRICES(S) \
  typedef struct { simd_##S##2 columns[2]; } simd_##S##2x2; typedef struct { simd_##S##2 columns[3]; } simd_##S##3x2; typedef struct { simd_##S##2 columns[4]; } simd_##S##4x2; \
  typedef struct { simd_##S##3 columns[2]; } simd_##S##2x3; typedef struct { simd_##S##3 columns[3]; } simd_##S##3x3; typedef struct { simd_##S##3 columns[4]; } simd_##S##4x3; \
  typedef struct { simd_##S##4 columns[2]; } simd_##S##2x4; typedef struct { simd_##S##4 columns[3]; } simd_##S##3x4; typedef struct { simd_##S##4 columns[4]; } simd_##S##4x4; \
  typedef simd_##S##2x2 matrix_##S##2x2; typedef simd_##S##3x2 matrix_##S##3x2; typedef simd_##S##4x2 matrix_##S##4x2; \
  typedef simd_##S##2x3 matrix_##S##2x3; typedef simd_##S##3x3 matrix_##S##3x3; typedef simd_##S##4x3 matrix_##S##4x3; \
  typedef simd_##S##2x4 matrix_##S##2x4; typedef simd_##S##3x4 matrix_##S##3x4; typedef simd_##S##4x4 matrix_##S##4x4;
APX_SIMD_MATRICES(float) APX_SIMD_MATRICES(double)
typedef struct { simd_float4 vector; } simd_quatf;  // x, y and z are the imaginary part, w the real one
typedef struct { simd_double4 vector; } simd_quatd;

// What there is for vectors of every kind. T is what one of them holds, N how many.
#define APX_SIMD_VECTOR(T, N, V) \
  APX_SIMD T simd_reduce_add(V v) { T s = v[0]; for (int i = 1; i < N; i++) s += v[i]; return s; } \
  APX_SIMD T simd_reduce_min(V v) { T s = v[0]; for (int i = 1; i < N; i++) s = v[i] < s ? v[i] : s; return s; } \
  APX_SIMD T simd_reduce_max(V v) { T s = v[0]; for (int i = 1; i < N; i++) s = v[i] > s ? v[i] : s; return s; } \
  APX_SIMD V simd_min(V a, V b) { return __builtin_elementwise_min(a, b); } \
  APX_SIMD V simd_max(V a, V b) { return __builtin_elementwise_max(a, b); } \
  APX_SIMD V simd_clamp(V a, V low, V high) { return simd_min(simd_max(a, low), high); } \
  APX_SIMD bool simd_equal(V a, V b) { for (int i = 0; i < N; i++) if (!(a[i] == b[i])) return false; return true; }
#define APX_SIMD_VECTORS(T, N) APX_SIMD_VECTOR(T, 2, simd_##N##2) APX_SIMD_VECTOR(T, 3, simd_##N##3) APX_SIMD_VECTOR(T, 4, simd_##N##4)
APX_SIMD_VECTORS(int, int) APX_SIMD_VECTORS(unsigned, uint) APX_SIMD_VECTORS(long, long) APX_SIMD_VECTORS(unsigned long, ulong) APX_SIMD_VECTORS(float, float) APX_SIMD_VECTORS(double, double)
#define APX_SIMD_ABS(V) APX_SIMD V simd_abs(V a) { return __builtin_elementwise_abs(a); }
APX_SIMD_ABS(simd_int2) APX_SIMD_ABS(simd_int3) APX_SIMD_ABS(simd_int4) APX_SIMD_ABS(simd_float2) APX_SIMD_ABS(simd_float3) APX_SIMD_ABS(simd_float4) APX_SIMD_ABS(simd_double2) APX_SIMD_ABS(simd_double3) APX_SIMD_ABS(simd_double4)
// What a comparison of two vectors gives: all ones where it holds.
#define APX_SIMD_ANSWER(N, V) \
  APX_SIMD bool simd_any(V v) { for (int i = 0; i < N; i++) if (v[i] < 0) return true; return false; } \
  APX_SIMD bool simd_all(V v) { for (int i = 0; i < N; i++) if (v[i] >= 0) return false; return true; }
APX_SIMD_ANSWER(2, simd_int2) APX_SIMD_ANSWER(3, simd_int3) APX_SIMD_ANSWER(4, simd_int4) APX_SIMD_ANSWER(2, simd_long2) APX_SIMD_ANSWER(3, simd_long3) APX_SIMD_ANSWER(4, simd_long4)

#define APX_SIMD_NUMBER(S, SQRT, FLOOR) \
  APX_SIMD S simd_sign(S x) { return (S)((x > 0) - (x < 0)); } \
  APX_SIMD S simd_recip(S x) { return 1 / x; } \
  APX_SIMD S simd_rsqrt(S x) { return 1 / SQRT(x); } \
  APX_SIMD S simd_fract(S x) { S f = x - FLOOR(x), most = 1 - (S)(sizeof(S) == 4 ? 0x1p-24 : 0x1p-53); return f < most ? f : most; } \
  APX_SIMD S simd_step(S edge, S x) { return x < edge ? 0 : 1; } \
  APX_SIMD S simd_clamp(S x, S low, S high) { S m = x > low ? x : low; return m < high ? m : high; } \
  APX_SIMD S simd_mix(S a, S b, S t) { return a + (b - a) * t; } \
  APX_SIMD S simd_smoothstep(S from, S to, S x) { S t = simd_clamp((x - from) / (to - from), (S)0, (S)1); return t * t * (3 - 2 * t); }
APX_SIMD_NUMBER(float, sqrtf, floorf) APX_SIMD_NUMBER(double, sqrt, floor)
#define APX_SIMD_REAL(S, N, V, I, SQRT, FLOOR, CEIL, TRUNC) \
  APX_SIMD S simd_dot(V a, V b) { return simd_reduce_add(a * b); } \
  APX_SIMD S simd_length_squared(V v) { return simd_dot(v, v); } \
  APX_SIMD S simd_length(V v) { return SQRT(simd_dot(v, v)); } \
  APX_SIMD S simd_distance_squared(V a, V b) { return simd_length_squared(a - b); } \
  APX_SIMD S simd_distance(V a, V b) { return simd_length(a - b); } \
  APX_SIMD S simd_norm_one(V v) { return simd_reduce_add(simd_abs(v)); } \
  APX_SIMD S simd_norm_inf(V v) { return simd_reduce_max(simd_abs(v)); } \
  APX_SIMD V simd_normalize(V v) { return v / simd_length(v); } \
  APX_SIMD V simd_project(V a, V b) { return b * (simd_dot(a, b) / simd_dot(b, b)); } \
  APX_SIMD V simd_mix(V a, V b, V t) { return a + (b - a) * t; } \
  APX_SIMD V simd_mix(V a, V b, S t) { return a + (b - a) * t; } \
  APX_SIMD V simd_reflect(V x, V n) { return x - 2 * simd_dot(x, n) * n; } \
  APX_SIMD V simd_refract(V x, V n, S eta) { \
    S d = simd_dot(x, n), k = 1 - eta * eta * (1 - d * d); \
    return k >= 0 ? eta * x - (eta * d + SQRT(k)) * n : x * 0; /* at a flat angle nothing gets through */ \
  } \
  APX_SIMD V simd_sign(V v) { V o = v; for (int i = 0; i < N; i++) o[i] = simd_sign(v[i]); return o; } \
  APX_SIMD V simd_recip(V v) { return 1 / v; } \
  APX_SIMD V simd_rsqrt(V v) { V o = v; for (int i = 0; i < N; i++) o[i] = simd_rsqrt(v[i]); return o; } \
  APX_SIMD V simd_fract(V v) { V o = v; for (int i = 0; i < N; i++) o[i] = simd_fract(v[i]); return o; } \
  APX_SIMD V simd_step(V edge, V x) { V o = x; for (int i = 0; i < N; i++) o[i] = simd_step(edge[i], x[i]); return o; } \
  APX_SIMD V simd_smoothstep(V from, V to, V x) { V o = x; for (int i = 0; i < N; i++) o[i] = simd_smoothstep(from[i], to[i], x[i]); return o; } \
  APX_SIMD V simd_select(V a, V b, I mask) { for (int i = 0; i < N; i++) if (mask[i] < 0) a[i] = b[i]; return a; } \
  APX_SIMD V __tg_sqrt(V v) { for (int i = 0; i < N; i++) v[i] = SQRT(v[i]); return v; } \
  APX_SIMD V __tg_floor(V v) { for (int i = 0; i < N; i++) v[i] = FLOOR(v[i]); return v; } /* these names are the ones that Swift's public overlay asks for */ \
  APX_SIMD V __tg_ceil(V v) { for (int i = 0; i < N; i++) v[i] = CEIL(v[i]); return v; } \
  APX_SIMD V __tg_trunc(V v) { for (int i = 0; i < N; i++) v[i] = TRUNC(v[i]); return v; }
APX_SIMD_REAL(float, 2, simd_float2, simd_int2, sqrtf, floorf, ceilf, truncf) APX_SIMD_REAL(float, 3, simd_float3, simd_int3, sqrtf, floorf, ceilf, truncf) APX_SIMD_REAL(float, 4, simd_float4, simd_int4, sqrtf, floorf, ceilf, truncf)
APX_SIMD_REAL(double, 2, simd_double2, simd_long2, sqrt, floor, ceil, trunc) APX_SIMD_REAL(double, 3, simd_double3, simd_long3, sqrt, floor, ceil, trunc) APX_SIMD_REAL(double, 4, simd_double4, simd_long4, sqrt, floor, ceil, trunc)

#define APX_SIMD_SCALAR(S, V2, V3, V4, Q, SQRT, SIN, COS, ACOS, ATAN, EXP, LOG) \
  APX_SIMD V3 simd_cross(V3 a, V3 b) { return a.yzx * b.zxy - a.zxy * b.yzx; } \
  APX_SIMD V3 simd_cross(V2 a, V2 b) { return (V3){0, 0, a.x * b.y - a.y * b.x}; } \
  APX_SIMD Q simd_quaternion(S ix, S iy, S iz, S r) { return (Q){{ix, iy, iz, r}}; } \
  APX_SIMD Q simd_quaternion(V4 v) { return (Q){v}; } \
  APX_SIMD Q simd_quaternion(S angle, V3 axis) { \
    S s = SIN(angle / 2); \
    return (Q){{axis.x * s, axis.y * s, axis.z * s, COS(angle / 2)}}; \
  } \
  APX_SIMD Q simd_quaternion(V3 from, V3 to) { /* the shortest turn between two unit vectors */ \
    V3 half = from + to; \
    if (simd_length_squared(half) < (S)1e-10) { /* half a turn, about any axis at right angles */ \
      V3 a = from.x * from.x < (S)0.5 ? (V3){1, 0, 0} : (V3){0, 1, 0}; \
      a = simd_normalize(simd_cross(from, a)); \
      return (Q){{a.x, a.y, a.z, 0}}; \
    } \
    half = simd_normalize(half); \
    V3 c = simd_cross(from, half); \
    return (Q){{c.x, c.y, c.z, simd_dot(from, half)}}; \
  } \
  APX_SIMD S simd_real(Q q) { return q.vector.w; } \
  APX_SIMD V3 simd_imag(Q q) { return q.vector.xyz; } \
  APX_SIMD S simd_length(Q q) { return simd_length(q.vector); } \
  APX_SIMD S simd_dot(Q a, Q b) { return simd_dot(a.vector, b.vector); } \
  APX_SIMD Q simd_normalize(Q q) { return (Q){simd_normalize(q.vector)}; } \
  APX_SIMD Q simd_conjugate(Q q) { return (Q){{-q.vector.x, -q.vector.y, -q.vector.z, q.vector.w}}; } \
  APX_SIMD Q simd_inverse(Q q) { return (Q){simd_conjugate(q).vector / simd_length_squared(q.vector)}; } \
  APX_SIMD S simd_angle(Q q) { S w = q.vector.w; return 2 * ACOS(w > 1 ? 1 : w < -1 ? -1 : w); } \
  APX_SIMD V3 simd_axis(Q q) { return simd_normalize(q.vector.xyz); } \
  APX_SIMD Q simd_mul(Q a, Q b) { \
    V3 u = a.vector.xyz, v = b.vector.xyz, i = a.vector.w * v + b.vector.w * u + simd_cross(u, v); \
    return (Q){{i.x, i.y, i.z, a.vector.w * b.vector.w - simd_dot(u, v)}}; \
  } \
  APX_SIMD V3 simd_act(Q q, V3 v) { \
    V3 u = q.vector.xyz, t = 2 * simd_cross(u, v); \
    return v + q.vector.w * t + simd_cross(u, t); \
  } \
  APX_SIMD Q simd_add(Q a, Q b) { return (Q){a.vector + b.vector}; } \
  APX_SIMD Q simd_sub(Q a, Q b) { return (Q){a.vector - b.vector}; } \
  APX_SIMD Q simd_mul(S s, Q q) { return (Q){q.vector * s}; } \
  APX_SIMD Q simd_mul(Q q, S s) { return (Q){q.vector * s}; } \
  APX_SIMD Q simd_negate(Q q) { return (Q){-q.vector}; } \
  APX_SIMD bool simd_equal(Q a, Q b) { return simd_equal(a.vector, b.vector); } \
  APX_SIMD Q __tg_exp(Q q) { /* the real part gives the length, the rest the turn */ \
    V3 v = q.vector.xyz; \
    S a = simd_length(v), e = EXP(q.vector.w), k = a > (S)1e-7 ? SIN(a) / a : 1; \
    v *= k * e; \
    return (Q){{v.x, v.y, v.z, COS(a) * e}}; \
  } \
  APX_SIMD Q __tg_log(Q q) { \
    V3 v = q.vector.xyz; \
    S a = simd_length(v), l = simd_length(q.vector), k = a > (S)1e-7 * l ? ATAN(a, q.vector.w) / a : l > 0 ? 1 / l : 0; \
    v *= k; \
    return (Q){{v.x, v.y, v.z, LOG(l)}}; \
  } \
  APX_SIMD Q apx_simd_arc(Q a, V4 to, S t) { /* from one to the other on the circle through both, whichever way that is */ \
    S d = simd_dot(a.vector, to); \
    if (d > (S)0.9995) return (Q){simd_normalize(a.vector + (to - a.vector) * t)}; \
    S angle = ACOS(d < -1 ? -1 : d), s = SIN(angle); \
    if (s < (S)1e-6) return (Q){a.vector}; /* opposite: there is no one way */ \
    return (Q){a.vector * (SIN((1 - t) * angle) / s) + to * (SIN(t * angle) / s)}; \
  } \
  APX_SIMD Q simd_slerp(Q a, Q b, S t) { return apx_simd_arc(a, simd_dot(a, b) < 0 ? -b.vector : b.vector, t); } \
  APX_SIMD Q simd_slerp_longest(Q a, Q b, S t) { return apx_simd_arc(a, simd_dot(a, b) >= 0 ? -b.vector : b.vector, t); } \
  APX_SIMD Q simd_bezier(Q a, Q b, Q c, Q d, S t) { \
    Q e = simd_slerp(b, c, t); \
    return simd_slerp(simd_slerp(simd_slerp(a, b, t), e, t), simd_slerp(e, simd_slerp(c, d, t), t), t); \
  } \
  APX_SIMD Q apx_simd_beside(Q before, Q q, Q after) { /* the inner point of a spherical spline at q */ \
    Q back = simd_inverse(q), l = simd_add(__tg_log(simd_mul(back, before)), __tg_log(simd_mul(back, after))); \
    return simd_mul(q, __tg_exp(simd_mul(l, (S)-0.25))); \
  } \
  APX_SIMD Q simd_spline(Q a, Q b, Q c, Q d, S t) { \
    a = simd_dot(a, b) < 0 ? simd_negate(a) : a, c = simd_dot(b, c) < 0 ? simd_negate(c) : c, d = simd_dot(c, d) < 0 ? simd_negate(d) : d; \
    return simd_slerp(simd_slerp(b, c, t), simd_slerp(apx_simd_beside(a, b, c), apx_simd_beside(b, c, d), t), 2 * t * (1 - t)); \
  }
APX_SIMD_SCALAR(float, simd_float2, simd_float3, simd_float4, simd_quatf, sqrtf, sinf, cosf, acosf, atan2f, expf, logf)
APX_SIMD_SCALAR(double, simd_double2, simd_double3, simd_double4, simd_quatd, sqrt, sin, cos, acos, atan2, exp, log)

// Matrices of all sizes: C columns of R numbers each.
#define APX_SIMD_SIZE(S, C, R) \
  APX_SIMD simd_##S##C##x##R simd_add(simd_##S##C##x##R a, simd_##S##C##x##R b) { for (int i = 0; i < C; i++) a.columns[i] += b.columns[i]; return a; } \
  APX_SIMD simd_##S##C##x##R simd_sub(simd_##S##C##x##R a, simd_##S##C##x##R b) { for (int i = 0; i < C; i++) a.columns[i] -= b.columns[i]; return a; } \
  APX_SIMD simd_##S##C##x##R simd_mul(S s, simd_##S##C##x##R m) { for (int i = 0; i < C; i++) m.columns[i] *= s; return m; } \
  APX_SIMD simd_##S##C##x##R simd_mul(simd_##S##C##x##R m, S s) { return simd_mul(s, m); } \
  APX_SIMD simd_##S##C##x##R simd_linear_combination(S a, simd_##S##C##x##R x, S b, simd_##S##C##x##R y) { return simd_add(simd_mul(a, x), simd_mul(b, y)); } \
  APX_SIMD simd_##S##R simd_mul(simd_##S##C##x##R m, simd_##S##C v) { simd_##S##R o = m.columns[0] * v[0]; for (int i = 1; i < C; i++) o += m.columns[i] * v[i]; return o; } \
  APX_SIMD simd_##S##C simd_mul(simd_##S##R v, simd_##S##C##x##R m) { simd_##S##C o; for (int i = 0; i < C; i++) o[i] = simd_dot(v, m.columns[i]); return o; } \
  APX_SIMD simd_##S##R##x##C simd_transpose(simd_##S##C##x##R m) { simd_##S##R##x##C o; for (int i = 0; i < R; i++) for (int k = 0; k < C; k++) o.columns[i][k] = m.columns[k][i]; return o; } \
  APX_SIMD bool simd_equal(simd_##S##C##x##R a, simd_##S##C##x##R b) { for (int i = 0; i < C; i++) if (!simd_equal(a.columns[i], b.columns[i])) return false; return true; } \
  APX_SIMD bool simd_almost_equal_elements(simd_##S##C##x##R a, simd_##S##C##x##R b, S by) { \
    for (int i = 0; i < C; i++) if (!(simd_norm_inf(a.columns[i] - b.columns[i]) <= by)) return false; \
    return true; \
  }
#define APX_SIMD_PRODUCT(S, C, R, K) \
  APX_SIMD simd_##S##K##x##R simd_mul(simd_##S##C##x##R a, simd_##S##K##x##C b) { simd_##S##K##x##R o; for (int i = 0; i < K; i++) o.columns[i] = simd_mul(a, b.columns[i]); return o; }
#define APX_SIMD_PRODUCTS(S, C, R) APX_SIMD_PRODUCT(S, C, R, 2) APX_SIMD_PRODUCT(S, C, R, 3) APX_SIMD_PRODUCT(S, C, R, 4)
#define APX_SIMD_SQUARE(S, N) \
  APX_SIMD simd_##S##N##x##N simd_diagonal_matrix(simd_##S##N d) { simd_##S##N##x##N m = {{{0}}}; for (int i = 0; i < N; i++) m.columns[i][i] = d[i]; return m; }
#define APX_SIMD_ALL(F, S) F(S, 2, 2) F(S, 3, 2) F(S, 4, 2) F(S, 2, 3) F(S, 3, 3) F(S, 4, 3) F(S, 2, 4) F(S, 3, 4) F(S, 4, 4)
#define APX_SIMD_COLUMNS(S, R) \
  APX_SIMD simd_##S##2x##R simd_matrix(simd_##S##R a, simd_##S##R b) { return (simd_##S##2x##R){{a, b}}; } \
  APX_SIMD simd_##S##3x##R simd_matrix(simd_##S##R a, simd_##S##R b, simd_##S##R c) { return (simd_##S##3x##R){{a, b, c}}; } \
  APX_SIMD simd_##S##4x##R simd_matrix(simd_##S##R a, simd_##S##R b, simd_##S##R c, simd_##S##R d) { return (simd_##S##4x##R){{a, b, c, d}}; } \
  APX_SIMD simd_##S##R##x2 simd_matrix_from_rows(simd_##S##R a, simd_##S##R b) { return simd_transpose(simd_matrix(a, b)); } \
  APX_SIMD simd_##S##R##x3 simd_matrix_from_rows(simd_##S##R a, simd_##S##R b, simd_##S##R c) { return simd_transpose(simd_matrix(a, b, c)); } \
  APX_SIMD simd_##S##R##x4 simd_matrix_from_rows(simd_##S##R a, simd_##S##R b, simd_##S##R c, simd_##S##R d) { return simd_transpose(simd_matrix(a, b, c, d)); }
#define APX_SIMD_SIZES(S) \
  APX_SIMD_ALL(APX_SIMD_SIZE, S) APX_SIMD_ALL(APX_SIMD_PRODUCTS, S) APX_SIMD_SQUARE(S, 2) APX_SIMD_SQUARE(S, 3) APX_SIMD_SQUARE(S, 4) APX_SIMD_COLUMNS(S, 2) APX_SIMD_COLUMNS(S, 3) APX_SIMD_COLUMNS(S, 4) \
  APX_SIMD S simd_determinant(simd_##S##2x2 m) { return m.columns[0].x * m.columns[1].y - m.columns[0].y * m.columns[1].x; } \
  APX_SIMD simd_##S##2x2 simd_inverse(simd_##S##2x2 m) { \
    simd_##S##2 p = m.columns[0], q = m.columns[1]; \
    return simd_mul(1 / simd_determinant(m), (simd_##S##2x2){{{q.y, -p.y}, {-q.x, p.x}}}); \
  }
APX_SIMD_SIZES(float) APX_SIMD_SIZES(double)

#define APX_SIMD_MATRIX(S, V3, V4, M3, M4, Q, SQRT) \
  APX_SIMD S simd_determinant(M3 m) { return simd_dot(m.columns[0], simd_cross(m.columns[1], m.columns[2])); } \
  APX_SIMD M3 simd_inverse(M3 m) { \
    V3 a = simd_cross(m.columns[1], m.columns[2]), b = simd_cross(m.columns[2], m.columns[0]), c = simd_cross(m.columns[0], m.columns[1]); \
    return simd_mul(1 / simd_dot(m.columns[0], a), simd_matrix_from_rows(a, b, c)); \
  } \
  /* the parts above and below the diagonal of 2x2 blocks: six determinants of each pair of rows */ \
  static inline __attribute__((__always_inline__, __overloadable__)) S apx_simd_minors(M4 a, S *s, S *c) { \
    V4 p = a.columns[0], q = a.columns[1], u = a.columns[2], v = a.columns[3]; \
    s[0] = p.x * q.y - q.x * p.y; s[1] = p.x * q.z - q.x * p.z; s[2] = p.x * q.w - q.x * p.w; \
    s[3] = p.y * q.z - q.y * p.z; s[4] = p.y * q.w - q.y * p.w; s[5] = p.z * q.w - q.z * p.w; \
    c[5] = u.z * v.w - v.z * u.w; c[4] = u.y * v.w - v.y * u.w; c[3] = u.y * v.z - v.y * u.z; \
    c[2] = u.x * v.w - v.x * u.w; c[1] = u.x * v.z - v.x * u.z; c[0] = u.x * v.y - v.x * u.y; \
    return s[0] * c[5] - s[1] * c[4] + s[2] * c[3] + s[3] * c[2] - s[4] * c[1] + s[5] * c[0]; \
  } \
  APX_SIMD S simd_determinant(M4 m) { S s[6], c[6]; return apx_simd_minors(m, s, c); } \
  APX_SIMD M4 simd_inverse(M4 m) { \
    S s[6], c[6], d = 1 / apx_simd_minors(m, s, c); \
    V4 p = m.columns[0], q = m.columns[1], u = m.columns[2], v = m.columns[3]; \
    return (M4){{ \
      (V4){q.y * c[5] - q.z * c[4] + q.w * c[3], -p.y * c[5] + p.z * c[4] - p.w * c[3], v.y * s[5] - v.z * s[4] + v.w * s[3], -u.y * s[5] + u.z * s[4] - u.w * s[3]} * d, \
      (V4){-q.x * c[5] + q.z * c[2] - q.w * c[1], p.x * c[5] - p.z * c[2] + p.w * c[1], -v.x * s[5] + v.z * s[2] - v.w * s[1], u.x * s[5] - u.z * s[2] + u.w * s[1]} * d, \
      (V4){q.x * c[4] - q.y * c[2] + q.w * c[0], -p.x * c[4] + p.y * c[2] - p.w * c[0], v.x * s[4] - v.y * s[2] + v.w * s[0], -u.x * s[4] + u.y * s[2] - u.w * s[0]} * d, \
      (V4){-q.x * c[3] + q.y * c[1] - q.z * c[0], p.x * c[3] - p.y * c[1] + p.z * c[0], -v.x * s[3] + v.y * s[1] - v.z * s[0], u.x * s[3] - u.y * s[1] + u.z * s[0]} * d}}; \
  } \
  APX_SIMD M3 simd_matrix3x3(Q quaternion) { \
    V4 q = quaternion.vector; \
    return (M3){{{1 - 2 * (q.y * q.y + q.z * q.z), 2 * (q.x * q.y + q.z * q.w), 2 * (q.x * q.z - q.y * q.w)}, \
                 {2 * (q.x * q.y - q.z * q.w), 1 - 2 * (q.x * q.x + q.z * q.z), 2 * (q.y * q.z + q.x * q.w)}, \
                 {2 * (q.x * q.z + q.y * q.w), 2 * (q.y * q.z - q.x * q.w), 1 - 2 * (q.x * q.x + q.y * q.y)}}}; \
  } \
  APX_SIMD M4 simd_matrix4x4(Q q) { \
    M3 m = simd_matrix3x3(q); \
    return (M4){{{m.columns[0].x, m.columns[0].y, m.columns[0].z, 0}, {m.columns[1].x, m.columns[1].y, m.columns[1].z, 0}, \
                 {m.columns[2].x, m.columns[2].y, m.columns[2].z, 0}, {0, 0, 0, 1}}}; \
  } \
  APX_SIMD Q simd_quaternion(M3 m) { /* of a matrix that only rotates; from the largest of the four parts, so that nothing small divides */ \
    V3 a = m.columns[0], b = m.columns[1], c = m.columns[2]; \
    S t = a.x + b.y + c.z; \
    V4 q; \
    if (t > 0) q = (V4){b.z - c.y, c.x - a.z, a.y - b.x, 1 + t}; \
    else if (a.x >= b.y && a.x >= c.z) q = (V4){1 + a.x - b.y - c.z, a.y + b.x, a.z + c.x, b.z - c.y}; \
    else if (b.y >= c.z) q = (V4){a.y + b.x, 1 - a.x + b.y - c.z, b.z + c.y, c.x - a.z}; \
    else q = (V4){a.z + c.x, b.z + c.y, 1 - a.x - b.y + c.z, a.y - b.x}; \
    return (Q){simd_normalize(q)}; \
  } \
  APX_SIMD Q simd_quaternion(M4 m) { return simd_quaternion((M3){{m.columns[0].xyz, m.columns[1].xyz, m.columns[2].xyz}}); }
APX_SIMD_MATRIX(float, simd_float3, simd_float4, simd_float3x3, simd_float4x4, simd_quatf, sqrtf)
APX_SIMD_MATRIX(double, simd_double3, simd_double4, simd_double3x3, simd_double4x4, simd_quatd, sqrt)

// Vectors of numbers and of other vectors; from a longer one the rest is left out, to a longer one comes 0.
#define APX_SIMD_MAKE(T, N) \
  APX_SIMD simd_##N##2 simd_make_##N##2(T x, T y) { return (simd_##N##2){x, y}; } \
  APX_SIMD simd_##N##2 simd_make_##N##2(T x) { return (simd_##N##2){x, 0}; } \
  APX_SIMD simd_##N##2 simd_make_##N##2(simd_##N##2 v) { return v; } \
  APX_SIMD simd_##N##2 simd_make_##N##2(simd_##N##3 v) { return v.xy; } \
  APX_SIMD simd_##N##2 simd_make_##N##2(simd_##N##4 v) { return v.xy; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(T x, T y, T z) { return (simd_##N##3){x, y, z}; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(simd_##N##2 v, T z) { return (simd_##N##3){v.x, v.y, z}; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(T x, simd_##N##2 v) { return (simd_##N##3){x, v.x, v.y}; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(T x) { return (simd_##N##3){x, 0, 0}; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(simd_##N##2 v) { return (simd_##N##3){v.x, v.y, 0}; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(simd_##N##3 v) { return v; } \
  APX_SIMD simd_##N##3 simd_make_##N##3(simd_##N##4 v) { return v.xyz; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(T x, T y, T z, T w) { return (simd_##N##4){x, y, z, w}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(simd_##N##2 v, T z, T w) { return (simd_##N##4){v.x, v.y, z, w}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(simd_##N##2 a, simd_##N##2 b) { return (simd_##N##4){a.x, a.y, b.x, b.y}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(simd_##N##3 v, T w) { return (simd_##N##4){v.x, v.y, v.z, w}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(T x, simd_##N##3 v) { return (simd_##N##4){x, v.x, v.y, v.z}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(T x) { return (simd_##N##4){x, 0, 0, 0}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(simd_##N##2 v) { return (simd_##N##4){v.x, v.y, 0, 0}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(simd_##N##3 v) { return (simd_##N##4){v.x, v.y, v.z, 0}; } \
  APX_SIMD simd_##N##4 simd_make_##N##4(simd_##N##4 v) { return v; }
APX_SIMD_MAKE(int, int) APX_SIMD_MAKE(unsigned, uint) APX_SIMD_MAKE(float, float) APX_SIMD_MAKE(double, double)
// The older names. Swift calls these, so they are functions; of the rest Swift's public overlay has its own.
#define APX_SIMD_OLD(S, C, R) \
  APX_SIMD simd_##S##C##x##R matrix_add(simd_##S##C##x##R a, simd_##S##C##x##R b) { return simd_add(a, b); } \
  APX_SIMD simd_##S##C##x##R matrix_sub(simd_##S##C##x##R a, simd_##S##C##x##R b) { return simd_sub(a, b); } \
  APX_SIMD simd_##S##C##x##R matrix_scale(S s, simd_##S##C##x##R m) { return simd_mul(s, m); } \
  APX_SIMD simd_##S##C##x##R matrix_linear_combination(S a, simd_##S##C##x##R x, S b, simd_##S##C##x##R y) { return simd_linear_combination(a, x, b, y); } \
  APX_SIMD bool matrix_almost_equal_elements(simd_##S##C##x##R a, simd_##S##C##x##R b, S by) { return simd_almost_equal_elements(a, b, by); } \
  APX_SIMD simd_##S##R matrix_multiply(simd_##S##C##x##R m, simd_##S##C v) { return simd_mul(m, v); } \
  APX_SIMD simd_##S##C matrix_multiply(simd_##S##R v, simd_##S##C##x##R m) { return simd_mul(v, m); } \
  APX_SIMD simd_##S##2x##R matrix_multiply(simd_##S##C##x##R a, simd_##S##2x##C b) { return simd_mul(a, b); } \
  APX_SIMD simd_##S##3x##R matrix_multiply(simd_##S##C##x##R a, simd_##S##3x##C b) { return simd_mul(a, b); } \
  APX_SIMD simd_##S##4x##R matrix_multiply(simd_##S##C##x##R a, simd_##S##4x##C b) { return simd_mul(a, b); }
APX_SIMD_ALL(APX_SIMD_OLD, float) APX_SIMD_ALL(APX_SIMD_OLD, double)
#define matrix_invert simd_inverse
#define matrix_transpose simd_transpose
#define matrix_determinant simd_determinant
#define matrix_equal simd_equal
#define matrix_from_columns simd_matrix
#define matrix_from_rows simd_matrix_from_rows
#define matrix_from_diagonal simd_diagonal_matrix
#define APX_SIMD_OLDER(S, V) \
  APX_SIMD V vector_abs(V v) { return simd_abs(v); } \
  APX_SIMD V vector_min(V a, V b) { return simd_min(a, b); } \
  APX_SIMD V vector_max(V a, V b) { return simd_max(a, b); } \
  APX_SIMD V vector_clamp(V v, V low, V high) { return simd_clamp(v, low, high); } \
  APX_SIMD V vector_sign(V v) { return simd_sign(v); } \
  APX_SIMD V vector_mix(V a, V b, V t) { return simd_mix(a, b, t); } \
  APX_SIMD V vector_recip(V v) { return simd_recip(v); } \
  APX_SIMD V vector_rsqrt(V v) { return simd_rsqrt(v); } \
  APX_SIMD V vector_fract(V v) { return simd_fract(v); } \
  APX_SIMD V vector_step(V edge, V v) { return simd_step(edge, v); } \
  APX_SIMD V vector_smoothstep(V from, V to, V v) { return simd_smoothstep(from, to, v); } \
  APX_SIMD V vector_normalize(V v) { return simd_normalize(v); } \
  APX_SIMD V vector_project(V a, V b) { return simd_project(a, b); } \
  APX_SIMD V vector_reflect(V v, V n) { return simd_reflect(v, n); } \
  APX_SIMD V vector_refract(V v, V n, S eta) { return simd_refract(v, n, eta); } \
  APX_SIMD S vector_reduce_add(V v) { return simd_reduce_add(v); } \
  APX_SIMD S vector_reduce_min(V v) { return simd_reduce_min(v); } \
  APX_SIMD S vector_reduce_max(V v) { return simd_reduce_max(v); } \
  APX_SIMD S vector_dot(V a, V b) { return simd_dot(a, b); } \
  APX_SIMD S vector_length(V v) { return simd_length(v); } \
  APX_SIMD S vector_length_squared(V v) { return simd_length_squared(v); } \
  APX_SIMD S vector_norm_one(V v) { return simd_norm_one(v); } \
  APX_SIMD S vector_norm_inf(V v) { return simd_norm_inf(v); } \
  APX_SIMD S vector_distance(V a, V b) { return simd_distance(a, b); } \
  APX_SIMD S vector_distance_squared(V a, V b) { return simd_distance_squared(a, b); }
APX_SIMD_OLDER(float, simd_float2) APX_SIMD_OLDER(float, simd_float3) APX_SIMD_OLDER(float, simd_float4) APX_SIMD_OLDER(double, simd_double2) APX_SIMD_OLDER(double, simd_double3) APX_SIMD_OLDER(double, simd_double4)
APX_SIMD simd_float3 vector_cross(simd_float3 a, simd_float3 b) { return simd_cross(a, b); }
APX_SIMD simd_double3 vector_cross(simd_double3 a, simd_double3 b) { return simd_cross(a, b); }
#define vector_any simd_any
#define vector_all simd_all
#define vector_select simd_select
static const simd_float2x2 matrix_identity_float2x2 = {{{1, 0}, {0, 1}}};
static const simd_float3x3 matrix_identity_float3x3 = {{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}};
static const simd_float4x4 matrix_identity_float4x4 = {{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}}};
static const simd_double2x2 matrix_identity_double2x2 = {{{1, 0}, {0, 1}}};
static const simd_double3x3 matrix_identity_double3x3 = {{{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}};
static const simd_double4x4 matrix_identity_double4x4 = {{{1, 0, 0, 0}, {0, 1, 0, 0}, {0, 0, 1, 0}, {0, 0, 0, 1}}};
#endif

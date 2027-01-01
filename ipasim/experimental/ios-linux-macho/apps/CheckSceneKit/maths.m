// Vectors, matrices and quaternions: every size against sums written out.
#import "Check.h"

#define VECTOR(S, N, I) { \
  simd_##S##N a, b; \
  for (int i = 0; i < N; i++) a[i] = (S[]){1.5, -2.25, 3.75, -4}[i], b[i] = (S[]){2, 2, -1, .5}[i]; \
  simd_##S##N f = __tg_floor(a), c = __tg_ceil(a), t = __tg_trunc(a), g = simd_fract(a), s = simd_sign(a), e = simd_step(b, a), r = simd_recip(b), q = simd_rsqrt(b * b), p = simd_project(a, b), k = simd_select(a, b, a < b); \
  BOOL ok = YES; \
  for (int i = 0; i < N; i++) ok &= f[i] == floor(a[i]) && c[i] == ceil(a[i]) && t[i] == trunc(a[i]) && fabs(g[i] - (a[i] - floor(a[i]))) < 1e-6 && s[i] == (a[i] > 0 ? 1 : -1) && e[i] == (a[i] >= b[i]) && r[i] * b[i] == 1 && fabs(q[i] * fabs(b[i]) - 1) < 1e-6 && k[i] == fmax(a[i], b[i]); \
  CHECK(ok && fabs(simd_dot(a - p, b)) < 1e-5 && fabs(simd_length(simd_normalize(a)) - 1) < 1e-6 && simd_reduce_max(simd_abs(a)) == simd_norm_inf(a) && simd_equal(simd_clamp(a, b, b), b)); \
}
#define SIZE(S, C, R) { \
  simd_##S##C##x##R m = {0}, z = {0}; \
  for (int i = 0; i < C; i++) for (int k = 0; k < R; k++) m.columns[i][k] = (i + 1) * (k + 2) + (i == k) * 3; \
  simd_##S##C v; \
  for (int i = 0; i < C; i++) v[i] = i - 1; \
  simd_##S##R w = simd_mul(m, v); \
  BOOL ok = YES; \
  for (int k = 0; k < R; k++) { S e = 0; for (int i = 0; i < C; i++) e += m.columns[i][k] * v[i]; ok &= w[k] == e; } \
  simd_##S##R##x##C t = simd_transpose(m); \
  ok &= t.columns[R - 1][C - 1] == m.columns[C - 1][R - 1] && t.columns[1][0] == m.columns[0][1] && simd_equal(simd_transpose(t), m) && !simd_equal(m, z); \
  ok &= simd_equal(simd_mul(w, m), simd_mul(t, w)) && simd_equal(simd_add(m, m), simd_mul((S)2, m)) && simd_equal(simd_sub(m, m), z) && simd_equal(simd_mul(simd_mul(m, t), w), simd_mul(m, simd_mul(t, w))); \
  CHECK(ok); \
}
#define SQUARE(S, N) { \
  simd_##S##N d; \
  for (int i = 0; i < N; i++) d[i] = i + 1; \
  simd_##S##N##x##N m = simd_diagonal_matrix(d), one = simd_diagonal_matrix(d / d); \
  m.columns[1][0] = 2, m.columns[0][N - 1] = -1; \
  CHECK(simd_almost_equal_elements(simd_mul(m, simd_inverse(m)), one, (S)1e-5)); \
  NEAR(simd_determinant(m), N == 2 ? 4 : N == 3 ? 6 : 24, 1e-4); \
}
#define TURNS(S, Q) { \
  simd_##S##3 axis = simd_normalize((simd_##S##3){1, 2, -1}), v = {3, 1, 2}; \
  Q a = simd_quaternion((S).4, axis), b = simd_quaternion((S)1.4, axis), one = simd_quaternion((S)0, (S)0, (S)0, (S)1); \
  Q pairs[][2] = {{simd_slerp(a, b, (S).5), simd_quaternion((S).9, axis)}, {__tg_exp(__tg_log(b)), b}, {__tg_exp(__tg_log(one)), one}, {simd_mul(b, simd_inverse(b)), one}, {simd_quaternion(simd_matrix4x4(b)), b}, \
                  {simd_spline(one, a, simd_quaternion((S).8, axis), simd_quaternion((S)1.2, axis), (S).5), simd_quaternion((S).6, axis)}, {simd_bezier(one, a, b, b, (S)1), b}}; \
  for (int i = 0; i < 7; i++) NEAR(simd_length(simd_sub(pairs[i][0], pairs[i][1])), 0, 1e-5); \
  CHECK(simd_length(simd_act(b, v) - simd_mul(simd_matrix3x3(b), v)) < 1e-5 && simd_length(simd_act(simd_slerp_longest(a, b, (S).5), v) - simd_act(simd_quaternion((S)(.9 + M_PI), axis), v)) < 1e-5); \
}
void maths(void) {
  VECTOR(float, 2, simd_int2) VECTOR(float, 3, simd_int3) VECTOR(float, 4, simd_int4) VECTOR(double, 2, simd_long2) VECTOR(double, 3, simd_long3) VECTOR(double, 4, simd_long4)
  SIZE(float, 2, 2) SIZE(float, 2, 3) SIZE(float, 2, 4) SIZE(float, 3, 2) SIZE(float, 3, 3) SIZE(float, 3, 4) SIZE(float, 4, 2) SIZE(float, 4, 3) SIZE(float, 4, 4)
  SIZE(double, 2, 2) SIZE(double, 2, 3) SIZE(double, 2, 4) SIZE(double, 3, 2) SIZE(double, 3, 3) SIZE(double, 3, 4) SIZE(double, 4, 2) SIZE(double, 4, 3) SIZE(double, 4, 4)
  SQUARE(float, 2) SQUARE(float, 3) SQUARE(float, 4) SQUARE(double, 2) SQUARE(double, 3) SQUARE(double, 4)
  TURNS(float, simd_quatf) TURNS(double, simd_quatd)
  CHECK(simd_reduce_add(simd_make_int3(simd_make_int4(1, -5, 3, 2))) == -1 && simd_equal(simd_abs(simd_make_int2(-4, 4)), simd_make_int2(4, 4)) && simd_reduce_min(simd_max(simd_make_uint2(1, 9), simd_make_uint2(5, 5))) == 5);
}

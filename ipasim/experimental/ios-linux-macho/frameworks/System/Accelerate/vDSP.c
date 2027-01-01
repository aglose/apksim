#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

#define EACH for (vDSP_Length i = 0; i < n; i++)
#define A a[(vDSP_Stride)i * ia]
#define B b[(vDSP_Stride)i * ib]
#define C c[(vDSP_Stride)i * ic]

#define VV(name, x, y, value) \
  void name(const float *x, vDSP_Stride i##x, const float *y, vDSP_Stride i##y, float *c, vDSP_Stride ic, \
            vDSP_Length n) { \
    EACH C = value; \
  }
VV(vDSP_vadd, a, b, A + B)
VV(vDSP_vsub, b, a, A - B)
VV(vDSP_vmul, a, b, A * B)
VV(vDSP_vdiv, b, a, A / B)
VV(vDSP_vmax, a, b, A > B ? A : B)
VV(vDSP_vmin, a, b, A < B ? A : B)

#define VS(name, value)                                                                                       \
  void name(const float *a, vDSP_Stride ia, const float *b, float *c, vDSP_Stride ic, vDSP_Length n) {         \
    const float s = *b;                                                                                       \
    EACH C = value;                                                                                           \
  }
VS(vDSP_vsadd, A + s)
VS(vDSP_vsmul, A * s)
VS(vDSP_vsdiv, A / s)
void vDSP_vsmsa(const float *a, vDSP_Stride ia, const float *b, const float *c, float *d, vDSP_Stride id,
                vDSP_Length n) {
  const float times = *b, plus = *c;
  EACH d[(vDSP_Stride)i * id] = A * times + plus;
}

#define V(name, value) \
  void name(const float *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n) { EACH C = value; }
V(vDSP_vabs, fabsf(A))
V(vDSP_vneg, -A)
V(vDSP_vsq, A * A)
void vDSP_vclr(float *c, vDSP_Stride ic, vDSP_Length n) { EACH C = 0; }
void vDSP_vfill(const float *a, float *c, vDSP_Stride ic, vDSP_Length n) {
  const float s = *a;
  EACH C = s;
}
void vDSP_vramp(const float *start, const float *step, float *c, vDSP_Stride ic, vDSP_Length n) {
  const float from = *start, by = *step;
  EACH C = from + (float)i * by;
}
void vDSP_vclip(const float *a, vDSP_Stride ia, const float *low, const float *high, float *d, vDSP_Stride id,
                vDSP_Length n) {
  const float l = *low, h = *high;
  EACH d[(vDSP_Stride)i * id] = A < l ? l : A > h ? h : A;
}
void vDSP_vflt16(const short *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n) { EACH C = A; }
void vDSP_vfix16(const float *a, vDSP_Stride ia, short *c, vDSP_Stride ic, vDSP_Length n) {
  EACH C = A >= 32767 ? 32767 : A <= -32768 ? -32768 : (short)A;
}
void vDSP_vdbcon(const float *a, vDSP_Stride ia, const float *b, float *c, vDSP_Stride ic, vDSP_Length n,
                 unsigned int flag) {
  const float zero = *b, times = flag ? 20 : 10;  // 1: amplitudes, 0: powers
  EACH C = times * log10f(A / zero);
}

// Sums are kept in double: a float loses the small ones of a long vector.
#define SUM(name, value, result)                                                \
  void name(const float *a, vDSP_Stride ia, float *c, vDSP_Length n) {           \
    double sum = 0;                                                             \
    EACH sum += value;                                                          \
    *c = (float)(result);                                                       \
  }
SUM(vDSP_sve, A, sum)
SUM(vDSP_svesq, (double)A * A, sum)
SUM(vDSP_meanv, A, sum / (double)n)
SUM(vDSP_meamgv, fabsf(A), sum / (double)n)
SUM(vDSP_measqv, (double)A * A, sum / (double)n)
SUM(vDSP_rmsqv, (double)A * A, sqrt(sum / (double)n))
#define MOST(name, first, better)                                               \
  void name(const float *a, vDSP_Stride ia, float *c, vDSP_Length n) {           \
    float most = first;                                                         \
    EACH if (better) most = A;                                                  \
    *c = most;                                                                  \
  }
MOST(vDSP_maxv, -INFINITY, A > most)
MOST(vDSP_minv, INFINITY, A < most)
void vDSP_maxmgv(const float *a, vDSP_Stride ia, float *c, vDSP_Length n) {
  float most = 0;
  EACH if (fabsf(A) > most) most = fabsf(A);
  *c = most;
}
#define WHERE(name, first, better)                                                              \
  void name(const float *a, vDSP_Stride ia, float *c, vDSP_Length *index, vDSP_Length n) {       \
    float most = first;                                                                         \
    vDSP_Length at = 0;                                                                         \
    EACH if (better) {                                                                          \
      most = A;                                                                                 \
      at = i * (vDSP_Length)ia;                                                                 \
    }                                                                                           \
    *c = most;                                                                                  \
    *index = at;                                                                                \
  }
WHERE(vDSP_maxvi, -INFINITY, A > most)
WHERE(vDSP_minvi, INFINITY, A < most)
void vDSP_dotpr(const float *a, vDSP_Stride ia, const float *b, vDSP_Stride ib, float *c, vDSP_Length n) {
  double sum = 0;
  EACH sum += (double)A * B;
  *c = (float)sum;
}

static void window(float *c, vDSP_Length n, int flag, double k0, double k1, double k2) {
  vDSP_Length made = flag & vDSP_HALF_WINDOW ? (n + 1) / 2 : n;
  for (vDSP_Length i = 0; i < made; i++) {
    double t = 2 * M_PI * (double)i / (double)n;
    c[i] = (float)(k0 - k1 * cos(t) + k2 * cos(2 * t));
  }
}
void vDSP_hann_window(float *c, vDSP_Length n, int flag) {
  double w = flag & vDSP_HANN_NORM ? 0.8165 : 0.5;
  window(c, n, flag, w, w, 0);
}
void vDSP_hamm_window(float *c, vDSP_Length n, int flag) { window(c, n, flag, 0.54, 0.46, 0); }
void vDSP_blkman_window(float *c, vDSP_Length n, int flag) { window(c, n, flag, 0.42, 0.5, 0.08); }

// ---- Fourier ----
void vDSP_ctoz(const DSPComplex *c, vDSP_Stride ic, const DSPSplitComplex *z, vDSP_Stride iz, vDSP_Length n) {
  const float *f = (const float *)c;  // ic counts floats
  EACH {
    z->realp[(vDSP_Stride)i * iz] = f[(vDSP_Stride)i * ic];
    z->imagp[(vDSP_Stride)i * iz] = f[(vDSP_Stride)i * ic + 1];
  }
}
void vDSP_ztoc(const DSPSplitComplex *z, vDSP_Stride iz, DSPComplex *c, vDSP_Stride ic, vDSP_Length n) {
  float *f = (float *)c;
  EACH {
    f[(vDSP_Stride)i * ic] = z->realp[(vDSP_Stride)i * iz];
    f[(vDSP_Stride)i * ic + 1] = z->imagp[(vDSP_Stride)i * iz];
  }
}
void vDSP_zvmags(const DSPSplitComplex *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n) {
  EACH {
    float x = a->realp[(vDSP_Stride)i * ia], y = a->imagp[(vDSP_Stride)i * ia];
    C = x * x + y * y;
  }
}
void vDSP_zvabs(const DSPSplitComplex *a, vDSP_Stride ia, float *c, vDSP_Stride ic, vDSP_Length n) {
  EACH C = hypotf(a->realp[(vDSP_Stride)i * ia], a->imagp[(vDSP_Stride)i * ia]);
}

struct OpaqueFFTSetup {
  vDSP_Length log2n;
  float turn[][2];  // cos and sin of 2πk / 2^log2n for the first half
};
FFTSetup vDSP_create_fftsetup(vDSP_Length log2n, FFTRadix radix) {
  if (radix != kFFTRadix2 || log2n > 24) return NULL;
  size_t half = log2n ? (size_t)1 << (log2n - 1) : 1;
  FFTSetup s = malloc(sizeof *s + half * sizeof s->turn[0]);
  if (!s) return NULL;
  s->log2n = log2n;
  for (size_t k = 0; k < half; k++) {
    double t = M_PI * (double)k / (double)half;
    s->turn[k][0] = (float)cos(t);
    s->turn[k][1] = (float)sin(t);
  }
  return s;
}
void vDSP_destroy_fftsetup(FFTSetup s) { free(s); }
void vDSP_fft_zip(FFTSetup s, const DSPSplitComplex *z, vDSP_Stride iz, vDSP_Length log2n, FFTDirection direction) {
  if (log2n > s->log2n) return;
  float *re = z->realp, *im = z->imagp;
  size_t n = (size_t)1 << log2n;
#define SWAP(x, y) \
  do {             \
    float t = x;   \
    x = y;         \
    y = t;         \
  } while (0)
  for (size_t i = 1, j = 0; i < n; i++) {
    size_t bit = n >> 1;
    for (; j & bit; bit >>= 1) j ^= bit;
    j |= bit;
    if (i < j) {
      SWAP(re[(vDSP_Stride)i * iz], re[(vDSP_Stride)j * iz]);
      SWAP(im[(vDSP_Stride)i * iz], im[(vDSP_Stride)j * iz]);
    }
  }
  const float sign = direction == kFFTDirection_Forward ? -1 : 1;
  for (size_t half = 1, level = 1; half < n; half <<= 1, level++) {
    size_t step = (size_t)1 << (s->log2n - level);
    for (size_t k = 0; k < half; k++) {
      const float c = s->turn[k * step][0], d = sign * s->turn[k * step][1];
      for (size_t i = k; i < n; i += 2 * half) {
        vDSP_Stride p = (vDSP_Stride)i * iz, q = (vDSP_Stride)(i + half) * iz;
        float x = re[q] * c - im[q] * d, y = re[q] * d + im[q] * c;
        re[q] = re[p] - x;
        im[q] = im[p] - y;
        re[p] += x;
        im[p] += y;
      }
    }
  }
}
// n real values are n/2 complex ones, x[2k] + i x[2k+1]; their transform is unpicked into that of the real ones.
void vDSP_fft_zrip(FFTSetup s, const DSPSplitComplex *z, vDSP_Stride iz, vDSP_Length log2n, FFTDirection direction) {
  if (!log2n || log2n > s->log2n) return;
  float *re = z->realp, *im = z->imagp;
  size_t m = (size_t)1 << (log2n - 1), step = (size_t)1 << (s->log2n - log2n);
  int forward = direction == kFFTDirection_Forward;
  if (forward) vDSP_fft_zip(s, z, iz, log2n - 1, direction);
  float a = re[0], b = im[0];
  re[0] = forward ? 2 * (a + b) : a + b;
  im[0] = forward ? 2 * (a - b) : a - b;
  for (size_t k = 1; k <= m / 2; k++) {
    vDSP_Stride p = (vDSP_Stride)k * iz, q = (vDSP_Stride)(m - k) * iz;
    float c = s->turn[k * step][0], d = s->turn[k * step][1];
    float er = re[p] + re[q], ei = im[p] - im[q], or = re[p] - re[q], oi = im[p] + im[q];
    // (er, ei) + w * (or, oi), where w is -i e^(-it) forward and i e^(it) back
    float wr = -d, wi = forward ? -c : c;
    float x = or * wr - oi * wi, y = or * wi + oi * wr;
    re[p] = er + x;
    im[p] = ei + y;
    re[q] = er - x;
    im[q] = y - ei;
  }
  if (!forward) vDSP_fft_zip(s, z, iz, log2n - 1, direction);
}

// ---- vForce ----
#define F(name, function) \
  void name(float *y, const float *x, const int *n) { for (int i = 0; i < *n; i++) y[i] = function(x[i]); }
F(vvsqrtf, sqrtf)
F(vvexpf, expf)
F(vvlogf, logf)
F(vvlog10f, log10f)
F(vvsinf, sinf)
F(vvcosf, cosf)
F(vvtanhf, tanhf)
F(vvfabsf, fabsf)
F(vvfloorf, floorf)

// ---- BLAS ----
// A negative stride starts at the far end.
#define AT(x, i, ix, n) x[(ix) < 0 ? (long)((i) - (n) + 1) * (ix) : (long)(i) * (ix)]
float cblas_sdot(const int n, const float *x, const int ix, const float *y, const int iy) {
  float sum = 0;
  for (int i = 0; i < n; i++) sum += AT(x, i, ix, n) * AT(y, i, iy, n);
  return sum;
}
void cblas_sscal(const int n, const float a, float *x, const int ix) {
  if (ix > 0) for (int i = 0; i < n; i++) x[(long)i * ix] *= a;
}
void cblas_saxpy(const int n, const float a, const float *x, const int ix, float *y, const int iy) {
  for (int i = 0; i < n; i++) AT(y, i, iy, n) += a * AT(x, i, ix, n);
}
float cblas_snrm2(const int n, const float *x, const int ix) {
  double sum = 0;
  if (ix > 0) for (int i = 0; i < n; i++) sum += (double)x[(long)i * ix] * x[(long)i * ix];
  return (float)sqrt(sum);
}
void cblas_sgemm(const enum CBLAS_ORDER order, const enum CBLAS_TRANSPOSE ta, const enum CBLAS_TRANSPOSE tb,
                 const int m, const int n, const int k, const float alpha, const float *a, const int lda,
                 const float *b, const int ldb, const float beta, float *c, const int ldc) {
  if (order == CblasColMajor) {  // the same product, transposed
    cblas_sgemm(CblasRowMajor, tb, ta, n, m, k, alpha, b, ldb, a, lda, beta, c, ldc);
    return;
  }
  int across_a = ta != CblasNoTrans, across_b = tb != CblasNoTrans;
  for (int i = 0; i < m; i++) {
    float *row = c + (long)i * ldc;
    if (beta == 0) memset(row, 0, (size_t)n * sizeof *row);
    else if (beta != 1) for (int j = 0; j < n; j++) row[j] *= beta;
    for (int l = 0; l < k; l++) {
      float v = alpha * (across_a ? a[(long)l * lda + i] : a[(long)i * lda + l]);
      if (across_b) for (int j = 0; j < n; j++) row[j] += v * b[(long)j * ldb + l];
      else for (int j = 0; j < n; j++) row[j] += v * b[(long)l * ldb + j];
    }
  }
}

// The LU factorization of a general matrix and the inverse from it, as LAPACK's documentation describes them. Matrices
// are stored by columns and arguments are pointers, as in Fortran.
#include <Accelerate/Accelerate.h>
#include <math.h>
#include <stdlib.h>

// In doubles for both kinds: a is by columns, lda apart.
static int factor(int m, int n, double *a, int *ipiv) {
  int info = 0;
  for (int k = 0; k < m && k < n; k++) {
    double *c = a + (size_t)k * m;
    int best = k;
    for (int i = k + 1; i < m; i++)
      if (fabs(c[i]) > fabs(c[best])) best = i;
    ipiv[k] = best + 1;
    if (c[best] == 0) {  // singular: it goes on, and says where
      if (!info) info = k + 1;
      continue;
    }
    for (int j = 0; best != k && j < n; j++) {
      double *row = a + (size_t)j * m, t = row[k];
      row[k] = row[best];
      row[best] = t;
    }
    for (int i = k + 1; i < m; i++) c[i] /= c[k];
    for (int j = k + 1; j < n; j++)
      for (int i = k + 1; i < m; i++) a[i + (size_t)j * m] -= c[i] * a[k + (size_t)j * m];
  }
  return info;
}
// Each column of the inverse solves L U x = P e.
static int invert(int n, const double *lu, const int *ipiv, double *out) {
  for (int k = 0; k < n; k++)
    if (lu[k + (size_t)k * n] == 0) return k + 1;
  for (int c = 0; c < n; c++) {
    double *x = out + (size_t)c * n;
    for (int i = 0; i < n; i++) x[i] = i == c;
    for (int i = 0; i < n; i++) {
      double t = x[i];
      x[i] = x[ipiv[i] - 1];
      x[ipiv[i] - 1] = t;
    }
    for (int i = 0; i < n; i++)
      for (int j = 0; j < i; j++) x[i] -= lu[i + (size_t)j * n] * x[j];
    for (int i = n - 1; i >= 0; i--) {
      for (int j = i + 1; j < n; j++) x[i] -= lu[i + (size_t)j * n] * x[j];
      x[i] /= lu[i + (size_t)i * n];
    }
  }
  return 0;
}

#define ROUTINES(T, getrf, getri)                                                                       \
  int getrf(int *m, int *n, T *a, int *lda, int *ipiv, int *info) {                                     \
    *info = *m < 0 ? -1 : *n < 0 ? -2 : *lda < (*m > 1 ? *m : 1) ? -4 : 0;                              \
    if (*info || !*m || !*n) return 0;                                                                  \
    double *d = malloc((size_t)*m * *n * sizeof *d);                                                    \
    if (!d) abort();                                                                                    \
    for (int j = 0; j < *n; j++)                                                                        \
      for (int i = 0; i < *m; i++) d[i + (size_t)j * *m] = a[i + (size_t)j * *lda];                     \
    *info = factor(*m, *n, d, ipiv);                                                                    \
    for (int j = 0; j < *n; j++)                                                                        \
      for (int i = 0; i < *m; i++) a[i + (size_t)j * *lda] = (T)d[i + (size_t)j * *m];                  \
    free(d);                                                                                            \
    return 0;                                                                                           \
  }                                                                                                     \
  int getri(int *order, T *a, int *lda, int *ipiv, T *work, int *lwork, int *info) {                    \
    size_t n = *order < 0 ? 0 : *order;                                                                 \
    *info = *order < 0 ? -1 : *lda < (n > 1 ? n : 1) ? -3 : *lwork < *order && *lwork != -1 ? -6 : 0;   \
    if (!*info) work[0] = (T)(n > 1 ? n : 1); /* what it takes, which -1 only asks for */               \
    if (*info || *lwork == -1 || !n) return 0;                                                          \
    double *lu = malloc(2 * n * n * sizeof *lu), *out = lu + n * n;                                     \
    if (!lu) abort();                                                                                   \
    for (size_t j = 0; j < n; j++)                                                                      \
      for (size_t i = 0; i < n; i++) lu[i + j * n] = a[i + j * *lda];                                   \
    *info = invert((int)n, lu, ipiv, out);                                                              \
    for (size_t j = 0; !*info && j < n; j++)                                                            \
      for (size_t i = 0; i < n; i++) a[i + j * *lda] = (T)out[i + j * n];                               \
    free(lu);                                                                                           \
    return 0;                                                                                           \
  }
ROUTINES(float, sgetrf_, sgetri_)
ROUTINES(double, dgetrf_, dgetri_)

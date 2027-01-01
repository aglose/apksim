// Error correction after Reed and Solomon, as ISO/IEC 18004 (QR) and ISO/IEC 24778 (Aztec) use it: the errors' places by Berlekamp and
// Massey, their sizes by Forney.
#include "Scan.h"
#include <stdlib.h>
#include <string.h>

typedef struct { int size; uint16_t *power, *log; } Field;
static int times(const Field *f, int a, int b) { return a && b ? f->power[(f->log[a] + f->log[b]) % (f->size - 1)] : 0; }
static int power(const Field *f, long e) {
  long n = f->size - 1;
  return f->power[(e % n + n) % n];
}
static int inverse(const Field *f, int a) { return power(f, -(long)f->log[a]); }

static Field field(int bits, int poly) {
  Field f = {.size = 1 << bits};
  f.power = calloc((size_t)f.size * 2, sizeof *f.power);
  if (!f.power) abort();
  f.log = f.power + f.size;
  for (int i = 0, v = 1; i < f.size - 1; i++) {
    f.power[i] = (uint16_t)v;
    f.log[v] = (uint16_t)i;
    v = v << 1 ^ (v >> (bits - 1)) * poly;
  }
  return f;
}
void apx_rs_append(uint16_t *words, int count, int checks, int bits, int poly) {
  Field f = field(bits, poly);
  uint16_t *by = calloc((size_t)checks + 1, sizeof *by), *rest = words + count - checks;
  if (!by) abort();
  by[0] = 1;  // the product of (x - 2^1) to (x - 2^checks), the highest power first
  for (int i = 1; i <= checks; i++)
    for (int k = i; k > 0; k--) by[k] ^= (uint16_t)times(&f, by[k - 1], power(&f, i));
  memset(rest, 0, (size_t)checks * sizeof *rest);
  for (int i = 0; i < count - checks; i++) {  // the remainder of the message by it
    int top = words[i] ^ rest[0];
    memmove(rest, rest + 1, (size_t)(checks - 1) * sizeof *rest);
    rest[checks - 1] = 0;
    for (int k = 0; k < checks; k++) rest[k] ^= (uint16_t)times(&f, top, by[k + 1]);
  }
  free(by), free(f.power);
}

int apx_rs_correct(uint16_t *words, int count, int checks, int bits, int poly, int first) {
  if (checks < 1 || checks >= count || count >= 1 << bits) return -1;
  Field f = field(bits, poly);
  int *work = calloc((size_t)(checks + 1) * 5, sizeof *work);
  if (!work) abort();
  int *sums = work, *places = work + checks + 1, *before = places + checks + 1, *kept = before + checks + 1, *sizes = kept + checks + 1;
  int fixed = 0, any = 0;
  for (int i = 0; i < checks; i++) {
    int at = power(&f, first + i), v = 0;
    for (int k = 0; k < count; k++) v = times(&f, v, at) ^ words[k];
    any |= sums[i] = v;
  }
  if (!any) goto done;

  // The shortest polynomial that generates the sums: 0 at the inverse of the place of each error.
  places[0] = before[0] = 1;
  int errors = 0, since = 1, last = 1;
  for (int n = 0; n < checks; n++) {
    int d = sums[n];
    for (int i = 1; i <= errors; i++) d ^= times(&f, places[i], sums[n - i]);
    if (!d) {
      since++;
      continue;
    }
    memcpy(kept, places, (size_t)(checks + 1) * sizeof *kept);
    int by = times(&f, d, inverse(&f, last));
    for (int i = since; i <= checks; i++) places[i] ^= times(&f, by, before[i - since]);
    if (2 * errors <= n) {
      errors = n + 1 - errors;
      memcpy(before, kept, (size_t)(checks + 1) * sizeof *before);
      last = d;
      since = 1;
    } else since++;
  }
  if (2 * errors > checks) { fixed = -1; goto done; }
  for (int i = 0; i < errors; i++)
    for (int k = 0; k <= i; k++) sizes[i] ^= times(&f, sums[i - k], places[k]);
  for (int k = 0; k < count; k++) {
    int e = count - 1 - k, x = power(&f, -(long)e), v = 0, slope = 0, top = 0;
    for (int i = errors; i >= 0; i--) v = times(&f, v, x) ^ places[i];
    if (v) continue;
    for (int i = errors | 1; i > 0; i -= 2)
      if (i <= errors) slope ^= times(&f, places[i], power(&f, -(long)e * (i - 1)));
    for (int i = errors - 1; i >= 0; i--) top = times(&f, top, x) ^ sizes[i];
    if (!slope) { fixed = -1; goto done; }
    words[k] ^= (uint16_t)times(&f, times(&f, top, inverse(&f, slope)), power(&f, (long)e * (1 - first)));
    fixed++;
  }
  if (fixed != errors) fixed = -1;
  for (int i = 0; fixed > 0 && i < checks; i++) {  // what was corrected has to be a word of the code
    int at = power(&f, first + i), v = 0;
    for (int k = 0; k < count; k++) v = times(&f, v, at) ^ words[k];
    if (v) fixed = -1;
  }
done:
  free(f.power), free(work);
  return fixed;
}

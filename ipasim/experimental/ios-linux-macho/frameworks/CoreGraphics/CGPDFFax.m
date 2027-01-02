// CCITTFaxDecode: scanned pages as fax machines send them (ITU-T T.4 and T.6). APX_NO_ARC
#import "CGPDFInternal.h"
#include <stdlib.h>
#include <string.h>
#define MOST_BYTES ((size_t)512 << 20)

typedef struct { const uint8_t *p; size_t n, at; } Bits;  // `at` in bits
static uint32_t peek(const Bits *b, int count) {
  uint32_t v = 0;
  for (int i = 0; i < count; i++) {
    size_t at = b->at + (size_t)i;
    v = v << 1 | (at / 8 < b->n ? b->p[at / 8] >> (7 - at % 8) & 1u : 0);
  }
  return v;
}
// Runs by their codes, as `length of the code, code, run`.
typedef struct { uint8_t length; uint16_t code, run; } Run;
static const Run WHITE[] = {
    {8, 0x35, 0}, {6, 0x07, 1}, {4, 0x07, 2}, {4, 0x08, 3}, {4, 0x0B, 4}, {4, 0x0C, 5}, {4, 0x0E, 6}, {4, 0x0F, 7}, {5, 0x13, 8}, {5, 0x14, 9}, {5, 0x07, 10}, {5, 0x08, 11},
    {6, 0x08, 12}, {6, 0x03, 13}, {6, 0x34, 14}, {6, 0x35, 15}, {6, 0x2A, 16}, {6, 0x2B, 17}, {7, 0x27, 18}, {7, 0x0C, 19}, {7, 0x08, 20}, {7, 0x17, 21}, {7, 0x03, 22}, {7, 0x04, 23},
    {7, 0x28, 24}, {7, 0x2B, 25}, {7, 0x13, 26}, {7, 0x24, 27}, {7, 0x18, 28}, {8, 0x02, 29}, {8, 0x03, 30}, {8, 0x1A, 31}, {8, 0x1B, 32}, {8, 0x12, 33}, {8, 0x13, 34}, {8, 0x14, 35},
    {8, 0x15, 36}, {8, 0x16, 37}, {8, 0x17, 38}, {8, 0x28, 39}, {8, 0x29, 40}, {8, 0x2A, 41}, {8, 0x2B, 42}, {8, 0x2C, 43}, {8, 0x2D, 44}, {8, 0x04, 45}, {8, 0x05, 46}, {8, 0x0A, 47},
    {8, 0x0B, 48}, {8, 0x52, 49}, {8, 0x53, 50}, {8, 0x54, 51}, {8, 0x55, 52}, {8, 0x24, 53}, {8, 0x25, 54}, {8, 0x58, 55}, {8, 0x59, 56}, {8, 0x5A, 57}, {8, 0x5B, 58}, {8, 0x4A, 59},
    {8, 0x4B, 60}, {8, 0x32, 61}, {8, 0x33, 62}, {8, 0x34, 63}, {5, 0x1B, 64}, {5, 0x12, 128}, {6, 0x17, 192}, {7, 0x37, 256}, {8, 0x36, 320}, {8, 0x37, 384}, {8, 0x64, 448},
    {8, 0x65, 512}, {8, 0x68, 576}, {8, 0x67, 640}, {9, 0xCC, 704}, {9, 0xCD, 768}, {9, 0xD2, 832}, {9, 0xD3, 896}, {9, 0xD4, 960}, {9, 0xD5, 1024}, {9, 0xD6, 1088}, {9, 0xD7, 1152},
    {9, 0xD8, 1216}, {9, 0xD9, 1280}, {9, 0xDA, 1344}, {9, 0xDB, 1408}, {9, 0x98, 1472}, {9, 0x99, 1536}, {9, 0x9A, 1600}, {6, 0x18, 1664}, {9, 0x9B, 1728}};
static const Run BLACK[] = {
    {10, 0x37, 0}, {3, 0x02, 1}, {2, 0x03, 2}, {2, 0x02, 3}, {3, 0x03, 4}, {4, 0x03, 5}, {4, 0x02, 6}, {5, 0x03, 7}, {6, 0x05, 8}, {6, 0x04, 9}, {7, 0x04, 10}, {7, 0x05, 11},
    {7, 0x07, 12}, {8, 0x04, 13}, {8, 0x07, 14}, {9, 0x18, 15}, {10, 0x17, 16}, {10, 0x18, 17}, {10, 0x08, 18}, {11, 0x67, 19}, {11, 0x68, 20}, {11, 0x6C, 21}, {11, 0x37, 22}, {11, 0x28, 23},
    {11, 0x17, 24}, {11, 0x18, 25}, {12, 0xCA, 26}, {12, 0xCB, 27}, {12, 0xCC, 28}, {12, 0xCD, 29}, {12, 0x68, 30}, {12, 0x69, 31}, {12, 0x6A, 32}, {12, 0x6B, 33}, {12, 0xD2, 34}, {12, 0xD3, 35},
    {12, 0xD4, 36}, {12, 0xD5, 37}, {12, 0xD6, 38}, {12, 0xD7, 39}, {12, 0x6C, 40}, {12, 0x6D, 41}, {12, 0xDA, 42}, {12, 0xDB, 43}, {12, 0x54, 44}, {12, 0x55, 45}, {12, 0x56, 46}, {12, 0x57, 47},
    {12, 0x64, 48}, {12, 0x65, 49}, {12, 0x52, 50}, {12, 0x53, 51}, {12, 0x24, 52}, {12, 0x37, 53}, {12, 0x38, 54}, {12, 0x27, 55}, {12, 0x28, 56}, {12, 0x58, 57}, {12, 0x59, 58}, {12, 0x2B, 59},
    {12, 0x2C, 60}, {12, 0x5A, 61}, {12, 0x66, 62}, {12, 0x67, 63}, {10, 0x0F, 64}, {12, 0xC8, 128}, {12, 0xC9, 192}, {12, 0x5B, 256}, {12, 0x33, 320}, {12, 0x34, 384}, {12, 0x35, 448},
    {13, 0x6C, 512}, {13, 0x6D, 576}, {13, 0x4A, 640}, {13, 0x4B, 704}, {13, 0x4C, 768}, {13, 0x4D, 832}, {13, 0x72, 896}, {13, 0x73, 960}, {13, 0x74, 1024}, {13, 0x75, 1088}, {13, 0x76, 1152},
    {13, 0x77, 1216}, {13, 0x52, 1280}, {13, 0x53, 1344}, {13, 0x54, 1408}, {13, 0x55, 1472}, {13, 0x5A, 1536}, {13, 0x5B, 1600}, {13, 0x64, 1664}, {13, 0x65, 1728}};
static const Run LONG[] = {{11, 0x08, 1792}, {11, 0x0C, 1856}, {11, 0x0D, 1920}, {12, 0x12, 1984}, {12, 0x13, 2048}, {12, 0x14, 2112}, {12, 0x15, 2176},
                           {12, 0x16, 2240}, {12, 0x17, 2304}, {12, 0x1C, 2368}, {12, 0x1D, 2432}, {12, 0x1E, 2496}, {12, 0x1F, 2560}};
static int16_t *table_of(const Run *runs, size_t n) {  // by 13 bits: the run, 1000 and more for the multiples of 64, 2000 for LONG; 0 also for what is no code
  int16_t *t = calloc(8192, sizeof *t);
  for (size_t pass = 0; pass < 2; pass++)
    for (size_t i = 0; i < (pass ? sizeof LONG / sizeof *LONG : n); i++) {
      Run r = pass ? LONG[i] : runs[i];
      for (int k = 0; k < 1 << (13 - r.length); k++) t[(r.code << (13 - r.length)) + k] = (int16_t)(pass ? 2000 + (int)i : r.run >= 64 ? 1000 + r.run / 64 : r.run);
    }
  return t;
}
static int length_of(const Run *runs, size_t n, int run) {
  for (size_t i = 0; i < n; i++) if (runs[i].run == run) return runs[i].length;
  return 0;
}
static int run_of(Bits *b, bool black, int16_t *const tables[2]) {
  int all = 0;
  const Run *runs = black ? BLACK : WHITE;
  size_t n = black ? sizeof BLACK / sizeof *BLACK : sizeof WHITE / sizeof *WHITE;
  for (;;) {
    uint32_t v = peek(b, 13);
    int is = tables[black][v];
    if (!is && !(black ? v >> 3 == 0x37 : v >> 5 == 0x35)) return -1;
    int run = is >= 2000 ? LONG[is - 2000].run : is >= 1000 ? (is - 1000) * 64 : is;
    b->at += (size_t)(is >= 2000 ? LONG[is - 2000].length : length_of(runs, n, run));
    all = MIN(all + run, 1 << 20);
    if (run < 64) return all;
  }
}
typedef struct { int k, columns, rows, most; bool blackIs1, aligned; } How;
static NSData *rows_of(const uint8_t *p, size_t n, How how, size_t *used);
NSData *ApxPDFFax(const uint8_t *p, size_t n, PDFDict *how, PDFDict *image) {
  int k = (int)ApxPDFNumber(ApxPDFGet(how, "K"), 0), columns = (int)ApxPDFNumber(ApxPDFGet(how, "Columns"), 1728);
  int rows = (int)MIN(MAX(ApxPDFNumber(ApxPDFGet(how, "Rows"), 0), 0), 1 << 20), most = rows ?: (int)ApxPDFNumber(ApxPDFGetEither(image, "Height", "H"), 0);
  const PDFObject *black = ApxPDFGet(how, "BlackIs1"), *align = ApxPDFGet(how, "EncodedByteAlign");
  bool blackIs1 = black->type == kCGPDFObjectTypeBoolean && black->b, aligned = align->type == kCGPDFObjectTypeBoolean && align->b;
  if (columns < 1 || columns > 65536) return nil;
  if (most <= 0 || most > 1 << 20) most = 1 << 16;
  return rows_of(p, n, (How){k, columns, rows, most, blackIs1, aligned}, NULL);
}
NSData *ApxPDFFaxRows(const uint8_t *p, size_t n, int width, int height, size_t *used) {
  return rows_of(p, n, (How){-1, width, height, height, true, false}, used);
}
static NSData *rows_of(const uint8_t *p, size_t n, How how, size_t *used) {
  int k = how.k, columns = how.columns, rows = how.rows, most = how.most;
  bool blackIs1 = how.blackIs1, aligned = how.aligned;
  size_t row = (size_t)(columns + 7) / 8;
  NSMutableData *out = [NSMutableData data];
  // Where the colour changes, in this row and the one above; the end of the row stands behind the last
  int *above = calloc((size_t)columns + 8, sizeof *above), *now = calloc((size_t)columns + 8, sizeof *now);
  int16_t *tables[2] = {table_of(WHITE, sizeof WHITE / sizeof *WHITE), table_of(BLACK, sizeof BLACK / sizeof *BLACK)};
  for (int i = 0; i < 4; i++) above[i] = columns;
  uint8_t *line = malloc(row);
  Bits b = {p, n, 0};
  for (int y = 0; y < most && b.at < n * 8 && [out length] < MOST_BYTES; y++) {
    int count = 0, a0 = -1;  // before the first dot, as the standard has it
    bool isBlack = false, flat = k == 0, bad = false;
    if (k >= 0) {
      while (b.at < n * 8 && !peek(&b, 12)) b.at++;  // what fills up before an end of line
      int ends = 0;
      while (peek(&b, 12) == 1) {
        b.at += 12;
        if (k > 0) { flat = peek(&b, 1); b.at++; }
        if (++ends == 2) break;
        while (b.at < n * 8 && !peek(&b, 12)) b.at++;
      }
      if (ends > 1) break;  // the end of the page
    } else if (peek(&b, 24) == 0x001001) {
      break;
    }
    if (aligned) b.at = (b.at + 7) & ~(size_t)7;
    int seen = 0;
    while (a0 < columns && !bad) {
      if (flat) {
        int run = run_of(&b, isBlack, tables);
        if (run < 0) { bad = true; break; }
        a0 = MIN(MAX(a0, 0) + run, columns);
        now[count++] = a0;
        isBlack = !isBlack;
        if (count > columns) break;  // runs of no dots
        continue;
      }
      // b1: the first change above, beyond a0, to the colour other than ours
      if (seen) seen--;
      if ((seen & 1) != isBlack) seen++;
      while (above[seen] <= a0 && above[seen] < columns) seen += 2;
      int b1 = MIN(above[seen], columns), b2 = b1 >= columns ? columns : MIN(above[seen + 1], columns);
      uint32_t v = peek(&b, 7);
      int to = -1;
      if (v >> 6) to = b1, b.at += 1;
      else if (v >> 4 == 3) to = b1 + 1, b.at += 3;
      else if (v >> 4 == 2) to = b1 - 1, b.at += 3;
      else if (v >> 4 == 1) {
        b.at += 3;
        int first = run_of(&b, isBlack, tables), second = first < 0 ? -1 : run_of(&b, !isBlack, tables);
        if (second < 0) { bad = true; break; }
        a0 = MAX(a0, 0);
        now[count++] = MIN(a0 + first, columns);
        a0 = now[count++] = MIN(a0 + first + second, columns);
        if (count > columns) break;
        continue;
      } else if (v >> 3 == 1) { b.at += 4; a0 = b2; continue; }
      else if (v >> 1 == 3) to = b1 + 2, b.at += 6;
      else if (v >> 1 == 2) to = b1 - 2, b.at += 6;
      else if (v == 3) to = b1 + 3, b.at += 7;
      else if (v == 2) to = b1 - 3, b.at += 7;
      else { bad = true; break; }
      a0 = MAX(MAX(a0, 0), MIN(to, columns));
      now[count++] = a0;
      isBlack = !isBlack;
      if (count > columns) break;
    }
    if (bad && (k < 0 || !count)) break;
    for (int i = 0; i < 4; i++) now[count + i] = columns;
    memset(line, blackIs1 ? 0 : 255, row);
    for (int i = 0; i < count; i += 2)
      for (int x = now[i]; x < now[i + 1] && x < columns; x++) line[x / 8] ^= (uint8_t)(128 >> x % 8);
    [out appendBytes:line length:row];
    int *t = above;
    above = now;
    now = t;
  }
  if (used) *used = MIN((b.at + (peek(&b, 24) == 0x001001 ? 24 : 0) + 7) / 8, n);  // with the mark of the end, if there is one
  if (rows) while ([out length] < MIN((size_t)rows * row, MOST_BYTES)) { memset(line, blackIs1 ? 0 : 255, row); [out appendBytes:line length:row]; }
  free(line);
  free(above);
  free(now);
  free(tables[0]);
  free(tables[1]);
  return out;
}

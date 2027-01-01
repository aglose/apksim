// Finds barcodes in a picture. Plain C, so that tests/native/barcodes.sh runs it on Linux itself; CIDetector and Vision are in front of it.
#ifndef APX_SCAN_H
#define APX_SCAN_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum {  // kinds of codes
  APX_CODE_QR = 1 << 0,
  APX_CODE_AZTEC = 1 << 1,
  APX_CODE_128 = 1 << 2,
  APX_CODE_39 = 1 << 3,
  APX_CODE_93 = 1 << 4,
  APX_CODE_EAN13 = 1 << 5,  // UPC-A too, which is one that begins with 0
  APX_CODE_EAN8 = 1 << 6,
  APX_CODE_UPCE = 1 << 7,
  APX_CODE_ITF = 1 << 8,  // interleaved 2 of 5
  APX_CODE_CODABAR = 1 << 9,
  APX_CODE_MATRIX = 1 << 10,  // Data Matrix
  APX_CODE_PDF417 = 1 << 11,
  APX_CODE_ALL = (1 << 12) - 1,
};
typedef struct { double x, y; } ApxDot;  // pixels, from the upper left corner

// A message is in pieces, each with the number that ECI (AIM ITS/04-023) gives its characters: 0 for bytes about which nothing is said.
typedef struct { int charset; size_t from, count; } ApxPiece;
typedef struct ApxCode {
  int kind;
  ApxDot corner[4];  // upper left, upper right, lower right, lower left of the code as it is read
  uint8_t *message;  // `length` bytes, in `count` pieces
  size_t length;
  ApxPiece *piece;
  int count;
  uint8_t *words;  // the codewords of the data, after correction; those of Aztec codes have 6 to 12 bits, one after the other
  size_t word_count;
  int version, level, mask;   // QR; level 0 to 3 for L, M, Q and H
  int layers, data_words;     // Aztec
  int rows, columns;          // Data Matrix; PDF417, whose codewords have two bytes each
  bool compact, gs1, inverted;
  int sequence, total, parity;  // of a message in several QR codes; total 0: it is one alone
  int hits;                     // how many lines through it agree (codes of bars)
  struct ApxCode *next;
} ApxCode;

// `gray` has w * h bytes, row by row from the top. What is found, the upper ones first; to be freed with apx_codes_free. NULL: nothing.
ApxCode *apx_codes_find(const uint8_t *gray, int w, int h, unsigned kinds);
void apx_codes_free(ApxCode *codes);

// Four-sided shapes that stand out from what is around them.
typedef struct {
  double least_ratio, most_ratio;  // of the short side to the long one
  double least_size;               // of the short side, as a part of the picture's smaller dimension
  double tolerance;                // degrees that a corner may differ from 90
  double confidence;               // 0 to 1
} ApxQuadRules;
typedef struct {
  ApxDot corner[4];  // upper left, upper right, lower right, lower left
  double confidence, area;
} ApxQuad;
int apx_quads_find(const uint8_t *gray, int w, int h, const ApxQuadRules *rules, ApxQuad *out, int most);  // the largest first

// ---- Between the files that read codes ----
void apx_code_put(ApxCode *c, int charset, const void *bytes, size_t count);  // appends to the message

typedef struct {
  int w, h;
  float *dark;  // how far below the threshold a pixel is; above 0 it is dark
  ApxCode *found;
  unsigned kinds;
} ApxScan;
// Between the pixels; outside the picture everything is light.
float apx_scan_at(const ApxScan *s, double x, double y);
void apx_scan_add(ApxScan *s, ApxCode *c);  // takes it over; one that is there already is dropped
bool apx_scan_covered(const ApxScan *s, int kinds, double x, double y);  // by a code that was found

// From places in a code (modules) to places in the picture.
typedef struct { double m[9]; } ApxMap;
bool apx_map_fit(const ApxDot *from, const ApxDot *to, int count, ApxMap *map);
ApxDot apx_map(const ApxMap *map, double x, double y);
// The corners of a ring of one colour around (x, y), the first `skip` changes of colour away from there: its outer edge, going round.
bool apx_ring_corners(const ApxScan *s, double x, double y, int skip, double size, ApxDot corner[4]);

void apx_scan_qr(ApxScan *s);
void apx_scan_aztec(ApxScan *s);
void apx_scan_shapes(ApxScan *s);  // the kinds that begin with a shape of their own: Data Matrix, PDF417
typedef struct { ApxDot high, low, right, high2, low2; bool last; } ApxBar;  // the left side of a bar, one module to its right, and two places on the right side of the pattern
typedef struct { ApxBar *bar; int count, room; } ApxStacked;
void apx_stacked_bar(ApxStacked *k, const ApxScan *s, const ApxDot *hull, int m);
void apx_stacked_read(ApxStacked *k, ApxScan *s);
bool apx_stacked_message(ApxCode *c, const int *words, int count);  // of a PDF417 code
bool apx_matrix_message(ApxCode *c, const uint8_t *words, int count);  // what the words of a Data Matrix code say; false: they are none
void apx_scan_bars(ApxScan *s);

// Codes after Reed and Solomon over a field of 2^bits elements modulo `poly`. words: the message first, then `checks` of them, whose
// polynomial is 0 at the powers of 2 from `first` on. Corrects it in place; -1 when there are too many errors, or how many there were.
int apx_rs_correct(uint16_t *words, int count, int checks, int bits, int poly, int first);
// The other way: puts the last `checks` of the `count` words behind the message, for a `first` of 1.
void apx_rs_append(uint16_t *words, int count, int checks, int bits, int poly);

extern const char *const apx_code128_widths[107];  // bars and gaps by turns, in modules; the last one, the end, has another bar of 2
int apx_stacked_bars(int row, int word);           // the 15 modules between the first and the last one of a codeword, the left one is the highest bit
#endif

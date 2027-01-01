// Draws barcodes that are not QR codes (QRCode.h). Plain C. Modules are bytes, 1 for a dark one, row by row from the top; what is made is free()d by the
// caller. NULL: there is no such code for the message.
#ifndef APX_BARCODES_H
#define APX_BARCODES_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

uint8_t *apx_code128_make(const uint8_t *data, size_t length, int *width);  // one row, for bytes below 128
// layers: 0, or how many; compact: 1, 0, or -1 for the smaller one that fits. percent: of the code, for its correction.
uint8_t *apx_aztec_make(const uint8_t *data, size_t length, int percent, int layers, int compact, int *side);
// From the codewords of the message, of 6 to 12 bits one after the other as an Aztec code of so many layers has them.
uint8_t *apx_aztec_words(const uint8_t *packed, size_t bytes, int count, int layers, bool compact, int *side);
typedef struct {
  int level;           // of the correction, 0 to 8; -1: as the standard advises for the length
  int rows, columns;   // 0: what comes closest to `ratio`
  double ratio;        // of the width to the height
  int least_width, most_width, least_height, most_height;  // of the words of the message, in modules; 0: any. Without a code for them they do not count
  int tall;            // modules that a row is high
  int mode;            // 0: what is shortest, or the only one: 1 digits, 2 text, 3 bytes
  bool compact, tell;  // without the right side; with a word that names the mode of text, which is the usual one
} ApxStackedRules;
uint8_t *apx_stacked_make(const uint8_t *data, size_t length, const ApxStackedRules *rules, int *width, int *rows);  // one row of modules for each row
uint8_t *apx_stacked_words(const int *words, int count, int rows, int columns, bool compact, int *width);
#endif

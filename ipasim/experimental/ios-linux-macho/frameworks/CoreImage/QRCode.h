#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#define APX_QR_MOST 177  // modules along a side of the largest
// Puts the modules, 1 for a dark one, row by row from the top into dark, which has room for the largest. level: 0 to 3
// for L, M, Q and H; mask: 0 to 7, or -1 for the one that is best to read. The side, 0 when the message is too long.
int apx_qr_code(const uint8_t *data, size_t length, int level, int mask, uint8_t *dark);
// The same from the codewords of the data: `count` must be what a code of this version and level has. 0 when it is not.
int apx_qr_words(const uint8_t *words, size_t count, int version, int level, int mask, uint8_t *dark);

// The way back: the message in the modules of a code whose side is known. False when it is none, or damaged beyond repair.
struct ApxCode;
bool apx_qr_read(const uint8_t *dark, int side, struct ApxCode *code);
// Modules that every code of this size has alike: how many of them there are, and how many of `dark` are as they should be.
int apx_qr_fixed(const uint8_t *dark, int side, int *alike);
// Where the small squares are that help with the alignment: columns and rows of their middles. How many (0 to 7).
int apx_qr_marks(int side, int at[7]);

// The order of text that is read from right to left (the Unicode bidirectional algorithm, UAX #9) and the shapes that
// Arabic letters take beside each other. Plain C over UTF-16, one paragraph at a time.
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

// Whether a text may need any of this: it has right-to-left letters or characters that set a direction.
bool apx_bidi_needed(const uint16_t *text, size_t n);
// The level of every unit of a paragraph (without its newline): even reads left to right, odd right to left. base 0 or
// 1 is the paragraph's own level, -1 takes it from the first letter. Returns the paragraph's level.
int apx_bidi_levels(const uint16_t *text, size_t n, int base, uint8_t *levels);
// The bracket or sign that is drawn for c in right-to-left text.
uint16_t apx_bidi_mirror(uint16_t c);
// Writes the text with every Arabic letter as the character of its joined shape. An alef that has melted into the lam
// before it becomes U+200B.
void apx_arabic_shapes(const uint16_t *text, size_t n, uint16_t *out);
// Whether a character stands in a column, or lies on its side.
bool apx_upright(uint32_t c);

// LLVM's stream of bits, for tests: read into a tree of blocks and records, and written again without abbreviations. And the file round it.
#ifndef BITS_H
#define BITS_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
typedef struct Item { bool block; uint32_t code; uint64_t *v; int n; uint8_t *blob; uint32_t blob_bytes; struct Item *items; int nitems; } Item;  // code: of a record, or the id of a block
Item *bits_read(const uint8_t *bytes, size_t n);     // the blocks of a module that is right; NULL when it is not
void bits_free(Item *top);
uint8_t *bits_write(const Item *top, size_t *n);
Item *bits_add(Item *in, bool block, uint32_t code, const uint64_t *v, int n);  // at the end of a block; good until the next one is added
#define REC(in, code, ...) bits_add(in, false, code, (uint64_t[]){__VA_ARGS__}, (int)(sizeof((uint64_t[]){__VA_ARGS__}) / 8))
uint8_t *metallib(const void *module, size_t bytes, const char *const *names, int n, size_t *size);  // functions that all have this module
#endif

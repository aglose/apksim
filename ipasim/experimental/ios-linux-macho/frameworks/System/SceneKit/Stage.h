// Layers of OpenUSD (.usda, .usdc, and the packages .usdz) as the public core specification 1.1 of the Alliance for OpenUSD describes them: what one file says, without
// what it refers to (that is SCNStage.m's part). Nothing here trusts the file: sizes, indexes and depths are checked, and what it may take of the memory has an end.
#ifndef APX_STAGE_H
#define APX_STAGE_H
#include <stddef.h>
#include <stdint.h>
typedef struct { const char *file, *path; double offset, scale; } ApxArc;  // to a prim of another layer, or of this one if file is ""; path "": its default prim
enum { APX_NOTHING, APX_BLOCK, APX_NUMBERS, APX_WORDS, APX_ARCS, APX_SAMPLES, APX_FIELDS };
typedef struct ApxDatum {
  uint8_t kind, sides, list;  // sides: how many numbers each has, at least 1 if there are any, a matrix4d 16; quaternions are i, j, k, w. list: several may be meant
  uint32_t count;
  union {
    const double *numbers;
    const char *const *words;  // strings, tokens, files and paths
    const ApxArc *arcs;
    struct { const double *times; struct ApxDatum *at; } samples;  // read each with apx_sample
    struct ApxField *fields;                                        // of a dictionary
  };
  uint64_t where;  // in a binary file, until it is read
} ApxDatum;
typedef struct ApxField { const char *name; ApxDatum *datum; struct ApxField *next; } ApxField;
enum { APX_OTHER, APX_PRIM, APX_PROPERTY, APX_CHOICES, APX_CHOICE, APX_ROOT };
typedef struct ApxSpec {
  const char *name;  // of a set of variants or of one of them, without the brackets
  int kind, depth;
  struct ApxSpec *parent, *first, *last, *next;
  ApxField *fields;
} ApxSpec;
typedef struct ApxLayer ApxLayer;
ApxLayer *apx_layer_new(const uint8_t *data, size_t size, char why[160]);  // the data must stay; NULL, and why, if it cannot be read
void apx_layer_free(ApxLayer *layer);
const ApxSpec *apx_layer_root(const ApxLayer *layer);
const ApxSpec *apx_child(const ApxLayer *layer, const ApxSpec *of, int kind, const char *name);
const ApxDatum *apx_field(ApxLayer *layer, const ApxSpec *of, const char *name);  // NULL if it says nothing about it
const ApxDatum *apx_entry(ApxLayer *layer, const ApxDatum *dictionary, const char *key);
const ApxDatum *apx_said(ApxLayer *layer, const ApxField *field);  // while going through a dictionary
const ApxDatum *apx_sample(ApxLayer *layer, const ApxDatum *samples, uint32_t i);
// The files of a package one after another: *at starts at 0. 0: no more, or it is damaged.
int apx_package_next(const uint8_t *data, size_t size, size_t *at, const char **name, size_t *length, const uint8_t **bytes, size_t *count);
#endif

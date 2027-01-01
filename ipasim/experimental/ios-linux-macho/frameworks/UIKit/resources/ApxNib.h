// Reader of compiled nibs (NIBArchive). Plain C without UIKit, like ApxCar.h: the bytes are not trusted.
// A nib is a table of objects; each is a class name and a run of values, and each value has a key and a type.
#ifndef APX_NIB_H
#define APX_NIB_H
#include <stddef.h>
#include <stdint.h>

typedef struct ApxNib ApxNib;

typedef enum {
  APX_NIB_INT8, APX_NIB_INT16, APX_NIB_INT32, APX_NIB_INT64, APX_NIB_FALSE, APX_NIB_TRUE, APX_NIB_FLOAT, APX_NIB_DOUBLE,
  APX_NIB_DATA, APX_NIB_NIL, APX_NIB_OBJECT,
} ApxNibType;

typedef struct {
  uint32_t key;
  ApxNibType type;
  int64_t integer;  // also 0 and 1 for the booleans
  double real;      // every number
  const uint8_t *data;
  size_t size;
  uint32_t object;
} ApxNibValue;

// Copies what it needs except data values: the bytes must outlive it. NULL when they are not a nib.
ApxNib *apx_nib_open(const uint8_t *bytes, size_t size);
void apx_nib_close(ApxNib *nib);

uint32_t apx_nib_object_count(const ApxNib *nib);
// The class name, and the object's values: [*first, *first + *count).
const char *apx_nib_object(const ApxNib *nib, uint32_t object, uint32_t *first, uint32_t *count);
// The class's names to try in turn when the first is unknown. NULL after the last.
const char *apx_nib_fallback(const ApxNib *nib, uint32_t object, uint32_t index);
int apx_nib_value(const ApxNib *nib, uint32_t value, ApxNibValue *out);
const char *apx_nib_key(const ApxNib *nib, uint32_t key);
uint32_t apx_nib_key_count(const ApxNib *nib);
#endif

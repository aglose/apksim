// The hash table of dictionaries and sets: entries in insertion order, found through an index of 32-bit slots. Small
// tables have no index and are searched. Keys and values are not retained here: the owner does.
#ifndef APX_TABLE_H
#define APX_TABLE_H
#import "Foundation_Private.h"
typedef struct { NSUInteger hash; id __unsafe_unretained key, value; } APXEntry;  // key nil: removed
typedef struct {
  APXEntry *e;
  uint32_t *index;           // entry number + 1; 0 empty. Linear probing, `mask` + 1 slots
  uint32_t used, live, cap, mask;
  unsigned long mutations;
} APXTable;
extern APXEntry *APXTableFind(const APXTable *t, id key, NSUInteger hash);
extern APXEntry *APXTableAdd(APXTable *t, id key, NSUInteger hash, id value);  // the key must not be there
extern void APXTableRemove(APXTable *t, APXEntry *entry);
extern void APXTableFree(APXTable *t);
extern void APXTableReserve(APXTable *t, NSUInteger count);
extern NSUInteger APXTableEnumerate(APXTable *t, NSFastEnumerationState *state, id __unsafe_unretained *buf,
                                    NSUInteger n);
#define APX_EACH(t, entry) \
  for (APXEntry *entry = (t)->e, *entry##_end = (t)->e + (t)->used; entry < entry##_end; entry++) if (entry->key)
#endif

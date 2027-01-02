// APX_NO_ARC
#import "APXTable.h"

enum { SMALL = 8 };
static NSUInteger spread(NSUInteger h) { h *= 0x9E3779B97F4A7C15ull; return h ^ h >> 32; }
static void put(APXTable *t, uint32_t entry) {
  uint32_t i = (uint32_t)spread(t->e[entry].hash) & t->mask;
  while (t->index[i]) i = (i + 1) & t->mask;
  t->index[i] = entry + 1;
}
static void rebuild(APXTable *t, NSUInteger want) {
  uint32_t n = 0;
  for (uint32_t i = 0; i < t->used; i++) if (t->e[i].key) t->e[n++] = t->e[i];
  t->used = n;
  if (want > 0x7FFFFFFF) APXRaise(NSMallocException, @"*** a collection of %lu objects", (unsigned long)want);
  if (want > t->cap) {
    uint32_t cap = t->cap ? t->cap * 2 : 4;
    while (cap < want) cap *= 2;
    t->e = realloc(t->e, cap * sizeof *t->e);
    if (!t->e) APXRaise(NSMallocException, @"*** out of memory for a collection of %lu objects", (unsigned long)want);
    t->cap = cap;
  }
  free(t->index);
  t->index = NULL;
  if (t->cap > SMALL) {
    t->mask = t->cap * 2 - 1;
    t->index = calloc(t->mask + 1u, sizeof *t->index);
    for (uint32_t i = 0; i < n; i++) put(t, i);
  }
}
APXEntry *APXTableFind(const APXTable *t, id key, NSUInteger hash) {
  if (!t->index) {
    APX_EACH(t, e) if (e->hash == hash && (e->key == key || [e->key isEqual:key])) return e;
    return NULL;
  }
  for (uint32_t i = (uint32_t)spread(hash) & t->mask; t->index[i]; i = (i + 1) & t->mask) {
    APXEntry *e = t->e + t->index[i] - 1;
    if (e->hash == hash && e->key && (e->key == key || [e->key isEqual:key])) return e;
  }
  return NULL;
}
APXEntry *APXTableAdd(APXTable *t, id key, NSUInteger hash, id value) {
  // Removed entries keep their slot until there are as many of them as live ones.
  if (t->used == t->cap) rebuild(t, t->live > t->cap / 2 ? (NSUInteger)t->cap + 1 : MAX(t->cap, 4));
  APXEntry *e = t->e + t->used++;
  *e = (APXEntry){hash, key, value};
  t->live++;
  t->mutations++;
  if (t->index) put(t, t->used - 1);
  return e;
}
void APXTableRemove(APXTable *t, APXEntry *entry) {
  entry->key = entry->value = nil;  // its index slot stays, so that probing goes on past it
  t->mutations++;
  if (!--t->live) {
    t->used = 0;
    if (t->index) memset(t->index, 0, (t->mask + 1u) * sizeof *t->index);
  }
}
void APXTableReserve(APXTable *t, NSUInteger count) { if (count > t->cap) rebuild(t, count); }
void APXTableFree(APXTable *t) {
  free(t->e);
  free(t->index);
  unsigned long m = t->mutations + 1;
  *t = (APXTable){.mutations = m};
}
NSUInteger APXTableEnumerate(APXTable *t, NSFastEnumerationState *state, id __unsafe_unretained *buf, NSUInteger n) {
  uint32_t i = (uint32_t)state->state;
  NSUInteger got = 0;
  state->mutationsPtr = &t->mutations;
  state->itemsPtr = buf;
  for (; i < t->used && got < n; i++) if (t->e[i].key) buf[got++] = t->e[i].key;
  state->state = i;
  return got;
}

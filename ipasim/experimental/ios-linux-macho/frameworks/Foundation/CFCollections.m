// CFArray, CFDictionary and CFSet. With the callbacks for CF types they are the ordinary Foundation collections. With
// other callbacks, or none, they hold bare pointers: classes of their own, which work as Foundation collections too.
// APX_NO_ARC
#import "Foundation_Private.h"

static const void *keep(CFAllocatorRef a, const void *v) { return CFRetain(v); }
static const void *keep_copy(CFAllocatorRef a, const void *v) { return [(id)v copyWithZone:nil]; }
static void drop(CFAllocatorRef a, const void *v) { CFRelease(v); }
const CFArrayCallBacks kCFTypeArrayCallBacks = {0, keep, drop, CFCopyDescription, CFEqual};
const CFDictionaryKeyCallBacks kCFTypeDictionaryKeyCallBacks = {0, keep, drop, CFCopyDescription, CFEqual, CFHash};
const CFDictionaryKeyCallBacks kCFCopyStringDictionaryKeyCallBacks = {0,       keep_copy, drop, CFCopyDescription,
                                                                      CFEqual, CFHash};
const CFDictionaryValueCallBacks kCFTypeDictionaryValueCallBacks = {0, keep, drop, CFCopyDescription, CFEqual};
const CFSetCallBacks kCFTypeSetCallBacks = {0, keep, drop, CFCopyDescription, CFEqual, CFHash};
const CFSetCallBacks kCFCopyStringSetCallBacks = {0, keep_copy, drop, CFCopyDescription, CFEqual, CFHash};

#define KEEP(cb, v) ((cb).retain ? (cb).retain(NULL, (v)) : (v))
#define DROP(cb, v) do { if ((cb).release) (cb).release(NULL, (v)); } while (0)
#define SAME(cb, a, b) ((a) == (b) || ((cb).equal && (cb).equal((a), (b))))
static NSString *text_of(CFStringRef (*describe)(const void *), const void *v) {
  return describe ? [(NSString *)describe(v) autorelease] : [NSString stringWithFormat:@"<%p>", v];
}

// ---- Arrays of pointers ----
@interface __NSCFArray : NSMutableArray {
  @package
  const void **_v;
  NSUInteger _n, _cap;
  unsigned long _changes;
  CFArrayCallBacks _cb;
}
@end
@implementation __NSCFArray
- (id)init { return self; }
- (void)dealloc {
  for (NSUInteger i = 0; i < _n; i++) DROP(_cb, _v[i]);
  free(_v);
  [super dealloc];
}
- (NSUInteger)count { return _n; }
static void check(__NSCFArray *a, SEL cmd, NSUInteger i, NSUInteger n) {
  if (i >= n)
    APXRaise(NSRangeException, @"*** %@: index (%lu) beyond bounds (%lu)", APXMethodName(a, cmd), (unsigned long)i,
             (unsigned long)n);
}
- (id)objectAtIndex:(NSUInteger)i { check(self, _cmd, i, _n); return (id)_v[i]; }
- (id)objectAtIndexedSubscript:(NSUInteger)i { check(self, _cmd, i, _n); return (id)_v[i]; }
- (void)insertObject:(id)o atIndex:(NSUInteger)i {
  check(self, _cmd, i, _n + 1);
  if (_n == _cap) _v = realloc(_v, (_cap = MAX(_cap * 2, 8)) * sizeof *_v);
  memmove(_v + i + 1, _v + i, (_n - i) * sizeof *_v);
  _v[i] = KEEP(_cb, (const void *)o);
  _n++;
  _changes++;
}
- (void)addObject:(id)o { [self insertObject:o atIndex:_n]; }
- (void)removeObjectAtIndex:(NSUInteger)i {
  check(self, _cmd, i, _n);
  const void *old = _v[i];
  memmove(_v + i, _v + i + 1, (--_n - i) * sizeof *_v);
  _changes++;
  DROP(_cb, old);
}
- (void)removeLastObject { if (_n) [self removeObjectAtIndex:_n - 1]; }
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)o {
  check(self, _cmd, i, _n);
  const void *old = _v[i];
  _v[i] = KEEP(_cb, (const void *)o);
  DROP(_cb, old);
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  if (s->state) return 0;
  s->state = 1;
  s->itemsPtr = (id __unsafe_unretained *)(void *)_v;
  s->mutationsPtr = &_changes;
  return _n;
}
- (id)copyWithZone:(NSZone *)zone {
  __NSCFArray *a = [[__NSCFArray alloc] init];
  a->_cb = _cb;
  a->_v = malloc(MAX(_n, 1) * sizeof *_v);
  a->_n = a->_cap = _n;
  for (NSUInteger i = 0; i < _n; i++) a->_v[i] = KEEP(_cb, _v[i]);
  return a;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [self copyWithZone:zone]; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithString:@"(\n"];
  for (NSUInteger i = 0; i < _n; i++)
    [s appendFormat:@"    %@%s\n", text_of(_cb.copyDescription, _v[i]), i + 1 < _n ? "," : ""];
  [s appendString:@")"];
  return s;
}
@end
static __NSCFArray *raw_array(const void *a) {
  static Class c;
  if (!c) c = [__NSCFArray class];
  return *(void **)a == c ? (__NSCFArray *)a : nil;
}

CFMutableArrayRef CFArrayCreateMutable(CFAllocatorRef al, CFIndex capacity, const CFArrayCallBacks *cb) {
  if (cb && cb->retain == keep) return (CFMutableArrayRef)[[NSMutableArray alloc] init];
  __NSCFArray *a = [[__NSCFArray alloc] init];
  if (cb) a->_cb = *cb;
  return (CFMutableArrayRef)a;
}
CFArrayRef CFArrayCreate(CFAllocatorRef al, const void **v, CFIndex n, const CFArrayCallBacks *cb) {
  if (cb && cb->retain == keep)
    return (CFArrayRef)[[NSArray alloc] initWithObjects:(const id *)(void *)v count:(NSUInteger)n];
  CFMutableArrayRef a = CFArrayCreateMutable(al, n, cb);
  for (CFIndex i = 0; i < n; i++) CFArrayAppendValue(a, v[i]);
  return a;
}
CFArrayRef CFArrayCreateCopy(CFAllocatorRef al, CFArrayRef a) { return (CFArrayRef)[(NSArray *)a copy]; }
CFMutableArrayRef CFArrayCreateMutableCopy(CFAllocatorRef al, CFIndex capacity, CFArrayRef a) {
  return (CFMutableArrayRef)[(NSArray *)a mutableCopy];
}
CFIndex CFArrayGetCount(CFArrayRef a) { return (CFIndex)[(NSArray *)a count]; }
const void *CFArrayGetValueAtIndex(CFArrayRef a, CFIndex i) {
  return (const void *)[(NSArray *)a objectAtIndex:(NSUInteger)i];
}
void CFArrayGetValues(CFArrayRef a, CFRange r, const void **out) {
  for (CFIndex i = 0; i < r.length; i++) out[i] = CFArrayGetValueAtIndex(a, r.location + i);
}
void CFArrayApplyFunction(CFArrayRef a, CFRange r, CFArrayApplierFunction f, void *context) {
  for (CFIndex i = 0; i < r.length; i++) f(CFArrayGetValueAtIndex(a, r.location + i), context);
}
static BOOL same_at(CFArrayRef a, CFIndex i, const void *v) {
  __NSCFArray *raw = raw_array(a);
  const void *x = raw ? raw->_v[i] : CFArrayGetValueAtIndex(a, i);
  return raw ? SAME(raw->_cb, x, v) : x == v || (v && [(id)x isEqual:(id)v]);
}
CFIndex CFArrayGetFirstIndexOfValue(CFArrayRef a, CFRange r, const void *v) {
  for (CFIndex i = r.location; i < r.location + r.length; i++) if (same_at(a, i, v)) return i;
  return kCFNotFound;
}
CFIndex CFArrayGetLastIndexOfValue(CFArrayRef a, CFRange r, const void *v) {
  for (CFIndex i = r.location + r.length; i-- > r.location;) if (same_at(a, i, v)) return i;
  return kCFNotFound;
}
CFIndex CFArrayGetCountOfValue(CFArrayRef a, CFRange r, const void *v) {
  CFIndex n = 0;
  for (CFIndex i = r.location; i < r.location + r.length; i++) n += same_at(a, i, v);
  return n;
}
Boolean CFArrayContainsValue(CFArrayRef a, CFRange r, const void *v) {
  return CFArrayGetFirstIndexOfValue(a, r, v) != kCFNotFound;
}
void CFArrayAppendValue(CFMutableArrayRef a, const void *v) { [(NSMutableArray *)a addObject:(id)v]; }
void CFArrayInsertValueAtIndex(CFMutableArrayRef a, CFIndex i, const void *v) {
  [(NSMutableArray *)a insertObject:(id)v atIndex:(NSUInteger)i];
}
void CFArraySetValueAtIndex(CFMutableArrayRef a, CFIndex i, const void *v) {
  if (i == CFArrayGetCount(a)) CFArrayAppendValue(a, v);
  else [(NSMutableArray *)a replaceObjectAtIndex:(NSUInteger)i withObject:(id)v];
}
void CFArrayRemoveValueAtIndex(CFMutableArrayRef a, CFIndex i) {
  [(NSMutableArray *)a removeObjectAtIndex:(NSUInteger)i];
}
void CFArrayRemoveAllValues(CFMutableArrayRef a) { [(NSMutableArray *)a removeAllObjects]; }
void CFArrayAppendArray(CFMutableArrayRef a, CFArrayRef other, CFRange r) {
  for (CFIndex i = 0; i < r.length; i++) CFArrayAppendValue(a, CFArrayGetValueAtIndex(other, r.location + i));
}
void CFArrayExchangeValuesAtIndices(CFMutableArrayRef a, CFIndex i, CFIndex j) {
  [(NSMutableArray *)a exchangeObjectAtIndex:(NSUInteger)i withObjectAtIndex:(NSUInteger)j];
}
void CFArrayReplaceValues(CFMutableArrayRef a, CFRange r, const void **v, CFIndex n) {
  for (CFIndex i = 0; i < n; i++) CFArrayInsertValueAtIndex(a, r.location + r.length + i, v[i]);
  for (CFIndex i = 0; i < r.length; i++) CFArrayRemoveValueAtIndex(a, r.location);
}
static void merge_sort(const void **v, const void **tmp, NSUInteger n, CFComparatorFunction compare, void *context) {
  if (n < 2) return;
  NSUInteger half = n / 2, i = 0, j = half, k = 0;
  merge_sort(v, tmp, half, compare, context);
  merge_sort(v + half, tmp, n - half, compare, context);
  while (i < half && j < n) tmp[k++] = compare(v[i], v[j], context) <= 0 ? v[i++] : v[j++];
  while (i < half) tmp[k++] = v[i++];
  memcpy(v, tmp, k * sizeof *v);
}
void CFArraySortValues(CFMutableArrayRef a, CFRange r, CFComparatorFunction compare, void *context) {
  if (r.length < 2) return;
  const void **v = malloc((size_t)r.length * 2 * sizeof *v);
  CFArrayGetValues(a, r, v);
  __NSCFArray *raw = raw_array(a);
  if (!raw) for (CFIndex i = 0; i < r.length; i++) CFRetain(v[i]);  // while they change places
  merge_sort(v, v + r.length, (NSUInteger)r.length, compare, context);
  if (raw) memcpy(raw->_v + r.location, v, (size_t)r.length * sizeof *v);
  else for (CFIndex i = 0; i < r.length; i++) CFArraySetValueAtIndex(a, r.location + i, v[i]);
  if (!raw) for (CFIndex i = 0; i < r.length; i++) CFRelease(v[i]);
  free(v);
}

// ---- A chained hash table of pointers, for dictionaries and sets ----
typedef struct Cell { struct Cell *next; CFHashCode hash; const void *key, *value; } Cell;
typedef struct {
  Cell **bucket;
  NSUInteger buckets, n;
  unsigned long changes;
  CFDictionaryKeyCallBacks key;
  CFDictionaryValueCallBacks value;
} Cells;
static CFHashCode hash_of(const Cells *t, const void *k) { return t->key.hash ? t->key.hash(k) : (CFHashCode)k >> 3; }
static Cell **find(const Cells *t, const void *k) {  // where its link is; NULL in there when it is missing
  static Cell *nothing;
  if (!t->buckets) return &nothing;
  CFHashCode h = hash_of(t, k);
  Cell **c = &t->bucket[h % t->buckets];
  while (*c && !((*c)->hash == h && SAME(t->key, (*c)->key, k))) c = &(*c)->next;
  return c;
}
#define EACH_CELL(t, c) for (NSUInteger b_ = 0; b_ < (t)->buckets; b_++) for (Cell *c = (t)->bucket[b_]; c; c = c->next)
static void put(Cells *t, const void *k, const void *v) {
  if (t->n >= t->buckets) {
    Cells old = *t;
    t->buckets = MAX(old.buckets * 2, 8);
    t->bucket = calloc(t->buckets, sizeof *t->bucket);
    for (NSUInteger b = 0; b < old.buckets; b++) for (Cell *c = old.bucket[b], *next; c; c = next) {
      next = c->next;
      Cell **to = &t->bucket[c->hash % t->buckets];
      c->next = *to;
      *to = c;
    }
    free(old.bucket);
  }
  Cell *c = malloc(sizeof *c);
  c->hash = hash_of(t, k);
  c->key = KEEP(t->key, k);
  c->value = KEEP(t->value, v);
  Cell **to = &t->bucket[c->hash % t->buckets];
  c->next = *to;
  *to = c;
  t->n++;
  t->changes++;
}
static void assign(Cells *t, Cell *c, const void *v) {
  const void *old = c->value;
  c->value = KEEP(t->value, v);
  DROP(t->value, old);
}
static void unlink_cell(Cells *t, Cell **link) {
  Cell *c = *link;
  if (!c) return;
  *link = c->next;
  t->n--;
  t->changes++;
  DROP(t->key, c->key);
  DROP(t->value, c->value);
  free(c);
}
static void empty(Cells *t) {
  Cells old = *t;
  t->bucket = NULL;
  t->buckets = t->n = 0;
  t->changes++;
  for (NSUInteger b = 0; b < old.buckets; b++) while (old.bucket[b]) unlink_cell(&old, &old.bucket[b]);
  free(old.bucket);
}
static void copy_cells(Cells *to, const Cells *from) {
  to->key = from->key;
  to->value = from->value;
  EACH_CELL(from, c) put(to, c->key, c->value);
}
static NSUInteger enumerate(Cells *t, NSFastEnumerationState *s, id __unsafe_unretained *out, NSUInteger n) {
  // state: bucket + 1, extra[0]: the cell to go on from
  if (!s->state) { s->state = 1; s->extra[0] = t->buckets ? (unsigned long)t->bucket[0] : 0; }
  s->mutationsPtr = &t->changes;
  s->itemsPtr = out;
  NSUInteger k = 0;
  Cell *c = (Cell *)s->extra[0];
  while (k < n && s->state <= t->buckets) {
    if (c) { out[k++] = (id)c->key; c = c->next; }
    else if (s->state < t->buckets) c = t->bucket[s->state++];
    else break;
  }
  s->extra[0] = (unsigned long)c;
  return k;
}
@interface __NSCFCellEnumerator : NSEnumerator {
  @package
  id _owner;
  Cells *_t;
  NSFastEnumerationState _s;
}
@end
@implementation __NSCFCellEnumerator
- (void)dealloc { [_owner release]; [super dealloc]; }
- (id)nextObject { id __unsafe_unretained o; return enumerate(_t, &_s, &o, 1) ? o : nil; }
@end
static NSEnumerator *enumerator(id owner, Cells *t) {
  __NSCFCellEnumerator *e = [[[__NSCFCellEnumerator alloc] init] autorelease];
  e->_owner = [owner retain];
  e->_t = t;
  return e;
}

@interface __NSCFDictionary : NSMutableDictionary {
  @package
  Cells _t;
}
@end
@implementation __NSCFDictionary
- (id)init { return self; }
- (void)dealloc { empty(&_t); [super dealloc]; }
- (NSUInteger)count { return _t.n; }
- (id)objectForKey:(id)k { Cell *c = *find(&_t, k); return c ? (id)c->value : nil; }
- (NSEnumerator *)keyEnumerator { return enumerator(self, &_t); }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return enumerate(&_t, s, b, n);
}
- (void)setObject:(id)o forKey:(id)k {
  Cell *c = *find(&_t, k);
  if (c) assign(&_t, c, o);
  else put(&_t, k, o);
}
- (void)removeObjectForKey:(id)k { unlink_cell(&_t, find(&_t, k)); }
- (void)removeAllObjects { empty(&_t); }
- (id)copyWithZone:(NSZone *)zone {
  __NSCFDictionary *d = [[__NSCFDictionary alloc] init];
  copy_cells(&d->_t, &_t);
  return d;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [self copyWithZone:zone]; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithString:@"{\n"];
  EACH_CELL(&_t, c)[s appendFormat:@"    %@ = %@;\n", text_of(_t.key.copyDescription, c->key),
                                   text_of(_t.value.copyDescription, c->value)];
  [s appendString:@"}"];
  return s;
}
@end
static __NSCFDictionary *raw_dictionary(const void *d) {
  static Class c;
  if (!c) c = [__NSCFDictionary class];
  return *(void **)d == c ? (__NSCFDictionary *)d : nil;
}
CFMutableDictionaryRef CFDictionaryCreateMutable(CFAllocatorRef al, CFIndex capacity, const CFDictionaryKeyCallBacks *k,
                                                 const CFDictionaryValueCallBacks *v) {
  if (k && v && (k->retain == keep || k->retain == keep_copy) && k->equal == CFEqual && v->retain == keep)
    return (CFMutableDictionaryRef)[[NSMutableDictionary alloc] init];
  __NSCFDictionary *d = [[__NSCFDictionary alloc] init];
  if (k) d->_t.key = *k;
  if (v) d->_t.value = *v;
  return (CFMutableDictionaryRef)d;
}
CFDictionaryRef CFDictionaryCreate(CFAllocatorRef al, const void **keys, const void **values, CFIndex n,
                                   const CFDictionaryKeyCallBacks *k, const CFDictionaryValueCallBacks *v) {
  CFMutableDictionaryRef d = CFDictionaryCreateMutable(al, n, k, v);
  for (CFIndex i = 0; i < n; i++) CFDictionaryAddValue(d, keys[i], values[i]);
  if (raw_dictionary(d)) return d;
  CFDictionaryRef copy = CFDictionaryCreateCopy(al, d);
  CFRelease(d);
  return copy;
}
CFDictionaryRef CFDictionaryCreateCopy(CFAllocatorRef al, CFDictionaryRef d) {
  return (CFDictionaryRef)[(NSDictionary *)d copy];
}
CFMutableDictionaryRef CFDictionaryCreateMutableCopy(CFAllocatorRef al, CFIndex capacity, CFDictionaryRef d) {
  return (CFMutableDictionaryRef)[(NSDictionary *)d mutableCopy];
}
CFIndex CFDictionaryGetCount(CFDictionaryRef d) { return (CFIndex)[(NSDictionary *)d count]; }
const void *CFDictionaryGetValue(CFDictionaryRef d, const void *k) {
  return (const void *)[(NSDictionary *)d objectForKey:(id)k];
}
Boolean CFDictionaryGetValueIfPresent(CFDictionaryRef d, const void *k, const void **out) {
  __NSCFDictionary *raw = raw_dictionary(d);
  Cell *c = raw ? *find(&raw->_t, k) : NULL;  // its value may be NULL
  const void *v = raw ? (c ? c->value : NULL) : CFDictionaryGetValue(d, k);
  if (!c && !v) return false;
  if (out) *out = v;
  return true;
}
Boolean CFDictionaryContainsKey(CFDictionaryRef d, const void *k) { return CFDictionaryGetValueIfPresent(d, k, NULL); }
CFIndex CFDictionaryGetCountOfKey(CFDictionaryRef d, const void *k) { return CFDictionaryContainsKey(d, k); }
void CFDictionaryGetKeysAndValues(CFDictionaryRef d, const void **keys, const void **values) {
  __NSCFDictionary *raw = raw_dictionary(d);
  NSUInteger i = 0;
  if (raw) {
    EACH_CELL(&raw->_t, c) { if (keys) keys[i] = c->key; if (values) values[i] = c->value; i++; }
    return;
  }
  for (id k in (NSDictionary *)d) {
    if (keys) keys[i] = (const void *)k;
    if (values) values[i] = CFDictionaryGetValue(d, (const void *)k);
    i++;
  }
}
CFIndex CFDictionaryGetCountOfValue(CFDictionaryRef d, const void *v) {
  __NSCFDictionary *raw = raw_dictionary(d);
  CFIndex n = 0;
  if (raw) { EACH_CELL(&raw->_t, c) n += SAME(raw->_t.value, c->value, v); }
  else for (id k in (NSDictionary *)d) n += [[(NSDictionary *)d objectForKey:k] isEqual:(id)v];
  return n;
}
Boolean CFDictionaryContainsValue(CFDictionaryRef d, const void *v) { return CFDictionaryGetCountOfValue(d, v) > 0; }
void CFDictionaryApplyFunction(CFDictionaryRef d, CFDictionaryApplierFunction f, void *context) {
  CFIndex n = CFDictionaryGetCount(d);
  if (!n) return;
  const void **keys = malloc((size_t)n * 2 * sizeof *keys);
  CFDictionaryGetKeysAndValues(d, keys, keys + n);
  for (CFIndex i = 0; i < n; i++) f(keys[i], keys[n + i], context);
  free(keys);
}
void CFDictionarySetValue(CFMutableDictionaryRef d, const void *k, const void *v) {
  if (raw_dictionary(d)) [(NSMutableDictionary *)d setObject:(id)v forKey:(id)k];
  else APXDictionarySet((NSMutableDictionary *)d, (id)k, (id)v);
}
void CFDictionaryAddValue(CFMutableDictionaryRef d, const void *k, const void *v) {
  if (!CFDictionaryContainsKey(d, k)) CFDictionarySetValue(d, k, v);
}
void CFDictionaryReplaceValue(CFMutableDictionaryRef d, const void *k, const void *v) {
  if (CFDictionaryContainsKey(d, k)) CFDictionarySetValue(d, k, v);
}
void CFDictionaryRemoveValue(CFMutableDictionaryRef d, const void *k) {
  [(NSMutableDictionary *)d removeObjectForKey:(id)k];
}
void CFDictionaryRemoveAllValues(CFMutableDictionaryRef d) { [(NSMutableDictionary *)d removeAllObjects]; }

// ---- Sets ----
@interface __NSCFSet : NSMutableSet {
  @package
  Cells _t;
}
@end
@implementation __NSCFSet
- (id)init { return self; }
- (void)dealloc { empty(&_t); [super dealloc]; }
- (NSUInteger)count { return _t.n; }
- (id)member:(id)o { Cell *c = *find(&_t, o); return c ? (id)c->key : nil; }
- (NSEnumerator *)objectEnumerator { return enumerator(self, &_t); }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return enumerate(&_t, s, b, n);
}
- (void)addObject:(id)o { if (!*find(&_t, o)) put(&_t, o, NULL); }
- (void)removeObject:(id)o { unlink_cell(&_t, find(&_t, o)); }
- (void)removeAllObjects { empty(&_t); }
- (id)copyWithZone:(NSZone *)zone {
  __NSCFSet *s = [[__NSCFSet alloc] init];
  copy_cells(&s->_t, &_t);
  return s;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [self copyWithZone:zone]; }
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithString:@"{(\n"];
  EACH_CELL(&_t, c) [s appendFormat:@"    %@\n", text_of(_t.key.copyDescription, c->key)];
  [s appendString:@")}"];
  return s;
}
@end
CFMutableSetRef CFSetCreateMutable(CFAllocatorRef al, CFIndex capacity, const CFSetCallBacks *cb) {
  if (cb && cb->retain == keep && cb->equal == CFEqual) return (CFMutableSetRef)[[NSMutableSet alloc] init];
  __NSCFSet *s = [[__NSCFSet alloc] init];
  if (cb) memcpy(&s->_t.key, cb, sizeof *cb);  // the same members
  return (CFMutableSetRef)s;
}
CFSetRef CFSetCreate(CFAllocatorRef al, const void **v, CFIndex n, const CFSetCallBacks *cb) {
  CFMutableSetRef s = CFSetCreateMutable(al, n, cb);
  for (CFIndex i = 0; i < n; i++) CFSetAddValue(s, v[i]);
  CFSetRef copy = CFSetCreateCopy(al, s);
  CFRelease(s);
  return copy;
}
CFSetRef CFSetCreateCopy(CFAllocatorRef al, CFSetRef s) { return (CFSetRef)[(NSSet *)s copy]; }
CFMutableSetRef CFSetCreateMutableCopy(CFAllocatorRef al, CFIndex capacity, CFSetRef s) {
  return (CFMutableSetRef)[(NSSet *)s mutableCopy];
}
CFIndex CFSetGetCount(CFSetRef s) { return (CFIndex)[(NSSet *)s count]; }
const void *CFSetGetValue(CFSetRef s, const void *v) { return (const void *)[(NSSet *)s member:(id)v]; }
Boolean CFSetGetValueIfPresent(CFSetRef s, const void *v, const void **out) {
  const void *found = CFSetGetValue(s, v);
  if (found && out) *out = found;
  return found != NULL;
}
Boolean CFSetContainsValue(CFSetRef s, const void *v) { return CFSetGetValue(s, v) != NULL; }
void CFSetGetValues(CFSetRef s, const void **out) { for (id o in (NSSet *)s) *out++ = (const void *)o; }
void CFSetApplyFunction(CFSetRef s, CFSetApplierFunction f, void *context) {
  for (id o in (NSSet *)s) f((const void *)o, context);
}
void CFSetAddValue(CFMutableSetRef s, const void *v) { [(NSMutableSet *)s addObject:(id)v]; }
void CFSetReplaceValue(CFMutableSetRef s, const void *v) {
  if (!CFSetContainsValue(s, v)) return;
  CFSetRemoveValue(s, v);
  CFSetAddValue(s, v);
}
void CFSetSetValue(CFMutableSetRef s, const void *v) { CFSetRemoveValue(s, v); CFSetAddValue(s, v); }
void CFSetRemoveValue(CFMutableSetRef s, const void *v) { [(NSMutableSet *)s removeObject:(id)v]; }
void CFSetRemoveAllValues(CFMutableSetRef s) { [(NSMutableSet *)s removeAllObjects]; }

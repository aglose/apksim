// NSMapTable, NSHashTable, NSPointerArray: collections that may hold weakly or by address. APX_NO_ARC
#import "Foundation_Private.h"
extern id objc_loadWeak(id *cell);

// How a side of a table keeps a pointer, from its options.
typedef struct {
  BOOL weak, retains, copies, objects, integers, strings;
  NSPointerFunctions *own;  // when the app's own functions take the place of these; retained
} Mode;
static Mode mode_of(NSPointerFunctionsOptions o) {
  NSUInteger memory = o & 0xFF, personality = o & 0xFF00;
  Mode m = {.weak = memory == NSPointerFunctionsWeakMemory, .retains = memory == NSPointerFunctionsStrongMemory};
  m.objects = personality == NSPointerFunctionsObjectPersonality;
  if (personality != NSPointerFunctionsObjectPersonality && personality != NSPointerFunctionsObjectPointerPersonality)
    m.retains = NO;
  m.copies = (o & NSPointerFunctionsCopyIn) != 0;
  m.integers = personality == NSPointerFunctionsIntegerPersonality;
  m.strings = personality == NSPointerFunctionsCStringPersonality;
  if (!m.objects && personality != NSPointerFunctionsObjectPointerPersonality) m.copies = NO;  // only a function of the app could
  return m;
}

@implementation NSPointerFunctions {
 @public
  NSPointerFunctionsOptions _options;
}
+ (NSPointerFunctions *)pointerFunctionsWithOptions:(NSPointerFunctionsOptions)o { return [[[self alloc] initWithOptions:o] autorelease]; }
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)o {
  if ((self = [super init])) _options = o;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  NSPointerFunctions *f = [[NSPointerFunctions alloc] initWithOptions:_options];
  f->_hashFunction = _hashFunction, f->_isEqualFunction = _isEqualFunction, f->_sizeFunction = _sizeFunction;
  f->_descriptionFunction = _descriptionFunction, f->_relinquishFunction = _relinquishFunction, f->_acquireFunction = _acquireFunction;
  return f;
}
@end
static Mode mode_with(NSPointerFunctions *f) {
  Mode m = mode_of(f ? f->_options : 0);
  if (!m.weak && (f.hashFunction || f.isEqualFunction || f.acquireFunction || f.relinquishFunction)) m.own = [f copy];
  if (m.own.acquireFunction || m.own.relinquishFunction) m.retains = NO;
  return m;
}
static NSPointerFunctions *functions_of(Mode m, NSPointerFunctionsOptions o) {
  return m.own ? [[m.own copy] autorelease] : [NSPointerFunctions pointerFunctionsWithOptions:o];
}
typedef struct { void *p; id *weak; } Ref;  // weak: a cell of its own, so that tables can move
static Ref keep(void *p, Mode m) {
  Ref r = {p, NULL};
  if (!p) return r;
  if (m.own.acquireFunction) { r.p = m.own.acquireFunction(p, m.own.sizeFunction, m.copies); return r; }
  if (m.weak) { r.weak = malloc(sizeof(id)); objc_initWeak(r.weak, (id)p); }
  else if (m.copies) r.p = [(id)p copyWithZone:nil];
  else if (m.retains) [(id)p retain];
  return r;
}
static void drop(Ref r, Mode m) {
  if (r.weak) { objc_destroyWeak(r.weak); free(r.weak); }
  else if (m.own.relinquishFunction) { if (r.p) m.own.relinquishFunction(r.p, m.own.sizeFunction); }
  else if (m.own.acquireFunction) return;
  else if (m.retains || m.copies) [(id)r.p release];
}
static void *load(Ref r) { return r.weak ? objc_loadWeak(r.weak) : r.p; }

enum { EMPTY, USED, GONE };
typedef struct { int state; NSUInteger hash; Ref key, value; } Slot;
typedef struct { Slot *s; NSUInteger size, live, filled; Mode k, v; unsigned long mutations; } Table;
static NSUInteger hash_of(void *p, Mode m) {
  NSUInteger h = 5381;
  if (m.own.hashFunction) h = m.own.hashFunction(p, m.own.sizeFunction);
  else if (m.strings) for (const uint8_t *c = p; *c; c++) h = h * 33 + *c;
  else h = m.objects ? [(id)p hash] : m.integers ? (NSUInteger)p : (NSUInteger)p >> 4;
  return h * 0x9E3779B97F4A7C15ull;
}
static void clear_slot(Table *t, Slot *s) {
  Slot old = *s;
  *s = (Slot){.state = GONE};
  t->live--;
  t->mutations++;
  drop(old.key, t->k);
  drop(old.value, t->v);
}
// Whether the slot still has both its objects; a dead one is cleared on the way.
static BOOL alive(Table *t, Slot *s) {
  if (s->state != USED) return NO;
  if ((s->key.weak && !objc_loadWeak(s->key.weak)) || (s->value.weak && !objc_loadWeak(s->value.weak))) {
    clear_slot(t, s);
    return NO;
  }
  return YES;
}
static Slot *find(Table *t, void *key) {
  if (!t->live || (!key && !t->k.integers)) return NULL;
  NSUInteger h = hash_of(key, t->k);
  for (NSUInteger i = h >> 20 & (t->size - 1);; i = (i + 1) & (t->size - 1)) {
    Slot *s = t->s + i;
    if (s->state == EMPTY) return NULL;
    if (s->state != USED || s->hash != h) continue;
    if (s->key.p != key) {
      if (t->k.own.isEqualFunction ? !t->k.own.isEqualFunction(s->key.p, key, t->k.own.sizeFunction)
          : t->k.strings ? strcmp(s->key.p, key) != 0 : !(t->k.objects && alive(t, s) && [(id)load(s->key) isEqual:(id)key])) continue;
    }
    return alive(t, s) ? s : NULL;
  }
}
static void resize(Table *t) {
  NSUInteger live = 0;
  for (NSUInteger i = 0; i < t->size; i++) live += alive(t, t->s + i);
  Slot *old = t->s;
  NSUInteger n = t->size;
  t->size = 8;
  while (t->size < live * 2 + 2) t->size *= 2;
  t->s = calloc(t->size, sizeof *t->s);
  t->live = t->filled = live;
  for (NSUInteger i = 0; i < n; i++) {
    if (old[i].state != USED) continue;
    NSUInteger j = old[i].hash >> 20 & (t->size - 1);
    while (t->s[j].state) j = (j + 1) & (t->size - 1);
    t->s[j] = old[i];
  }
  free(old);
}
static void put(Table *t, void *key, void *value) {
  Slot *s = find(t, key);
  if (s) {
    Ref old = s->value;
    s->value = keep(value, t->v);
    drop(old, t->v);
    return;
  }
  if ((t->filled + 1) * 4 > t->size * 3) resize(t);
  NSUInteger h = hash_of(key, t->k), i = h >> 20 & (t->size - 1);
  while (t->s[i].state == USED) i = (i + 1) & (t->size - 1);
  if (t->s[i].state == EMPTY) t->filled++;
  t->s[i] = (Slot){USED, h, keep(key, t->k), keep(value, t->v)};
  t->live++;
  t->mutations++;
}
static void empty(Table *t) {
  for (NSUInteger i = 0; i < t->size; i++) if (t->s[i].state == USED) clear_slot(t, t->s + i);
  free(t->s);
  t->s = NULL;
  t->size = t->filled = t->live = 0;
}
static NSUInteger count(Table *t) {
  if (t->k.weak || t->v.weak) for (NSUInteger i = 0; i < t->size; i++) alive(t, t->s + i);
  return t->live;
}
static NSArray *list(Table *t, BOOL values) {
  NSMutableArray *a = [NSMutableArray array];
  for (NSUInteger i = 0; i < t->size; i++) {
    if (!alive(t, t->s + i)) continue;
    id o = (id)load(values ? t->s[i].value : t->s[i].key);
    if (o) [a addObject:o];
  }
  return a;
}
static NSUInteger enumerate(Table *t, NSFastEnumerationState *state, id __unsafe_unretained *buf, NSUInteger n) {
  NSUInteger i = state->state, got = 0;
  for (; i < t->size && got < n; i++) if (alive(t, t->s + i)) buf[got++] = (id)load(t->s[i].key);
  state->state = i;
  state->itemsPtr = buf;
  static unsigned long never;
  state->mutationsPtr = t->k.weak || t->v.weak ? &never : &t->mutations;  // cleaning up is no mutation
  return got;
}

@implementation NSMapTable { @package Table _t; NSPointerFunctionsOptions _ko, _vo; }
- (id)init { return [self initWithKeyOptions:0 valueOptions:0 capacity:0]; }
- (id)initWithKeyOptions:(NSPointerFunctionsOptions)k valueOptions:(NSPointerFunctionsOptions)v capacity:(NSUInteger)n {
  if ((self = [super init])) { _t.k = mode_of(_ko = k); _t.v = mode_of(_vo = v); }
  return self;
}
- (id)initWithKeyPointerFunctions:(NSPointerFunctions *)k valuePointerFunctions:(NSPointerFunctions *)v capacity:(NSUInteger)n {
  if ((self = [super init])) {
    _t.k = mode_with(k), _t.v = mode_with(v);
    _ko = k ? k->_options : 0, _vo = v ? v->_options : 0;
  }
  return self;
}
- (NSPointerFunctions *)keyPointerFunctions { return functions_of(_t.k, _ko); }
- (NSPointerFunctions *)valuePointerFunctions { return functions_of(_t.v, _vo); }
+ (NSMapTable *)mapTableWithKeyOptions:(NSPointerFunctionsOptions)k valueOptions:(NSPointerFunctionsOptions)v {
  return [[[self alloc] initWithKeyOptions:k valueOptions:v capacity:0] autorelease];
}
+ (NSMapTable *)strongToStrongObjectsMapTable { return [self mapTableWithKeyOptions:0 valueOptions:0]; }
+ (NSMapTable *)weakToStrongObjectsMapTable {
  return [self mapTableWithKeyOptions:NSMapTableWeakMemory valueOptions:0];
}
+ (NSMapTable *)strongToWeakObjectsMapTable {
  return [self mapTableWithKeyOptions:0 valueOptions:NSMapTableWeakMemory];
}
+ (NSMapTable *)weakToWeakObjectsMapTable {
  return [self mapTableWithKeyOptions:NSMapTableWeakMemory valueOptions:NSMapTableWeakMemory];
}
- (void)dealloc { empty(&_t); [_t.k.own release]; [_t.v.own release]; [super dealloc]; }
- (id)objectForKey:(id)key { Slot *s = find(&_t, key); return s ? (id)load(s->value) : nil; }
- (void)setObject:(id)o forKey:(id)key {
  if (!key && !_t.k.integers)
    APXRaise(NSInvalidArgumentException, @"*** %@: key cannot be nil", APXMethodName(self, _cmd));
  put(&_t, key, o);
}
- (void)removeObjectForKey:(id)key { Slot *s = find(&_t, key); if (s) clear_slot(&_t, s); }
- (NSUInteger)count { return count(&_t); }
- (NSEnumerator *)keyEnumerator { return [list(&_t, NO) objectEnumerator]; }
- (NSEnumerator *)objectEnumerator { return [list(&_t, YES) objectEnumerator]; }
- (void)removeAllObjects { empty(&_t); }
- (NSDictionary *)dictionaryRepresentation {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  for (id k in list(&_t, NO)) { id v = [self objectForKey:k]; if (v) [d setObject:v forKey:k]; }
  return d;
}
- (id)copyWithZone:(NSZone *)zone {
  NSMapTable *m = [[NSMapTable alloc] initWithKeyPointerFunctions:self.keyPointerFunctions valuePointerFunctions:self.valuePointerFunctions capacity:0];
  for (NSUInteger i = 0; i < _t.size; i++)
    if (alive(&_t, _t.s + i)) put(&m->_t, load(_t.s[i].key), load(_t.s[i].value));
  return m;
}
- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[NSMapTable class]] || [(NSMapTable *)o count] != [self count]) return NO;
  return [[self dictionaryRepresentation] isEqual:[(NSMapTable *)o dictionaryRepresentation]];
}
- (NSUInteger)hash { return [self count]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return enumerate(&_t, s, b, n);
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithString:@"NSMapTable {\n"];
  NSUInteger i = 0;
  for (id k in list(&_t, NO)) [s appendFormat:@"[%lu] %@ -> %@\n", (unsigned long)i++, k, [self objectForKey:k]];
  [s appendString:@"}\n"];
  return s;
}
@end

@implementation NSHashTable { @package Table _t; NSPointerFunctionsOptions _o; }
- (id)init { return [self initWithOptions:0 capacity:0]; }
- (id)initWithOptions:(NSPointerFunctionsOptions)o capacity:(NSUInteger)n {
  if ((self = [super init])) { _t.k = mode_of(_o = o); }
  return self;
}
- (id)initWithPointerFunctions:(NSPointerFunctions *)f capacity:(NSUInteger)n {
  if ((self = [super init])) _t.k = mode_with(f), _o = f ? f->_options : 0;
  return self;
}
- (NSPointerFunctions *)pointerFunctions { return functions_of(_t.k, _o); }
+ (NSHashTable *)hashTableWithOptions:(NSPointerFunctionsOptions)o {
  return [[[self alloc] initWithOptions:o capacity:0] autorelease];
}
+ (NSHashTable *)weakObjectsHashTable { return [self hashTableWithOptions:NSHashTableWeakMemory]; }
- (void)dealloc { empty(&_t); [_t.k.own release]; [_t.v.own release]; [super dealloc]; }
- (NSUInteger)count { return count(&_t); }
- (id)member:(id)o { Slot *s = find(&_t, o); return s ? (id)load(s->key) : nil; }
- (BOOL)containsObject:(id)o { return find(&_t, o) != NULL; }
- (void)addObject:(id)o { if (o && !find(&_t, o)) put(&_t, o, NULL); }
- (void)removeObject:(id)o { Slot *s = find(&_t, o); if (s) clear_slot(&_t, s); }
- (void)removeAllObjects { empty(&_t); }
- (NSArray *)allObjects { return list(&_t, NO); }
- (id)anyObject { return [list(&_t, NO) firstObject]; }
- (NSEnumerator *)objectEnumerator { return [list(&_t, NO) objectEnumerator]; }
- (NSSet *)setRepresentation { return [NSSet setWithArray:list(&_t, NO)]; }
- (BOOL)intersectsHashTable:(NSHashTable *)other {
  for (id o in [self allObjects])
    if ([other containsObject:o]) return YES;
  return NO;
}
- (BOOL)isSubsetOfHashTable:(NSHashTable *)other {
  for (id o in [self allObjects])
    if (![other containsObject:o]) return NO;
  return YES;
}
- (BOOL)isEqualToHashTable:(NSHashTable *)other {
  return [other count] == [self count] && [self isSubsetOfHashTable:other];
}
- (BOOL)isEqual:(id)o { return o == self || ([o isKindOfClass:[NSHashTable class]] && [self isEqualToHashTable:o]); }
- (NSUInteger)hash { return [self count]; }
- (void)intersectHashTable:(NSHashTable *)other {
  for (id o in [self allObjects])
    if (![other containsObject:o]) [self removeObject:o];
}
- (void)unionHashTable:(NSHashTable *)other { for (id o in [other allObjects]) [self addObject:o]; }
- (void)minusHashTable:(NSHashTable *)other { for (id o in [other allObjects]) [self removeObject:o]; }
- (id)copyWithZone:(NSZone *)zone {
  NSHashTable *h = [[NSHashTable alloc] initWithPointerFunctions:self.pointerFunctions capacity:0];
  for (id o in [self allObjects]) [h addObject:o];
  return h;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return enumerate(&_t, s, b, n);
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithString:@"NSHashTable {\n"];
  NSUInteger i = 0;
  for (id o in [self allObjects]) [s appendFormat:@"[%lu] %@\n", (unsigned long)i++, o];
  [s appendString:@"}\n"];
  return s;
}
@end

@implementation NSPointerArray {
 @package
  Ref *_refs;
  NSUInteger _count, _room;
  Mode _mode;
  NSPointerFunctionsOptions _o;
  unsigned long _mutations;
}
- (id)init { return [self initWithOptions:0]; }
- (id)initWithOptions:(NSPointerFunctionsOptions)o { if ((self = [super init])) _mode = mode_of(_o = o); return self; }
- (id)initWithPointerFunctions:(NSPointerFunctions *)f {
  if ((self = [super init])) _mode = mode_with(f), _o = f ? f->_options : 0;
  return self;
}
- (NSPointerFunctions *)pointerFunctions { return functions_of(_mode, _o); }
+ (NSPointerArray *)pointerArrayWithPointerFunctions:(NSPointerFunctions *)f { return [[[self alloc] initWithPointerFunctions:f] autorelease]; }
+ (NSPointerArray *)pointerArrayWithOptions:(NSPointerFunctionsOptions)o {
  return [[[self alloc] initWithOptions:o] autorelease];
}
+ (NSPointerArray *)strongObjectsPointerArray { return [self pointerArrayWithOptions:0]; }
+ (NSPointerArray *)weakObjectsPointerArray { return [self pointerArrayWithOptions:NSPointerFunctionsWeakMemory]; }
- (void)dealloc { [self setCount:0]; free(_refs); [_mode.own release]; [super dealloc]; }
- (NSUInteger)count { return _count; }
- (void)setCount:(NSUInteger)n {
  while (_count > n) drop(_refs[--_count], _mode);
  if (n > _room) _refs = realloc(_refs, (_room = MAX(n, _room * 2 + 4)) * sizeof *_refs);
  while (_count < n) _refs[_count++] = (Ref){NULL, NULL};
  _mutations++;
}
#define BOUND(i, n)                                                                                         \
  if ((i) >= (n))                                                                                           \
  APXRaise(NSInvalidArgumentException, @"*** %@: attempt to access pointer at index %lu beyond bounds %lu", \
           APXMethodName(self, _cmd), (unsigned long)(i), (unsigned long)(n))
- (void *)pointerAtIndex:(NSUInteger)i { BOUND(i, _count); return load(_refs[i]); }
- (void)addPointer:(void *)p { [self insertPointer:p atIndex:_count]; }
- (void)insertPointer:(void *)p atIndex:(NSUInteger)i {
  BOUND(i, _count + 1);
  [self setCount:_count + 1];
  memmove(_refs + i + 1, _refs + i, (_count - 1 - i) * sizeof *_refs);
  _refs[i] = keep(p, _mode);
}
- (void)removePointerAtIndex:(NSUInteger)i {
  BOUND(i, _count);
  Ref old = _refs[i];
  memmove(_refs + i, _refs + i + 1, (--_count - i) * sizeof *_refs);
  _mutations++;
  drop(old, _mode);
}
- (void)replacePointerAtIndex:(NSUInteger)i withPointer:(void *)p {
  BOUND(i, _count);
  Ref old = _refs[i];
  _refs[i] = keep(p, _mode);
  drop(old, _mode);
}
- (void)compact { for (NSUInteger i = _count; i--;) if (!load(_refs[i])) [self removePointerAtIndex:i]; }
- (NSArray *)allObjects {
  NSMutableArray *a = [NSMutableArray array];
  for (NSUInteger i = 0; i < _count; i++) { id o = (id)load(_refs[i]); if (o) [a addObject:o]; }
  return a;
}
- (id)copyWithZone:(NSZone *)zone {
  NSPointerArray *a = [[NSPointerArray alloc] initWithPointerFunctions:self.pointerFunctions];
  for (NSUInteger i = 0; i < _count; i++) [a addPointer:load(_refs[i])];
  return a;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  NSUInteger got = 0;
  for (; s->state < _count && got < n; s->state++) b[got++] = (id)load(_refs[s->state]);
  s->itemsPtr = b;
  s->mutationsPtr = &_mutations;
  return got;
}
@end

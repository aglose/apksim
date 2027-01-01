// NSDictionary and NSMutableDictionary. They keep insertion order, which iOS does not promise. APX_NO_ARC
#import "APXTable.h"
#include <objc/message.h>

@interface __NSDictionaryI : NSDictionary {
  @package
  APXTable _t;
}
@end
@interface __NSSingleEntryDictionaryI : NSDictionary {  // one of a single entry, which has a class of its own on iOS
  @package
  APXTable _t;
}
@end
@interface __NSDictionaryM : NSMutableDictionary {
  @package
  APXTable _t;
}
@end
@interface NSConstantDictionary : NSDictionary {  // what clang emits for @{...} of constants
  @package
  uint64_t _options, _count;
  id *_keys, *_objects;
}
@end
@interface __NSPlaceholderDictionary : NSDictionary
@end
@interface __NSDictionary0 : NSDictionary
@end
extern const char placeholder_class[] __asm__("_OBJC_CLASS_$___NSPlaceholderDictionary");
extern const char empty_class[] __asm__("_OBJC_CLASS_$___NSDictionary0");
extern const char dict_i[] __asm__("_OBJC_CLASS_$___NSDictionaryI");
extern const char dict_1[] __asm__("_OBJC_CLASS_$___NSSingleEntryDictionaryI");
extern const char dict_m[] __asm__("_OBJC_CLASS_$___NSDictionaryM");
static struct { const void *isa; } placeholder = {placeholder_class};
const struct APXEmptyDictionary { const void *isa; } __NSDictionary0__struct = {empty_class};  // what clang refers to for @{}, from iOS 16 on
const id __NSDictionary0__ = (id)&__NSDictionary0__struct;                                     // and before

static APXTable *table_of(id d) {  // NULL for constants, the empty one and an app's subclass
  const void *isa = *(void **)d;
  return isa == dict_i || isa == dict_1 ? &((__NSDictionaryI *)d)->_t : isa == dict_m ? &((__NSDictionaryM *)d)->_t : NULL;
}
static void set(APXTable *t, id key, id value) {
  NSUInteger h = [key hash];
  APXEntry *e = APXTableFind(t, key, h);
  [value retain];
  if (e) {
    id old = e->value;
    e->value = value;
    [old release];
  } else {
    APXTableAdd(t, [key copyWithZone:nil], h, value);
  }
}
static void clear(APXTable *t) {
  APXTable old = *t;
  *t = (APXTable){.mutations = old.mutations + 1};
  APX_EACH(&old, e) { [e->key release]; [e->value release]; }
  APXTableFree(&old);
}
static void fill(id self, APXTable *t, const id __unsafe_unretained *objects, const id __unsafe_unretained *keys,
                 NSUInteger n) {
  APXTableReserve(t, n);
  for (NSUInteger i = 0; i < n; i++) {
    if (!keys[i] || !objects[i])
      APXRaise(NSInvalidArgumentException,
               @"*** -[%s initWithObjects:forKeys:count:]: attempt to insert nil object from %s[%lu]",
               self ? object_getClassName(self) : "__NSPlaceholderDictionary", keys[i] ? "objects" : "keys",
               (unsigned long)i);
    set(t, keys[i], objects[i]);
  }
}
static id make(const id __unsafe_unretained *objects, const id __unsafe_unretained *keys, NSUInteger n) {
  if (!n) return (id)&__NSDictionary0__struct;
  __NSDictionaryI *d = class_createInstance(n == 1 ? [__NSSingleEntryDictionaryI class] : [__NSDictionaryI class], 0);
  fill(nil, &d->_t, objects, keys, n);
  return d;
}

@interface __NSTableEnumerator : NSEnumerator {
  @package
  id _owner;
  APXTable *_t;
  uint32_t _next;
  BOOL _values;
}
@end
@implementation __NSTableEnumerator
- (void)dealloc { [_owner release]; [super dealloc]; }
- (id)nextObject {
  while (_next < _t->used) {
    APXEntry *e = _t->e + _next++;
    if (e->key) return _values ? e->value : e->key;
  }
  return nil;
}
@end
NSEnumerator *APXTableEnumerator(id owner, APXTable *t, BOOL values) {
  __NSTableEnumerator *e = [[__NSTableEnumerator alloc] init];
  e->_owner = [owner retain];
  e->_t = t;
  e->_values = values;
  return objc_autoreleaseReturnValue(e);
}

@implementation __NSPlaceholderDictionary
+ (void)load { apx_class_set_immortal(self); }
- (id)init { return (id)&__NSDictionary0__struct; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects
              forKeys:(const id<NSCopying> __unsafe_unretained[])keys
                count:(NSUInteger)n {
  return make(objects, keys, n);
}
- (NSUInteger)count { return 0; }
@end
@implementation __NSDictionary0
+ (void)load { apx_class_set_immortal(self); }
- (NSUInteger)count { return 0; }
- (id)objectForKey:(id)key { return nil; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSEnumerator *)keyEnumerator { return [[NSArray array] objectEnumerator]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return 0;
}
@end

#define STORED \
  - (void)dealloc { \
    APX_EACH(&_t, e) { [e->key release]; [e->value release]; } \
    APXTableFree(&_t); \
    [super dealloc]; \
  } \
  - (NSUInteger)count { return _t.live; } \
  - (id)objectForKey:(id)key { \
    if (!key || !_t.live) return nil; \
    APXEntry *e = APXTableFind(&_t, key, [key hash]); \
    return e ? e->value : nil; \
  } \
  - (NSEnumerator *)keyEnumerator { return APXTableEnumerator(self, &_t, NO); } \
  - (NSEnumerator *)objectEnumerator { return APXTableEnumerator(self, &_t, YES); } \
  - (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained[])b \
                                      count:(NSUInteger)n { return APXTableEnumerate(&_t, s, b, n); }
@implementation __NSDictionaryI
STORED
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end
@implementation __NSSingleEntryDictionaryI
STORED
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end
@implementation __NSDictionaryM
STORED
- (id)init { return self; }
- (id)initWithCapacity:(NSUInteger)n { return self; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects
              forKeys:(const id<NSCopying> __unsafe_unretained[])keys
                count:(NSUInteger)n {
  fill(self, &_t, objects, keys, n);
  return self;
}
- (void)setObject:(id)o forKey:(id)key {
  if (!key) APXRaise(NSInvalidArgumentException, @"*** %@: key cannot be nil", APXMethodName(self, _cmd));
  if (!o)
    APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil (key: %@)", APXMethodName(self, _cmd), key);
  set(&_t, key, o);
}
- (void)removeObjectForKey:(id)key {
  if (!key) APXRaise(NSInvalidArgumentException, @"*** %@: key cannot be nil", APXMethodName(self, _cmd));
  APXEntry *e = APXTableFind(&_t, key, [key hash]);
  if (!e) return;
  id k = e->key, v = e->value;
  APXTableRemove(&_t, e);
  [k release];
  [v release];
}
- (void)removeAllObjects { clear(&_t); }
@end
void APXDictionarySet(NSMutableDictionary *d, id key, id value) {
  APXTable *t =
      *(const void **)d == dict_m && ![key isKindOfClass:[NSString class]] ? &((__NSDictionaryM *)d)->_t : NULL;
  if (!t || !key || !value) { [d setObject:value forKey:key]; return; }
  APXEntry *e = APXTableFind(t, key, [key hash]);
  if (e) { id old = e->value; e->value = [value retain]; [old release]; }
  else APXTableAdd(t, [key retain], [key hash], [value retain]);
}

@implementation NSConstantDictionary
+ (void)load { apx_class_set_immortal(self); }
- (NSUInteger)count { return _count; }
// Large ones get a table on the first lookup; it is never freed, as the dictionary never is.
- (id)objectForKey:(id)key {
  if (!key) return nil;
  if (_count > 8) {
    static NSMutableDictionary *shadows;
    @synchronized([NSConstantDictionary class]) {
      if (!shadows) shadows = [[NSMutableDictionary alloc] init];
      NSValue *me = [NSValue valueWithPointer:self];
      NSDictionary *d = [shadows objectForKey:me];
      if (!d) {
        d = [make(_objects, _keys, _count) autorelease];
        [shadows setObject:d forKey:me];
      }
      return [d objectForKey:key];
    }
  }
  for (NSUInteger i = 0; i < _count; i++) if (_keys[i] == key || [_keys[i] isEqual:key]) return _objects[i];
  return nil;
}
- (NSEnumerator *)keyEnumerator { return [[NSArray arrayWithObjects:_keys count:_count] objectEnumerator]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  static unsigned long never;
  if (s->state) return 0;
  s->state = 1;
  s->itemsPtr = _keys;
  s->mutationsPtr = &never;
  return _count;
}
@end

#define ABSTRACT \
  { APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd)); }
@implementation NSDictionary
+ (id)allocWithZone:(NSZone *)zone {
  return self == [NSDictionary class] ? (id)&placeholder : class_createInstance(self, 0);
}
- (id)init { return [super init]; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects
              forKeys:(const id<NSCopying> __unsafe_unretained[])keys
                count:(NSUInteger)n {
  return [super init];
}
- (NSUInteger)count ABSTRACT
- (id)objectForKey:(id)key ABSTRACT
- (NSEnumerator *)keyEnumerator ABSTRACT
- (id)copyWithZone:(NSZone *)zone {
  NSUInteger n = [self count];
  id __unsafe_unretained *items = malloc((n * 2 + 1) * sizeof(id));
  [self getObjects:items andKeys:items + n count:n];
  id d = make(items, items + n, n);
  free(items);
  return d;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableDictionary alloc] initWithDictionary:self]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  if (!s->state) s->extra[0] = (unsigned long)[self keyEnumerator];
  NSUInteger got = [(NSEnumerator *)s->extra[0] countByEnumeratingWithState:s objects:b count:n];
  return got;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (Class)classForCoder {
  return [self isKindOfClass:[NSMutableDictionary class]] ? [NSMutableDictionary class] : [NSDictionary class];
}
- (id)initWithCoder:(NSCoder *)c {
  return [self initWithObjects:[c decodeObjectForKey:@"NS.objects"] ?: [NSArray array]
                       forKeys:[c decodeObjectForKey:@"NS.keys"] ?: [NSArray array]];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:[self allKeys] forKey:@"NS.keys"];
  [c encodeObject:[self allValues] forKey:@"NS.objects"];
}
@end

@implementation NSDictionary (NSDictionaryCreation)
+ (id)dictionary { return [[[self alloc] init] autorelease]; }
+ (id)dictionaryWithObject:(id)o forKey:(id)key {
  return [[[self alloc] initWithObjects:&o forKeys:&key count:1] autorelease];
}
+ (id)dictionaryWithObjects:(const id __unsafe_unretained[])o
                    forKeys:(const id<NSCopying> __unsafe_unretained[])k
                      count:(NSUInteger)n {
  return [[[self alloc] initWithObjects:o forKeys:k count:n] autorelease];
}
// "value, key, value, key, nil" into two halves of one array
#define PAIRS(first, list, count, body)                                                                         \
  NSUInteger count = 0;                                                                                         \
  va_list args;                                                                                                 \
  va_start(args, first);                                                                                        \
  for (id o = first; o; o = va_arg(args, id)) count++;                                                          \
  va_end(args);                                                                                                 \
  if (count % 2)                                                                                                \
    APXRaise(NSInvalidArgumentException, @"*** %@: missing key for the last value", APXMethodName(self, _cmd)); \
  count /= 2;                                                                                                   \
  id __unsafe_unretained *list = malloc((count * 2 + 1) * sizeof(id));                                          \
  NSUInteger at = 0;                                                                                            \
  va_start(args, first);                                                                                        \
  for (id o = first; o; o = va_arg(args, id), at++) list[at / 2 + (at % 2) * count] = o;                        \
  va_end(args);                                                                                                 \
  body;                                                                                                         \
  free(list)
+ (id)dictionaryWithObjectsAndKeys:(id)first, ... {
  id d;
  PAIRS(first, list, n, d = [[self alloc] initWithObjects:list forKeys:list + n count:n]);
  return [d autorelease];
}
- (id)initWithObjectsAndKeys:(id)first, ... {
  PAIRS(first, list, n, self = [self initWithObjects:list forKeys:list + n count:n]);
  return self;
}
+ (id)dictionaryWithDictionary:(NSDictionary *)d { return [[[self alloc] initWithDictionary:d] autorelease]; }
+ (id)dictionaryWithObjects:(NSArray *)o forKeys:(NSArray *)k {
  return [[[self alloc] initWithObjects:o forKeys:k] autorelease];
}
- (id)initWithDictionary:(NSDictionary *)d { return [self initWithDictionary:d copyItems:NO]; }
- (id)initWithDictionary:(NSDictionary *)d copyItems:(BOOL)copy {
  NSUInteger n = [d count];
  id __unsafe_unretained *items = malloc((n * 2 + 1) * sizeof(id));
  if (n) [d getObjects:items andKeys:items + n count:n];
  if (copy) for (NSUInteger i = 0; i < n; i++) items[i] = [items[i] copyWithZone:nil];
  self = [self initWithObjects:items forKeys:items + n count:n];
  if (copy) for (NSUInteger i = 0; i < n; i++) [items[i] release];
  free(items);
  return self;
}
- (id)initWithObjects:(NSArray *)objects forKeys:(NSArray *)keys {
  NSUInteger n = [keys count];
  if ([objects count] != n)
    APXRaise(NSInvalidArgumentException, @"*** %@: count of objects (%lu) differs from count of keys (%lu)",
             APXMethodName(self, _cmd), (unsigned long)[objects count], (unsigned long)n);
  id __unsafe_unretained *items = malloc((n * 2 + 1) * sizeof(id));
  if (n) {
    [objects getObjects:items range:NSMakeRange(0, n)];
    [keys getObjects:items + n range:NSMakeRange(0, n)];
  }
  self = [self initWithObjects:items forKeys:items + n count:n];
  free(items);
  return self;
}
static NSDictionary *plist_file(NSData *data, BOOL mutable, NSError **error) {
  id p = data ? [NSPropertyListSerialization propertyListWithData:data
                                                          options:mutable ? NSPropertyListMutableContainers : 0
                                                           format:NULL
                                                            error:error]
              : nil;
  return [p isKindOfClass:[NSDictionary class]] ? p : nil;
}
- (id)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  NSDictionary *d = plist_file([NSData dataWithContentsOfURL:url options:0 error:error], NO, error);
  if (!d) { [self release]; return nil; }
  return [self initWithDictionary:d];
}
- (id)initWithContentsOfURL:(NSURL *)url {
  if (!url) { [self release]; return nil; }
  return [self initWithContentsOfURL:url error:NULL];
}
- (id)initWithContentsOfFile:(NSString *)path {
  NSDictionary *d = plist_file([NSData dataWithContentsOfFile:path], NO, NULL);
  if (!d) { [self release]; return nil; }
  return [self initWithDictionary:d];
}
+ (id)dictionaryWithContentsOfURL:(NSURL *)url error:(NSError **)e {
  return [[[self alloc] initWithContentsOfURL:url error:e] autorelease];
}
+ (id)dictionaryWithContentsOfFile:(NSString *)path { return [[[self alloc] initWithContentsOfFile:path] autorelease]; }
+ (id)dictionaryWithContentsOfURL:(NSURL *)url { return [[[self alloc] initWithContentsOfURL:url] autorelease]; }
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically {
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:self format:NSPropertyListXMLFormat_v1_0 options:0
                                                          error:NULL];
  return d && [d writeToFile:path atomically:atomically];
}
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically {
  return [self writeToFile:[url path] atomically:atomically];
}
+ (id)sharedKeySetForKeys:(NSArray *)keys { return keys; }
@end

@implementation NSDictionary (NSExtendedDictionary)
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error {
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:self format:NSPropertyListXMLFormat_v1_0 options:0
                                                          error:error];
  return d && [d writeToURL:url options:NSDataWritingAtomic error:error];
}
- (id)objectForKeyedSubscript:(id)key { return [self objectForKey:key]; }
- (void)getObjects:(id __unsafe_unretained[])objects andKeys:(id __unsafe_unretained[])keys {
  [self getObjects:objects andKeys:keys count:[self count]];
}
- (void)getObjects:(id __unsafe_unretained[])objects andKeys:(id __unsafe_unretained[])keys count:(NSUInteger)max {
  NSUInteger i = 0;
  APXTable *t = table_of(self);
  if (t) {
    APX_EACH(t, e) {
      if (i == max) break;
      if (keys) keys[i] = e->key;
      if (objects) objects[i] = e->value;
      i++;
    }
    return;
  }
  for (id k in self) {
    if (i == max) break;
    if (keys) keys[i] = k;
    if (objects) objects[i] = [self objectForKey:k];
    i++;
  }
}
static NSArray *half(NSDictionary *d, BOOL values) {
  NSUInteger n = [d count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  [d getObjects:values ? items : NULL andKeys:values ? NULL : items count:n];
  NSArray *a = [[NSArray alloc] initWithObjects:items count:n];
  free(items);
  return objc_autoreleaseReturnValue(a);
}
- (NSArray *)allKeys { return half(self, NO); }
- (NSArray *)allValues { return half(self, YES); }
- (NSArray *)allKeysForObject:(id)o {
  NSMutableArray *a = [NSMutableArray array];
  for (id k in self) if ([[self objectForKey:k] isEqual:o]) [a addObject:k];
  return a;
}
- (NSEnumerator *)objectEnumerator { return [[self allValues] objectEnumerator]; }
- (NSArray *)objectsForKeys:(NSArray *)keys notFoundMarker:(id)marker {
  NSMutableArray *a = [NSMutableArray array];
  for (id k in keys) [a addObject:[self objectForKey:k] ?: marker];
  return a;
}
- (BOOL)isEqualToDictionary:(NSDictionary *)other {
  if (self == other) return YES;
  if (!other || [other count] != [self count]) return NO;
  for (id k in self) {
    id a = [self objectForKey:k], b = [other objectForKey:k];
    if (a != b && ![a isEqual:b]) return NO;
  }
  return YES;
}
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[NSDictionary class]] && [self isEqualToDictionary:other]);
}
- (NSUInteger)hash { return [self count]; }
- (NSString *)description { return [self descriptionWithLocale:nil indent:0]; }
- (NSString *)descriptionInStringsFileFormat {
  APXBuf b = {0};
  for (id k in self)
    APXBufStr(&b, [NSString stringWithFormat:@"%@ = %@;\n", APXNestedDescription(k, nil, 0),
                                             APXNestedDescription([self objectForKey:k], nil, 0)]);
  return APXBufString(&b);
}
- (NSString *)descriptionWithLocale:(id)locale { return [self descriptionWithLocale:locale indent:0]; }
// Keys that compare with each other are sorted, as iOS prints them.
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level {
  NSArray *keys = [self allKeys];
  BOOL sortable = YES;
  for (id k in keys) if (![k isKindOfClass:[NSString class]]) sortable = NO;
  if (sortable) keys = [keys sortedArrayUsingSelector:@selector(compare:)];
  APXBuf b = {0};
  NSString *tab = [@"" stringByPaddingToLength:level * 4 withString:@" " startingAtIndex:0];
  APXBufStr(&b, tab);
  APXBufAscii(&b, "{\n", 2);
  for (id k in keys) {
    APXBufStr(&b, tab);
    APXBufAscii(&b, "    ", 4);
    APXBufStr(&b, APXNestedDescription(k, locale, level + 1));
    APXBufAscii(&b, " = ", 3);
    id v = [self objectForKey:k];
    APXBufStr(&b, APXNestedDescription(v, locale, level + 1));
    APXBufAscii(&b, ";\n", 2);
  }
  APXBufStr(&b, tab);
  APXBufAscii(&b, "}", 1);
  return APXBufString(&b);
}
- (void)enumerateKeysAndObjectsUsingBlock:(void(NS_NOESCAPE ^)(id, id, BOOL *))block {
  BOOL stop = NO;
  for (id k in self) { block(k, [self objectForKey:k], &stop); if (stop) break; }
}
- (void)enumerateKeysAndObjectsWithOptions:(NSEnumerationOptions)opts
                                usingBlock:(void(NS_NOESCAPE ^)(id, id, BOOL *))block {
  [self enumerateKeysAndObjectsUsingBlock:block];
}
- (NSArray *)keysSortedByValueUsingSelector:(SEL)sel {
  return [[self allKeys] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
    return (NSComparisonResult)((NSInteger(*)(id, SEL, id))objc_msgSend)([self objectForKey:a], sel,
                                                                         [self objectForKey:b]);
  }];
}
- (NSArray *)keysSortedByValueUsingComparator:(NSComparator NS_NOESCAPE)c {
  return [[self allKeys] sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
    return c([self objectForKey:a], [self objectForKey:b]);
  }];
}
- (NSArray *)keysSortedByValueWithOptions:(NSSortOptions)opts usingComparator:(NSComparator NS_NOESCAPE)c {
  return [self keysSortedByValueUsingComparator:c];
}
- (NSSet *)keysOfEntriesPassingTest:(BOOL(NS_NOESCAPE ^)(id, id, BOOL *))test {
  NSMutableSet *s = [NSMutableSet set];
  BOOL stop = NO;
  for (id k in self) { if (test(k, [self objectForKey:k], &stop)) [s addObject:k]; if (stop) break; }
  return s;
}
- (NSSet *)keysOfEntriesWithOptions:(NSEnumerationOptions)opts passingTest:(BOOL(NS_NOESCAPE ^)(id, id, BOOL *))test {
  return [self keysOfEntriesPassingTest:test];
}
@end

@implementation NSMutableDictionary
+ (id)allocWithZone:(NSZone *)zone {
  return class_createInstance(self == [NSMutableDictionary class] ? [__NSDictionaryM class] : self, 0);
}
- (id)init { return [super init]; }
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
- (id)initWithCoder:(NSCoder *)c { return [super initWithCoder:c]; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects
              forKeys:(const id<NSCopying> __unsafe_unretained[])keys
                count:(NSUInteger)n {
  if ((self = [self init])) for (NSUInteger i = 0; i < n; i++) [self setObject:objects[i] forKey:keys[i]];
  return self;
}
- (void)setObject:(id)o forKey:(id)key ABSTRACT
- (void)removeObjectForKey:(id)key ABSTRACT
@end
@implementation NSMutableDictionary (NSExtendedMutableDictionary)
- (void)addEntriesFromDictionary:(NSDictionary *)other {
  if (other && ![other isKindOfClass:[NSDictionary class]])
    APXRaise(NSInvalidArgumentException, @"*** %@: dictionary argument is not an NSDictionary",
             APXMethodName(self, _cmd));
  if (other != self) for (id k in other) [self setObject:[other objectForKey:k] forKey:k];
}
- (void)removeAllObjects { for (id k in [self allKeys]) [self removeObjectForKey:k]; }
- (void)removeObjectsForKeys:(NSArray *)keys { for (id k in keys) [self removeObjectForKey:k]; }
- (void)setDictionary:(NSDictionary *)other {
  if (other == self) return;
  [self removeAllObjects];
  [self addEntriesFromDictionary:other];
}
- (void)setObject:(id)o forKeyedSubscript:(id)key {
  if (o) [self setObject:o forKey:key];
  else [self removeObjectForKey:key];
}
+ (id)dictionaryWithCapacity:(NSUInteger)n { return [[[self alloc] initWithCapacity:n] autorelease]; }
- (id)initWithContentsOfFile:(NSString *)path {
  NSDictionary *d = plist_file([NSData dataWithContentsOfFile:path], YES, NULL);
  if (!d) { [self release]; return nil; }
  return [self initWithDictionary:d];
}
- (id)initWithContentsOfURL:(NSURL *)url { return [self initWithContentsOfFile:[url path]]; }
+ (id)dictionaryWithContentsOfFile:(NSString *)path { return [[[self alloc] initWithContentsOfFile:path] autorelease]; }
+ (id)dictionaryWithContentsOfURL:(NSURL *)url { return [[[self alloc] initWithContentsOfURL:url] autorelease]; }
+ (id)dictionaryWithSharedKeySet:(id)keys { return [self dictionary]; }
@end

// ---- Text of an object inside another ----
static BOOL plain(const APXStr *s) {
  for (NSUInteger i = 0; i < s->n; i++) {
    unichar c = APXAt(s, i);
    if (!((c | 32) >= 'a' && (c | 32) <= 'z') && !(c >= '0' && c <= '9')) return NO;
  }
  return s->n > 0;
}
NSString *APXNestedDescription(id o, id locale, NSUInteger level) {
  // With its own indentation, though it follows something on the line: "key =     {", as on iOS.
  if ([o isKindOfClass:[NSArray class]] || [o isKindOfClass:[NSDictionary class]])
    return [o descriptionWithLocale:locale indent:level];
  NSString *text = [o respondsToSelector:@selector(descriptionWithLocale:)] && locale ? [o descriptionWithLocale:locale]
                                                                                     : [o description];
  APXStr s = APXStrOpen(text);
  if (plain(&s)) { APXStrClose(&s); return text; }
  APXBuf b = {0};
  APXBufAscii(&b, "\"", 1);
  for (NSUInteger i = 0; i < s.n; i++) {
    unichar c = APXAt(&s, i);
    char t[8];
    if (c == '"' || c == '\\') { t[0] = '\\'; t[1] = (char)c; APXBufAscii(&b, t, 2); }
    else if (c == '\n') APXBufAscii(&b, "\\n", 2);
    else if (c == '\t') APXBufAscii(&b, "\\t", 2);
    else if (c == '\r') APXBufAscii(&b, "\\r", 2);
    else if (c < 32 || c == 127) APXBufAscii(&b, t, (NSUInteger)snprintf(t, sizeof t, "\\%03o", c));
    else if (c < 128) { t[0] = (char)c; APXBufAscii(&b, t, 1); }
    else APXBufAscii(&b, t, (NSUInteger)snprintf(t, sizeof t, "\\U%04x", c));
  }
  APXBufAscii(&b, "\"", 1);
  APXStrClose(&s);
  return APXBufString(&b);
}

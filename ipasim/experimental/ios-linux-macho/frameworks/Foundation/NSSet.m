// NSSet, NSMutableSet, NSCountedSet, NSOrderedSet. APX_NO_ARC
#import "APXTable.h"
#include <objc/message.h>

extern NSEnumerator *APXTableEnumerator(id owner, APXTable *t, BOOL values);
@interface __NSSetI : NSSet {
  @package
  APXTable _t;
}
@end
@interface __NSSetM : NSMutableSet {
  @package
  APXTable _t;
}
@end
@interface __NSPlaceholderSet : NSSet
@end
extern const char placeholder_class[] __asm__("_OBJC_CLASS_$___NSPlaceholderSet");
static struct { const void *isa; } placeholder = {placeholder_class};
#define ABSTRACT \
  { APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd)); }

static void add(APXTable *t, id o) {
  NSUInteger h = [o hash];
  if (!APXTableFind(t, o, h)) APXTableAdd(t, [o retain], h, nil);
}
static id make(const id __unsafe_unretained *objects, NSUInteger n) {
  __NSSetI *s = class_createInstance([__NSSetI class], 0);
  APXTableReserve(&s->_t, n);
  for (NSUInteger i = 0; i < n; i++) {
    if (!objects[i])
      APXRaise(NSInvalidArgumentException,
               @"*** -[__NSPlaceholderSet initWithObjects:count:]: attempt to insert nil object from "
                "objects[%lu]",
               (unsigned long)i);
    add(&s->_t, objects[i]);
  }
  return s;
}
// Not inline: with the loop's buffer on its stack, allObjects would not end in a tail call, and its caller not have the array without the pool.
__attribute__((noinline)) static NSUInteger gather(NSSet *s, id __unsafe_unretained *items, NSUInteger n) {
  NSUInteger i = 0;
  for (id o in s) if (i < n) items[i++] = o;
  return i;
}
@implementation __NSPlaceholderSet
+ (void)load { apx_class_set_immortal(self); }
- (id)init { return make(NULL, 0); }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n { return make(objects, n); }
- (NSUInteger)count { return 0; }
@end

#define STORED \
  - (void)dealloc { \
    APX_EACH(&_t, e) [e->key release]; \
    APXTableFree(&_t); \
    [super dealloc]; \
  } \
  - (NSUInteger)count { return _t.live; } \
  - (id)member:(id)o { \
    if (!o || !_t.live) return nil; \
    APXEntry *e = APXTableFind(&_t, o, [o hash]); \
    return e ? e->key : nil; \
  } \
  - (NSEnumerator *)objectEnumerator { return APXTableEnumerator(self, &_t, NO); } \
  - (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained[])b \
                                      count:(NSUInteger)n { return APXTableEnumerate(&_t, s, b, n); }
@implementation __NSSetI
STORED
- (id)copyWithZone:(NSZone *)zone { return [self retain]; }
@end
@implementation __NSSetM
STORED
- (id)init { return self; }
- (id)initWithCapacity:(NSUInteger)n { return self; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n {
  for (NSUInteger i = 0; i < n; i++) [self addObject:objects[i]];
  return self;
}
- (void)addObject:(id)o {
  if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil", APXMethodName(self, _cmd));
  add(&_t, o);
}
- (void)removeObject:(id)o {
  if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil", APXMethodName(self, _cmd));
  APXEntry *e = APXTableFind(&_t, o, [o hash]);
  if (!e) return;
  id old = e->key;
  APXTableRemove(&_t, e);
  [old release];
}
- (void)removeAllObjects {
  APXTable old = _t;
  _t = (APXTable){.mutations = old.mutations + 1};
  APX_EACH(&old, e) [e->key release];
  APXTableFree(&old);
}
@end

@implementation NSSet
+ (id)allocWithZone:(NSZone *)zone { return self == [NSSet class] ? (id)&placeholder : class_createInstance(self, 0); }
- (id)init { return [super init]; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n { return [super init]; }
- (NSUInteger)count ABSTRACT
- (id)member:(id)o ABSTRACT
- (NSEnumerator *)objectEnumerator ABSTRACT
- (id)copyWithZone:(NSZone *)zone {
  NSUInteger n = [self count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  NSSet *s = make(items, gather(self, items, n));  // no array of them all, which would keep them until a pool empties
  free(items);
  return s;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableSet alloc] initWithSet:self]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  if (!s->state) s->extra[0] = (unsigned long)[self objectEnumerator];
  return [(NSEnumerator *)s->extra[0] countByEnumeratingWithState:s objects:b count:n];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (Class)classForCoder { return [self isKindOfClass:[NSMutableSet class]] ? [NSMutableSet class] : [NSSet class]; }
- (id)initWithCoder:(NSCoder *)c {
  return [self initWithArray:[c decodeObjectForKey:@"NS.objects"] ?: [NSArray array]];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[self allObjects] forKey:@"NS.objects"]; }
@end

@implementation NSSet (NSSetCreation)
#define VARARGS(first, list, count, body) \
  NSUInteger count = 0; \
  va_list args; \
  va_start(args, first); \
  for (id o = first; o; o = va_arg(args, id)) count++; \
  va_end(args); \
  id __unsafe_unretained *list = malloc((count + 1) * sizeof(id)); \
  NSUInteger filled = 0; \
  va_start(args, first); \
  for (id o = first; o; o = va_arg(args, id)) list[filled++] = o; \
  va_end(args); \
  body; \
  free(list)
+ (id)set { return [[[self alloc] init] autorelease]; }
+ (id)setWithObject:(id)o { return [[[self alloc] initWithObjects:&o count:1] autorelease]; }
+ (id)setWithObjects:(const id __unsafe_unretained[])o count:(NSUInteger)n {
  return [[[self alloc] initWithObjects:o count:n] autorelease];
}
+ (id)setWithObjects:(id)first, ... {
  id s;
  VARARGS(first, list, n, s = [[self alloc] initWithObjects:list count:n]);
  return [s autorelease];
}
- (id)initWithObjects:(id)first, ... {
  VARARGS(first, list, n, self = [self initWithObjects:list count:n]);
  return self;
}
+ (id)setWithSet:(NSSet *)s { return [[[self alloc] initWithSet:s] autorelease]; }
+ (id)setWithArray:(NSArray *)a { return [[[self alloc] initWithArray:a] autorelease]; }
- (id)initWithSet:(NSSet *)s {
  NSUInteger n = [s count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  self = [self initWithObjects:items count:gather(s, items, n)];
  free(items);
  return self;
}
- (id)initWithSet:(NSSet *)s copyItems:(BOOL)copy {
  return [self initWithArray:[[[NSArray alloc] initWithArray:[s allObjects] copyItems:copy] autorelease]];
}
- (id)initWithArray:(NSArray *)a {
  NSUInteger n = [a count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  if (n) [a getObjects:items range:NSMakeRange(0, n)];
  self = [self initWithObjects:items count:n];
  free(items);
  return self;
}
@end

@implementation NSSet (NSExtendedSet)
- (NSArray *)allObjects {
  NSUInteger n = [self count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  NSArray *a = [[NSArray alloc] initWithObjects:items count:gather(self, items, n)];
  free(items);
  return objc_autoreleaseReturnValue(a);
}
// Below: old, and what Swift's Set calls to go through an NSSet.
- (void)getObjects:(id __unsafe_unretained[])out { [self getObjects:out count:[self count]]; }
- (void)getObjects:(id __unsafe_unretained[])out count:(NSUInteger)n {
  NSUInteger i = 0;
  if (n) for (id o in self) { out[i++] = o; if (i == n) break; }
}
- (id)anyObject { for (id o in self) return o; return nil; }
- (BOOL)containsObject:(id)o { return [self member:o] != nil; }
- (NSString *)description { return [self descriptionWithLocale:nil]; }
- (NSString *)descriptionWithLocale:(id)locale {
  APXBuf b = {0};
  APXBufAscii(&b, "{(\n", 3);
  NSUInteger i = 0, n = [self count];
  for (id o in self) {
    APXBufAscii(&b, "    ", 4);
    APXBufStr(&b, APXNestedDescription(o, locale, 1));
    APXBufAscii(&b, ",\n", ++i < n ? 2 : 0);
    if (i == n) APXBufAscii(&b, "\n", 1);
  }
  APXBufAscii(&b, ")}", 2);
  return APXBufString(&b);
}
- (BOOL)intersectsSet:(NSSet *)other { for (id o in self) if ([other containsObject:o]) return YES; return NO; }
- (BOOL)isEqualToSet:(NSSet *)other {
  return self == other || (other && [self count] == [other count] && [self isSubsetOfSet:other]);
}
- (BOOL)isSubsetOfSet:(NSSet *)other {
  if ([self count] > [other count]) return NO;
  for (id o in self) if (![other containsObject:o]) return NO;
  return YES;
}
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[NSSet class]] && [self isEqualToSet:other]);
}
- (NSUInteger)hash { return [self count]; }
- (void)makeObjectsPerformSelector:(SEL)sel { [[self allObjects] makeObjectsPerformSelector:sel]; }
- (void)makeObjectsPerformSelector:(SEL)sel withObject:(id)a {
  [[self allObjects] makeObjectsPerformSelector:sel withObject:a];
}
- (NSSet *)setByAddingObject:(id)o { return [NSSet setWithArray:[[self allObjects] arrayByAddingObject:o]]; }
- (NSSet *)setByAddingObjectsFromSet:(NSSet *)s { return [self setByAddingObjectsFromArray:[s allObjects]]; }
- (NSSet *)setByAddingObjectsFromArray:(NSArray *)a {
  return [NSSet setWithArray:[[self allObjects] arrayByAddingObjectsFromArray:a]];
}
- (void)enumerateObjectsUsingBlock:(void(NS_NOESCAPE ^)(id, BOOL *))block {
  BOOL stop = NO;
  // A subclass can supply an autoreleased enumerator which owns all its
  // elements. Keep it through the traversal, including early exit, then drain it.
  @autoreleasepool {
    for (id o in self) { block(o, &stop); if (stop) break; }
  }
}
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)opts usingBlock:(void(NS_NOESCAPE ^)(id, BOOL *))block {
  [self enumerateObjectsUsingBlock:block];
}
- (NSSet *)objectsPassingTest:(BOOL(NS_NOESCAPE ^)(id, BOOL *))test {
  NSMutableSet *s = [NSMutableSet set];
  BOOL stop = NO;
  for (id o in self) { if (test(o, &stop)) [s addObject:o]; if (stop) break; }
  return s;
}
- (NSSet *)objectsWithOptions:(NSEnumerationOptions)opts passingTest:(BOOL(NS_NOESCAPE ^)(id, BOOL *))test {
  return [self objectsPassingTest:test];
}
@end

@implementation NSMutableSet
+ (id)allocWithZone:(NSZone *)zone {
  return class_createInstance(self == [NSMutableSet class] ? [__NSSetM class] : self, 0);
}
- (id)init { return [super init]; }
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
- (id)initWithCoder:(NSCoder *)c { return [super initWithCoder:c]; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n {
  if ((self = [self init])) for (NSUInteger i = 0; i < n; i++) [self addObject:objects[i]];
  return self;
}
- (void)addObject:(id)o ABSTRACT
- (void)removeObject:(id)o ABSTRACT
@end
@implementation NSMutableSet (NSExtendedMutableSet)
+ (id)setWithCapacity:(NSUInteger)n { return [[[self alloc] initWithCapacity:n] autorelease]; }
- (void)addObjectsFromArray:(NSArray *)a { for (id o in a) [self addObject:o]; }
- (void)intersectSet:(NSSet *)other {
  for (id o in [self allObjects])
    if (![other containsObject:o]) [self removeObject:o];
}
- (void)minusSet:(NSSet *)other { for (id o in [other allObjects]) [self removeObject:o]; }
- (void)removeAllObjects { for (id o in [self allObjects]) [self removeObject:o]; }
- (void)unionSet:(NSSet *)other { for (id o in [other allObjects]) [self addObject:o]; }
- (void)setSet:(NSSet *)other {
  if (other == self) return;
  NSArray *all = [other allObjects];
  [self removeAllObjects];
  [self addObjectsFromArray:all];
}
@end

// Its counts are the values of the table, as plain integers.
@implementation NSCountedSet {
  APXTable _t;
}
STORED
- (id)init { return [super init]; }
- (id)initWithCapacity:(NSUInteger)n { return [super init]; }
- (id)initWithArray:(NSArray *)a {
  if ((self = [self init])) for (id o in a) [self addObject:o];
  return self;
}
- (id)initWithSet:(NSSet *)s {
  if (!(self = [self init])) return nil;
  for (id o in s) {
    NSUInteger n = [s isKindOfClass:[NSCountedSet class]] ? [(NSCountedSet *)s countForObject:o] : 1;
    while (n--) [self addObject:o];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return [[NSCountedSet alloc] initWithSet:self]; }
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSCountedSet alloc] initWithSet:self]; }
- (Class)classForCoder { return [NSCountedSet class]; }
- (void)encodeWithCoder:(NSCoder *)c {
  NSUInteger i = 0;
  [c encodeInt64:(int64_t)[self count] forKey:@"NS.count"];
  for (id o in self) {
    [c encodeObject:o forKey:[NSString stringWithFormat:@"NS.object%lu", (unsigned long)i]];
    [c encodeInt64:(int64_t)[self countForObject:o]
            forKey:[NSString stringWithFormat:@"NS.count%lu", (unsigned long)i++]];
  }
}
- (id)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  int64_t n = [c decodeInt64ForKey:@"NS.count"];
  for (int64_t i = 0; i < n; i++) {
    id o = [c decodeObjectForKey:[NSString stringWithFormat:@"NS.object%lld", i]];
    if (!o) break;  // damaged
    [self addObject:o];
    int64_t times = [c decodeInt64ForKey:[NSString stringWithFormat:@"NS.count%lld", i]];
    if (times > 1) APXTableFind(&_t, o, [o hash])->value = (id)(void *)(uintptr_t)times;
  }
  return self;
}
- (NSUInteger)countForObject:(id)o {
  APXEntry *e = o ? APXTableFind(&_t, o, [o hash]) : NULL;
  return e ? (NSUInteger)(uintptr_t)(void *)e->value : 0;
}
- (void)addObject:(id)o {
  if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil", APXMethodName(self, _cmd));
  NSUInteger h = [o hash];
  APXEntry *e = APXTableFind(&_t, o, h);
  if (!e) e = APXTableAdd(&_t, [o retain], h, nil);
  e->value = (id)(void *)((uintptr_t)(void *)e->value + 1);
}
- (void)removeObject:(id)o {
  APXEntry *e = o ? APXTableFind(&_t, o, [o hash]) : NULL;
  if (!e) return;
  uintptr_t n = (uintptr_t)(void *)e->value - 1;
  e->value = (id)(void *)n;
  if (n) return;
  id old = e->key;
  e->value = nil;
  APXTableRemove(&_t, e);
  [old release];
}
- (void)removeAllObjects { for (id o in [self allObjects]) while ([self countForObject:o]) [self removeObject:o]; }
- (BOOL)isEqualToSet:(NSSet *)other {
  if (![super isEqualToSet:other]) return NO;
  if ([other isKindOfClass:[NSCountedSet class]])
    for (id o in self) if ([self countForObject:o] != [(NSCountedSet *)other countForObject:o]) return NO;
  return YES;
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithString:@"{(\n"];
  NSUInteger i = 0, n = [self count];
  for (id o in self)
    [s appendFormat:@"    %@ [%lu]%s\n", APXNestedDescription(o, nil, 1), [self countForObject:o], ++i < n ? "," : ""];
  [s appendString:@")}"];
  return s;
}
@end

// ---- NSOrderedSet: an array for the order, a set for finding ----
@implementation NSOrderedSet {
  @package
  NSMutableArray *_order;
  NSMutableSet *_members;
}
- (id)init {
  if ((self = [super init])) {
    _order = [[NSMutableArray alloc] init];
    _members = [[NSMutableSet alloc] init];
  }
  return self;
}
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n {
  if (!(self = [self init])) return nil;
  for (NSUInteger i = 0; i < n; i++) {
    if (!objects[i])
      APXRaise(NSInvalidArgumentException, @"*** %@: attempt to insert nil object from objects[%lu]",
               APXMethodName(self, _cmd), (unsigned long)i);
    if ([_members containsObject:objects[i]]) continue;
    [_members addObject:objects[i]];
    [_order addObject:objects[i]];
  }
  return self;
}
- (void)_apxKeepOrder:(NSMutableArray *)order members:(NSMutableSet *)members {
  [_order autorelease];
  [_members autorelease];
  _order = [order retain];
  _members = [members retain];
}
- (void)dealloc { [_order release]; [_members release]; [super dealloc]; }
- (NSUInteger)count { return [_order count]; }
- (id)objectAtIndex:(NSUInteger)i {
  if (i >= [_order count])
    APXRaise(NSRangeException, @"*** %@: index %lu beyond bounds [0 .. %ld]", APXMethodName(self, _cmd),
             (unsigned long)i, (long)[_order count] - 1);
  return [_order objectAtIndex:i];
}
- (NSUInteger)indexOfObject:(id)o { return [_members containsObject:o] ? [_order indexOfObject:o] : NSNotFound; }
- (id)copyWithZone:(NSZone *)zone {
  return [self isMemberOfClass:[NSOrderedSet class]] ? [self retain] : [[NSOrderedSet alloc] initWithArray:_order];
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableOrderedSet alloc] initWithArray:_order]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return [_order countByEnumeratingWithState:s objects:b count:n];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)initWithCoder:(NSCoder *)c {
  return [self initWithArray:[c decodeObjectForKey:@"NS.objects"] ?: [NSArray array]];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:_order forKey:@"NS.objects"]; }
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[NSOrderedSet class]] && [self isEqualToOrderedSet:other]);
}
- (NSUInteger)hash { return [self count]; }
@end

@implementation NSOrderedSet (NSOrderedSetCreation)
+ (id)orderedSet { return [[[self alloc] init] autorelease]; }
+ (id)orderedSetWithObject:(id)o { return [[[self alloc] initWithObjects:&o count:1] autorelease]; }
+ (id)orderedSetWithObjects:(const id __unsafe_unretained[])o count:(NSUInteger)n {
  return [[[self alloc] initWithObjects:o count:n] autorelease];
}
+ (id)orderedSetWithObjects:(id)first, ... {
  id s;
  VARARGS(first, list, n, s = [[self alloc] initWithObjects:list count:n]);
  return [s autorelease];
}
+ (id)orderedSetWithOrderedSet:(NSOrderedSet *)s { return [[[self alloc] initWithOrderedSet:s] autorelease]; }
+ (id)orderedSetWithArray:(NSArray *)a { return [[[self alloc] initWithArray:a] autorelease]; }
+ (id)orderedSetWithSet:(NSSet *)s { return [[[self alloc] initWithSet:s] autorelease]; }
- (id)initWithObject:(id)o { return [self initWithObjects:&o count:1]; }
- (id)initWithObjects:(id)first, ... {
  VARARGS(first, list, n, self = [self initWithObjects:list count:n]);
  return self;
}
- (id)initWithOrderedSet:(NSOrderedSet *)s { return [self initWithArray:[s array]]; }
- (id)initWithSet:(NSSet *)s { return [self initWithArray:[s allObjects]]; }
- (id)initWithArray:(NSArray *)a {
  NSUInteger n = [a count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  if (n) [a getObjects:items range:NSMakeRange(0, n)];
  self = [self initWithObjects:items count:n];
  free(items);
  return self;
}
@end

@implementation NSOrderedSet (NSExtendedOrderedSet)
- (void)getObjects:(id __unsafe_unretained[])out range:(NSRange)r { [_order getObjects:out range:r]; }
- (NSArray *)objectsAtIndexes:(NSIndexSet *)set { return [_order objectsAtIndexes:set]; }
- (id)firstObject { return [_order firstObject]; }
- (id)lastObject { return [_order lastObject]; }
- (BOOL)isEqualToOrderedSet:(NSOrderedSet *)other { return other && [_order isEqualToArray:other->_order]; }
- (BOOL)containsObject:(id)o { return [_members containsObject:o]; }
- (BOOL)intersectsOrderedSet:(NSOrderedSet *)other { return other && [_members intersectsSet:other->_members]; }
- (BOOL)intersectsSet:(NSSet *)s { return [_members intersectsSet:s]; }
- (BOOL)isSubsetOfOrderedSet:(NSOrderedSet *)other {  // in the same order, not only the same members
  NSUInteger last = 0;
  for (id o in _order) {
    NSUInteger i = [other indexOfObject:o];
    if (i == NSNotFound || i < last) return NO;
    last = i;
  }
  return YES;
}
- (BOOL)isSubsetOfSet:(NSSet *)s { return [_members isSubsetOfSet:s]; }
- (id)objectAtIndexedSubscript:(NSUInteger)i { return [self objectAtIndex:i]; }
- (NSEnumerator *)objectEnumerator { return [_order objectEnumerator]; }
- (NSEnumerator *)reverseObjectEnumerator { return [_order reverseObjectEnumerator]; }
- (NSOrderedSet *)reversedOrderedSet {
  return [NSOrderedSet orderedSetWithArray:[[_order reverseObjectEnumerator] allObjects]];
}
- (NSArray *)array { return [[_order copy] autorelease]; }
- (NSSet *)set { return [[_members copy] autorelease]; }
- (void)enumerateObjectsUsingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {
  [_order enumerateObjectsUsingBlock:block];
}
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)opts
                         usingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {
  [_order enumerateObjectsWithOptions:opts usingBlock:block];
}
- (NSUInteger)indexOfObjectPassingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  return [_order indexOfObjectPassingTest:test];
}
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  return [_order indexesOfObjectsPassingTest:test];
}
- (NSArray *)sortedArrayUsingComparator:(NSComparator NS_NOESCAPE)c { return [_order sortedArrayUsingComparator:c]; }
- (NSString *)description {
  NSString *s = [_order description];
  return [NSString stringWithFormat:@"{%@}", s];
}
@end

@implementation NSMutableOrderedSet
- (id)init { return [super init]; }
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
- (id)initWithCoder:(NSCoder *)c { return [super initWithCoder:c]; }
#define NEEDED(o) \
  if (!(o)) APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil", APXMethodName(self, _cmd))
#define BOUND(i, n) \
  if ((i) >= (n)) APXRaise(NSRangeException, @"*** %@: index %lu beyond bounds [0 .. %ld]", APXMethodName(self, _cmd), \
                           (unsigned long)(i), (long)(n) - 1)
- (void)insertObject:(id)o atIndex:(NSUInteger)i {
  NEEDED(o);
  BOUND(i, [_order count] + 1);
  if ([_members containsObject:o]) return;
  [_members addObject:o];
  [_order insertObject:o atIndex:i];
}
- (void)removeObjectAtIndex:(NSUInteger)i {
  BOUND(i, [_order count]);
  [_members removeObject:[_order objectAtIndex:i]];
  [_order removeObjectAtIndex:i];
}
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)o {
  NEEDED(o);
  BOUND(i, [_order count]);
  if ([_members containsObject:o] && ![[_order objectAtIndex:i] isEqual:o]) return;
  [_members removeObject:[_order objectAtIndex:i]];
  [_members addObject:o];
  [_order replaceObjectAtIndex:i withObject:o];
}
@end
@implementation NSMutableOrderedSet (NSExtendedMutableOrderedSet)
+ (id)orderedSetWithCapacity:(NSUInteger)n { return [[[self alloc] initWithCapacity:n] autorelease]; }
- (void)addObject:(id)o { [self insertObject:o atIndex:[self count]]; }
- (void)addObjects:(const id __unsafe_unretained[])o count:(NSUInteger)n {
  for (NSUInteger i = 0; i < n; i++) [self addObject:o[i]];
}
- (void)addObjectsFromArray:(NSArray *)a { for (id o in a) [self addObject:o]; }
- (void)exchangeObjectAtIndex:(NSUInteger)i withObjectAtIndex:(NSUInteger)j {
  [_order exchangeObjectAtIndex:i withObjectAtIndex:j];
}
- (void)moveObjectsAtIndexes:(NSIndexSet *)set toIndex:(NSUInteger)to {
  NSArray *moved = [_order objectsAtIndexes:set];
  [_order removeObjectsAtIndexes:set];
  [_order replaceObjectsInRange:NSMakeRange(to, 0) withObjectsFromArray:moved];
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)set {
  NSUInteger i = [set firstIndex];
  for (id o in objects) {
    [self insertObject:o atIndex:i];
    i = [set indexGreaterThanIndex:i];
  }
}
- (void)setObject:(id)o atIndex:(NSUInteger)i {
  if (i == [self count]) [self addObject:o];
  else [self replaceObjectAtIndex:i withObject:o];
}
- (void)setObject:(id)o atIndexedSubscript:(NSUInteger)i { [self setObject:o atIndex:i]; }
- (void)removeObjectsInRange:(NSRange)r {
  for (id o in [_order subarrayWithRange:r]) [_members removeObject:o];
  [_order removeObjectsInRange:r];
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)set {
  for (id o in [_order objectsAtIndexes:set]) [_members removeObject:o];
  [_order removeObjectsAtIndexes:set];
}
- (void)removeAllObjects { [_order removeAllObjects]; [_members removeAllObjects]; }
- (void)removeObject:(id)o {
  if (!o || ![_members containsObject:o]) return;
  [_order removeObjectAtIndex:[_order indexOfObject:o]];
  [_members removeObject:o];
}
- (void)removeObjectsInArray:(NSArray *)a { for (id o in a) [self removeObject:o]; }
- (void)intersectOrderedSet:(NSOrderedSet *)other { [self intersectSet:[other set]]; }
- (void)minusOrderedSet:(NSOrderedSet *)other { [self removeObjectsInArray:[other array]]; }
- (void)unionOrderedSet:(NSOrderedSet *)other { [self addObjectsFromArray:[other array]]; }
- (void)intersectSet:(NSSet *)other { for (id o in [self array]) if (![other containsObject:o]) [self removeObject:o]; }
- (void)minusSet:(NSSet *)other { [self removeObjectsInArray:[other allObjects]]; }
- (void)unionSet:(NSSet *)other { [self addObjectsFromArray:[other allObjects]]; }
- (void)sortUsingComparator:(NSComparator NS_NOESCAPE)c { [_order sortUsingComparator:c]; }
@end

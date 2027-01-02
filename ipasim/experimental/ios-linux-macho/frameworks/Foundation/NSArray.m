// NSArray, NSMutableArray, NSEnumerator. APX_NO_ARC
#import "Foundation_Private.h"
#include <objc/message.h>

@interface __NSArrayI : NSArray {  // its objects follow in the same allocation
  @package
  NSUInteger _count;
  id *_items;
}
@end
@interface __NSSingleObjectArrayI : NSArray {  // one of a single object, which has a class of its own on iOS
  @package
  NSUInteger _count;
  id *_items;
}
@end
@interface __NSArrayM : NSMutableArray {
  @package
  NSUInteger _count;
  id *_items;  // into _room
  id *_room;
  NSUInteger _capacity;
  unsigned long _mutations;
}
@end
@interface NSConstantArray : NSArray {  // what clang emits for @[...] of constants
  @package
  uint64_t _count;
  id *_items;
}
@end
@interface __NSPlaceholderArray : NSArray
@end
extern const char placeholder_class[] __asm__("_OBJC_CLASS_$___NSPlaceholderArray");
extern const char array_i[] __asm__("_OBJC_CLASS_$___NSArrayI");
extern const char array_1[] __asm__("_OBJC_CLASS_$___NSSingleObjectArrayI");
extern const char array_m[] __asm__("_OBJC_CLASS_$___NSArrayM");
extern const char array_c[] __asm__("_OBJC_CLASS_$_NSConstantArray");
extern const char empty_class[] __asm__("_OBJC_CLASS_$___NSArray0");
static struct { const void *isa; } placeholder = {placeholder_class};
@interface __NSArray0 : NSArray
@end
const struct APXEmptyArray { const void *isa; } __NSArray0__struct = {empty_class};  // what clang refers to for @[], from iOS 16 on
const id __NSArray0__ = (id)&__NSArray0__struct;                                     // and before

// The storage classes start alike: count, items.
typedef struct { const void *isa; NSUInteger count; id __unsafe_unretained *items; } Layout;
static id __unsafe_unretained *items_of(NSArray *a, NSUInteger *count) {  // NULL for an app's subclass
  const Layout *l = (const Layout *)a;
  *count = 0;
  if (!a) return NULL;
  if (l->isa != array_i && l->isa != array_1 && l->isa != array_m && l->isa != array_c) return NULL;
  *count = l->count;
  return l->items;
}
#define BEYOND(i, n) \
  if ((NSUInteger)(i) >= (NSUInteger)(n)) out_of_bounds(self, _cmd, (NSUInteger)(i), (NSUInteger)(n))
static void __attribute__((noreturn, cold)) out_of_bounds(id self, SEL cmd, NSUInteger i, NSUInteger n) {
  if (!n) APXRaise(NSRangeException, @"*** %@: index %lu beyond bounds for empty array", APXMethodName(self, cmd), i);
  APXRaise(NSRangeException, @"*** %@: index %lu beyond bounds [0 .. %lu]", APXMethodName(self, cmd), i, n - 1);
}
#define CHECK_RANGE(r, n)                                                                                             \
  if ((r).location > (n) || (r).length > (n) - (r).location)                                                          \
  APXRaise(NSRangeException, @"*** %@: range {%lu, %lu} extends beyond bounds [0 .. %ld]", APXMethodName(self, _cmd), \
           (unsigned long)(r).location, (unsigned long)(r).length, (long)(n) - 1)

static NSArray *make(const id __unsafe_unretained *objects, NSUInteger n) {
  if (!n) return (NSArray *)&__NSArray0__struct;
  __NSArrayI *a = class_createInstance(n == 1 ? [__NSSingleObjectArrayI class] : [__NSArrayI class], n * sizeof(id));
  a->_items = apx_extra_bytes(a);
  for (; a->_count < n; a->_count++) {
    if (!objects[a->_count])
      APXRaise(NSInvalidArgumentException,
               @"*** -[__NSPlaceholderArray initWithObjects:count:]: attempt to insert nil object "
                "from objects[%lu]",
               (unsigned long)a->_count);
    a->_items[a->_count] = [objects[a->_count] retain];
  }
  return a;
}

@implementation __NSPlaceholderArray
+ (void)load { apx_class_set_immortal(self); }
- (id)init { return (id)&__NSArray0__struct; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n { return (id)make(objects, n); }
- (NSUInteger)count { return 0; }
@end
@implementation __NSArray0
+ (void)load { apx_class_set_immortal(self); }
- (NSUInteger)count { return 0; }
- (id)objectAtIndex:(NSUInteger)i { out_of_bounds(self, _cmd, i, 0); }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return 0;
}
@end

#define STORED \
  - (NSUInteger)count { return _count; } \
  - (id)objectAtIndex:(NSUInteger)i { BEYOND(i, _count); return _items[i]; }
#define SUBSCRIPTED \
  - (id)objectAtIndexedSubscript:(NSUInteger)i { BEYOND(i, _count); return _items[i]; }
#define FIXED \
  - (id)copyWithZone:(NSZone *)zone { return [self retain]; } \
  - (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(id __unsafe_unretained[])b \
                                      count:(NSUInteger)n { \
    static unsigned long never; \
    if (s->state) return 0; \
    s->state = 1; \
    s->itemsPtr = _items; \
    s->mutationsPtr = &never; \
    return _count; \
  }
@implementation __NSArrayI
STORED SUBSCRIPTED FIXED
- (void)dealloc {
  for (NSUInteger i = 0; i < _count; i++) [_items[i] release];
  [super dealloc];
}
@end
@implementation __NSSingleObjectArrayI  // [] goes to its objectAtIndex:, which is where guards against crashes expect it
STORED FIXED
- (void)dealloc {
  [_items[0] release];
  [super dealloc];
}
@end
@implementation NSConstantArray
+ (void)load { apx_class_set_immortal(self); }
STORED SUBSCRIPTED FIXED
@end

@implementation __NSArrayM
STORED SUBSCRIPTED
- (id)init { return self; }
- (id)initWithCapacity:(NSUInteger)n {
  if (n > 1ul << 40)
    APXRaise(NSInvalidArgumentException, @"*** %@: capacity (%lu) is ridiculous", APXMethodName(self, _cmd), n);
  return self;
}
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n {
  if (!n) return self;
  _items = _room = malloc(n * sizeof(id));
  _capacity = n;
  for (; _count < n; _count++) {
    if (!objects[_count])
      APXRaise(NSInvalidArgumentException,
               @"*** -[__NSArrayM initWithObjects:count:]: attempt to insert nil object from "
                "objects[%lu]",
               (unsigned long)_count);
    _items[_count] = [objects[_count] retain];
  }
  return self;
}
- (void)dealloc {
  for (NSUInteger i = 0; i < _count; i++) [_items[i] release];
  free(_room);
  [super dealloc];
}
// Opens `n` slots at i. Room is left before the items when they are taken off the front, so a queue stays cheap.
static void open_gap(__NSArrayM *a, NSUInteger i, NSUInteger n) {
  NSUInteger front = (NSUInteger)(a->_items - a->_room);
  if (a->_items && i == 0 && front >= n) {
    a->_items -= n;
  } else if (front + a->_count + n <= a->_capacity) {
    memmove(a->_items + i + n, a->_items + i, (a->_count - i) * sizeof(id));
  } else {
    NSUInteger want = a->_count + n;
    if (front > a->_capacity / 2 && want <= a->_capacity) {
      memmove(a->_room, a->_items, i * sizeof(id));
      memmove(a->_room + i + n, a->_items + i, (a->_count - i) * sizeof(id));
    } else {
      NSUInteger cap = MAX(a->_capacity * 2, MAX(want, 4));
      id *room = malloc(cap * sizeof(id));
      if (!room) APXRaise(NSMallocException, @"*** out of memory for an array of %lu objects", (unsigned long)want);
      if (a->_count) {
        memcpy(room, a->_items, i * sizeof(id));
        memcpy(room + i + n, a->_items + i, (a->_count - i) * sizeof(id));
      }
      free(a->_room);
      a->_room = room;
      a->_capacity = cap;
    }
    a->_items = a->_room;
  }
  a->_count += n;
  a->_mutations++;
}
static void close_gap(__NSArrayM *a, NSUInteger i, NSUInteger n) {
  if (!i) a->_items += n;
  else memmove(a->_items + i, a->_items + i + n, (a->_count - i - n) * sizeof(id));
  a->_count -= n;
  if (!a->_count) a->_items = a->_room;
  a->_mutations++;
}
- (void)addObject:(id)o {
  if (!o) return [self insertObject:o atIndex:_count];  // which raises, or not: guards against crashes replace that one only
  [o retain];
  open_gap(self, _count, 1);
  _items[_count - 1] = o;
}
- (void)insertObject:(id)o atIndex:(NSUInteger)i {
  if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil", APXMethodName(self, _cmd));
  if (i > _count) out_of_bounds(self, _cmd, i, _count);
  [o retain];
  open_gap(self, i, 1);
  _items[i] = o;
}
- (void)removeObjectAtIndex:(NSUInteger)i {
  BEYOND(i, _count);
  id o = _items[i];
  close_gap(self, i, 1);
  [o release];
}
- (void)removeLastObject {
  if (!_count) return;  // iOS raises only for an index: an empty array's -removeLastObject is a no-op there
  [self removeObjectAtIndex:_count - 1];
}
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)o {
  if (!o) APXRaise(NSInvalidArgumentException, @"*** %@: object cannot be nil", APXMethodName(self, _cmd));
  BEYOND(i, _count);
  id old = _items[i];
  _items[i] = [o retain];
  _mutations++;
  [old release];
}
- (void)removeObjectsInRange:(NSRange)r {
  CHECK_RANGE(r, _count);
  if (!r.length) return;
  id *gone = malloc(r.length * sizeof(id));
  memcpy(gone, _items + r.location, r.length * sizeof(id));
  close_gap(self, r.location, r.length);
  for (NSUInteger i = 0; i < r.length; i++) [gone[i] release];
  free(gone);
}
- (void)removeAllObjects { [self removeObjectsInRange:NSMakeRange(0, _count)]; }
- (void)replaceObjectsInRange:(NSRange)r withObjectsFromArray:(NSArray *)other {
  CHECK_RANGE(r, _count);
  NSArray *from = [other copy];  // may be self
  NSUInteger n = [from count];
  [self removeObjectsInRange:r];
  if (n) {
    open_gap(self, r.location, n);
    [from getObjects:_items + r.location range:NSMakeRange(0, n)];
    for (NSUInteger i = 0; i < n; i++) [_items[r.location + i] retain];
  }
  [from release];
}
- (void)exchangeObjectAtIndex:(NSUInteger)i withObjectAtIndex:(NSUInteger)j {
  BEYOND(i, _count);
  BEYOND(j, _count);
  id o = _items[i];
  _items[i] = _items[j];
  _items[j] = o;
  _mutations++;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  if (s->state) return 0;
  s->state = 1;
  s->itemsPtr = _items;
  s->mutationsPtr = &_mutations;
  return _count;
}
@end

// ---- Sorting: a stable merge sort over a copy ----
typedef NSComparisonResult (^Order)(id, id);
static void merge_sort(id __unsafe_unretained *a, id __unsafe_unretained *t, NSUInteger n, Order order) {
  if (n < 9) {
    for (NSUInteger i = 1; i < n; i++) {
      id x = a[i];
      NSUInteger j = i;
      for (; j && order(a[j - 1], x) > 0; j--) a[j] = a[j - 1];
      a[j] = x;
    }
    return;
  }
  NSUInteger m = n / 2;
  merge_sort(a, t, m, order);
  merge_sort(a + m, t, n - m, order);
  if (order(a[m - 1], a[m]) <= 0) return;
  memcpy(t, a, m * sizeof *t);
  for (NSUInteger i = 0, j = m, k = 0; i < m;) a[k++] = j < n && order(t[i], a[j]) > 0 ? a[j++] : t[i++];
}
static NSArray *sorted(NSArray *a, Order order) {
  NSUInteger n = [a count];
  if (!n) return (NSArray *)&__NSArray0__struct;
  id __unsafe_unretained *items = malloc(n * 2 * sizeof(id));
  [a getObjects:items range:NSMakeRange(0, n)];
  merge_sort(items, items + n, n, order);
  NSArray *r = make(items, n);
  free(items);
  return [r autorelease];
}

// ---- Enumerators ----
@interface __NSArrayEnumerator : NSEnumerator {
  @package
  NSArray *_array;
  NSUInteger _next;
  BOOL _reverse;
}
@end
@implementation __NSArrayEnumerator
- (void)dealloc { [_array release]; [super dealloc]; }
- (id)nextObject {
  if (_reverse) return _next ? [_array objectAtIndex:--_next] : nil;
  return _next < [_array count] ? [_array objectAtIndex:_next++] : nil;
}
@end
@implementation NSEnumerator
- (id)nextObject {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (NSArray *)allObjects {
  NSMutableArray *all = [NSMutableArray array];
  for (id o; (o = [self nextObject]);) [all addObject:o];
  return all;
}
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  static unsigned long never;
  NSUInteger got = 0;
  for (id o; got < n && (o = [self nextObject]);) b[got++] = o;
  s->state = 1;
  s->itemsPtr = b;
  s->mutationsPtr = &never;
  return got;
}
@end

@implementation NSArray
+ (id)allocWithZone:(NSZone *)zone {
  return self == [NSArray class] ? (id)&placeholder : class_createInstance(self, 0);
}
- (id)init { return [super init]; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n { return [super init]; }
- (NSUInteger)count {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (id)objectAtIndex:(NSUInteger)i {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (id)copyWithZone:(NSZone *)zone {
  NSUInteger n = [self count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  [self getObjects:items range:NSMakeRange(0, n)];
  NSArray *a = make(items, n);
  free(items);
  return a;
}
- (id)mutableCopyWithZone:(NSZone *)zone { return [[NSMutableArray alloc] initWithArray:self]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  static unsigned long never;
  NSUInteger count = [self count], got = 0;
  for (; s->state < count && got < n; s->state++) b[got++] = [self objectAtIndex:s->state];
  s->itemsPtr = b;
  s->mutationsPtr = &never;
  return got;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (Class)classForCoder {
  return [self isKindOfClass:[NSMutableArray class]] ? [NSMutableArray class] : [NSArray class];
}
- (id)initWithCoder:(NSCoder *)c {
  return [self initWithArray:[c decodeObjectForKey:@"NS.objects"] ?: [NSArray array]];
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:self forKey:@"NS.objects"]; }
@end

@implementation NSArray (NSArrayCreation)
// Runs a method on the C array of a nil-terminated argument list.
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
+ (id)array { return [[[self alloc] init] autorelease]; }
+ (id)arrayWithObject:(id)o { return [[[self alloc] initWithObjects:&o count:1] autorelease]; }
+ (id)arrayWithObjects:(const id __unsafe_unretained[])o count:(NSUInteger)n {
  return [[[self alloc] initWithObjects:o count:n] autorelease];
}
+ (id)arrayWithObjects:(id)first, ... {
  id a;
  VARARGS(first, list, n, a = [[self alloc] initWithObjects:list count:n]);
  return [a autorelease];
}
- (id)initWithObjects:(id)first, ... {
  VARARGS(first, list, n, self = [self initWithObjects:list count:n]);
  return self;
}
+ (id)arrayWithArray:(NSArray *)a { return [[[self alloc] initWithArray:a] autorelease]; }
- (id)initWithArray:(NSArray *)a { return [self initWithArray:a copyItems:NO]; }
- (id)initWithArray:(NSArray *)a copyItems:(BOOL)copy {
  NSUInteger n;
  id __unsafe_unretained *items = items_of(a, &n), *own = NULL;
  if (!items || copy) {
    n = [a count];
    items = own = malloc((n + 1) * sizeof(id));
    [a getObjects:items range:NSMakeRange(0, n)];
  }
  if (copy) for (NSUInteger i = 0; i < n; i++) items[i] = [items[i] copyWithZone:nil];
  self = [self initWithObjects:items count:n];
  if (copy) for (NSUInteger i = 0; i < n; i++) [items[i] release];
  free(own);
  return self;
}
static id plist_file(NSData *data, Class wanted, BOOL mutable, NSError **error) {
  id p = data ? [NSPropertyListSerialization propertyListWithData:data
                                                          options:mutable ? NSPropertyListMutableContainers : 0
                                                           format:NULL
                                                            error:error] : nil;
  return [p isKindOfClass:wanted] ? p : nil;
}
- (id)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  NSArray *a = plist_file([NSData dataWithContentsOfURL:url options:0 error:error], [NSArray class], NO, error);
  if (!a) { [self release]; return nil; }
  return [self initWithArray:a];
}
- (id)initWithContentsOfURL:(NSURL *)url {
  if (!url) { [self release]; return nil; }
  return [self initWithContentsOfURL:url error:NULL];
}
- (id)initWithContentsOfFile:(NSString *)path {
  NSArray *a = plist_file([NSData dataWithContentsOfFile:path], [NSArray class], NO, NULL);
  if (!a) { [self release]; return nil; }
  return [self initWithArray:a];
}
+ (id)arrayWithContentsOfURL:(NSURL *)url error:(NSError **)e {
  return [[[self alloc] initWithContentsOfURL:url error:e] autorelease];
}
+ (id)arrayWithContentsOfFile:(NSString *)path { return [[[self alloc] initWithContentsOfFile:path] autorelease]; }
+ (id)arrayWithContentsOfURL:(NSURL *)url { return [[[self alloc] initWithContentsOfURL:url] autorelease]; }
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)atomically {
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:self format:NSPropertyListXMLFormat_v1_0 options:0
                                                          error:NULL];
  return d && [d writeToFile:path atomically:atomically];
}
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)atomically {
  return [self writeToFile:[url path] atomically:atomically];
}
@end

@implementation NSArray (NSExtendedArray)
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error {
  NSData *d = [NSPropertyListSerialization dataWithPropertyList:self format:NSPropertyListXMLFormat_v1_0 options:0
                                                          error:error];
  return d && [d writeToURL:url options:NSDataWritingAtomic error:error];
}
- (id)objectAtIndexedSubscript:(NSUInteger)i { return [self objectAtIndex:i]; }
- (id)firstObject { return [self count] ? [self objectAtIndex:0] : nil; }
- (id)lastObject { NSUInteger n = [self count]; return n ? [self objectAtIndex:n - 1] : nil; }
- (void)getObjects:(id __unsafe_unretained[])out { [self getObjects:out range:NSMakeRange(0, [self count])]; }
- (void)getObjects:(id __unsafe_unretained[])out range:(NSRange)r {
  NSUInteger n;
  id __unsafe_unretained *items = items_of(self, &n);
  if (!items) n = [self count];
  CHECK_RANGE(r, n);
  if (items) memcpy(out, items + r.location, r.length * sizeof(id));
  else for (NSUInteger i = 0; i < r.length; i++) out[i] = [self objectAtIndex:r.location + i];
}
- (NSArray *)arrayByAddingObject:(id)o {
  NSUInteger n = [self count];
  id __unsafe_unretained *items = malloc((n + 1) * sizeof(id));
  [self getObjects:items range:NSMakeRange(0, n)];
  items[n] = o;
  NSArray *a = make(items, n + 1);
  free(items);
  return [a autorelease];
}
- (NSArray *)arrayByAddingObjectsFromArray:(NSArray *)other {
  NSUInteger n = [self count], m = [other count];
  id __unsafe_unretained *items = malloc((n + m + 1) * sizeof(id));
  [self getObjects:items range:NSMakeRange(0, n)];
  if (m) [other getObjects:items + n range:NSMakeRange(0, m)];
  NSArray *a = make(items, n + m);
  free(items);
  return [a autorelease];
}
- (NSString *)componentsJoinedByString:(NSString *)sep {
  APXBuf b = {0};
  NSUInteger i = 0;
  for (id o in self) {
    if (i++ && sep) APXBufStr(&b, sep);
    APXBufStr(&b, [o description]);
  }
  return APXBufString(&b);
}
- (BOOL)containsObject:(id)o { return [self indexOfObject:o] != NSNotFound; }
- (NSUInteger)indexOfObject:(id)o { return [self indexOfObject:o inRange:NSMakeRange(0, [self count])]; }
- (NSUInteger)indexOfObject:(id)o inRange:(NSRange)r {
  CHECK_RANGE(r, [self count]);
  if (!o) return NSNotFound;
  for (NSUInteger i = r.location; i < NSMaxRange(r); i++) {
    id x = [self objectAtIndex:i];
    if (x == o || [o isEqual:x]) return i;
  }
  return NSNotFound;
}
- (NSUInteger)indexOfObjectIdenticalTo:(id)o {
  return [self indexOfObjectIdenticalTo:o inRange:NSMakeRange(0, [self count])];
}
- (NSUInteger)indexOfObjectIdenticalTo:(id)o inRange:(NSRange)r {
  CHECK_RANGE(r, [self count]);
  for (NSUInteger i = r.location; i < NSMaxRange(r); i++) if ([self objectAtIndex:i] == o) return i;
  return NSNotFound;
}
- (id)firstObjectCommonWithArray:(NSArray *)other {
  for (id o in self) if ([other containsObject:o]) return o;
  return nil;
}
- (BOOL)isEqualToArray:(NSArray *)other {
  if (self == other) return YES;
  NSUInteger n = [self count];
  if (!other || [other count] != n) return NO;
  for (NSUInteger i = 0; i < n; i++) {
    id a = [self objectAtIndex:i], b = [other objectAtIndex:i];
    if (a != b && ![a isEqual:b]) return NO;
  }
  return YES;
}
- (BOOL)isEqual:(id)other {
  return self == other || ([other isKindOfClass:[NSArray class]] && [self isEqualToArray:other]);
}
- (NSUInteger)hash { return [self count]; }  // as iOS: arrays change too often to hash their contents
static NSEnumerator *enumerator(NSArray *a, BOOL reverse) {
  __NSArrayEnumerator *e = [[__NSArrayEnumerator alloc] init];
  e->_array = [a retain];
  e->_reverse = reverse;
  if (reverse) e->_next = [a count];
  return objc_autoreleaseReturnValue(e);
}
- (NSEnumerator *)objectEnumerator { return enumerator(self, NO); }
- (NSEnumerator *)reverseObjectEnumerator { return enumerator(self, YES); }
- (NSArray *)subarrayWithRange:(NSRange)r {
  CHECK_RANGE(r, [self count]);
  id __unsafe_unretained *items = malloc((r.length + 1) * sizeof(id));
  [self getObjects:items range:r];
  NSArray *a = make(items, r.length);
  free(items);
  return [a autorelease];
}
- (void)makeObjectsPerformSelector:(SEL)sel { for (id o in self) ((void (*)(id, SEL))objc_msgSend)(o, sel); }
- (void)makeObjectsPerformSelector:(SEL)sel withObject:(id)a {
  for (id o in self) ((void (*)(id, SEL, id))objc_msgSend)(o, sel, a);
}
- (NSArray *)objectsAtIndexes:(NSIndexSet *)set {
  if (!set) APXRaise(NSInvalidArgumentException, @"*** %@: index set cannot be nil", APXMethodName(self, _cmd));
  NSMutableArray *a = [NSMutableArray array];
  NSUInteger n = [self count];
  for (NSUInteger i = [set firstIndex]; i != NSNotFound; i = [set indexGreaterThanIndex:i]) {
    BEYOND(i, n);
    [a addObject:[self objectAtIndex:i]];
  }
  return [[a copy] autorelease];
}
- (NSString *)description { return [self descriptionWithLocale:nil indent:0]; }
- (NSString *)descriptionWithLocale:(id)locale { return [self descriptionWithLocale:locale indent:0]; }
- (NSString *)descriptionWithLocale:(id)locale indent:(NSUInteger)level {
  APXBuf b = {0};
  NSString *tab = [@"" stringByPaddingToLength:level * 4 withString:@" " startingAtIndex:0];
  APXBufStr(&b, tab);
  APXBufAscii(&b, "(\n", 2);
  NSUInteger i = 0, n = [self count];
  for (id o in self) {
    APXBufStr(&b, tab);
    APXBufAscii(&b, "    ", 4);
    APXBufStr(&b, APXNestedDescription(o, locale, level + 1));
    APXBufAscii(&b, ",\n", ++i < n ? 2 : 0);
    if (i == n) APXBufAscii(&b, "\n", 1);
  }
  APXBufStr(&b, tab);
  APXBufAscii(&b, ")", 1);
  return APXBufString(&b);
}

- (void)enumerateObjectsUsingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {
  [self enumerateObjectsWithOptions:0 usingBlock:block];
}
- (void)enumerateObjectsWithOptions:(NSEnumerationOptions)opts
                         usingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {
  BOOL stop = NO;
  if (!block) APXRaise(NSInvalidArgumentException, @"*** %@: block cannot be nil", APXMethodName(self, _cmd));
  if (opts & NSEnumerationReverse) {
    for (NSUInteger i = [self count]; i-- && !stop;) block([self objectAtIndex:i], i, &stop);
  } else {
    NSUInteger i = 0;
    for (id o in self) { block(o, i++, &stop); if (stop) break; }
  }
}
- (void)enumerateObjectsAtIndexes:(NSIndexSet *)set options:(NSEnumerationOptions)opts
                       usingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {
  BOOL stop = NO, back = opts & NSEnumerationReverse;
  NSUInteger n = [self count];
  for (NSUInteger i = back ? [set lastIndex] : [set firstIndex]; i != NSNotFound && !stop;
       i = back ? [set indexLessThanIndex:i] : [set indexGreaterThanIndex:i]) {
    BEYOND(i, n);
    block([self objectAtIndex:i], i, &stop);
  }
}
- (NSUInteger)indexOfObjectPassingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  return [self indexOfObjectWithOptions:0 passingTest:test];
}
- (NSUInteger)indexOfObjectWithOptions:(NSEnumerationOptions)opts
                           passingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  BOOL stop = NO;
  NSUInteger n = [self count];
  for (NSUInteger k = 0; k < n && !stop; k++) {
    NSUInteger i = opts & NSEnumerationReverse ? n - 1 - k : k;
    if (test([self objectAtIndex:i], i, &stop)) return i;
  }
  return NSNotFound;
}
- (NSUInteger)indexOfObjectAtIndexes:(NSIndexSet *)set options:(NSEnumerationOptions)opts
                         passingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  BOOL stop = NO, back = opts & NSEnumerationReverse;
  for (NSUInteger i = back ? [set lastIndex] : [set firstIndex]; i != NSNotFound && !stop;
       i = back ? [set indexLessThanIndex:i] : [set indexGreaterThanIndex:i])
    if (test([self objectAtIndex:i], i, &stop)) return i;
  return NSNotFound;
}
- (NSIndexSet *)indexesOfObjectsPassingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  return [self indexesOfObjectsWithOptions:0 passingTest:test];
}
- (NSIndexSet *)indexesOfObjectsWithOptions:(NSEnumerationOptions)opts
                                passingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
  BOOL stop = NO;
  NSUInteger n = [self count];
  for (NSUInteger k = 0; k < n && !stop; k++) {
    NSUInteger i = opts & NSEnumerationReverse ? n - 1 - k : k;
    if (test([self objectAtIndex:i], i, &stop)) [set addIndex:i];
  }
  return set;
}

- (NSIndexSet *)indexesOfObjectsAtIndexes:(NSIndexSet *)from options:(NSEnumerationOptions)opts
                              passingTest:(BOOL(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))test {
  NSMutableIndexSet *set = [NSMutableIndexSet indexSet];
  [from enumerateIndexesWithOptions:opts usingBlock:^(NSUInteger i, BOOL *stop) {
    if (test([self objectAtIndex:i], i, stop)) [set addIndex:i];
  }];
  return set;
}

- (NSData *)sortedArrayHint { return [NSData data]; }
- (NSArray *)sortedArrayUsingFunction:(NSInteger(NS_NOESCAPE *)(id, id, void *))f context:(void *)ctx hint:(NSData *)h {
  return [self sortedArrayUsingFunction:f context:ctx];
}
- (NSArray *)sortedArrayUsingFunction:(NSInteger(NS_NOESCAPE *)(id, id, void *))f context:(void *)ctx {
  return sorted(self, ^NSComparisonResult(id a, id b) { return (NSComparisonResult)f(a, b, ctx); });
}
- (NSArray *)sortedArrayUsingSelector:(SEL)sel {
  return sorted(self, ^NSComparisonResult(id a, id b) {
    return (NSComparisonResult)((NSInteger(*)(id, SEL, id))objc_msgSend)(a, sel, b);
  });
}
- (NSArray *)sortedArrayUsingComparator:(NSComparator NS_NOESCAPE)c { return sorted(self, c); }
- (NSArray *)sortedArrayWithOptions:(NSSortOptions)opts usingComparator:(NSComparator NS_NOESCAPE)c {
  return sorted(self, c);
}
- (NSUInteger)indexOfObject:(id)o inSortedRange:(NSRange)r options:(NSBinarySearchingOptions)opts
            usingComparator:(NSComparator NS_NOESCAPE)cmp {
  CHECK_RANGE(r, [self count]);
  if (!o || !cmp)
    APXRaise(NSInvalidArgumentException, @"*** %@: object and comparator cannot be nil", APXMethodName(self, _cmd));
  NSUInteger lo = r.location, hi = NSMaxRange(r), at = NSNotFound;
  BOOL last = opts & NSBinarySearchingLastEqual;
  while (lo < hi) {
    NSUInteger mid = lo + (hi - lo) / 2;
    NSComparisonResult c = cmp([self objectAtIndex:mid], o);
    if (c == NSOrderedSame) at = mid;
    if (c < 0 || (c == NSOrderedSame && last)) lo = mid + 1;
    else hi = mid;
  }
  if (opts & NSBinarySearchingInsertionIndex) return lo;
  return at;
}
@end

@implementation NSMutableArray
+ (id)allocWithZone:(NSZone *)zone {
  return class_createInstance(self == [NSMutableArray class] ? [__NSArrayM class] : self, 0);
}
- (id)init { return [super init]; }
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
- (id)initWithCoder:(NSCoder *)c { return [super initWithCoder:c]; }
- (id)initWithObjects:(const id __unsafe_unretained[])objects count:(NSUInteger)n {  // an app's subclass
  if ((self = [self init])) for (NSUInteger i = 0; i < n; i++) [self insertObject:objects[i] atIndex:i];
  return self;
}
#define ABSTRACT \
  { APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd)); }
- (void)insertObject:(id)o atIndex:(NSUInteger)i ABSTRACT
- (void)removeObjectAtIndex:(NSUInteger)i ABSTRACT
- (void)replaceObjectAtIndex:(NSUInteger)i withObject:(id)o ABSTRACT
- (void)addObject:(id)o { [self insertObject:o atIndex:[self count]]; }
- (void)removeLastObject { NSUInteger n = [self count]; if (n) [self removeObjectAtIndex:n - 1]; }
@end

@implementation NSMutableArray (NSMutableArrayCreation)
+ (id)arrayWithCapacity:(NSUInteger)n { return [[[self alloc] initWithCapacity:n] autorelease]; }
- (id)initWithContentsOfFile:(NSString *)path {
  NSArray *a = plist_file([NSData dataWithContentsOfFile:path], [NSArray class], YES, NULL);
  if (!a) { [self release]; return nil; }
  return [self initWithArray:a];
}
- (id)initWithContentsOfURL:(NSURL *)url { return [self initWithContentsOfFile:[url path]]; }
+ (id)arrayWithContentsOfFile:(NSString *)path { return [[[self alloc] initWithContentsOfFile:path] autorelease]; }
+ (id)arrayWithContentsOfURL:(NSURL *)url { return [[[self alloc] initWithContentsOfURL:url] autorelease]; }
@end

@implementation NSMutableArray (NSExtendedMutableArray)
- (void)addObjectsFromArray:(NSArray *)other {
  if (other && ![other isKindOfClass:[NSArray class]])
    APXRaise(NSInvalidArgumentException, @"*** %@: array argument is not an NSArray", APXMethodName(self, _cmd));
  if (other) [self replaceObjectsInRange:NSMakeRange([self count], 0) withObjectsFromArray:other];
}
- (void)exchangeObjectAtIndex:(NSUInteger)i withObjectAtIndex:(NSUInteger)j {
  id a = [[self objectAtIndex:i] retain];
  [self replaceObjectAtIndex:i withObject:[self objectAtIndex:j]];
  [self replaceObjectAtIndex:j withObject:a];
  [a release];
}
- (void)removeAllObjects { for (NSUInteger n = [self count]; n--;) [self removeObjectAtIndex:n]; }
- (void)removeObject:(id)o { [self removeObject:o inRange:NSMakeRange(0, [self count])]; }
- (void)removeObject:(id)o inRange:(NSRange)r {
  CHECK_RANGE(r, [self count]);
  [o retain];
  for (NSUInteger i = NSMaxRange(r); o && i-- > r.location;) {
    id x = [self objectAtIndex:i];
    if (x == o || [o isEqual:x]) [self removeObjectAtIndex:i];
  }
  [o release];
}
- (void)removeObjectIdenticalTo:(id)o { [self removeObjectIdenticalTo:o inRange:NSMakeRange(0, [self count])]; }
- (void)removeObjectIdenticalTo:(id)o inRange:(NSRange)r {
  CHECK_RANGE(r, [self count]);
  for (NSUInteger i = NSMaxRange(r); i-- > r.location;) if ([self objectAtIndex:i] == o) [self removeObjectAtIndex:i];
}
- (void)removeObjectsInArray:(NSArray *)other {
  if (![other count]) return;
  NSSet *gone = [NSSet setWithArray:other];
  for (NSUInteger i = [self count]; i--;)
    if ([gone containsObject:[self objectAtIndex:i]]) [self removeObjectAtIndex:i];
}
- (void)removeObjectsInRange:(NSRange)r {
  CHECK_RANGE(r, [self count]);
  for (NSUInteger i = NSMaxRange(r); i-- > r.location;) [self removeObjectAtIndex:i];
}
- (void)replaceObjectsInRange:(NSRange)r withObjectsFromArray:(NSArray *)other range:(NSRange)from {
  [self replaceObjectsInRange:r withObjectsFromArray:[other subarrayWithRange:from]];
}
- (void)replaceObjectsInRange:(NSRange)r withObjectsFromArray:(NSArray *)other {
  NSArray *from = [[other copy] autorelease];
  [self removeObjectsInRange:r];
  NSUInteger i = r.location;
  for (id o in from) [self insertObject:o atIndex:i++];
}
- (void)setArray:(NSArray *)other {
  if (other != self) [self replaceObjectsInRange:NSMakeRange(0, [self count]) withObjectsFromArray:other];
}
- (void)insertObjects:(NSArray *)objects atIndexes:(NSIndexSet *)set {
  if ([objects count] != [set count])
    APXRaise(NSInvalidArgumentException, @"*** %@: count of array (%lu) differs from count of index set (%lu)",
             APXMethodName(self, _cmd), (unsigned long)[objects count], (unsigned long)[set count]);
  NSUInteger i = [set firstIndex];
  for (id o in objects) {
    [self insertObject:o atIndex:i];
    i = [set indexGreaterThanIndex:i];
  }
}
- (void)removeObjectsAtIndexes:(NSIndexSet *)set {
  NSUInteger n = [self count];
  if ([set count] && [set lastIndex] >= n) out_of_bounds(self, _cmd, [set lastIndex], n);
  for (NSUInteger i = [set lastIndex]; i != NSNotFound; i = [set indexLessThanIndex:i]) [self removeObjectAtIndex:i];
}
- (void)replaceObjectsAtIndexes:(NSIndexSet *)set withObjects:(NSArray *)objects {
  NSUInteger i = [set firstIndex];
  for (id o in objects) {
    [self replaceObjectAtIndex:i withObject:o];
    i = [set indexGreaterThanIndex:i];
  }
}
- (void)setObject:(id)o atIndexedSubscript:(NSUInteger)i {
  if (i == [self count]) [self addObject:o];
  else [self replaceObjectAtIndex:i withObject:o];
}
- (void)sortUsingFunction:(NSInteger(NS_NOESCAPE *)(id, id, void *))f context:(void *)ctx {
  [self setArray:[self sortedArrayUsingFunction:f context:ctx]];
}
- (void)sortUsingSelector:(SEL)sel { [self setArray:[self sortedArrayUsingSelector:sel]]; }
- (void)sortUsingComparator:(NSComparator NS_NOESCAPE)c { [self setArray:sorted(self, c)]; }
- (void)sortWithOptions:(NSSortOptions)opts usingComparator:(NSComparator NS_NOESCAPE)c {
  [self setArray:sorted(self, c)];
}
@end

// ---- Differences ----
@implementation NSOrderedCollectionChange {
  @package
  id _object;
  NSCollectionChangeType _type;
  NSUInteger _index, _associated;
}
+ (id)changeWithObject:(id)o type:(NSCollectionChangeType)type index:(NSUInteger)i {
  return [self changeWithObject:o type:type index:i associatedIndex:NSNotFound];
}
+ (id)changeWithObject:(id)o type:(NSCollectionChangeType)type index:(NSUInteger)i associatedIndex:(NSUInteger)other {
  return [[[self alloc] initWithObject:o type:type index:i associatedIndex:other] autorelease];
}
- (id)initWithObject:(id)o type:(NSCollectionChangeType)type index:(NSUInteger)i {
  return [self initWithObject:o type:type index:i associatedIndex:NSNotFound];
}
- (id)initWithObject:(id)o type:(NSCollectionChangeType)type index:(NSUInteger)i associatedIndex:(NSUInteger)other {
  if ((self = [super init])) {
    _object = [o retain];
    _type = type;
    _index = i;
    _associated = other;
  }
  return self;
}
- (void)dealloc { [_object release]; [super dealloc]; }
- (id)object { return _object; }
- (NSCollectionChangeType)changeType { return _type; }
- (NSUInteger)index { return _index; }
- (NSUInteger)associatedIndex { return _associated; }
- (BOOL)isEqual:(id)other {
  if (![other isKindOfClass:[NSOrderedCollectionChange class]]) return NO;
  NSOrderedCollectionChange *o = other;
  return o->_type == _type && o->_index == _index && o->_associated == _associated &&
         (o->_object == _object || [o->_object isEqual:_object]);
}
- (NSUInteger)hash { return _index * 31 + (NSUInteger)_type + [_object hash]; }
@end
@implementation NSOrderedCollectionDifference {
  @package
  NSArray *_insertions, *_removals, *_order;
}
- (id)init { return [self initWithChanges:@[]]; }
- (id)initWithChanges:(NSArray *)changes {
  NSIndexSet *none = [NSIndexSet indexSet];
  return [self initWithInsertIndexes:none insertedObjects:nil removeIndexes:none removedObjects:nil
                   additionalChanges:changes];
}
- (id)initWithInsertIndexes:(NSIndexSet *)inserts
            insertedObjects:(NSArray *)inserted
              removeIndexes:(NSIndexSet *)removes
             removedObjects:(NSArray *)removed {
  return [self initWithInsertIndexes:inserts
                     insertedObjects:inserted
                       removeIndexes:removes
                      removedObjects:removed
                   additionalChanges:@[]];
}
- (id)initWithInsertIndexes:(NSIndexSet *)inserts
            insertedObjects:(NSArray *)inserted
              removeIndexes:(NSIndexSet *)removes
             removedObjects:(NSArray *)removed
          additionalChanges:(NSArray *)changes {
  if ((inserted && [inserted count] != [inserts count]) || (removed && [removed count] != [removes count]))
    APXRaise(NSInvalidArgumentException, @"*** %@: as many objects as indexes are needed", APXMethodName(self, _cmd));
  if (!(self = [super init])) return nil;
  NSMutableArray *in = [NSMutableArray array], *out = [NSMutableArray array];
  for (int type = NSCollectionChangeInsert; type <= NSCollectionChangeRemove; type++) {
    BOOL remove = type == NSCollectionChangeRemove;
    NSArray *objects = remove ? removed : inserted;
    __block NSUInteger n = 0;
    [remove ? removes : inserts enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) {
      id o = objects ? [objects objectAtIndex:n++] : nil;
      [remove ? out : in addObject:[NSOrderedCollectionChange changeWithObject:o type:type index:i]];
    }];
  }
  for (NSOrderedCollectionChange *c in changes) [c->_type == NSCollectionChangeRemove ? out : in addObject:c];
  NSComparator by_index = ^NSComparisonResult(NSOrderedCollectionChange *x, NSOrderedCollectionChange *y) {
    return x->_index < y->_index ? NSOrderedAscending : x->_index > y->_index ? NSOrderedDescending : NSOrderedSame;
  };
  for (NSMutableArray *a in @[ in, out ]) {
    [a sortUsingComparator:by_index];
    for (NSUInteger i = 1; i < [a count]; i++)
      if (!by_index([a objectAtIndex:i - 1], [a objectAtIndex:i]))
        APXRaise(NSInvalidArgumentException, @"*** %@: two changes of one kind at index %lu", APXMethodName(self, _cmd),
                 (unsigned long)((NSOrderedCollectionChange *)[a objectAtIndex:i])->_index);
  }
  _insertions = [in copy];
  _removals = [out copy];
  _order = [[[[out reverseObjectEnumerator] allObjects] arrayByAddingObjectsFromArray:in] retain];
  return self;
}
- (void)dealloc { [_insertions release]; [_removals release]; [_order release]; [super dealloc]; }
- (NSArray *)insertions { return _insertions; }
- (NSArray *)removals { return _removals; }
- (BOOL)hasChanges { return [_order count] != 0; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s
                                  objects:(id __unsafe_unretained[])b
                                    count:(NSUInteger)n {
  return [_order countByEnumeratingWithState:s objects:b count:n];
}
- (NSOrderedCollectionDifference *)differenceByTransformingChangesWithBlock:
    (NSOrderedCollectionChange<id> * (NS_NOESCAPE ^)(NSOrderedCollectionChange<id> *))block {
  NSMutableArray *changes = [NSMutableArray array];
  for (NSOrderedCollectionChange *c in _order) [changes addObject:block(c)];
  return [[[NSOrderedCollectionDifference alloc] initWithChanges:changes] autorelease];
}
- (id)inverseDifference {
  return [self differenceByTransformingChangesWithBlock:^(NSOrderedCollectionChange *c) {
    NSCollectionChangeType type =
        c->_type == NSCollectionChangeInsert ? NSCollectionChangeRemove : NSCollectionChangeInsert;
    return [NSOrderedCollectionChange changeWithObject:c->_object type:type index:c->_index
                                       associatedIndex:c->_associated];
  }];
}
- (BOOL)isEqual:(id)other {
  return [other isKindOfClass:[NSOrderedCollectionDifference class]] &&
         [((NSOrderedCollectionDifference *)other)->_order isEqualToArray:_order];
}
- (NSUInteger)hash { return [_order hash]; }
@end
// Names the other half in a removal and an insertion of one object, when there is only one of each.
static void infer_moves(NSMutableArray *in, NSMutableArray *out, BOOL (^same)(id, id)) {
  for (NSUInteger i = 0; i < [out count]; i++) {
    NSOrderedCollectionChange *gone = [out objectAtIndex:i], *new = nil;
    NSUInteger at = 0, twins = 0, n = 0;
    for (NSOrderedCollectionChange *c in out) twins += same(gone->_object, c->_object);
    if (twins > 1) continue;
    for (NSOrderedCollectionChange *c in in) {
      if (same(gone->_object, c->_object)) { new = c; at = n; twins++; }
      n++;
    }
    if (twins != 2) continue;
    NSUInteger from = gone->_index, to = new->_index;
    [out replaceObjectAtIndex:i withObject:[NSOrderedCollectionChange changeWithObject:gone->_object
                                                                                  type:NSCollectionChangeRemove
                                                                                 index:from
                                                                       associatedIndex:to]];
    [in replaceObjectAtIndex:at withObject:[NSOrderedCollectionChange changeWithObject:new->_object
                                                                                  type:NSCollectionChangeInsert
                                                                                 index:to
                                                                       associatedIndex:from]];
  }
}
static void drop_objects(NSMutableArray *changes) {
  for (NSUInteger i = 0; i < [changes count]; i++) {
    NSOrderedCollectionChange *c = [changes objectAtIndex:i];
    c = [NSOrderedCollectionChange changeWithObject:nil type:c->_type index:c->_index associatedIndex:c->_associated];
    [changes replaceObjectAtIndex:i withObject:c];
  }
}
// The shortest list of changes, by Myers' "An O(ND) Difference Algorithm and Its Variations" in linear space.
typedef struct {
  NSArray *from, *to;
  BOOL (^same)(id, id);
  // How far along `from` the searches from the front and from the back have come on the diagonal x - y = k. The first
  // diagonal there is room for is -1 - [to count], the last [from count] + 1.
  long *front, *back;
  NSMutableArray *in, *out;
} Diff;
static BOOL same_at(const Diff *d, long x, long y) {
  return d->same([d->from objectAtIndex:(NSUInteger)x], [d->to objectAtIndex:(NSUInteger)y]);
}
// A point on a shortest path through from[x0, x1) and to[y0, y1), with changes on both sides of it. Neither of them is
// empty, and they have no end in common.
static void middle(const Diff *d, long x0, long x1, long y0, long y1, long *mid_x, long *mid_y) {
  long n = x1 - x0, m = y1 - y0, delta = n - m;
  d->front[1] = d->back[1] = 0;
  for (long changes = 0;; changes++) {
    // Diagonals that have come to their end are left out.
    long low = changes > m ? changes - 2 * m : -changes, high = changes > n ? 2 * n - changes : changes;
    for (int back = 0; back < 2; back++) {
      long *mine = back ? d->back : d->front, *other = back ? d->front : d->back;
      long others = back ? changes : changes - 1;  // that the other search has made
      for (long k = low; k <= high; k += 2) {
        BOOL insert = k == -changes || (k != changes && mine[k - 1] < mine[k + 1]);
        long x = insert ? mine[k + 1] : mine[k - 1] + 1, y = x - k;
        while (x < n && y < m && (back ? same_at(d, x1 - 1 - x, y1 - 1 - y) : same_at(d, x0 + x, y0 + y))) x++, y++;
        mine[k] = x;
        // The searches meet in the front's turn when the number of changes is odd, else in the back's.
        if ((delta & 1) == back || labs(delta - k) > others || x + other[delta - k] < n) continue;
        *mid_x = back ? x1 - x : x0 + x;
        *mid_y = back ? y1 - y : y0 + y;
        return;
      }
    }
  }
}
static void diff(const Diff *d, long x0, long x1, long y0, long y1) {
  while (x0 < x1 && y0 < y1 && same_at(d, x0, y0)) x0++, y0++;
  while (x0 < x1 && y0 < y1 && same_at(d, x1 - 1, y1 - 1)) x1--, y1--;
  if (x0 < x1 && y0 < y1) {
    long x, y;
    middle(d, x0, x1, y0, y1, &x, &y);
    diff(d, x0, x, y0, y);
    diff(d, x, x1, y, y1);
    return;
  }
  for (; x0 < x1; x0++)
    [d->out addObject:[NSOrderedCollectionChange changeWithObject:[d->from objectAtIndex:(NSUInteger)x0]
                                                             type:NSCollectionChangeRemove
                                                            index:(NSUInteger)x0]];
  for (; y0 < y1; y0++)
    [d->in addObject:[NSOrderedCollectionChange changeWithObject:[d->to objectAtIndex:(NSUInteger)y0]
                                                            type:NSCollectionChangeInsert
                                                           index:(NSUInteger)y0]];
}
@implementation NSArray (NSArrayDiffing)
- (NSOrderedCollectionDifference *)differenceFromArray:(NSArray *)other {
  return [self differenceFromArray:other withOptions:0];
}
- (NSOrderedCollectionDifference *)differenceFromArray:(NSArray *)other
                                           withOptions:(NSOrderedCollectionDifferenceCalculationOptions)options {
  return [self differenceFromArray:other
                       withOptions:options
              usingEquivalenceTest:^BOOL(id x, id y) { return x == y || [x isEqual:y]; }];
}
- (NSOrderedCollectionDifference *)differenceFromArray:(NSArray *)other
                                           withOptions:(NSOrderedCollectionDifferenceCalculationOptions)options
                                  usingEquivalenceTest:(BOOL(NS_NOESCAPE ^)(id, id))same {
  NSMutableArray *in = [NSMutableArray array], *out = [NSMutableArray array];
  long n = (long)[other count], m = (long)[self count], size = n + m + 3;
  long *room = calloc((size_t)size * 2, sizeof *room);
  if (!room)
    APXRaise(NSMallocException, @"*** %@: out of memory for %ld and %ld objects", APXMethodName(self, _cmd), n, m);
  @try {
    diff(&(Diff){other, self, same, room + m + 1, room + size + m + 1, in, out}, 0, n, 0, m);
  } @finally {
    free(room);  // the test for equality may raise
  }
  if (options & NSOrderedCollectionDifferenceCalculationInferMoves) infer_moves(in, out, same);
  if (options & NSOrderedCollectionDifferenceCalculationOmitInsertedObjects) drop_objects(in);
  if (options & NSOrderedCollectionDifferenceCalculationOmitRemovedObjects) drop_objects(out);
  [in addObjectsFromArray:out];
  return [[[NSOrderedCollectionDifference alloc] initWithChanges:in] autorelease];
}
- (NSArray *)arrayByApplyingDifference:(NSOrderedCollectionDifference *)d {
  NSMutableArray *a = [[self mutableCopy] autorelease];
  for (NSOrderedCollectionChange *c in [[d removals] reverseObjectEnumerator]) {
    if (c->_index >= [a count]) return nil;
    [a removeObjectAtIndex:c->_index];
  }
  for (NSOrderedCollectionChange *c in [d insertions]) {
    if (c->_index > [a count]) return nil;
    [a insertObject:c->_object atIndex:c->_index];
  }
  return a;
}
@end

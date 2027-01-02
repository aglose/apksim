// Arrays, dictionaries, sets, data, and the CoreFoundation side of them.
#import "Check.h"
@interface Key : NSObject
@property int n;
@end
@implementation Key
+ (id)n:(int)n { Key *k = [Key new]; k.n = n; return k; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:[Key class]] && [o n] == self.n; }
- (NSUInteger)hash { return (NSUInteger)self.n % 3; }  // many collisions
- (id)copyWithZone:(NSZone *)z { return self; }
@end
static NSString *join(id<NSFastEnumeration> c) {
  NSMutableArray *a = [NSMutableArray array];
  for (id o in c) [a addObject:[o description]];
  return [a componentsJoinedByString:@" "];
}

static void check_differences(void);
// The fewest changes that make one array of the other, by the table of common subsequences.
static NSUInteger fewest(NSArray *a, NSArray *b) {
  NSUInteger n = a.count, m = b.count, common[16][16] = {{0}};
  for (NSUInteger i = n; i--;)
    for (NSUInteger j = m; j--;)
      common[i][j] = [a[i] isEqual:b[j]] ? common[i + 1][j + 1] + 1 : MAX(common[i + 1][j], common[i][j + 1]);
  return n + m - 2 * common[0][0];
}
static void check_difference(void) {
  __block unsigned seed = 7;
  unsigned (^under)(unsigned) = ^(unsigned n) { return ((seed = seed * 1103515245u + 12345) >> 16) % n; };
  for (int i = 0; i < 1500; i++) @autoreleasepool {
    unsigned letters = i % 3 ? 3 : 14;
    NSMutableArray *a = [NSMutableArray array], *b = [NSMutableArray array];
    for (unsigned n = under(16); n--;) [a addObject:@(under(letters))];
    for (unsigned n = under(16); n--;) [b addObject:@(under(letters))];
    NSOrderedCollectionDifference *d = [b differenceFromArray:a
                                                  withOptions:NSOrderedCollectionDifferenceCalculationInferMoves];
    INT(d.insertions.count + d.removals.count, fewest(a, b));
    SAME([a arrayByApplyingDifference:d], b);
    SAME([b arrayByApplyingDifference:d.inverseDifference], a);
    for (NSOrderedCollectionChange *c in d.removals) {
      SAME(c.object, a[c.index]);
      if (c.associatedIndex != NSNotFound) SAME(c.object, b[c.associatedIndex]);
      NSPredicate *same = [NSPredicate predicateWithFormat:@"object == %@", c.object];
      BOOL one = [d.insertions filteredArrayUsingPredicate:same].count == 1 &&
                 [d.removals filteredArrayUsingPredicate:same].count == 1;
      CHECK((c.associatedIndex != NSNotFound) == one);
    }
  }
  NSOrderedCollectionDifference *d = [@[ @"b", @"c", @"a" ] differenceFromArray:@[ @"a", @"b", @"c" ]
                                         withOptions:NSOrderedCollectionDifferenceCalculationInferMoves];
  SAME(d.removals, @[ [NSOrderedCollectionChange changeWithObject:@"a" type:NSCollectionChangeRemove index:0
                                                  associatedIndex:2] ]);
  SAME(d.insertions, @[ [NSOrderedCollectionChange changeWithObject:@"a" type:NSCollectionChangeInsert index:2
                                                    associatedIndex:0] ]);
  // A table of these two would take 40 GB.
  NSMutableArray *a = [NSMutableArray array];
  for (int i = 0; i < 100000; i++) [a addObject:@(i)];
  NSMutableArray *b = [a mutableCopy];
  [b removeObjectAtIndex:99990];
  [b insertObject:@(-1) atIndex:50000];
  [b removeObjectAtIndex:5];
  [b insertObject:@(5) atIndex:99995];
  d = [b differenceFromArray:a];
  INT(d.insertions.count, 2);
  INT(d.removals.count, 2);
  SAME([a arrayByApplyingDifference:d], b);
}
void check_collections(void) {
  check_difference();
  NSArray *a = @[ @3, @1, @2 ];
  INT(a.count, 3);
  SAME(a[0], @3);
  SAME(a.lastObject, @2);
  SAME(@[].firstObject, nil);
  CHECK(@[] == @[] && [@[] isEqual:[NSMutableArray array]]);
  THROWS(NSRangeException, a[3]);
  @try { (void)a[3]; } @catch (NSException *e) { CHECK([e.reason containsString:@"index 3 beyond bounds [0 .. 2]"]); }
  THROWS(NSInvalidArgumentException, ({ id none = nil; @[ @1, none ]; }));
  SAME([a sortedArrayUsingSelector:@selector(compare:)], (@[ @1, @2, @3 ]));
  SAME([a sortedArrayUsingComparator:^(id x, id y) { return [y compare:x]; }], (@[ @3, @2, @1 ]));
  SAME([a sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"self" ascending:YES] ]],
       (@[ @1, @2, @3 ]));
  INT([a indexOfObject:@1], 1);
  INT([a indexOfObject:@9], NSNotFound);
  CHECK([a containsObject:@2]);
  SAME([a componentsJoinedByString:@"-"], @"3-1-2");
  SAME([a subarrayWithRange:NSMakeRange(1, 2)], (@[ @1, @2 ]));
  SAME([a arrayByAddingObject:@4], (@[ @3, @1, @2, @4 ]));
  SAME(join(a.reverseObjectEnumerator), @"2 1 3");
  SAME(a.reverseObjectEnumerator.allObjects, (@[ @2, @1, @3 ]));
  INT([a indexOfObjectPassingTest:^BOOL(id o, NSUInteger i, BOOL *stop) { return [o intValue] == 2; }], 2);
  INT(([@[ @1, @3, @5 ] indexOfObject:@4 inSortedRange:NSMakeRange(0, 3) options:NSBinarySearchingInsertionIndex
                      usingComparator:^(id x, id y) { return [x compare:y]; }]), 2);
  SAME([a objectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, 2)]], (@[ @3, @1 ]));
  SAME(([NSArray arrayWithObjects:@1, @2, nil]), (@[ @1, @2 ]));
  __block int steps = 0;
  [a enumerateObjectsUsingBlock:^(id o, NSUInteger i, BOOL *stop) { steps++; *stop = i == 1; }];
  INT(steps, 2);
  CHECK([a copy] == a && [a mutableCopy] != a && [[a mutableCopy] isEqual:a]);
  NSMutableArray *m = [a mutableCopy];
  [m insertObject:@0 atIndex:0];
  [m addObject:@9];
  [m removeObjectAtIndex:1];
  [m replaceObjectAtIndex:0 withObject:@7];
  [m exchangeObjectAtIndex:0 withObjectAtIndex:3];
  SAME(m, (@[ @9, @1, @2, @7 ]));
  [m sortUsingComparator:^(id x, id y) { return [x compare:y]; }];
  SAME(m, (@[ @1, @2, @7, @9 ]));
  [m removeObject:@7];
  [m removeObjectsInRange:NSMakeRange(0, 1)];
  [m insertObjects:@[ @5, @6 ] atIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]];
  SAME(m, (@[ @2, @5, @6, @9 ]));
  m[4] = @10;
  SAME(m.lastObject, @10);
  THROWS(NSRangeException, m[6] = @1);
  THROWS(NSRangeException, [m removeObjectAtIndex:5]);
  THROWS(NSInvalidArgumentException, [m addObject:(id _Nonnull)nil]);
  [m removeAllObjects];
  [m removeLastObject];
  INT(m.count, 0);
  for (int i = 0; i < 1000; i++) [m insertObject:@(i) atIndex:m.count / 2];
  INT(m.count, 1000);
  CHECK([m[500] isEqual:@0] || [m[499] isEqual:@0] || [m containsObject:@0]);
  // A sort keeps equal ones in their order.
  NSMutableArray *pairs = [NSMutableArray array];
  for (int i = 0; i < 300; i++) [pairs addObject:@[ @(i % 7), @(i) ]];
  [pairs sortUsingComparator:^(id x, id y) { return [x[0] compare:y[0]]; }];
  BOOL stable = YES;
  for (int i = 1; i < 300; i++)
    if ([pairs[i][0] isEqual:pairs[i - 1][0]] && [pairs[i][1] intValue] < [pairs[i - 1][1] intValue]) stable = NO;
  CHECK(stable);
  INT(([@[ @1, @2, @3 ] differenceFromArray:@[ @2, @4 ]].insertions.count), 2);

  NSDictionary *d = @{@"a" : @1, @"b" : @2};
  INT(d.count, 2);
  SAME(d[@"a"], @1);
  SAME(d[@"z"], nil);
  SAME([d.allKeys sortedArrayUsingSelector:@selector(compare:)], (@[ @"a", @"b" ]));
  SAME([d allKeysForObject:@2], @[ @"b" ]);
  CHECK([d isEqual:(@{@"b" : @2, @"a" : @1})] && d.hash == (@{@"b" : @2, @"a" : @1}).hash);
  SAME([d keysSortedByValueUsingComparator:^(id x, id y) { return [y compare:x]; }], (@[ @"b", @"a" ]));
  SAME(([d objectsForKeys:@[ @"b", @"x" ] notFoundMarker:@0]), (@[ @2, @0 ]));
  SAME(([NSDictionary dictionaryWithObjectsAndKeys:@1, @"a", @2, @"b", nil]), d);
  THROWS(NSInvalidArgumentException, ({ id none = nil; @{@"a" : none}; }));
  NSMutableDictionary *md = [d mutableCopy];
  md[@"c"] = @3;
  md[@"a"] = nil;
  [md removeObjectForKey:@"nothing"];
  SAME(md, (@{@"b" : @2, @"c" : @3}));
  THROWS(NSInvalidArgumentException, [md setObject:(id _Nonnull)nil forKey:@"x"]);
  NSMutableString *key = [NSMutableString stringWithString:@"k"];
  md[key] = @4;
  [key appendString:@"2"];
  SAME(md[@"k"], @4);
  for (int i = 0; i < 500; i++) md[[Key n:i]] = @(i);
  for (int i = 0; i < 500; i += 2) [md removeObjectForKey:[Key n:i]];
  INT(md.count, 253);
  SAME(md[[Key n:251]], @251);
  SAME(md[[Key n:250]], nil);
  THROWS(NSGenericException, ({ for (id k in md) [md removeObjectForKey:k]; }));

  NSSet *s = [NSSet setWithObjects:@1, @2, @2, nil];
  INT(s.count, 2);
  CHECK([s containsObject:@1] && [s isEqual:([NSSet setWithArray:@[ @2, @1 ]])] && [[s member:@2] isEqual:@2]);
  NSMutableSet *ms = [s mutableCopy];
  [ms unionSet:[NSSet setWithObject:@3]];
  [ms minusSet:[NSSet setWithObject:@1]];
  [ms intersectSet:([NSSet setWithObjects:@3, @4, nil])];
  SAME(ms, [NSSet setWithObject:@3]);
  CHECK([ms isSubsetOfSet:([NSSet setWithObjects:@3, @4, nil])] && ![ms intersectsSet:s]);
  NSCountedSet *cs = [NSCountedSet setWithArray:@[ @"a", @"a", @"b" ]];
  INT([cs countForObject:@"a"], 2);
  [cs removeObject:@"a"];
  CHECK([cs containsObject:@"a"] && cs.count == 2);
  NSMutableOrderedSet *os = [NSMutableOrderedSet orderedSetWithArray:@[ @3, @1, @3, @2 ]];
  SAME(os.array, (@[ @3, @1, @2 ]));
  [os insertObject:@9 atIndex:1];
  [os removeObject:@3];
  SAME(os.array, (@[ @9, @1, @2 ]));
  INT([os indexOfObject:@2], 2);
  NSMapTable *weak = [NSMapTable strongToWeakObjectsMapTable];
  @autoreleasepool { id o = [NSObject new]; [weak setObject:o forKey:@"k"]; CHECK([weak objectForKey:@"k"] == o); }
  SAME([weak objectForKey:@"k"], nil);
  // Nothing of these is left in the pool, which would keep the objects until it empties: Swift's sets and dictionaries go this way.
#define LETS_GO(uses) do { \
    __weak id member; \
    { \
      id o = [[NSObject alloc] init]; \
      member = o; \
      NSMutableSet *set = [[NSMutableSet alloc] initWithCapacity:1]; \
      NSMutableDictionary *dictionary = [[NSMutableDictionary alloc] initWithCapacity:1]; \
      [set addObject:o]; \
      dictionary[@"k"] = o; \
      CHECK(uses); \
    } \
    CHECK(!member); \
  } while (0)
  LETS_GO([[set copy] count] == 1);
  LETS_GO([[[NSSet alloc] initWithSet:set] count] == 1);
  LETS_GO(set.objectEnumerator.nextObject == o);
  LETS_GO(dictionary.objectEnumerator.nextObject == o);
  LETS_GO(set.allObjects.count == 1);
  LETS_GO(dictionary.allValues.count == 1);
  LETS_GO(dictionary.allValues.objectEnumerator.nextObject == o);
  LETS_GO(dictionary.allValues.reverseObjectEnumerator.nextObject == o);
  check_differences();
  NSHashTable *h = [NSHashTable weakObjectsHashTable];
  @autoreleasepool { [h addObject:[NSObject new]]; }
  INT(h.allObjects.count, 0);
}

static NSString *told(id<NSFastEnumeration> changes) {
  NSMutableArray *a = [NSMutableArray array];
  for (NSOrderedCollectionChange *c in changes) {
    NSString *move = c.associatedIndex == NSNotFound ? @"" : F(@">%lu", (unsigned long)c.associatedIndex);
    [a addObject:F(@"%@%lu%@%@", c.changeType == NSCollectionChangeInsert ? @"+" : @"-", (unsigned long)c.index,
                   c.object ?: @"", move)];
  }
  return [a componentsJoinedByString:@" "];
}
static void check_differences(void) {
  NSArray *old = @[ @"a", @"b", @"c", @"d", @"e" ], *new = @[ @"x", @"b", @"e", @"d", @"y" ];
  NSOrderedCollectionDifference *d = [new differenceFromArray:old];
  // In the order to apply it in: removals from the end, then insertions from the start.
  NSMutableArray *rows = [old mutableCopy];
  NSUInteger last = NSNotFound, seen = 0;
  BOOL inserting = NO, ordered = YES;
  for (NSOrderedCollectionChange *c in d) {
    seen++;
    if (c.changeType == NSCollectionChangeRemove) {
      ordered &= !inserting && c.index < last;
      [rows removeObjectAtIndex:c.index];
    } else {
      ordered &= !inserting || c.index > last;
      inserting = YES;
      [rows insertObject:c.object atIndex:c.index];
    }
    last = c.index;
  }
  CHECK(ordered && seen == d.insertions.count + d.removals.count && seen == 6);
  SAME(rows, new);
  SAME([old arrayByApplyingDifference:d], new);
  SAME([new arrayByApplyingDifference:d.inverseDifference], old);
  CHECK(d.hasChanges && ![old differenceFromArray:old].hasChanges && [told([old differenceFromArray:old]) isEqual:@""]);
  SAME(told([@[ @"b", @"a" ] differenceFromArray:@[ @"a", @"b" ]
                                     withOptions:NSOrderedCollectionDifferenceCalculationInferMoves])
                   .length > 0
           ? @"moves"
           : @"",
       @"moves");
  d = [@[ @"b", @"c", @"a" ] differenceFromArray:@[ @"a", @"b", @"c" ]
                                     withOptions:NSOrderedCollectionDifferenceCalculationInferMoves];
  SAME(told(d), @"-0a>2 +2a>0");
  enum {
    OMIT = NSOrderedCollectionDifferenceCalculationOmitInsertedObjects |
           NSOrderedCollectionDifferenceCalculationOmitRemovedObjects
  };
  SAME(told([@[ @"b", @"c" ] differenceFromArray:@[ @"a", @"b" ] withOptions:OMIT]), @"-0 +1");
  d = [@[ @"A", @"c" ] differenceFromArray:@[ @"a", @"b" ] withOptions:0
                      usingEquivalenceTest:^(id x, id y) { return (BOOL) ![x caseInsensitiveCompare:y]; }];
  SAME(told(d), @"-1b +1c");
  NSOrderedCollectionChange *one = [NSOrderedCollectionChange changeWithObject:@"z" type:NSCollectionChangeInsert
                                                                         index:3];
  THROWS(NSInvalidArgumentException, [[NSOrderedCollectionDifference alloc] initWithChanges:@[ one, one ]]);
  SAME(told([[NSOrderedCollectionDifference alloc] initWithInsertIndexes:[NSIndexSet indexSetWithIndex:1]
                                                         insertedObjects:@[ @"i" ]
                                                           removeIndexes:[NSIndexSet indexSetWithIndex:4]
                                                          removedObjects:nil
                                                       additionalChanges:@[ one ]]),
       @"-4 +1i +3z");
}
static NSInteger by_value(id a, id b, void *sign) { return *(int *)sign * [a compare:b]; }
static void check_old_calls(void) {
  NSArray *a = @[ @3, @1, @2 ];
  int down = -1;
  SAME([a sortedArrayUsingFunction:by_value context:&down hint:a.sortedArrayHint], (@[ @3, @2, @1 ]));
  SAME([a indexesOfObjectsAtIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)] options:0
                        passingTest:^BOOL(id o, NSUInteger i, BOOL *stop) { return [o intValue] < 3; }],
       [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(1, 2)]);
  id __unsafe_unretained objects[2], keys[2];
  NSDictionary *d = @{@"a" : @1, @"b" : @2};
  [d getObjects:objects andKeys:keys];
  CHECK([d[keys[0]] isEqual:objects[0]] && [d[keys[1]] isEqual:objects[1]] && ![keys[0] isEqual:keys[1]]);
  NSDate *date = [NSDate dateWithTimeIntervalSince1970:5];
  NSTextCheckingResult *r = [NSTextCheckingResult dateCheckingResultWithRange:NSMakeRange(1, 2) date:date];
  CHECK(r.resultType == NSTextCheckingTypeDate && [r.date isEqual:date] && r.range.length == 2 && !r.addressComponents);
  r = [NSTextCheckingResult addressCheckingResultWithRange:NSMakeRange(0, 4)
                                                components:@{NSTextCheckingCityKey : @"Rome"}];
  CHECK(r.resultType == NSTextCheckingTypeAddress && [r.addressComponents[NSTextCheckingCityKey] isEqual:@"Rome"]);
}

void check_data(void) {
  check_old_calls();
  NSData *d = [NSData dataWithBytes:"hello" length:5];
  INT(d.length, 5);
  SAME(d, [@"hello" dataUsingEncoding:NSUTF8StringEncoding]);
  SAME(d.description, @"{length = 5, bytes = 0x68656c6c6f}");
  SAME([[NSData dataWithBytes:"0123456789abcdef0123456789" length:26] description],
       @"{length = 26, bytes = 0x30313233 34353637 38396162 63646566 ... 32333435 36373839 }");
  SAME([d base64EncodedStringWithOptions:0], @"aGVsbG8=");
  SAME([[NSData alloc] initWithBase64EncodedString:@"aGVsbG8=" options:0], d);
  SAME([[NSData alloc] initWithBase64EncodedString:@"aGVs bG8=" options:0], nil);
  SAME([[NSData alloc] initWithBase64EncodedString:@"aGVs\nbG8=" options:NSDataBase64DecodingIgnoreUnknownCharacters],
       d);
  SAME([d subdataWithRange:NSMakeRange(1, 3)], [NSData dataWithBytes:"ell" length:3]);
  RANGE([d rangeOfData:[NSData dataWithBytes:"l" length:1] options:NSDataSearchBackwards range:NSMakeRange(0, 5)], 3,
        1);
  THROWS(NSRangeException, [d subdataWithRange:NSMakeRange(3, 3)]);
  NSMutableData *m = [d mutableCopy];
  [m appendBytes:" you" length:4];
  [m replaceBytesInRange:NSMakeRange(0, 1) withBytes:"JJ" length:2];
  SAME([[NSString alloc] initWithData:m encoding:NSUTF8StringEncoding], @"JJello you");
  m.length = 12;
  INT(((const char *)m.bytes)[11], 0);
  [m resetBytesInRange:NSMakeRange(0, 2)];
  INT(((const char *)m.bytes)[1], 0);
}

// ---- CoreFoundation ----
static int kept, dropped;
static const void *count_retain(CFAllocatorRef a, const void *v) { kept++; return v; }
static void count_release(CFAllocatorRef a, const void *v) { dropped++; }
static Boolean same_text(const void *a, const void *b) { return !strcmp(a, b); }
static CFHashCode text_hash(const void *p) {
  CFHashCode h = 5381;
  for (const char *s = p; *s; s++) h = h * 33 + (unsigned char)*s;
  return h;
}
static CFComparisonResult by_number(const void *a, const void *b, void *context) {
  ++*(int *)context;
  return a < b ? kCFCompareLessThan : a > b ? kCFCompareGreaterThan : kCFCompareEqualTo;
}
// A URL's bytes and where its parts are in them.
static void bytesOfURLs(void) {
  const char *text = "http://me:pw@host.org:81/a/b?q=1#end";
  NSURL *url = [NSURL URLWithString:@(text)];
  UInt8 bytes[64];
  INT(CFURLGetBytes((__bridge CFURLRef)url, NULL, 0), (CFIndex)strlen(text));
  INT(CFURLGetBytes((__bridge CFURLRef)url, bytes, 5), -1);
  INT(CFURLGetBytes((__bridge CFURLRef)url, bytes, sizeof bytes), (CFIndex)strlen(text));
  static const struct { CFURLComponentType type; const char *part; } parts[] = {
      {kCFURLComponentScheme, "http"}, {kCFURLComponentNetLocation, "me:pw@host.org:81"}, {kCFURLComponentPath, "/a/b"},
      {kCFURLComponentResourceSpecifier, "?q=1#end"}, {kCFURLComponentUser, "me"}, {kCFURLComponentPassword, "pw"},
      {kCFURLComponentUserInfo, "me:pw"}, {kCFURLComponentHost, "host.org"}, {kCFURLComponentPort, "81"},
      {kCFURLComponentQuery, "q=1"}, {kCFURLComponentFragment, "end"}};
  for (size_t i = 0; i < sizeof parts / sizeof *parts; i++) {
    CFRange r = CFURLGetByteRangeForComponent((__bridge CFURLRef)url, parts[i].type, NULL);
    CHECK(r.length == (CFIndex)strlen(parts[i].part) && r.location != kCFNotFound && !memcmp(bytes + r.location, parts[i].part, r.length));
  }
  CFRange around;
  CFURLGetByteRangeForComponent((__bridge CFURLRef)url, kCFURLComponentQuery, &around);
  CHECK(!strncmp((char *)bytes + around.location, "?q=1#", around.length) && around.length == 5);
  INT(CFURLGetByteRangeForComponent((__bridge CFURLRef)[NSURL URLWithString:@"http://host/"], kCFURLComponentQuery, &around).location, kCFNotFound);
  INT(around.length, 0);
  INT(CFURLGetByteRangeForComponent((__bridge CFURLRef)[NSURL URLWithString:@"mailto:a@b.org"], kCFURLComponentResourceSpecifier, NULL).location, 7);
  NSURL *made = CFBridgingRelease(CFURLCreateAbsoluteURLWithBytes(NULL, (const UInt8 *)"../c?x", 6, kCFStringEncodingUTF8, (__bridge CFURLRef)url, true));
  CHECK([made.relativeString isEqual:@"http://me:pw@host.org:81/c?x"] && !made.baseURL);
  CHECK(!CFURLCreateAbsoluteURLWithBytes(NULL, (const UInt8 *)"a/b", 3, kCFStringEncodingUTF8, NULL, true));
}
static void add_up(const void *key, const void *value, void *sum) { *(long *)sum += (long)value; }
// How clang writes @[] and @{} for iOS 16 and later: the address of an object, not of a pointer to one.
extern const struct { void *isa; } __NSArray0__struct, __NSDictionary0__struct;
static int freed_with, info_kept, info_let_go;
static const void *keep_info(const void *info) { info_kept++; return info; }
static void let_info_go(const void *info) { info_let_go++; }
static void *own_allocate(CFIndex n, CFOptionFlags hint, void *info) { return (char *)calloc(1, (size_t)n + 16) + 16; }  // an address that free() does not take
static void own_free(void *p, void *info) { freed_with += *(int *)info; free((char *)p - 16); }
static void check_allocators(void) {
  int seven = 7;
  CFAllocatorContext c = {.info = &seven, .retain = keep_info, .release = let_info_go, .allocate = own_allocate, .deallocate = own_free}, got = {0};
  @autoreleasepool {
    CFAllocatorRef a = CFAllocatorCreate(kCFAllocatorDefault, &c);
    CHECK(a && CFGetTypeID(a) == CFAllocatorGetTypeID() && info_kept == 1);
    CFAllocatorGetContext(a, &got);
    CHECK(got.info == &seven && got.deallocate == own_free);
    CHECK(CFAllocatorGetPreferredSizeForSize(a, 5, 0) == 5 && !CFAllocatorAllocate(a, 0, 0));
    char *p = CFAllocatorAllocate(a, 4, 0);
    memcpy(p, "abc", 4);
    CFDataRef d = CFDataCreateWithBytesNoCopy(NULL, (const UInt8 *)p, 4, a);
    CFRelease(a);
    CHECK(CFDataGetBytePtr(d) == (const UInt8 *)p && !freed_with && !info_let_go);  // the data keeps it
    CFRelease(d);
    CHECK(freed_with == 7 && info_let_go == 1);
    a = CFAllocatorCreate(NULL, &c);
    p = CFAllocatorAllocate(a, 4, 0);
    memcpy(p, "xyz", 4);
    CFStringRef s = CFStringCreateWithCStringNoCopy(NULL, p, kCFStringEncodingUTF8, a);
    CHECK([(__bridge NSString *)s isEqual:@"xyz"]);
    CFRelease(s);
    CFRelease(a);
  }
  CHECK(freed_with == 14 && info_let_go == 2);
}
void check_core(void) {
  check_allocators();
  const UniChar ascii[] = {'a', 'b', 'c'};
  CFStringRef wide = CFStringCreateWithCharactersNoCopy(NULL, ascii, 3, kCFAllocatorNull);
  CHECK(wide && !CFStringGetCStringPtr(wide, kCFStringEncodingASCII));
  CHECK(CFStringGetCharactersPtr(wide) && !memcmp(CFStringGetCharactersPtr(wide), ascii, sizeof ascii));
  CFRelease(wide);
  CFStringRef smallString = CFStringCreateWithCString(NULL, "abc", kCFStringEncodingASCII);
  CHECK(smallString && !CFStringGetCStringPtr(smallString, kCFStringEncodingUTF8) && !CFStringGetCharactersPtr(smallString));
  char copied[4];
  CHECK(CFStringGetCString(smallString, copied, sizeof copied, kCFStringEncodingUTF8) && !strcmp(copied, "abc"));
  CFRelease(smallString);
  SAME((__bridge id)(void *)&__NSArray0__struct, @[]);
  SAME((__bridge id)(void *)&__NSDictionary0__struct, @{});
  CFMutableArrayRef a = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks);
  CFArrayAppendValue(a, CFSTR("x"));
  CFArrayInsertValueAtIndex(a, 0, CFSTR("y"));
  SAME((__bridge id)a, (@[ @"y", @"x" ]));
  INT(CFArrayGetCount(a), 2);
  INT(CFArrayGetFirstIndexOfValue(a, CFRangeMake(0, 2), CFSTR("x")), 1);
  INT(CFArrayGetFirstIndexOfValue(a, CFRangeMake(0, 1), CFSTR("x")), kCFNotFound);
  INT(CFGetTypeID(a), CFArrayGetTypeID());
  CFRelease(a);
  CFMutableArrayRef raw = CFArrayCreateMutable(NULL, 0, NULL);
  for (long i = 0; i < 20; i++) CFArrayAppendValue(raw, (void *)((i * 7) % 20));
  int compared = 0;
  CFArraySortValues(raw, CFRangeMake(0, 20), by_number, &compared);
  BOOL sorted = YES;
  for (long i = 0; i < 20; i++) if ((long)CFArrayGetValueAtIndex(raw, i) != i) sorted = NO;
  CHECK(sorted && compared > 10);
  CFArrayRemoveValueAtIndex(raw, 0);
  CHECK(CFArrayContainsValue(raw, CFRangeMake(0, 19), (void *)5) &&
        !CFArrayContainsValue(raw, CFRangeMake(0, 19), NULL));
  CFRelease(raw);
  CFArrayCallBacks counting = {0, count_retain, count_release, NULL, NULL};
  raw = CFArrayCreateMutable(NULL, 0, &counting);
  CFArrayAppendValue(raw, "one");
  CFArrayAppendValue(raw, "two");
  CFArraySetValueAtIndex(raw, 0, "three");
  CHECK(kept == 3 && dropped == 1);
  CFRelease(raw);
  INT(dropped, 3);
  CFDictionaryKeyCallBacks texts = {0, NULL, NULL, NULL, same_text, text_hash};
  CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &texts, NULL);
  char keys[100][8];
  for (long i = 0; i < 100; i++) { snprintf(keys[i], 8, "k%ld", i); CFDictionarySetValue(d, keys[i], (void *)i); }
  INT(CFDictionaryGetCount(d), 100);
  char look[] = "k57";
  INT((long)CFDictionaryGetValue(d, look), 57);
  const void *zero = "unset";
  CHECK(CFDictionaryGetValueIfPresent(d, "k0", &zero) && zero == NULL &&
        !CFDictionaryGetValueIfPresent(d, "none", NULL));
  long sum = 0;
  CFDictionaryApplyFunction(d, add_up, &sum);
  INT(sum, 4950);
  CFDictionaryRemoveValue(d, look);
  CHECK(!CFDictionaryContainsKey(d, "k57") && CFDictionaryGetCount(d) == 99);
  CFDictionaryAddValue(d, "k1", (void *)1000);
  INT((long)CFDictionaryGetValue(d, "k1"), 1);
  CFDictionaryReplaceValue(d, "k1", (void *)1000);
  INT((long)CFDictionaryGetValue(d, "k1"), 1000);
  CFRelease(d);
  d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  NSObject *plain = [NSObject new];  // cannot be copied: a CF dictionary keeps it
  CFDictionarySetValue(d, (__bridge void *)plain, CFSTR("v"));
  SAME((__bridge id)CFDictionaryGetValue(d, (__bridge void *)plain), @"v");
  INT(CFGetTypeID(d), CFDictionaryGetTypeID());
  CFRelease(d);
  CFMutableSetRef set = CFSetCreateMutable(NULL, 0, NULL);
  for (long i = 1; i < 50; i++) CFSetAddValue(set, (void *)(i % 10 + 1));
  INT(CFSetGetCount(set), 10);
  CFSetRemoveValue(set, (void *)3);
  CHECK(!CFSetContainsValue(set, (void *)3) && CFSetContainsValue(set, (void *)4));
  CFRelease(set);

  CFStringRef s = CFStringCreateWithCString(NULL, "h\xC3\xA9llo", kCFStringEncodingUTF8);
  INT(CFStringGetLength(s), 5);
  char buf[16];
  CHECK(CFStringGetCString(s, buf, 16, kCFStringEncodingUTF8) && !strcmp(buf, "h\xC3\xA9llo") &&
        !CFStringGetCString(s, buf, 4, kCFStringEncodingUTF8));
  CFIndex used;
  UInt8 bytes[16];
  INT(CFStringGetBytes(s, CFRangeMake(0, 5), kCFStringEncodingASCII, '?', false, bytes, 16, &used), 5);
  CHECK(used == 5 && !memcmp(bytes, "h?llo", 5));
  INT(CFStringGetBytes(s, CFRangeMake(0, 5), kCFStringEncodingASCII, 0, false, bytes, 16, &used), 1);
  INT(CFStringGetBytes(s, CFRangeMake(0, 5), kCFStringEncodingUTF8, 0, false, bytes, 2, &used), 1);
  CFRange r = CFStringFind(s, CFSTR("LLO"), kCFCompareCaseInsensitive);
  CHECK(r.location == 2 && r.length == 3 && CFStringFind(s, CFSTR("z"), 0).location == kCFNotFound);
  INT(CFStringCompare(CFSTR("a10"), CFSTR("a9"), kCFCompareNumerically), kCFCompareGreaterThan);
  CFRelease(s);
  s = CFStringCreateWithFormat(NULL, NULL, CFSTR("%@-%d"), CFSTR("n"), 5);
  SAME((__bridge id)s, @"n-5");
  CHECK(!strcmp(CFStringGetCStringPtr(s, kCFStringEncodingASCII) ?: "n-5", "n-5"));
  CFRelease(s);
  CFMutableStringRef m = CFStringCreateMutable(NULL, 0);
  CFStringAppend(m, CFSTR("  abc "));
  CFStringAppendFormat(m, NULL, CFSTR("%d"), 7);
  CFStringTrimWhitespace(m);
  CFStringUppercase(m, NULL);
  INT(CFStringFindAndReplace(m, CFSTR("B"), CFSTR("--"), CFRangeMake(0, CFStringGetLength(m)), 0), 1);
  SAME((__bridge id)m, @"A--C 7");
  CFRelease(m);
  INT(CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingUTF8), NSUTF8StringEncoding);
  INT(CFStringConvertEncodingToNSStringEncoding(kCFStringEncodingUTF16LE), NSUTF16LittleEndianStringEncoding);
  INT(CFStringConvertNSStringEncodingToEncoding(NSISOLatin1StringEncoding), kCFStringEncodingISOLatin1);
  INT(CFStringConvertIANACharSetNameToEncoding(CFSTR("UTF-8")), kCFStringEncodingUTF8);

  int i = -300, back = 0;
  CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &i);
  CHECK(CFNumberGetValue(n, kCFNumberIntType, &back) && back == -300 && CFNumberGetType(n) == kCFNumberSInt32Type);
  char small;
  CHECK(!CFNumberGetValue(n, kCFNumberCharType, &small));
  SAME((__bridge id)n, @-300);
  CFRelease(n);
  CHECK(CFGetTypeID(kCFBooleanTrue) == CFBooleanGetTypeID() && CFBooleanGetValue(kCFBooleanTrue) &&
        CFGetTypeID((__bridge CFTypeRef) @1) == CFNumberGetTypeID());
  CHECK(kCFNull == (__bridge CFNullRef)[NSNull null] &&
        CFEqual(CFSTR("a"), (__bridge CFTypeRef)[NSMutableString stringWithString:@"a"]));
  CFUUIDRef u = CFUUIDCreateFromString(NULL, CFSTR("68753A44-4D6F-1226-9C60-0050E4C00067"));
  SAME(CFBridgingRelease(CFUUIDCreateString(NULL, u)), @"68753A44-4D6F-1226-9C60-0050E4C00067");
  INT(CFUUIDGetUUIDBytes(u).byte1, 0x75);
  CFRelease(u);
  CFDataRef data = CFDataCreate(NULL, (const UInt8 *)"abc", 3);
  CHECK(CFDataGetLength(data) == 3 && CFDataGetBytePtr(data)[2] == 'c');
  CFRelease(data);
  INT(CFSwapInt32HostToBig(0x01020304), 0x04030201);
  INT(CFSwapInt32HostToLittle(0x01020304), 0x01020304);
  CFCharacterSetRef digits = CFCharacterSetGetPredefined(kCFCharacterSetDecimalDigit);
  CHECK(CFCharacterSetIsCharacterMember(digits, '7') && !CFCharacterSetIsCharacterMember(digits, 'x'));
  CFMutableCharacterSetRef other = CFCharacterSetCreateMutableCopy(NULL, digits);
  CFCharacterSetAddCharactersInString(other, CFSTR("xy"));
  CFCharacterSetInvert(other);
  CHECK(!CFCharacterSetIsCharacterMember(other, 'x') && !CFCharacterSetIsCharacterMember(other, '7') &&
        CFCharacterSetIsCharacterMember(other, 'z'));
  CFRelease(other);
  SAME(CFBridgingRelease(CFURLCreateStringByReplacingPercentEscapes(NULL, CFSTR("a%20b%2Fc%C3%BC%zz"), CFSTR(""))),
       @"a b/cü%zz");
  SAME(CFBridgingRelease(CFURLCreateStringByReplacingPercentEscapesUsingEncoding(NULL, CFSTR("a%20b%2Fc"), CFSTR("/"),
                                                                                 kCFStringEncodingUTF8)),
       @"a b%2Fc");
  SAME(CFBridgingRelease(CFURLCreateStringByReplacingPercentEscapes(NULL, CFSTR("a%20b"), NULL)), @"a%20b");
  bytesOfURLs();
  CHECK(!CFURLCreateStringByReplacingPercentEscapes(NULL, CFSTR("%FF"), CFSTR("")));  // no UTF-8
  id object = [NSObject new];
  CFTypeRef held = CFBridgingRetain(object);
  INT(CFGetRetainCount(held), 2);
  CFRelease(held);
}

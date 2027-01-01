#import "Net.h"
#include <stdlib.h>

@interface Person : NSObject <NSSecureCoding>
@property(copy) NSString *name;
@property int age;
@property double height;
@property BOOL happy;
@property(copy) NSArray<Person *> *friends;
@property(strong) Person *boss;
@property(strong) id conditional;
@end
@implementation Person
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_name forKey:@"name"];
  [c encodeInt:_age forKey:@"age"];
  [c encodeDouble:_height forKey:@"height"];
  [c encodeBool:_happy forKey:@"happy"];
  [c encodeObject:_friends forKey:@"friends"];
  [c encodeObject:_boss forKey:@"boss"];
  [c encodeConditionalObject:_conditional forKey:@"cond"];
  [c encodeBytes:(const uint8_t *)"abc" length:3 forKey:@"$bytes"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _name = [c decodeObjectOfClass:[NSString class] forKey:@"name"];
    _age = [c decodeIntForKey:@"age"];
    _height = [c decodeDoubleForKey:@"height"];
    _happy = [c decodeBoolForKey:@"happy"];
    _friends = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [Person class], nil] forKey:@"friends"];
    _boss = [c decodeObjectOfClass:[Person class] forKey:@"boss"];
    _conditional = [c decodeObjectOfClass:[Person class] forKey:@"cond"];
    NSUInteger n = 0;
    const uint8_t *b = [c decodeBytesForKey:@"$bytes" returnedLength:&n];
    if (n != 3 || memcmp(b, "abc", 3)) return nil;
  }
  return self;
}
@end
@interface Insecure : NSObject <NSCoding>
@end
@implementation Insecure
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:@"x"]; [c encodeObject:@2]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  self = [super init];
  return [[c decodeObject] isEqual:@"x"] && [[c decodeObject] isEqual:@2] ? self : nil;
}
@end

static NSData *A(id o) { return [NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:YES error:NULL]; }
static id R(NSData *d, NSArray *classes, NSError **e) { return [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithArray:classes] fromData:d error:e]; }

void CheckArchive(void) {
  Person *p = [Person new], *q = [Person new];
  p.name = @"Ann é";
  p.age = 42;
  p.height = 1.75;
  p.happy = YES;
  q.name = [@"Bob" mutableCopy];
  q.boss = p;
  p.friends = @[q, q];
  p.conditional = q;
  q.conditional = [Person new];  // not archived for its own sake
  NSError *e = nil;
  Person *r = [NSKeyedUnarchiver unarchivedObjectOfClass:[Person class] fromData:A(p) error:&e];
  EQ(e, nil);
  EQ(r.name, @"Ann é");
  EQI(r.age, 42);
  EQD(r.height, 1.75);
  OK(r.happy);
  EQI(r.friends.count, 2);
  OK(r.friends[0] == r.friends[1]);
  OK(r.friends[0].boss == r);
  OK(r.conditional == r.friends[0]);
  EQ(r.friends[0].conditional, nil);
  r.friends[0].boss = nil;
  q.boss = nil;

  // The layout is Apple's.
  NSDictionary *plist = [NSPropertyListSerialization propertyListWithData:A(@[@"a", @1, @"a", @YES]) options:0 format:NULL error:NULL];
  EQ(plist[@"$archiver"], @"NSKeyedArchiver");
  EQ(plist[@"$version"], @100000);
  NSArray *objects = plist[@"$objects"];
  EQI(objects.count, 6);
  EQ(objects[0], @"$null");
  EQI([objects[1][@"NS.objects"] count], 4);
  EQ(objects[2], @"a");
  EQ(objects[3], @1);
  EQ(objects[4], @YES);
  EQ(objects[5], (@{@"$classname" : @"NSArray", @"$classes" : @[@"NSArray", @"NSObject"]}));

  // One as macOS writes it
  NSString *xml = @"<?xml version=\"1.0\" encoding=\"UTF-8\"?><plist version=\"1.0\"><dict><key>$archiver</key><string>NSKeyedArchiver</string>"
      @"<key>$objects</key><array><string>$null</string><dict><key>$class</key><dict><key>CF$UID</key><integer>8</integer></dict>"
      @"<key>NS.keys</key><array><dict><key>CF$UID</key><integer>2</integer></dict><dict><key>CF$UID</key><integer>3</integer></dict></array>"
      @"<key>NS.objects</key><array><dict><key>CF$UID</key><integer>4</integer></dict><dict><key>CF$UID</key><integer>6</integer></dict></array>"
      @"</dict><string>date</string><string>text</string><dict><key>$class</key><dict><key>CF$UID</key><integer>5</integer></dict><key>NS.time</key>"
      @"<real>86400</real></dict><dict><key>$classes</key><array><string>NSDate</string><string>NSObject</string></array><key>$classname</key>"
      @"<string>NSDate</string></dict><dict><key>$class</key><dict><key>CF$UID</key><integer>7</integer></dict><key>NS.string</key><string>hey"
      @"</string></dict><dict><key>$classes</key><array><string>NSMutableString</string><string>NSString</string><string>NSObject</string></array>"
      @"<key>$classname</key><string>NSMutableString</string></dict><dict><key>$classes</key><array><string>NSDictionary</string><string>NSObject"
      @"</string></array><key>$classname</key><string>NSDictionary</string></dict></array><key>$top</key><dict><key>root</key><dict><key>CF$UID"
      @"</key><integer>1</integer></dict></dict><key>$version</key><integer>100000</integer></dict></plist>";
  NSDictionary *d = R([xml dataUsingEncoding:NSUTF8StringEncoding], @[[NSDictionary class], [NSString class], [NSDate class]], &e);
  EQ(e, nil);
  EQ(d, (@{@"date" : [NSDate dateWithTimeIntervalSinceReferenceDate:86400], @"text" : @"hey"}));

  // Every value class
  NSArray *all = @[@"s", [@"m" mutableCopy], @1, @2.5, @NO, NSNull.null, [NSDate dateWithTimeIntervalSince1970:1], [@"d" dataUsingEncoding:4],
                   [[@"e" dataUsingEncoding:4] mutableCopy], @{@"k" : @[@1]}, [NSSet setWithObject:@1], [NSURL URLWithString:@"http://a/b"],
                   [NSUUID UUID], [NSValue valueWithRange:NSMakeRange(3, 4)], [NSOrderedSet orderedSetWithObjects:@2, @1, nil],
                   [NSURL URLWithString:@"c" relativeToURL:[NSURL URLWithString:@"http://a/b"]],
                   [NSError errorWithDomain:@"d" code:3 userInfo:@{@"k" : @"v"}], [NSIndexSet indexSetWithIndexesInRange:NSMakeRange(2, 3)],
                   [NSDecimalNumber decimalNumberWithString:@"1.23"], [NSURLRequest requestWithURL:[NSURL URLWithString:@"http://a"]],
                   [NSSortDescriptor sortDescriptorWithKey:@"k" ascending:NO], [NSTimeZone timeZoneWithName:@"Europe/Berlin"],
                   [NSLocale localeWithLocaleIdentifier:@"de_DE"], [NSCharacterSet characterSetWithCharactersInString:@"abc"],
                   [NSIndexPath indexPathWithIndex:4]];
  NSMutableArray *classes = [NSMutableArray array];
  for (id o in all) [classes addObject:[o classForCoder]];
  [classes addObject:[NSArray class]];
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:all requiringSecureCoding:YES error:&e];
  EQ(e, nil);
  NSArray *back = R(data, classes, &e);
  EQ(e, nil);
  EQI(back.count, all.count);
  for (NSUInteger i = 0; i < back.count; i++) EQ(back[i], all[i]);
  if (back.count > 1) [back[1] appendString:@"x"];

  // Mutability is kept
  NSMutableArray *m = R(A([NSMutableArray arrayWithObject:@1]), @[[NSArray class]], NULL);
  [m addObject:@2];
  EQI(m.count, 2);

  // What is not allowed
  e = nil;
  EQ([NSKeyedUnarchiver unarchivedObjectOfClass:[NSString class] fromData:A(p) error:&e], nil);
  EQ(e.domain, NSCocoaErrorDomain);
  EQI(e.code, 4864);
  e = nil;
  EQ(R(A(@[p]), @[[NSArray class]], &e), nil);
  EQI(e.code, 4864);
  EQ(R(A(@[@"plist", @1]), @[[NSArray class]], NULL), (@[@"plist", @1]));  // these pass, with a warning on iOS
  e = nil;
  EQ([NSKeyedArchiver archivedDataWithRootObject:[Insecure new] requiringSecureCoding:YES error:&e], nil);
  EQI(e.code, 4866);
  data = [NSKeyedArchiver archivedDataWithRootObject:[Insecure new] requiringSecureCoding:NO error:NULL];
  OK([[NSKeyedUnarchiver unarchiveTopLevelObjectWithData:data error:NULL] isKindOfClass:[Insecure class]]);
  e = nil;
  EQ([NSKeyedUnarchiver unarchivedObjectOfClass:[Insecure class] fromData:data error:&e], nil);
  EQI(e.code, 4864);
  e = nil;
  EQ([NSKeyedUnarchiver unarchivedObjectOfClass:[Person class] fromData:[@"junk" dataUsingEncoding:4] error:&e], nil);
  EQI(e.code, 4864);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
  EQ(Raises(^{ [NSKeyedUnarchiver unarchiveObjectWithData:[@"junk" dataUsingEncoding:4]]; }), NSInvalidArgumentException);
  EQ([[NSKeyedUnarchiver unarchiveObjectWithData:[NSKeyedArchiver archivedDataWithRootObject:p]] name], @"Ann é");
#pragma clang diagnostic pop
  EQ([NSKeyedUnarchiver unarchivedArrayOfObjectsOfClass:[NSString class] fromData:A(@[@"a"]) error:NULL], @[@"a"]);
  EQ([NSKeyedUnarchiver unarchivedArrayOfObjectsOfClass:[NSString class] fromData:A(@[@1]) error:&e], nil);
  EQ(([NSKeyedUnarchiver unarchivedDictionaryWithKeysOfClass:[NSString class] objectsOfClass:[NSNumber class] fromData:A(@{@"a" : @1}) error:NULL]),
     @{@"a" : @1});

  // Names for classes, several top-level keys
  NSKeyedArchiver *w = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [w setClassName:@"Mensch" forClass:[Person class]];
  [w encodeObject:p forKey:@"p"];
  [w encodeInteger:7 forKey:@"seven"];
  [w encodeFloat:0.5 forKey:@"half"];
  [w finishEncoding];
  EQ(Raises(^{ [w encodeInt:1 forKey:@"late"]; }), NSInvalidArchiveOperationException);
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:w.encodedData error:NULL];
  EQI([u decodeIntegerForKey:@"seven"], 7);
  EQD([u decodeDoubleForKey:@"half"], 0.5);
  OK([u containsValueForKey:@"p"]);
  OK(![u containsValueForKey:@"q"]);
  EQ([u decodeObjectOfClass:[Person class] forKey:@"p"], nil);
  OK([u.error.localizedDescription length] > 0);
  EQI([u decodeIntegerForKey:@"seven"], 0);  // nothing more after an error
  u = [[NSKeyedUnarchiver alloc] initForReadingFromData:w.encodedData error:NULL];
  [u setClass:[Person class] forClassName:@"Mensch"];
  EQ([[u decodeObjectOfClass:[Person class] forKey:@"p"] name], @"Ann é");
  EQ([u decodeObjectForKey:@"seven"], nil);  // no object
  p.friends = nil;
  p.conditional = nil;

  // Changed at random: an object or an error
  NSArray *seeds = @[A(@{@"a" : @[@1, @"two", [NSDate date]], @"b" : [NSSet setWithObjects:@1, @2, nil], @"c" : [@"mm" mutableCopy]}), A(all), A(p),
                     [xml dataUsingEncoding:NSUTF8StringEncoding]];
  [classes addObject:[Person class]];
  [classes addObject:[NSObject class]];
  srandom(3);
  for (int i = 0; i < Rounds(4000); i++) @autoreleasepool {
    NSMutableData *bytes = [seeds[i % 4] mutableCopy];
    uint8_t *b = bytes.mutableBytes;
    for (int k = random() % 5; k >= 0; k--) {
      size_t at = random() % bytes.length;
      b[at] = i % 4 == 3 ? (b[at] >= '0' && b[at] <= '9' ? '0' + random() % 10 : b[at]) : random() % 2 ? random() % 32 : b[at] ^ 1 << random() % 8;
    }
    NSError *err = nil;
    [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithArray:classes] fromData:bytes error:&err];
  }
  gChecks++;
}

@interface Watcher : NSObject <NSCacheDelegate>
@property NSMutableArray *gone;
@end
@implementation Watcher
- (void)cache:(NSCache *)cache willEvictObject:(id)o { [self.gone addObject:o]; }
@end

void CheckCollections(void) {
  // A full one goes in the little stack of a thread: its entries do not own one another.
  __block BOOL gone = NO;
  NSThread *small = [[NSThread alloc] initWithBlock:^{
    @autoreleasepool {
      NSCache *full = [NSCache new];
      for (int i = 0; i < 20000; i++) [full setObject:@(i) forKey:@(-i)];
    }
    gone = YES;
  }];
  small.stackSize = 512 * 1024;
  [small start];
  OK(Wait(20, ^{ return gone; }));

  NSCache *c = [NSCache new];
  Watcher *w = [Watcher new];
  w.gone = [NSMutableArray array];
  c.delegate = w;
  c.countLimit = 2;
  [c setObject:@"1" forKey:@"a"];
  [c setObject:@"2" forKey:@"b"];
  EQ([c objectForKey:@"a"], @"1");
  [c setObject:@"3" forKey:@"c"];
  EQ([c objectForKey:@"b"], nil);  // used longest ago
  EQ([c objectForKey:@"a"], @"1");
  EQ(w.gone, @[@"2"]);
  c.countLimit = 0;
  c.totalCostLimit = 10;
  [c setObject:@"big" forKey:@"d" cost:11];
  EQ([c objectForKey:@"d"], nil);
  [c removeAllObjects];
  EQ([c objectForKey:@"a"], nil);
  c.delegate = nil;

  NSArray *people = @[@{@"n" : @"b", @"a" : @2}, @{@"n" : @"A", @"a" : @1}, @{@"n" : @"c", @"a" : @1}, @{@"n" : @"a"}];
  NSSortDescriptor *age = [NSSortDescriptor sortDescriptorWithKey:@"a" ascending:YES];
  NSSortDescriptor *name = [NSSortDescriptor sortDescriptorWithKey:@"n" ascending:NO selector:@selector(caseInsensitiveCompare:)];
  NSArray *sorted = [people sortedArrayUsingDescriptors:@[age, name]];
  EQ([sorted valueForKey:@"n"], (@[@"a", @"c", @"A", @"b"]));  // a missing age is the smallest
  sorted = [people sortedArrayUsingDescriptors:@[[age reversedSortDescriptor]]];
  EQ([sorted valueForKey:@"n"], (@[@"b", @"A", @"c", @"a"]));
  EQ(age.description, @"(a, ascending, compare:)");
  NSMutableArray *m = [@[@3, @1, @2] mutableCopy];
  [m sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:nil ascending:YES]]];
  EQ(m, (@[@1, @2, @3]));
  [m sortUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"self" ascending:YES comparator:^NSComparisonResult(id a, id b) {
    return [b compare:a];
  }]]];
  EQ(m, (@[@3, @2, @1]));
  EQ(([[NSSet setWithObjects:@2, @1, nil] sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"self" ascending:YES]]]), (@[@1, @2]));
}

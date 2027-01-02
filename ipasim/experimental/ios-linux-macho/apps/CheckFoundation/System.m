// Notifications, files, user defaults, bundles.
#import "Check.h"
@interface Listener : NSObject
@property int heard;
@property(strong) NSNotification *last;
@end
@implementation Listener
- (void)hear:(NSNotification *)n { self.heard++; self.last = n; }
@end
static void check_gone_observers(void) {
  NSNotificationCenter *c = [NSNotificationCenter new];
  Listener *l = [Listener new];
  NSObject *sender = [NSObject new];
  [c addObserver:l selector:@selector(hear:) name:@"N" object:nil];
  @autoreleasepool {
    for (int i = 0; i < 2000; i++) {
      Listener *gone = [Listener new];
      [c addObserver:gone selector:@selector(hear:) name:@"N" object:i & 1 ? sender : nil];
      [c addObserver:gone selector:@selector(hear:) name:i & 2 ? @"M" : nil object:nil];
    }
  }
  [c addObserver:l selector:@selector(hear:) name:@"N" object:nil];
  NSDictionary<NSString *, NSArray *> *named = [c valueForKey:@"named"];
  NSArray *unnamed = [c valueForKey:@"unnamed"];
  CHECK(named[@"N"].count == 2002 && named[@"M"].count == 1000 && unnamed.count == 1000);
  [c postNotificationName:@"N" object:nil];
  CHECK(l.heard == 2 && named[@"N"].count == 2 && named[@"M"].count == 1000 && unnamed.count == 0);
  [c postNotificationName:@"M" object:nil];
  CHECK(l.heard == 2 && !named[@"M"]);
  [c removeObserver:l];
  INT(named.count, 0);
}
void check_notifications(void) {
  NSNotificationCenter *c = NSNotificationCenter.defaultCenter;
  Listener *l = [Listener new];
  id one = [NSObject new], two = [NSObject new];
  [c addObserver:l selector:@selector(hear:) name:@"N" object:one];
  [c postNotificationName:@"N" object:two];
  [c postNotificationName:@"M" object:one];
  INT(l.heard, 0);
  [c postNotificationName:@"N" object:one userInfo:@{@"k" : @1}];
  INT(l.heard, 1);
  SAME(l.last.userInfo, @{@"k" : @1});
  CHECK(l.last.object == one && [l.last.name isEqual:@"N"]);
  [c removeObserver:l name:@"M" object:nil];
  [c postNotificationName:@"N" object:one];
  INT(l.heard, 2);
  [c addObserver:l selector:@selector(hear:) name:@"N" object:nil];
  [c postNotificationName:@"N" object:one];
  INT(l.heard, 4);
  [c removeObserver:l];
  [c postNotificationName:@"N" object:one];
  INT(l.heard, 4);
  __block int blocks = 0;
  id token = [c addObserverForName:@"B" object:nil queue:nil usingBlock:^(NSNotification *n) { blocks++; }];
  [c postNotificationName:@"B" object:nil];
  [c removeObserver:token];
  [c postNotificationName:@"B" object:nil];
  INT(blocks, 1);
  @autoreleasepool { [c addObserver:[Listener new] selector:@selector(hear:) name:@"N" object:nil]; }
  [c postNotificationName:@"N" object:nil];  // the observer is gone
  check_gone_observers();
  [c addObserver:l selector:@selector(hear:) name:@"Q" object:nil];
  l.heard = 0;
  NSNotification *q = [NSNotification notificationWithName:@"Q" object:one];
  for (int i = 0; i < 3; i++) [NSNotificationQueue.defaultQueue enqueueNotification:q postingStyle:NSPostASAP];
  INT(l.heard, 0);
  [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  INT(l.heard, 1);
  [NSNotificationQueue.defaultQueue enqueueNotification:q postingStyle:NSPostNow];
  INT(l.heard, 2);
  [c removeObserver:l];
}

static NSString *path(NSString *name) { return [NSTemporaryDirectory() stringByAppendingPathComponent:name]; }
static NSArray *dates(NSURL *u) {
  NSArray *keys = @[ NSURLContentAccessDateKey, NSURLContentModificationDateKey ];
  return [[u resourceValuesForKeys:keys error:NULL] objectsForKeys:keys notFoundMarker:NSNull.null];
}
void check_files(void) {
  NSFileManager *f = NSFileManager.defaultManager;
  NSError *e = nil;
  NSString *home = NSHomeDirectory(),
           *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
  SAME(docs, [home stringByAppendingPathComponent:@"Documents"]);
  SAME(NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES),
       @[ [home stringByAppendingPathComponent:@"Library/Caches"] ]);
  SAME(NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, NO), @[ @"~/Documents" ]);
  SAME([f URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject.path, docs);
  SAME(@"~/x".stringByExpandingTildeInPath, [home stringByAppendingPathComponent:@"x"]);
  BOOL dir = NO;
  CHECK([f fileExistsAtPath:docs isDirectory:&dir] && dir && [f fileExistsAtPath:NSTemporaryDirectory()] &&
        [NSTemporaryDirectory() hasSuffix:@"/"]);
  for (NSString *old in [f contentsOfDirectoryAtPath:NSTemporaryDirectory() error:NULL])
    [f removeItemAtPath:path(old) error:NULL];
  CHECK([@"one" writeToFile:path(@"a.txt") atomically:YES encoding:NSUTF8StringEncoding error:&e] && !e);
  SAME([NSString stringWithContentsOfFile:path(@"a.txt") encoding:NSUTF8StringEncoding error:&e], @"one");
  SAME([NSData dataWithContentsOfFile:path(@"a.txt")], [@"one" dataUsingEncoding:NSUTF8StringEncoding]);
  // Apps take the bytes of a text file for a C string: FLEX does.
  THROWS(NSMallocException, [NSMutableData dataWithLength:1ul << 60]);  // not data of that length without any bytes
  NSData *text = [NSMutableData dataWithLength:39];
  [text writeToFile:path(@"text") atomically:NO];
  int unended = 0;
  for (int i = 0; i < 50; i++) {
    volatile char *used[20];  // volatile: or the compiler leaves all this out
    for (int k = 0; k < 20; k++) {
      used[k] = malloc(40);
      for (int b = 0; b < 40; b++) used[k][b] = 'x';
    }
    for (int k = 0; k < 20; k++) free((void *)used[k]);
    unended += ((const char *)[NSData dataWithContentsOfFile:path(@"text")].bytes)[39] != 0;
  }
  INT(unended, 0);
  [NSFileManager.defaultManager removeItemAtPath:path(@"text") error:NULL];
  // pathForResource:ofType: gave nothing: apps look at the result.
  NSString *none = nil;
  NSURL *nowhere = nil;
  CHECK(![NSData dataWithContentsOfFile:none] && ![[NSData alloc] initWithContentsOfFile:none]);
  CHECK(![NSData dataWithContentsOfURL:nowhere] && ![[NSData alloc] initWithContentsOfURL:nowhere]);
  NSError *unnamed = nil;
  CHECK(![NSString stringWithContentsOfFile:none encoding:NSUTF8StringEncoding error:&unnamed]);
  INT(unnamed.code, NSFileReadInvalidFileNameError);
  CHECK(![NSString stringWithContentsOfFile:none usedEncoding:NULL error:NULL]);
  CHECK(![NSString stringWithContentsOfURL:nowhere encoding:NSUTF8StringEncoding error:NULL]);
  CHECK(![NSString stringWithContentsOfURL:nowhere usedEncoding:NULL error:NULL]);
  CHECK(![NSArray arrayWithContentsOfURL:nowhere] && ![NSMutableArray arrayWithContentsOfURL:nowhere]);
  CHECK(![NSDictionary dictionaryWithContentsOfURL:nowhere] && ![NSMutableDictionary dictionaryWithContentsOfURL:nowhere]);
  // Mapped, a file of 1 TB takes no memory but for what is looked at. It stays when its name goes, and zeros follow it.
  NSString *film = path(@"film");
  for (NSNumber *size in @[ @(1ll << 40), @((1ll << 20) + 5), @(1ll << 20) ]) {
    long long n = size.longLongValue;
    [[@"begin" dataUsingEncoding:NSUTF8StringEncoding] writeToFile:film atomically:NO];
    if (truncate(film.fileSystemRepresentation, n)) continue;
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:film];
    [h seekToFileOffset:n - 3];
    [h writeData:[@"end" dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
    for (NSNumber *how in @[ @(NSDataReadingMappedIfSafe), @(NSDataReadingMappedAlways) ]) {
      NSData *mapped = [NSData dataWithContentsOfURL:[NSURL fileURLWithPath:film] options:how.unsignedIntegerValue error:&e];
      INT(mapped.length, n);
      if (how.intValue == NSDataReadingMappedAlways) [f removeItemAtPath:film error:NULL];
      if (mapped.length == n) CHECK(!memcmp(mapped.bytes, "begin", 6) && !memcmp((const char *)mapped.bytes + n - 3, "end", 4));
      CHECK([NSData dataWithData:mapped].bytes == mapped.bytes && [mapped copy] == mapped);
    }
  }
  CHECK(![NSData dataWithContentsOfFile:film options:NSDataReadingMappedIfSafe error:&e]);
  INT(e.code, NSFileReadNoSuchFileError);
  // More than there is memory for.
  NSString *huge = path(@"huge");
  [NSData.data writeToFile:huge atomically:NO];
  if (!truncate(huge.fileSystemRepresentation, 1ll << 42)) {
    NSError *much = nil;
    CHECK(![NSData dataWithContentsOfFile:huge options:0 error:&much] && much);
  }
  [NSFileManager.defaultManager removeItemAtPath:huge error:NULL];
  SAME([NSString stringWithContentsOfFile:path(@"no.txt") encoding:NSUTF8StringEncoding error:&e], nil);
  INT(e.code, NSFileReadNoSuchFileError);
  SAME(e.domain, NSCocoaErrorDomain);
  SAME(e.localizedDescription, @"The file “no.txt” couldn’t be opened because there is no such file.");
  SAME(e.userInfo[NSFilePathErrorKey], path(@"no.txt"));
  INT([e.userInfo[NSUnderlyingErrorKey] code], 2);
  CHECK(![@"x" writeToFile:path(@"none/a.txt") atomically:NO encoding:NSUTF8StringEncoding error:&e]);
  INT(e.code, NSFileNoSuchFileError);
  CHECK(![f createDirectoryAtPath:path(@"d/e/f") withIntermediateDirectories:NO attributes:nil error:&e]);
  CHECK([f createDirectoryAtPath:path(@"d/e/f") withIntermediateDirectories:YES attributes:nil error:&e]);
  CHECK([f createDirectoryAtPath:path(@"d/e/f") withIntermediateDirectories:YES attributes:nil error:&e]);
  CHECK(![f createDirectoryAtPath:path(@"d") withIntermediateDirectories:NO attributes:nil error:&e]);
  INT(e.code, NSFileWriteFileExistsError);
  CHECK([f createFileAtPath:path(@"d/x") contents:[NSData dataWithBytes:"12345" length:5] attributes:nil]);
  CHECK([f copyItemAtPath:path(@"d") toPath:path(@"copy") error:&e] && [f contentsEqualAtPath:path(@"d/x")
                                                                                      andPath:path(@"copy/x")]);
  CHECK(![f copyItemAtPath:path(@"a.txt") toPath:path(@"copy") error:&e] && e.code == NSFileWriteFileExistsError);
  CHECK([f moveItemAtPath:path(@"copy/x") toPath:path(@"copy/y") error:&e] && ![f fileExistsAtPath:path(@"copy/x")]);
  SAME([[f contentsOfDirectoryAtPath:path(@"copy") error:&e] sortedArrayUsingSelector:@selector(compare:)],
       (@[ @"e", @"y" ]));
  SAME([[f subpathsOfDirectoryAtPath:path(@"copy") error:&e] sortedArrayUsingSelector:@selector(compare:)],
       (@[ @"e", @"e/f", @"y" ]));
  NSMutableSet *seen = [NSMutableSet set];
  NSDirectoryEnumerator *walk = [f enumeratorAtPath:path(@"copy")];
  for (NSString *p in walk) { [seen addObject:p]; if ([p isEqual:@"e"]) [walk skipDescendants]; }
  SAME(seen, ([NSSet setWithObjects:@"e", @"y", nil]));
  NSDictionary *at = [f attributesOfItemAtPath:path(@"d/x") error:&e];
  INT(at.fileSize, 5);
  SAME(at.fileType, NSFileTypeRegular);
  CHECK(fabs(at.fileModificationDate.timeIntervalSinceNow) < 60 && at[NSFileSystemFileNumber] != nil);
  SAME([f attributesOfItemAtPath:path(@"d") error:&e].fileType, NSFileTypeDirectory);
  NSDate *then = [NSDate dateWithTimeIntervalSince1970:1000000000];
  CHECK([f setAttributes:@{
    NSFileModificationDate : then,
    NSFilePosixPermissions : @0600
  }
            ofItemAtPath:path(@"d/x")
                   error:&e]);
  at = [f attributesOfItemAtPath:path(@"d/x") error:&e];
  SAME(at.fileModificationDate, then);
  SAME(at.fileCreationDate, then);  // no file is older than its creation
  INT(at.filePosixPermissions, 0600);
  NSDate *earlier = [then dateByAddingTimeInterval:-86400.25], *created = nil;
  CHECK([f setAttributes:@{NSFileCreationDate : earlier} ofItemAtPath:path(@"d/x") error:&e]);
  SAME([f attributesOfItemAtPath:path(@"d/x") error:&e].fileCreationDate, earlier);
  CHECK([[NSURL fileURLWithPath:path(@"d/x")] getResourceValue:&created forKey:NSURLCreationDateKey error:&e]);
  SAME(created, earlier);
  // A copy has the dates of what it was made from, a folder too, whatever was written into it since.
  CHECK([f setAttributes:@{NSFileModificationDate : then, NSFileCreationDate : earlier} ofItemAtPath:path(@"d/x") error:&e]);
  CHECK([f setAttributes:@{NSFileModificationDate : then, NSFileCreationDate : earlier} ofItemAtPath:path(@"d") error:&e]);
  CHECK([f copyItemAtPath:path(@"d") toPath:path(@"dated") error:&e]);
  for (NSString *name in @[ @"dated", @"dated/x" ]) {
    SAME([f attributesOfItemAtPath:path(name) error:&e].fileModificationDate, then);
    SAME([f attributesOfItemAtPath:path(name) error:&e].fileCreationDate, earlier);
  }
  [f removeItemAtPath:path(@"dated") error:NULL];
  // A name is found however its accents are composed.
  CHECK([@"é" writeToFile:path(@"Acce\u0301nt.txt") atomically:NO encoding:NSUTF8StringEncoding error:&e]);
  CHECK([f fileExistsAtPath:path(@"Acc\u00e9nt.txt")] && [f fileExistsAtPath:path(@"Acce\u0301nt.txt")]);
  CHECK([[NSURL fileURLWithPath:path(@"Acc\u00e9nt.txt")] checkResourceIsReachableAndReturnError:&e]);
  CHECK([f createSymbolicLinkAtPath:path(@"link") withDestinationPath:path(@"a.txt") error:&e]);
  SAME([f destinationOfSymbolicLinkAtPath:path(@"link") error:&e], path(@"a.txt"));
  SAME([NSString stringWithContentsOfFile:path(@"link") encoding:NSUTF8StringEncoding error:&e], @"one");
  // The dates of a link are its own, and each is set without the other.
  for (NSString *name in @[ @"link", @"d/x" ]) {
    NSURL *it = [NSURL fileURLWithPath:path(name)];
    NSDate *read = [then dateByAddingTimeInterval:86400.5], *was = nil;
    NSDate *target = [f attributesOfItemAtPath:path(@"a.txt") error:&e].fileModificationDate;
    CHECK([it getResourceValue:&was forKey:NSURLContentModificationDateKey error:&e]);
    CHECK([it setResourceValue:read forKey:NSURLContentAccessDateKey error:&e]);
    SAME(dates(it), (@[ read, was ]));
    CHECK([it setResourceValue:then forKey:NSURLContentModificationDateKey error:&e]);
    SAME(dates(it), (@[ read, then ]));
    SAME([f attributesOfItemAtPath:path(@"a.txt") error:&e].fileModificationDate, target);
  }
  CHECK([f removeItemAtPath:path(@"d") error:&e] && ![f fileExistsAtPath:path(@"d/e")]);
  CHECK(![f removeItemAtPath:path(@"d") error:&e] && e.code == NSFileNoSuchFileError);
  SAME(e.localizedDescription, @"“d” couldn’t be removed.");
  NSDictionary *plist =
      @{@"n" : @1,
        @"s" : @"t",
        @"a" : @[ @YES, @1.5 ],
        @"d" : [NSData dataWithBytes:"x" length:1],
        @"t" : then};
  CHECK([plist writeToFile:path(@"p.plist") atomically:YES]);
  SAME([NSDictionary dictionaryWithContentsOfFile:path(@"p.plist")], plist);
  CHECK([@[ @1, @"b" ] writeToFile:path(@"l.plist") atomically:YES] &&
        [[NSArray arrayWithContentsOfFile:path(@"l.plist")] isEqual:(@[ @1, @"b" ])]);
  NSURL *u = [NSURL fileURLWithPath:path(@"a.txt")];
  SAME([NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:&e], @"one");
  NSArray *urls = [f contentsOfDirectoryAtURL:[NSURL fileURLWithPath:path(@"copy")] includingPropertiesForKeys:nil
                                      options:0
                                        error:&e];
  INT(urls.count, 2);
  CHECK([[f attributesOfFileSystemForPath:home error:&e][NSFileSystemFreeSize] longLongValue] > 0);
  CHECK([f changeCurrentDirectoryPath:path(@"copy")] && [f fileExistsAtPath:@"y"]);
  SAME([f displayNameAtPath:path(@"a.txt")], @"a.txt");
  NSProcessInfo *info = NSProcessInfo.processInfo;
  const char *told = getenv("CHECK_IOS_VERSION");  // check.py's launch with --ios-version
  NSOperatingSystemVersion now = info.operatingSystemVersion;
  SAME(([NSString stringWithFormat:@"%ld.%ld", (long)now.majorVersion, (long)now.minorVersion]), told ? @(told) : @"17.0");
  CHECK([info isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){26, 0, 0}] == (told != NULL));
  CHECK([info isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){15, 0, 0}] && info.processorCount > 0 &&
        info.physicalMemory > 1 << 20);
  SAME(info.processName, @"CheckFoundation");
}

@interface Seer : NSObject { @public int changes; }
@end
@implementation Seer
- (void)observeValueForKeyPath:(NSString *)p ofObject:(id)o change:(NSDictionary *)c context:(void *)x { changes++; }
@end
static NSDictionary *stored(void) {
  return @{
    @"int" : @-5,
    @"bool" : @YES,
    @"double" : @2.5,
    @"string" : @"héllo",
    @"array" : @[ @1, @{@"x" : @"y"} ],
    @"data" : [NSData dataWithBytes:"\0\1" length:2],
    @"date" : [NSDate dateWithTimeIntervalSince1970:1234567890]
  };
}
static id archived(id o) {
  NSError *e = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:o requiringSecureCoding:NO error:&e];
  NSKeyedUnarchiver *u = d ? [[NSKeyedUnarchiver alloc] initForReadingFromData:d error:&e] : nil;
  u.requiresSecureCoding = NO;
  return [u decodeObjectForKey:NSKeyedArchiveRootObjectKey] ?: e;
}
@interface ByHand : NSObject <NSCoding>
@end
@implementation ByHand
- (instancetype)initWithCoder:(NSCoder *)c { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)c {
  uint8_t mantissa[16] = {1250 & 255, 1250 >> 8};
  [c encodeInt:-2 forKey:@"NS.exponent"];
  [c encodeInt:1 forKey:@"NS.length"];
  [c encodeBool:YES forKey:@"NS.negative"];
  [c encodeBool:NO forKey:@"NS.compact"];
  [c encodeInt:NS_LittleEndian forKey:@"NS.mantissa.bo"];
  [c encodeObject:[NSData dataWithBytes:mantissa length:16] forKey:@"NS.mantissa"];
}
@end
static void check_archives(void) {
  NSError *error = [NSError errorWithDomain:@"d" code:3 userInfo:@{NSLocalizedDescriptionKey : @"what"}];
  for (id o in @[
         @"é", @(-1.5), @YES, @(1ull << 40), [NSData dataWithBytes:"\0x" length:2], NSNull.null, @[ @1, @[] ],
         @{@"k" : @{@2 : @"v"}}, [NSSet setWithObjects:@1, @2, nil], [NSOrderedSet orderedSetWithObjects:@2, @1, nil],
         [NSCountedSet setWithArray:@[ @1, @1 ]], [NSValue valueWithRange:NSMakeRange(3, 4)], error
       ])
    SAME(archived(o), o);
  INT([archived([NSCountedSet setWithArray:@[ @1, @1 ]]) countForObject:@1], 2);
  NSMutableArray *a = archived([NSMutableArray arrayWithObject:[NSMutableString stringWithString:@"x"]]);
  [a[0] appendString:@"y"];
  [a addObject:@1];
  SAME(a, (@[ @"xy", @1 ]));
  // -12.50 as other writers of keyed archives have it: the class's keys are archived by hand.
  NSKeyedArchiver *by = [[NSKeyedArchiver alloc] initRequiringSecureCoding:NO];
  [by setClassName:@"NSDecimalNumberPlaceholder" forClass:ByHand.class];
  [by encodeObject:[ByHand new] forKey:NSKeyedArchiveRootObjectKey];
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:by.encodedData error:NULL];
  SAME([u decodeObjectOfClass:NSDecimalNumber.class forKey:NSKeyedArchiveRootObjectKey], [NSDecimalNumber decimalNumberWithString:@"-12.5"]);
}
void check_defaults(void) {
  check_archives();
  NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
  [d registerDefaults:@{@"reg" : @"registered", @"int" : @99}];
  SAME([d stringForKey:@"reg"], @"registered");
  INT([d integerForKey:@"int"], 99);
  [d setInteger:-5 forKey:@"int"];
  [d setBool:YES forKey:@"bool"];
  [d setDouble:2.5 forKey:@"double"];
  for (NSString *k in @[ @"string", @"array", @"data", @"date" ]) [d setObject:stored()[k] forKey:k];
  for (NSString *k in stored()) SAME([d objectForKey:k], stored()[k]);
  INT([d integerForKey:@"int"], -5);
  CHECK([d boolForKey:@"bool"] && [d doubleForKey:@"double"] == 2.5 && [d arrayForKey:@"array"].count == 2 &&
        [d dataForKey:@"data"].length == 2);
  SAME([d stringForKey:@"int"], @"-5");
  SAME([d arrayForKey:@"string"], nil);
  [d setObject:@"12abc" forKey:@"text"];
  INT([d integerForKey:@"text"], 12);
  [d setObject:@"YES" forKey:@"text"];
  CHECK([d boolForKey:@"text"]);
  [d setObject:@"later" forKey:@"reg"];
  SAME([d stringForKey:@"reg"], @"later");
  [d removeObjectForKey:@"reg"];
  SAME([d stringForKey:@"reg"], @"registered");
  INT([d integerForKey:@"nothing"], 0);
  CHECK(d.dictionaryRepresentation[@"reg"] != nil && d.dictionaryRepresentation[@"string"] != nil);
  THROWS(NSInvalidArgumentException, [d setObject:[NSObject new] forKey:@"bad"]);
  Seer *s = [Seer new];
  [d addObserver:s forKeyPath:@"watched" options:0 context:NULL];
  [d setInteger:1 forKey:@"watched"];
  INT(s->changes, 1);
  [d removeObserver:s forKeyPath:@"watched"];
  __block int told = 0;
  id token = [NSNotificationCenter.defaultCenter addObserverForName:NSUserDefaultsDidChangeNotification object:nil
                                                              queue:nil usingBlock:^(NSNotification *n) { told++; }];
  [d setInteger:2 forKey:@"watched"];
  [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
  CHECK(told > 0);
  [NSNotificationCenter.defaultCenter removeObserver:token];
  NSUserDefaults *suite = [[NSUserDefaults alloc] initWithSuiteName:@"group.check"];
  [suite setObject:@"shared" forKey:@"in suite"];
  SAME([[[NSUserDefaults alloc] initWithSuiteName:@"group.check"] objectForKey:@"in suite"], @"shared");
  SAME([d objectForKey:@"in suite"], nil);
  [d addSuiteNamed:@"group.check"];
  SAME([d objectForKey:@"in suite"], @"shared");
  dispatch_apply(4, dispatch_get_global_queue(0, 0), ^(size_t i) {
    NSString *name = i ? F(@"group.check.%zu", i) : @"group.check";
    for (int k = 0; k < 2000; k++) @autoreleasepool {
      if (!i) SAME([d objectForKey:@"in suite"], @"shared");
      else [d addSuiteNamed:name], [d removeSuiteNamed:name];
    }
  });
  [d removeSuiteNamed:@"group.check"];
  SAME([d objectForKey:@"in suite"], nil);
  // A reset saves what was just set, and then reads the files again.
  [d setObject:@"just set" forKey:@"fresh"];
  [NSUserDefaults resetStandardUserDefaults];
  d = NSUserDefaults.standardUserDefaults;
  SAME([d stringForKey:@"fresh"], @"just set");
  SAME([d stringForKey:@"AppleLocale"], NSLocale.currentLocale.localeIdentifier);
  CHECK([d stringArrayForKey:@"AppleLanguages"].count > 0);
  NSString *file = [NSHomeDirectory()
      stringByAppendingPathComponent:F(@"Library/Preferences/%@.plist", NSBundle.mainBundle.bundleIdentifier)];
  NSMutableDictionary *saved = [NSMutableDictionary dictionaryWithContentsOfFile:file];
  SAME(saved[@"fresh"], @"just set");
  saved[@"fresh"] = @"put there";
  CHECK([saved writeToFile:file atomically:YES]);
  [NSUserDefaults resetStandardUserDefaults];
  SAME([NSUserDefaults.standardUserDefaults stringForKey:@"fresh"], @"put there");
  NSMutableArray *list = [NSMutableArray arrayWithObject:@1];
  [d setObject:list forKey:@"list"];
  [list addObject:@2];
  SAME([d objectForKey:@"list"], @[ @1 ]);
  CHECK(![[d objectForKey:@"list"] isKindOfClass:[NSMutableArray class]] || [[d objectForKey:@"list"] count] == 1);
  CFPreferencesSetAppValue(CFSTR("cf"), CFSTR("value"), kCFPreferencesCurrentApplication);
  SAME([d stringForKey:@"cf"], @"value");
}
void check_again(void) {  // in the second launch
  NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
  for (NSString *k in stored()) SAME([d objectForKey:k], stored()[k]);
  SAME([d objectForKey:@"reg"], nil);
  SAME([[[NSUserDefaults alloc] initWithSuiteName:@"group.check"] objectForKey:@"in suite"], @"shared");
  [NSUserDefaults.standardUserDefaults removePersistentDomainForName:NSBundle.mainBundle.bundleIdentifier];
  SAME([d objectForKey:@"string"], nil);
}

void check_bundle(void) {
  NSBundle *b = NSBundle.mainBundle;
  BOOL german = [NSLocale.preferredLanguages.firstObject hasPrefix:@"de"];
  SAME(b.bundleIdentifier, @"dev.apksim.checkfoundation");
  SAME([b objectForInfoDictionaryKey:@"CFBundleShortVersionString"], @"2.5");
  SAME(b.infoDictionary[@"CFBundleVersion"], @"42");
  SAME(b.bundlePath.lastPathComponent, @"CheckFoundation.app");
  SAME([b pathForResource:@"plain" ofType:@"txt"], [b.bundlePath stringByAppendingPathComponent:@"plain.txt"]);
  SAME([b pathForResource:@"plain.txt" ofType:nil], [b.bundlePath stringByAppendingPathComponent:@"plain.txt"]);
  SAME([b pathForResource:@"none" ofType:@"txt"], nil);
  SAME([b pathForResource:@"inner" ofType:@"txt" inDirectory:@"folder"].lastPathComponent, @"inner.txt");
  SAME([b URLForResource:@"plain" withExtension:@"txt"].path, [b pathForResource:@"plain" ofType:@"txt"]);
  NSURL *named = [b URLForResource:@"inner" withExtension:@"txt" subdirectory:@"folder"];
  SAME(named.baseURL, nil);
  NSURL *found = [b URLForResource:nil withExtension:@"txt" subdirectory:@"folder"];
  SAME(found.relativeString, @"inner.txt");
  SAME(found.baseURL.path, [b.bundlePath stringByAppendingPathComponent:@"folder"]);
  CHECK(found.baseURL.hasDirectoryPath);
  SAME(found.absoluteString, named.absoluteString);
  SAME([b URLForResource:@"" withExtension:@"txt" subdirectory:@"folder"].baseURL.path, found.baseURL.path);
  NSArray *listed = [b URLsForResourcesWithExtension:@"txt" subdirectory:@"folder"];
  SAME([listed.firstObject relativeString], @"inner.txt");
  SAME([listed.firstObject absoluteString], named.absoluteString);
  NSURL *localized = [b URLForResource:nil withExtension:@"txt" subdirectory:nil localization:@"de"];
  SAME(localized.relativeString, @"plain.txt");  // the unlocalized resource wins
  SAME(localized.baseURL.path, b.resourcePath);
  SAME([b URLForResource:nil withExtension:@"absent" subdirectory:@"folder"], nil);
  SAME(([NSDictionary dictionaryWithContentsOfFile:[b pathForResource:@"values" ofType:@"plist"]]),
       (
           @{@"n" : @3,
             @"list" : @[ @"a", @YES ]}));
  SAME([b.localizations sortedArrayUsingSelector:@selector(compare:)], (@[ @"de", @"en" ]));
  SAME(b.preferredLocalizations, @[ german ? @"de" : @"en" ]);
  SAME([NSString stringWithContentsOfFile:[b pathForResource:@"note" ofType:@"txt"] encoding:4 error:NULL],
       german ? @"deutsch" : @"english");
  SAME(NSLocalizedString(@"hello", nil), german ? @"Hallo" : @"Hello");
  SAME(F(NSLocalizedString(@"named", nil), @"Ann", 3), german ? @"Hallo Ann, du bist 3" : @"Hi Ann, you are 3");
  SAME(NSLocalizedString(@"missing", nil), @"missing");
  SAME([b localizedStringForKey:@"missing" value:@"fallback" table:nil], @"fallback");
  NSString *files = NSLocalizedString(@"%d files in %@", nil);
  SAME(([NSString localizedStringWithFormat:files, 1, @"x"]), german ? @"eine Datei in x" : @"one file in x");
  SAME(([NSString localizedStringWithFormat:files, 5, @"x"]), german ? @"5 Dateien in x"
       : [NSLocale.currentLocale.localeIdentifier isEqual:@"ar_EG"] ? @"٥ files in x" : @"5 files in x");
  SAME(([NSString localizedStringWithFormat:files, 0, @"x"]), @"no files in x");
  if (!german) {
    SAME(NSLocalizedString(@"quoted", nil), @"a \"b\"\né");
    SAME(F(NSLocalizedString(@"swap", nil), @"a", @"b"), @"b of a");
    SAME(NSLocalizedStringFromTable(@"hello", @"Other", nil), @"Hello from the other table");
  }
  CHECK([NSBundle bundleForClass:[Listener class]] == b && [NSBundle bundleForClass:[NSString class]] != b);
  SAME([NSBundle bundleForClass:[NSString class]].executablePath, @"/System/Library/Frameworks/Foundation.framework/Foundation");
  SAME([NSBundle bundleWithIdentifier:@"dev.apksim.checkfoundation"], b);
  SAME((__bridge id)CFBundleGetValueForInfoDictionaryKey(CFBundleGetMainBundle(), kCFBundleVersionKey), @"42");
  SAME(([NSBundle preferredLocalizationsFromArray:@[ @"fr", @"en", @"pt-BR" ] forPreferences:@[ @"pt" ]]),
       @[ @"pt-BR" ]);

  // A bundle in the Mac's form, as some libraries bring it.
  NSString *mac = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Mac.bundle"],
           *english = [mac stringByAppendingPathComponent:@"Contents/Resources/en.lproj"];
  [NSFileManager.defaultManager createDirectoryAtPath:english withIntermediateDirectories:YES attributes:nil error:NULL];
  [@{@"CFBundleIdentifier" : @"dev.apksim.mac"} writeToFile:[mac stringByAppendingPathComponent:@"Contents/Info.plist"] atomically:YES];
  [@"page" writeToFile:[mac stringByAppendingPathComponent:@"Contents/Resources/index.html"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  [@"\"a\" = \"b\";" writeToFile:[english stringByAppendingPathComponent:@"Localizable.strings"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  b = [NSBundle bundleWithPath:mac];
  SAME(b.bundleIdentifier, @"dev.apksim.mac");
  SAME([b pathForResource:@"index" ofType:@"html"], [mac stringByAppendingPathComponent:@"Contents/Resources/index.html"]);
  SAME(b.resourcePath, [mac stringByAppendingPathComponent:@"Contents/Resources"]);
  SAME([b localizedStringForKey:@"a" value:nil table:nil], @"b");
  // And in the usual form, with a folder or a file that only has the name.
  NSString *book = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Book.bundle"],
           *notes = [NSTemporaryDirectory() stringByAppendingPathComponent:@"Notes.bundle"],
           *page = [book stringByAppendingPathComponent:@"Contents/one.txt"];
  for (NSString *folder in @[ [book stringByAppendingPathComponent:@"Contents/Resources"], notes ])
    [NSFileManager.defaultManager createDirectoryAtPath:folder
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:NULL];
  [@{@"CFBundleIdentifier" : @"dev.apksim.book"} writeToFile:[book stringByAppendingPathComponent:@"Info.plist"]
                                                  atomically:YES];
  for (NSString *file in @[ page, [notes stringByAppendingPathComponent:@"Contents"] ])
    [@"text" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  b = [NSBundle bundleWithPath:book];
  SAME(b.bundleIdentifier, @"dev.apksim.book");
  SAME(b.resourcePath, book);
  SAME([b pathForResource:@"one" ofType:@"txt" inDirectory:@"Contents"], page);
  SAME([NSBundle bundleWithPath:notes].resourcePath, notes);
}

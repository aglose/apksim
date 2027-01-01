// NSUserDefaults and CFPreferences: domains of property list values, the app's own and suites on disk. APX_NO_ARC
#import "Foundation_Private.h"

NSString *const NSGlobalDomain = @"NSGlobalDomain", *const NSArgumentDomain = @"NSArgumentDomain",
         *const NSRegistrationDomain = @"NSRegistrationDomain";
NSNotificationName const NSUserDefaultsDidChangeNotification = @"NSUserDefaultsDidChangeNotification";

// A deep copy of a property list; NULL when something in it is not one. mutable: containers; leaves: strings and data
// too.
id APXPlistCopy(id o, BOOL mutable, BOOL leaves) {
  if ([o isKindOfClass:[NSString class]] || [o isKindOfClass:[NSData class]])
    return leaves ? [o mutableCopy] : [o copy];
  if ([o isKindOfClass:[NSNumber class]] || [o isKindOfClass:[NSDate class]]) return [o retain];
  if ([o isKindOfClass:[NSArray class]]) {
    NSMutableArray *a = [[NSMutableArray alloc] init];
    for (id x in o) {
      id c = APXPlistCopy(x, mutable, leaves);
      if (!c) { [a release]; return nil; }
      [a addObject:c];
      [c release];
    }
    if (mutable) return a;
    NSArray *r = [a copy];
    [a release];
    return r;
  }
  if ([o isKindOfClass:[NSDictionary class]]) {
    NSMutableDictionary *d = [[NSMutableDictionary alloc] init];
    for (id k in o) {
      id c = [k isKindOfClass:[NSString class]] ? APXPlistCopy([o objectForKey:k], mutable, leaves) : nil;
      if (!c) { [d release]; return nil; }
      [d setObject:c forKey:k];
      [c release];
    }
    if (mutable) return d;
    NSDictionary *r = [d copy];
    [d release];
    return r;
  }
  return nil;
}

// ---- Domains on disk, shared by all NSUserDefaults of a name ----
@interface _APXDomain : NSObject {
  @package
  NSString *_name, *_path;
  NSMutableDictionary *_values;
  BOOL _dirty;
}
@end
static NSMutableDictionary *domains;  // name -> _APXDomain; the lock of everything here
static BOOL write_later;
@implementation _APXDomain
- (void)dealloc { [_name release]; [_path release]; [_values release]; [super dealloc]; }
- (void)load {
  NSData *data = [NSData dataWithContentsOfFile:_path];
  id p = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  [_values release];
  _values = [p isKindOfClass:[NSDictionary class]] ? [p mutableCopy] : [[NSMutableDictionary alloc] init];
  _dirty = NO;
}
- (BOOL)save {
  if (!_dirty) return YES;
  NSError *error = nil;
  NSData *data = [NSPropertyListSerialization dataWithPropertyList:_values format:NSPropertyListBinaryFormat_v1_0
                                                           options:0
                                                             error:&error];
  [[NSFileManager defaultManager] createDirectoryAtPath:[_path stringByDeletingLastPathComponent]
                            withIntermediateDirectories:YES
                                             attributes:nil
                                                  error:NULL];
  if (!data || ![data writeToFile:_path options:NSDataWritingAtomic error:&error]) {
    NSLog(@"NSUserDefaults: %@ was not saved: %@", _name, error);
    return NO;
  }
  _dirty = NO;
  return YES;
}
@end
static BOOL save_all(void) {
  void *pool = objc_autoreleasePoolPush();
  BOOL ok = YES;
  @synchronized(domains) {
    write_later = NO;
    for (NSString *name in domains) ok &= [(_APXDomain *)[domains objectForKey:name] save];
  }
  objc_autoreleasePoolPop(pool);
  return ok;
}
static void save_now(void) { save_all(); }
static void save_soon(void *unused) { save_all(); }
static _APXDomain *domain(NSString *name) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    domains = [[NSMutableDictionary alloc] init];
    atexit(save_now);  // iOS has a daemon that saves what an app set just before it ended
  });
  @synchronized(domains) {
    _APXDomain *d = [domains objectForKey:name];
    if (!d) {
      d = [[[_APXDomain alloc] init] autorelease];
      d->_name = [name copy];
      d->_path =
          [[NSString stringWithFormat:@"%@/Library/Preferences/%@.plist", APXDataDir(),
                                      [name isEqualToString:NSGlobalDomain] ? @".GlobalPreferences" : name] retain];
      [d load];
      [domains setObject:d forKey:name];
    }
    return d;
  }
}
static void changed(_APXDomain *d) {
  d->_dirty = YES;
  if (write_later) return;
  write_later = YES;
  if (apx_is_main_thread()) apx_timer_start(apx_now() + 0.1, 0, save_soon, NULL);
  else apx_main_async(save_soon, NULL);
}
static NSString *app_domain(void) {
  const char *p = apx_param("bundleId");
  return [NSString stringWithUTF8String:p && *p ? p : "app"];
}

@implementation NSUserDefaults {
  NSString *_name;
  NSMutableArray *_suites;
}
static NSUserDefaults *standard;
static NSMutableDictionary *registered, *arguments, *volatiles;
static void add_system_values(void) {  // what the system's own settings put into the global domain
  const char *loc = apx_param("locale");
  NSString *locale = [NSString stringWithUTF8String:loc && *loc ? loc : "en_US"];
  NSString *language = [locale stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
  NSMutableDictionary *global = domain(NSGlobalDomain)->_values;
  [global setObject:locale forKey:@"AppleLocale"];
  [global setObject:@[language] forKey:@"AppleLanguages"];
}
static void load_all(BOOL drop) {  // reads the files again; drop: also of domains with values that are not saved
  for (NSString *name in domains) {
    _APXDomain *d = [domains objectForKey:name];
    if (drop || !d->_dirty) [d load];
  }
  add_system_values();
}
+ (void)initialize {
  if (self != [NSUserDefaults class]) return;
  domain(app_domain());
  registered = [[NSMutableDictionary alloc] init];
  arguments = [[NSMutableDictionary alloc] init];
  volatiles = [[NSMutableDictionary alloc] init];
  NSArray *args = [[NSProcessInfo processInfo] arguments];
  for (NSUInteger i = 1; i + 1 < [args count]; i++) {  // "-key value"
    NSString *key = [args objectAtIndex:i], *text = [args objectAtIndex:i + 1];
    if (![key hasPrefix:@"-"] || [key length] < 2 || ([text hasPrefix:@"-"] && ![text doubleValue])) continue;
    id value = text;
    if ([text hasPrefix:@"("] || [text hasPrefix:@"{"] || [text hasPrefix:@"<"])
      value = [NSPropertyListSerialization propertyListWithData:[text dataUsingEncoding:NSUTF8StringEncoding] options:0
                                                         format:NULL
                                                          error:NULL]
                  ?: text;
    [arguments setObject:value forKey:[key substringFromIndex:1]];
    i++;
  }
  add_system_values();
}
+ (NSUserDefaults *)standardUserDefaults {
  @synchronized(self) { if (!standard) standard = [[self alloc] init]; }
  return standard;
}
// What was set and not saved yet is saved first. Then the values are read again, as the files may have been replaced; a
// domain that could not be saved keeps those it has.
+ (void)resetStandardUserDefaults {
  @synchronized(domains) {
    save_all();
    load_all(NO);
  }
}
// For the host's import-data, which puts other files in the place of all domains'. It does so between _apxHoldFiles and
// _apxLetGoOfFiles, while no thread can read or save values. What was not saved yet belongs to the data that goes, so
// _apxLoadFiles drops it.
+ (void)_apxHoldFiles { objc_sync_enter(domains); }
+ (void)_apxLoadFiles { load_all(YES); }
+ (void)_apxLetGoOfFiles { objc_sync_exit(domains); }
- (id)init { return [self initWithSuiteName:nil]; }
- (id)initWithSuiteName:(NSString *)suite {
  if ([suite isEqualToString:NSGlobalDomain] || [suite isEqualToString:app_domain()]) {
    [self release];
    return nil;
  }
  if ((self = [super init])) {
    _name = [suite ?: app_domain() copy];
    _suites = [[NSMutableArray alloc] init];
  }
  return self;
}
- (void)dealloc { [_name release]; [_suites release]; [super dealloc]; }

- (id)objectForKey:(NSString *)key {
  if (!key) return nil;
  @synchronized(domains) {
    id v = [arguments objectForKey:key] ?: [domain(_name)->_values objectForKey:key];
    for (NSUInteger i = 0; !v && i < [_suites count]; i++)
      v = [domain([_suites objectAtIndex:i])->_values objectForKey:key];
    if (!v) v = [domain(NSGlobalDomain)->_values objectForKey:key];
    if (!v) for (NSString *name in volatiles) if ((v = [[volatiles objectForKey:name] objectForKey:key])) break;
    if (!v) v = [registered objectForKey:key];
    return [[v retain] autorelease];
  }
}
- (void)_apxTell {
  [[NSNotificationCenter defaultCenter] postNotificationName:NSUserDefaultsDidChangeNotification object:self];
}
- (void)setObject:(id)value forKey:(NSString *)key {
  if (!key) APXRaise(NSInvalidArgumentException, @"*** %@: key cannot be nil", APXMethodName(self, _cmd));
  id copy = value ? APXPlistCopy(value, NO, NO) : nil;
  if (value && !copy)
    APXRaise(NSInvalidArgumentException, @"Attempt to insert non-property list object %@ for key %@", value, key);
  [self willChangeValueForKey:key];
  @synchronized(domains) {
    _APXDomain *d = domain(_name);
    id old = [d->_values objectForKey:key];
    if (old != copy && !(old && copy && [old isEqual:copy] && [old class] == [copy class])) {
      if (copy) [d->_values setObject:copy forKey:key];
      else [d->_values removeObjectForKey:key];
      changed(d);
    }
  }
  [copy release];
  [self didChangeValueForKey:key];
  [self _apxTell];
}
- (void)removeObjectForKey:(NSString *)key { [self setObject:nil forKey:key]; }
// Its keys are any strings, so key-value coding goes to the values.
- (id)valueForKey:(NSString *)key { return [self objectForKey:key]; }
- (void)setValue:(id)value forKey:(NSString *)key { [self setObject:value forKey:key]; }
+ (BOOL)automaticallyNotifiesObserversForKey:(NSString *)key { return NO; }

- (id)_apxObject:(NSString *)key of:(Class)c { id v = [self objectForKey:key]; return [v isKindOfClass:c] ? v : nil; }
- (NSString *)stringForKey:(NSString *)key {
  id v = [self objectForKey:key];
  return [v isKindOfClass:[NSString class]] ? v : [v isKindOfClass:[NSNumber class]] ? [v stringValue] : nil;
}
- (NSArray *)arrayForKey:(NSString *)key { return [self _apxObject:key of:[NSArray class]]; }
- (NSDictionary *)dictionaryForKey:(NSString *)key { return [self _apxObject:key of:[NSDictionary class]]; }
- (NSData *)dataForKey:(NSString *)key { return [self _apxObject:key of:[NSData class]]; }
- (NSArray *)stringArrayForKey:(NSString *)key {
  NSArray *a = [self arrayForKey:key];
  for (id o in a) if (![o isKindOfClass:[NSString class]]) return nil;
  return a;
}
- (id)_apxNumber:(NSString *)key {
  id v = [self objectForKey:key];
  return [v isKindOfClass:[NSNumber class]] || [v isKindOfClass:[NSString class]] ? v : nil;
}
- (NSInteger)integerForKey:(NSString *)key { return [[self _apxNumber:key] integerValue]; }
- (float)floatForKey:(NSString *)key { return [(NSNumber *)[self _apxNumber:key] floatValue]; }
- (double)doubleForKey:(NSString *)key { return [(NSNumber *)[self _apxNumber:key] doubleValue]; }
- (BOOL)boolForKey:(NSString *)key { return [(NSNumber *)[self _apxNumber:key] boolValue]; }
- (NSURL *)URLForKey:(NSString *)key {
  id v = [self objectForKey:key];
  if ([v isKindOfClass:[NSString class]]) return [NSURL fileURLWithPath:[v stringByExpandingTildeInPath]];
  if (![v isKindOfClass:[NSData class]]) return nil;
  return [NSKeyedUnarchiver unarchivedObjectOfClass:[NSURL class] fromData:v error:NULL];
}
- (void)setInteger:(NSInteger)v forKey:(NSString *)key { [self setObject:@(v) forKey:key]; }
- (void)setFloat:(float)v forKey:(NSString *)key { [self setObject:@(v) forKey:key]; }
- (void)setDouble:(double)v forKey:(NSString *)key { [self setObject:@(v) forKey:key]; }
- (void)setBool:(BOOL)v forKey:(NSString *)key { [self setObject:@(v) forKey:key]; }
- (void)setURL:(NSURL *)url forKey:(NSString *)key {
  if ([url isFileURL]) [self setObject:[[url path] stringByAbbreviatingWithTildeInPath] forKey:key];
  else
    [self setObject:url ? [NSKeyedArchiver archivedDataWithRootObject:url requiringSecureCoding:NO error:NULL] : nil
             forKey:key];
}
- (void)registerDefaults:(NSDictionary *)d {
  @synchronized(domains) { [registered addEntriesFromDictionary:d]; }
}
- (void)addSuiteNamed:(NSString *)name {
  @synchronized(domains) { if (![_suites containsObject:name]) [_suites addObject:name]; }
}
- (void)removeSuiteNamed:(NSString *)name {
  @synchronized(domains) { [_suites removeObject:name]; }
}
- (NSDictionary *)dictionaryRepresentation {
  @synchronized(domains) {
    NSMutableDictionary *d = [[registered mutableCopy] autorelease];
    for (NSString *name in volatiles) [d addEntriesFromDictionary:[volatiles objectForKey:name]];
    [d addEntriesFromDictionary:domain(NSGlobalDomain)->_values];
    for (NSString *name in [_suites reverseObjectEnumerator]) [d addEntriesFromDictionary:domain(name)->_values];
    [d addEntriesFromDictionary:domain(_name)->_values];
    [d addEntriesFromDictionary:arguments];
    return d;
  }
}
- (NSArray *)volatileDomainNames {
  @synchronized(domains) {
    return [@[ NSArgumentDomain, NSRegistrationDomain ] arrayByAddingObjectsFromArray:[volatiles allKeys]];
  }
}
- (NSDictionary *)volatileDomainForName:(NSString *)name {
  @synchronized(domains) {
    if ([name isEqualToString:NSArgumentDomain]) return [[arguments copy] autorelease];
    if ([name isEqualToString:NSRegistrationDomain]) return [[registered copy] autorelease];
    return [volatiles objectForKey:name] ?: @{};
  }
}
- (void)setVolatileDomain:(NSDictionary *)d forName:(NSString *)name {
  @synchronized(domains) {
    if ([name isEqualToString:NSArgumentDomain]) [arguments setDictionary:d];
    else if ([name isEqualToString:NSRegistrationDomain]) [registered setDictionary:d];
    else [volatiles setObject:[[d copy] autorelease] forKey:name];
  }
}
- (void)removeVolatileDomainForName:(NSString *)name {
  if ([name isEqualToString:NSArgumentDomain] || [name isEqualToString:NSRegistrationDomain])
    [self setVolatileDomain:@{} forName:name];
  else @synchronized(domains) { [volatiles removeObjectForKey:name]; }
}
- (NSDictionary *)persistentDomainForName:(NSString *)name {
  @synchronized(domains) {
    NSDictionary *d = domain(name)->_values;
    return [d count] ? [[d copy] autorelease] : nil;
  }
}
- (void)setPersistentDomain:(NSDictionary *)values forName:(NSString *)name {
  id copy = APXPlistCopy(values, NO, NO);
  if (!copy)
    APXRaise(NSInvalidArgumentException, @"Attempt to insert non-property list object %@ for key %@", values, name);
  @synchronized(domains) {
    _APXDomain *d = domain(name);
    [d->_values setDictionary:copy];
    changed(d);
  }
  [copy release];
  [self _apxTell];
}
- (void)removePersistentDomainForName:(NSString *)name { [self setPersistentDomain:@{} forName:name]; }
- (BOOL)synchronize { return save_all(); }
- (BOOL)objectIsForcedForKey:(NSString *)key { return NO; }
@end

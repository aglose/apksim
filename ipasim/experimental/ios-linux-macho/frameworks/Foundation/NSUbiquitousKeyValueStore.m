// NSUbiquitousKeyValueStore as it is without an iCloud account: a property list of the app's own.
#import <Foundation/Foundation.h>

NSNotificationName const NSUbiquitousKeyValueStoreDidChangeExternallyNotification = @"NSUbiquitousKeyValueStoreDidChangeExternallyNotification";
NSString *const NSUbiquitousKeyValueStoreChangeReasonKey = @"NSUbiquitousKeyValueStoreChangeReasonKey",
         *const NSUbiquitousKeyValueStoreChangedKeysKey = @"NSUbiquitousKeyValueStoreChangedKeysKey";

@implementation NSUbiquitousKeyValueStore {
  NSUserDefaults *_values;
}
+ (NSUbiquitousKeyValueStore *)defaultStore {
  static NSUbiquitousKeyValueStore *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [[self alloc] init]; });
  return one;
}
static NSString *suite(void) { return [NSBundle.mainBundle.bundleIdentifier ?: @"app" stringByAppendingString:@".ubiquitous-key-value-store"]; }
- (instancetype)init {
  if ((self = [super init])) _values = [[NSUserDefaults alloc] initWithSuiteName:suite()];
  return self;
}
- (NSDictionary *)dictionaryRepresentation { return [_values persistentDomainForName:suite()] ?: @{}; }
- (id)objectForKey:(NSString *)key { return self.dictionaryRepresentation[key]; }
- (id)_apx:(NSString *)key kind:(Class)kind {
  id o = [self objectForKey:key];
  return [o isKindOfClass:kind] ? o : nil;
}
- (void)setObject:(id)o forKey:(NSString *)key { [_values setObject:o forKey:key]; }
- (void)removeObjectForKey:(NSString *)key { [_values removeObjectForKey:key]; }
- (NSString *)stringForKey:(NSString *)key { return [self _apx:key kind:[NSString class]]; }
- (NSArray *)arrayForKey:(NSString *)key { return [self _apx:key kind:[NSArray class]]; }
- (NSDictionary *)dictionaryForKey:(NSString *)key { return [self _apx:key kind:[NSDictionary class]]; }
- (NSData *)dataForKey:(NSString *)key { return [self _apx:key kind:[NSData class]]; }
- (long long)longLongForKey:(NSString *)key { return [[self _apx:key kind:[NSNumber class]] longLongValue]; }
- (double)doubleForKey:(NSString *)key { return [[self _apx:key kind:[NSNumber class]] doubleValue]; }
- (BOOL)boolForKey:(NSString *)key { return [[self _apx:key kind:[NSNumber class]] boolValue]; }
- (void)setString:(NSString *)v forKey:(NSString *)key { [self setObject:v forKey:key]; }
- (void)setData:(NSData *)v forKey:(NSString *)key { [self setObject:v forKey:key]; }
- (void)setArray:(NSArray *)v forKey:(NSString *)key { [self setObject:v forKey:key]; }
- (void)setDictionary:(NSDictionary *)v forKey:(NSString *)key { [self setObject:v forKey:key]; }
- (void)setLongLong:(long long)v forKey:(NSString *)key { [self setObject:@(v) forKey:key]; }
- (void)setDouble:(double)v forKey:(NSString *)key { [self setObject:@(v) forKey:key]; }
- (void)setBool:(BOOL)v forKey:(NSString *)key { [self setObject:v ? @YES : @NO forKey:key]; }
- (BOOL)synchronize { return [_values synchronize]; }
@end

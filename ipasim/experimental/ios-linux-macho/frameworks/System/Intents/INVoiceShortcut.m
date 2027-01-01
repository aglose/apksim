// The shortcuts that the user added with a phrase (IntentsUI/INUIVoiceShortcut.m has the sheets), kept in the app's data.
// UNDOCUMENTED: how a shortcut is written down. Of an activity its type, title and what is a property list; of an intent its class and phrase,
// for the classes that Xcode makes of an app's own intents say no more here.
#import <Intents/Intents.h>
#import "ApxSystem_Private.h"
#include "INVoiceShortcut_Private.h"

#include <objc/runtime.h>

@implementation NSUserActivity (INShortcutPhrase)
static char kPhrase;
- (NSString *)suggestedInvocationPhrase { return objc_getAssociatedObject(self, &kPhrase); }
- (void)setSuggestedInvocationPhrase:(NSString *)phrase { objc_setAssociatedObject(self, &kPhrase, phrase, OBJC_ASSOCIATION_COPY); }
@end

static NSDictionary *plistOf(INShortcut *shortcut) {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  NSUserActivity *a = shortcut.userActivity;
  if (a) {
    d[@"activity"] = a.activityType ?: @"";
    d[@"title"] = a.title;
    if (a.userInfo && [NSPropertyListSerialization propertyList:a.userInfo isValidForFormat:NSPropertyListBinaryFormat_v1_0]) d[@"info"] = a.userInfo;
  } else if (shortcut.intent) {
    d[@"intent"] = NSStringFromClass([shortcut.intent class]);
    d[@"phrase"] = shortcut.intent.suggestedInvocationPhrase;
  }
  return d;
}
// A value of what was kept: an archive may come from anywhere, so one of another class is none.
static id value(NSDictionary *d, NSString *key, Class class) {
  id v = d[key];
  return [v isKindOfClass:class] ? v : nil;
}
static INShortcut *shortcutOf(NSDictionary *d) {
  if (![d isKindOfClass:[NSDictionary class]]) return nil;
  NSString *type = value(d, @"activity", [NSString class]);
  if (type.length) {
    NSUserActivity *a = [[NSUserActivity alloc] initWithActivityType:type];
    a.title = value(d, @"title", [NSString class]);
    a.userInfo = value(d, @"info", [NSDictionary class]);
    return [[INShortcut alloc] initWithUserActivity:a];
  }
  Class class = NSClassFromString(value(d, @"intent", [NSString class]) ?: @"");
  if (![class isSubclassOfClass:[INIntent class]]) return nil;
  INIntent *intent = [class new];
  intent.suggestedInvocationPhrase = value(d, @"phrase", [NSString class]);
  return [[INShortcut alloc] initWithIntent:intent];
}

@implementation INVoiceShortcut
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApx:(INShortcut *)shortcut phrase:(NSString *)phrase identifier:(NSUUID *)identifier {
  if (!shortcut || !identifier || !(self = [super init])) return nil;
  _shortcut = shortcut;
  _invocationPhrase = [phrase copy] ?: @"";
  _identifier = identifier;
  return self;
}
- (NSDictionary *)_apxPlist { return @{@"id" : _identifier.UUIDString, @"says" : _invocationPhrase, @"shortcut" : plistOf(_shortcut)}; }
+ (instancetype)_apxFromPlist:(NSDictionary *)d {
  if (![d isKindOfClass:[NSDictionary class]]) return nil;
  return [[self alloc] _initApx:shortcutOf(d[@"shortcut"]) phrase:value(d, @"says", [NSString class])
                      identifier:[[NSUUID alloc] initWithUUIDString:value(d, @"id", [NSString class]) ?: @""]];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:[self _apxPlist] forKey:@"plist"]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSSet *plain = [NSSet setWithArray:@[ [NSDictionary class], [NSArray class], [NSString class], [NSNumber class], [NSDate class], [NSData class] ]];
  return (id)[INVoiceShortcut _apxFromPlist:[coder decodeObjectOfClasses:plain forKey:@"plist"]];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(INVoiceShortcut *)o { return self == o || ([o isKindOfClass:[INVoiceShortcut class]] && [[o _apxPlist] isEqual:[self _apxPlist]]); }
- (NSUInteger)hash { return _identifier.hash; }
@end

@implementation INVoiceShortcutCenter
+ (INVoiceShortcutCenter *)sharedCenter {
  static INVoiceShortcutCenter *center;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ center = [self new]; });
  return center;
}
- (NSArray<INVoiceShortcut *> *)_apxAll {
  NSMutableArray *all = [NSMutableArray array];
  @synchronized(self) {
    NSArray *kept = ApxStoreRead(@"voice-shortcuts");
    if ([kept isKindOfClass:[NSArray class]])
      for (NSDictionary *d in kept) {
        INVoiceShortcut *one = [INVoiceShortcut _apxFromPlist:d];
        if (one) [all addObject:one];
      }
  }
  return all;
}
- (void)_apxKeep:(NSUUID *)identifier as:(INVoiceShortcut *)shortcut {
  @synchronized(self) {
    NSMutableArray *plists = [NSMutableArray array];
    BOOL found = NO;
    for (INVoiceShortcut *one in [self _apxAll]) {
      BOOL it = [one.identifier isEqual:identifier];
      found |= it;
      if (!it || shortcut) [plists addObject:[it ? shortcut : one _apxPlist]];
    }
    if (!found && shortcut) [plists addObject:[shortcut _apxPlist]];
    ApxStoreWrite(@"voice-shortcuts", plists.count ? plists : nil);
  }
}
- (INVoiceShortcut *)_apxFor:(INShortcut *)shortcut {
  NSDictionary *wanted = plistOf(shortcut);
  for (INVoiceShortcut *one in [self _apxAll])
    if ([plistOf(one.shortcut) isEqual:wanted]) return one;
  return nil;
}
- (void)getAllVoiceShortcutsWithCompletion:(void (^)(NSArray<INVoiceShortcut *> *, NSError *))completion {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ completion([self _apxAll], nil); });
}
- (void)getVoiceShortcutWithIdentifier:(NSUUID *)identifier completion:(void (^)(INVoiceShortcut *, NSError *))completion {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    for (INVoiceShortcut *one in [self _apxAll])
      if ([one.identifier isEqual:identifier]) return completion(one, nil);
    // UNDOCUMENTED: the error for one that is not there
    completion(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:@{NSLocalizedDescriptionKey : @"There is no such shortcut"}]);
  });
}
- (void)setShortcutSuggestions:(NSArray<INShortcut *> *)suggestions { apx_gap("Intents: suggested shortcuts are shown nowhere"); }
@end

@implementation INParameter {
  NSMutableDictionary<NSString *, NSNumber *> *_indexes;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)parameterForClass:(Class)class keyPath:(NSString *)keyPath {
  INParameter *p = [self new];
  p->_parameterClass = class;
  p->_parameterKeyPath = [keyPath copy];
  p->_indexes = [NSMutableDictionary dictionary];
  return p;
}
- (void)setIndex:(NSUInteger)index forSubKeyPath:(NSString *)path { _indexes[path] = @(index); }
- (NSUInteger)indexForSubKeyPath:(NSString *)path { return _indexes[path] ? _indexes[path].unsignedIntegerValue : NSNotFound; }
- (BOOL)isEqualToParameter:(INParameter *)o {
  return o && o->_parameterClass == _parameterClass && [o->_parameterKeyPath isEqual:_parameterKeyPath] && [o->_indexes isEqual:_indexes];
}
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:[INParameter class]] && [self isEqualToParameter:o]); }
- (NSUInteger)hash { return _parameterKeyPath.hash; }
- (id)copyWithZone:(NSZone *)zone {
  INParameter *p = [INParameter parameterForClass:_parameterClass keyPath:_parameterKeyPath];
  [p->_indexes addEntriesFromDictionary:_indexes];
  return p;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:NSStringFromClass(_parameterClass) forKey:@"class"];
  [coder encodeObject:_parameterKeyPath forKey:@"path"];
  [coder encodeObject:_indexes forKey:@"indexes"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSString *name = [coder decodeObjectOfClass:[NSString class] forKey:@"class"], *path = [coder decodeObjectOfClass:[NSString class] forKey:@"path"];
  if (!name || !path) return nil;
  INParameter *p = [INParameter parameterForClass:NSClassFromString(name) keyPath:path];
  NSDictionary *indexes = [coder decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], nil] forKey:@"indexes"];
  if ([indexes isKindOfClass:[NSDictionary class]])
    for (id key in indexes)
      if ([key isKindOfClass:[NSString class]] && [indexes[key] isKindOfClass:[NSNumber class]]) p->_indexes[key] = indexes[key];
  return p;
}
@end

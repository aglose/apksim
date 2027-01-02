// Filters that are made of other ones. The generator keeps the objects of the app as they are; a filter that it makes has copies of its own.
#import <CoreImage/CIFilterGenerator.h>
#import "CoreImage_Private.h"

NSString *const kCIFilterGeneratorExportedKey = @"CIFilterGeneratorExportedKey";
NSString *const kCIFilterGeneratorExportedKeyTargetObject = @"CIFilterGeneratorExportedKeyTargetObject";
NSString *const kCIFilterGeneratorExportedKeyName = @"CIFilterGeneratorExportedKeyName";

@interface ApxLink : NSObject {
 @public
  id from, to;
  NSString *fromKey, *toKey;
}
@end
@implementation ApxLink
@end
@interface ApxExport : NSObject {
 @public
  id object;
  NSString *key;
  NSDictionary *attributes;
}
@end
@implementation ApxExport
@end
static BOOL same(id a, id b) { return a == b || ([a isKindOfClass:[NSString class]] || [a isKindOfClass:[NSURL class]] ? [a isEqual:b] : NO); }
static CIImage *picture(id source) {  // of an image, or the path of one
  if ([source isKindOfClass:[NSString class]]) source = [NSURL fileURLWithPath:source];
  return [source isKindOfClass:[NSURL class]] ? [CIImage imageWithContentsOfURL:source] : source;
}
static BOOL gives(NSString *key) { return [key hasPrefix:@"output"]; }
static NSDictionary *about(ApxExport *e) {
  NSDictionary *its = [e->object isKindOfClass:[CIFilter class]] ? ((CIFilter *)e->object).attributes[e->key] : nil;
  if (!e->attributes) return its ?: @{};
  NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:[its isKindOfClass:[NSDictionary class]] ? its : @{}];
  [all addEntriesFromDictionary:e->attributes];
  return all;
}

@interface ApxChainFilter : CIFilter {
 @public
  NSArray<ApxLink *> *_links;
  NSDictionary<NSString *, ApxExport *> *_exports;
  NSDictionary *_about;
}
@end
// The chain once more, with a copy of each filter in it.
static void copy_chain(NSArray<ApxLink *> *links, NSDictionary<NSString *, ApxExport *> *exports, NSMutableArray<ApxLink *> *newLinks, NSMutableDictionary<NSString *, ApxExport *> *newExports) {
  NSMapTable *copies = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
  id (^one)(id) = ^id(id object) {
    if (![object isKindOfClass:[CIFilter class]]) return object;
    if (![copies objectForKey:object]) [copies setObject:[object copy] forKey:object];
    return [copies objectForKey:object];
  };
  for (ApxLink *l in links) {
    ApxLink *c = [ApxLink new];
    c->from = one(l->from), c->to = one(l->to), c->fromKey = l->fromKey, c->toKey = l->toKey;
    [newLinks addObject:c];
  }
  for (NSString *name in exports) {
    ApxExport *c = [ApxExport new];
    c->object = one(exports[name]->object), c->key = exports[name]->key, c->attributes = exports[name]->attributes;
    newExports[name] = c;
  }
}
@implementation ApxChainFilter
- (id)copyWithZone:(NSZone *)zone {
  ApxChainFilter *f = [ApxChainFilter new];
  NSMutableArray *links = [NSMutableArray array];
  NSMutableDictionary *exports = [NSMutableDictionary dictionary];
  copy_chain(_links, _exports, links, exports);
  f->_links = links, f->_exports = exports, f->_about = _about, f.name = self.name;
  return f;
}
- (NSArray *)_apxKeys:(BOOL)out {
  NSMutableArray *keys = [NSMutableArray array];
  for (NSString *name in [_exports.allKeys sortedArrayUsingSelector:@selector(compare:)]) if (gives(_exports[name]->key) == out) [keys addObject:name];
  return keys;
}
- (NSArray<NSString *> *)inputKeys { return [self _apxKeys:NO]; }
- (NSArray<NSString *> *)outputKeys { return [self _apxKeys:YES]; }
- (void)setDefaults {  // of its own keys: what is set inside belongs to the chain
  for (NSString *name in self.inputKeys) {
    id value = about(_exports[name])[kCIAttributeDefault];
    if (value) [self setValue:value forKey:name];
  }
}
- (NSDictionary<NSString *, id> *)attributes {
  NSMutableDictionary *d = [NSMutableDictionary dictionaryWithDictionary:_about ?: @{}];
  if (!d[kCIAttributeFilterName]) d[kCIAttributeFilterName] = self.name;
  for (NSString *name in self.inputKeys) d[name] = about(_exports[name]);
  return d;
}
// Gives every filter before this one its inputs, once each; one that is connected to itself gets what it had.
- (void)_apxFeed:(id)target done:(NSHashTable *)done depth:(int)depth {
  if ([done containsObject:target] || depth > 200) return;
  [done addObject:target];
  for (ApxLink *l in _links) {
    if (l->to != target) continue;
    id value = l->from;
    if ([value isKindOfClass:[CIFilter class]]) {
      [self _apxFeed:value done:done depth:depth + 1];
      if (l->fromKey) value = [value valueForKey:l->fromKey];
    } else value = picture(value);
    [target setValue:value forKey:l->toKey];
  }
}
- (id)valueForKey:(NSString *)key {
  ApxExport *e = _exports[key];
  if (!e) return [key isEqual:kCIOutputImageKey] ? nil : [super valueForKey:key];
  if (gives(e->key)) [self _apxFeed:e->object done:[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality] depth:0];
  return [e->object valueForKey:e->key];
}
- (CIImage *)outputImage { return [self valueForKey:kCIOutputImageKey]; }
- (void)setValue:(id)value forKey:(NSString *)key {
  ApxExport *e = _exports[key];
  if (e) [e->object setValue:value forKey:e->key]; else [super setValue:value forKey:key];
}
- (void)encodeWithCoder:(NSCoder *)c { [NSException raise:NSInvalidArchiveOperationException format:@"Write the CIFilterGenerator that made this filter."]; }
@end

@implementation CIFilterGenerator {
  NSMutableArray<ApxLink *> *_links;
  NSMutableDictionary<NSString *, ApxExport *> *_exports;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (CIFilterGenerator *)filterGenerator { return [self new]; }
+ (CIFilterGenerator *)filterGeneratorWithContentsOfURL:(NSURL *)url { return [[self alloc] initWithContentsOfURL:url]; }
- (instancetype)init {
  if ((self = [super init])) _links = [NSMutableArray array], _exports = [NSMutableDictionary dictionary], _classAttributes = @{};
  return self;
}
- (id)initWithContentsOfURL:(NSURL *)url {
  NSData *file = [NSData dataWithContentsOfURL:url];
  return file ? [NSKeyedUnarchiver unarchivedObjectOfClass:[CIFilterGenerator class] fromData:file error:NULL] : nil;
}
- (id)copyWithZone:(NSZone *)zone {
  CIFilterGenerator *g = [CIFilterGenerator new];
  copy_chain(_links, _exports, g->_links, g->_exports);
  g->_classAttributes = _classAttributes;
  return g;
}
- (void)connectObject:(id)source withKey:(NSString *)sourceKey toObject:(id)target withKey:(NSString *)targetKey {
  for (ApxLink *l in [_links copy]) if (l->to == target && [l->toKey isEqual:targetKey]) [_links removeObjectIdenticalTo:l];  // an input has one source
  ApxLink *l = [ApxLink new];
  l->from = source, l->fromKey = [sourceKey copy], l->to = target, l->toKey = [targetKey copy];
  [_links addObject:l];
}
- (void)disconnectObject:(id)source withKey:(NSString *)sourceKey toObject:(id)target withKey:(NSString *)targetKey {
  for (ApxLink *l in [_links copy])
    if (same(l->from, source) && l->to == target && [l->toKey isEqual:targetKey] && (!sourceKey || !l->fromKey || [l->fromKey isEqual:sourceKey])) [_links removeObjectIdenticalTo:l];
}
- (void)exportKey:(NSString *)key fromObject:(id)target withName:(NSString *)name {
  ApxExport *e = [ApxExport new];
  e->object = target, e->key = [key copy];
  _exports[name ?: key] = e;
}
- (void)removeExportedKey:(NSString *)name { [_exports removeObjectForKey:name]; }
- (void)setAttributes:(NSDictionary *)attributes forExportedKey:(NSString *)name { if (_exports[name]) _exports[name]->attributes = [attributes copy]; }
- (NSDictionary *)exportedKeys {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *name in _exports) {
    ApxExport *e = _exports[name];
    all[name] = @{kCIFilterGeneratorExportedKeyName:name, kCIFilterGeneratorExportedKey:e->key,
                  kCIFilterGeneratorExportedKeyTargetObject:[e->object isKindOfClass:[CIFilter class]] ? [e->object name] : [e->object description]};
  }
  return all;
}
- (CIFilter *)filter {
  ApxChainFilter *f = [ApxChainFilter new];
  NSMutableArray *links = [NSMutableArray array];
  NSMutableDictionary *exports = [NSMutableDictionary dictionary];
  copy_chain(_links, _exports, links, exports);
  f->_links = links, f->_exports = exports, f->_about = _classAttributes;
  f.name = _classAttributes[kCIAttributeFilterName] ?: @"CIFilterGenerator";
  return f;
}
- (CIFilter *)filterWithName:(NSString *)name {
  CIFilter *f = [self filter];
  f.name = name;
  return f;
}
- (void)registerFilterName:(NSString *)name { [CIFilter registerFilterName:name constructor:[self copy] classAttributes:_classAttributes ?: @{}]; }
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)flag {
  NSData *file = [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:YES error:NULL];
  return [file writeToURL:url atomically:flag];
}
// UNDOCUMENTED: the file. An image that is no file of its own is left out, as from an archived filter.
- (void)encodeWithCoder:(NSCoder *)c {
  NSMutableArray *objects = [NSMutableArray array], *links = [NSMutableArray array], *exports = [NSMutableArray array];
  NSNumber * (^number)(id) = ^NSNumber *(id object) {
    if (![object isKindOfClass:[CIFilter class]] && ![object isKindOfClass:[NSString class]] && ![object isKindOfClass:[NSURL class]]) return nil;
    NSUInteger i = [objects indexOfObjectIdenticalTo:object];
    if (i == NSNotFound) i = objects.count, [objects addObject:object];
    return @(i);
  };
  for (ApxLink *l in _links) if (number(l->from) && number(l->to)) [links addObject:@[ number(l->from), l->fromKey ?: @"", number(l->to), l->toKey ]];
  for (NSString *name in _exports) if (number(_exports[name]->object)) [exports addObject:@[ name, number(_exports[name]->object), _exports[name]->key, _exports[name]->attributes ?: @{} ]];
  [c encodeObject:objects forKey:@"objects"], [c encodeObject:links forKey:@"links"], [c encodeObject:exports forKey:@"exports"];
  [c encodeObject:_classAttributes ?: @{} forKey:@"about"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self init])) return nil;
  NSSet *plain = [NSSet setWithObjects:[NSArray class], [NSDictionary class], [NSString class], [NSNumber class], [NSValue class], [CIColor class], [CIVector class], nil];
  NSArray *objects = [c decodeObjectOfClasses:[NSSet setWithObjects:[NSArray class], [CIFilter class], [NSString class], [NSURL class], nil] forKey:@"objects"];
  NSArray *links = [c decodeObjectOfClasses:plain forKey:@"links"], *exports = [c decodeObjectOfClasses:plain forKey:@"exports"];
  NSDictionary *about = [c decodeObjectOfClasses:plain forKey:@"about"];
  id (^object)(id) = ^id(id n) { return [n isKindOfClass:[NSNumber class]] && [n unsignedIntegerValue] < objects.count ? objects[[n unsignedIntegerValue]] : nil; };
  BOOL (^text)(id) = ^BOOL(id t) { return [t isKindOfClass:[NSString class]]; };
  if (![objects isKindOfClass:[NSArray class]] || ![links isKindOfClass:[NSArray class]] || ![exports isKindOfClass:[NSArray class]]) return nil;
  for (NSArray *l in links) {
    if (![l isKindOfClass:[NSArray class]] || l.count != 4 || !object(l[0]) || !text(l[1]) || ![object(l[2]) isKindOfClass:[CIFilter class]] || !text(l[3])) return nil;
    [self connectObject:object(l[0]) withKey:[l[1] length] ? l[1] : nil toObject:object(l[2]) withKey:l[3]];
  }
  for (NSArray *e in exports) {
    if (![e isKindOfClass:[NSArray class]] || e.count != 4 || !text(e[0]) || ![object(e[1]) isKindOfClass:[CIFilter class]] || !text(e[2]) || ![e[3] isKindOfClass:[NSDictionary class]]) return nil;
    [self exportKey:e[2] fromObject:object(e[1]) withName:e[0]];
    if ([e[3] count]) [self setAttributes:e[3] forExportedKey:e[0]];
  }
  if ([about isKindOfClass:[NSDictionary class]]) _classAttributes = about;
  return self;
}
@end

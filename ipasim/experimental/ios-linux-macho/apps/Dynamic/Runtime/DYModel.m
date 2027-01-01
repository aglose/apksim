#import "DYModel.h"
#import <CoreGraphics/CoreGraphics.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import "DYRuntime.h"

NSErrorDomain const DYModelErrorDomain = @"DYModelErrorDomain";

static const void *kPropertiesKey = &kPropertiesKey;

@implementation DYModel

+ (NSArray<DYProperty *> *)storedProperties {
  NSArray *cached = objc_getAssociatedObject(self, kPropertiesKey);
  if (cached) return cached;
  NSArray *all = [DYProperty propertiesOfClass:self upTo:DYModel.class];
  NSArray *stored = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(DYProperty *p, NSDictionary *_) {
    return p.ivarName != nil && !p.isWeak;
  }]];
  objc_setAssociatedObject(self, kPropertiesKey, stored, OBJC_ASSOCIATION_COPY);
  return stored;
}

+ (NSArray<NSString *> *)propertyKeys { return [[self storedProperties] valueForKey:@"name"]; }

#pragma mark - Mapping

- (instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)dictionary error:(NSError **)error {
  if (!(self = [self init])) return nil;
  if (![dictionary isKindOfClass:NSDictionary.class]) {
    if (error) {
      *error = [NSError errorWithDomain:DYModelErrorDomain
                                   code:DYModelErrorInvalidDictionary
                               userInfo:@{NSLocalizedDescriptionKey : [NSString stringWithFormat:@"%@ wants a dictionary", self.class]}];
    }
    return nil;
  }
  for (DYProperty *property in [self.class storedProperties]) {
    id value = dictionary[property.name];
    if (!value || value == NSNull.null) continue;
    value = [self.class value:value forProperty:property];
    if (![self validateValue:&value forKey:property.name error:error]) return nil;
    [self setValue:value forKey:property.name];
  }
  return self;
}

+ (id)value:(id)value forProperty:(DYProperty *)property {
  SEL selector = NSSelectorFromString([property.name stringByAppendingString:@"Transformer"]);
  if ([self respondsToSelector:selector]) {
    DYTransformer transformer = ((DYTransformer(*)(id, SEL))objc_msgSend)(self, selector);
    return transformer(value);
  }
  Class wanted = property.objectClass;
  if (!property.isObject) return [value isKindOfClass:NSString.class] ? @([value doubleValue]) : value;
  if (!wanted || [value isKindOfClass:wanted]) return value;
  if ([wanted isSubclassOfClass:DYModel.class]) return [[wanted alloc] initWithDictionary:value error:NULL];
  if (wanted == NSString.class) return [value description];
  if (wanted == NSURL.class) return [NSURL URLWithString:value];
  if (wanted == NSDate.class) return [[NSISO8601DateFormatter new] dateFromString:value];
  return nil;
}

+ (NSArray *)modelsWithArray:(NSArray *)array error:(NSError **)error {
  NSMutableArray *models = [NSMutableArray arrayWithCapacity:array.count];
  for (NSDictionary *dictionary in array) {
    DYModel *model = [[self alloc] initWithDictionary:dictionary error:error];
    if (!model) return nil;
    [models addObject:model];
  }
  return models;
}

- (NSDictionary<NSString *, id> *)dictionaryValue { return [self dictionaryWithValuesForKeys:[self.class propertyKeys]]; }

#pragma mark - NSSecureCoding

+ (BOOL)supportsSecureCoding { return YES; }

- (void)encodeWithCoder:(NSCoder *)coder {
  for (NSString *key in [self.class propertyKeys]) {
    id value = [self valueForKey:key];
    if (value) [coder encodeObject:value forKey:key];
  }
}

- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  for (DYProperty *property in [self.class storedProperties]) {
    NSSet *classes = property.objectClass ? [NSSet setWithObjects:property.objectClass, NSString.class, NSNumber.class, nil]
                                          : [NSSet setWithObjects:NSNumber.class, NSValue.class, nil];
    id value = [coder decodeObjectOfClasses:classes forKey:property.name];
    if (value) [self setValue:value forKey:property.name];
  }
  return self;
}

#pragma mark - NSCopying and NSObject

- (id)copyWithZone:(NSZone *)zone {
  DYModel *copy = [[self.class allocWithZone:zone] init];
  [copy setValuesForKeysWithDictionary:self.dictionaryValue];  // NSNull becomes nil here
  return copy;
}

- (void)setNilValueForKey:(NSString *)key { [self setValue:@0 forKey:key]; }

- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  return [object isMemberOfClass:self.class] && [self.dictionaryValue isEqualToDictionary:[object dictionaryValue]];
}

- (NSUInteger)hash {
  NSUInteger hash = 0;
  for (NSString *key in [self.class propertyKeys]) hash ^= [[self valueForKey:key] hash];
  return hash;
}

- (NSString *)description {
  NSMutableArray *parts = [NSMutableArray array];
  for (NSString *key in [[self.class propertyKeys] sortedArrayUsingSelector:@selector(compare:)]) {
    [parts addObject:[NSString stringWithFormat:@"%@=%@", key, [self valueForKey:key]]];
  }
  return [NSString stringWithFormat:@"<%@ %@>", self.class, [parts componentsJoinedByString:@" "]];
}

@end

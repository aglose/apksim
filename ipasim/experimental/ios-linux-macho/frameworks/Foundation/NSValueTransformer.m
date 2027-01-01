#import "Foundation_Private.h"

NSValueTransformerName const NSNegateBooleanTransformerName = @"NSNegateBoolean", NSIsNilTransformerName = @"NSIsNil",
                             NSIsNotNilTransformerName = @"NSIsNotNil", NSUnarchiveFromDataTransformerName = @"NSUnarchiveFromData",
                             NSKeyedUnarchiveFromDataTransformerName = @"NSKeyedUnarchiveFromData",
                             NSSecureUnarchiveFromDataTransformerName = @"NSSecureUnarchiveFromData";

@interface ApxBooleanTransformer : NSValueTransformer {
 @public
  int _kind;  // 0 not, 1 is nil, 2 is not nil
}
@end
@interface ApxNegateTransformer : ApxBooleanTransformer
@end
@interface ApxUnarchiveTransformer : NSValueTransformer
@end

static NSMutableDictionary<NSString *, NSValueTransformer *> *known(void) {  // with a lock on NSValueTransformer
  static NSMutableDictionary *all;
  if (all) return all;
  ApxBooleanTransformer *isNil = [ApxBooleanTransformer new], *isNotNil = [ApxBooleanTransformer new];
  isNil->_kind = 1;
  isNotNil->_kind = 2;
  return all = [@{NSNegateBooleanTransformerName : [ApxNegateTransformer new], NSIsNilTransformerName : isNil, NSIsNotNilTransformerName : isNotNil,
                  NSUnarchiveFromDataTransformerName : [ApxUnarchiveTransformer new],
                  NSKeyedUnarchiveFromDataTransformerName : [ApxUnarchiveTransformer new],
                  NSSecureUnarchiveFromDataTransformerName : [NSSecureUnarchiveFromDataTransformer new]} mutableCopy];
}

@implementation NSValueTransformer
+ (void)setValueTransformer:(NSValueTransformer *)transformer forName:(NSValueTransformerName)name {
  @synchronized([NSValueTransformer class]) { known()[name] = transformer; }
}
+ (NSValueTransformer *)valueTransformerForName:(NSValueTransformerName)name {
  if (!name) return nil;
  @synchronized([NSValueTransformer class]) {
    NSValueTransformer *t = known()[name];
    if (t) return t;
    Class c = NSClassFromString(name);
    if (![c isSubclassOfClass:[NSValueTransformer class]]) return nil;
    return known()[name] = [c new];
  }
}
+ (NSArray<NSValueTransformerName> *)valueTransformerNames {
  @synchronized([NSValueTransformer class]) { return [known() allKeys]; }
}
+ (Class)transformedValueClass { return [NSObject class]; }
+ (BOOL)allowsReverseTransformation { return YES; }
- (id)transformedValue:(id)value { return value; }
- (id)reverseTransformedValue:(id)value {
  if (![[self class] allowsReverseTransformation])
    [NSException raise:NSInternalInconsistencyException format:@"%@ does not support reverse transformations", self];
  return [self transformedValue:value];
}
@end

@implementation ApxBooleanTransformer
+ (Class)transformedValueClass { return [NSNumber class]; }
+ (BOOL)allowsReverseTransformation { return NO; }
- (id)transformedValue:(id)value { return @((value == nil) == (_kind == 1)); }
@end
@implementation ApxNegateTransformer
+ (BOOL)allowsReverseTransformation { return YES; }
- (id)transformedValue:(id)value { return @(![value boolValue]); }
@end
@implementation ApxUnarchiveTransformer
- (id)transformedValue:(NSData *)value { return value ? [NSKeyedUnarchiver unarchiveObjectWithData:value] : nil; }
- (id)reverseTransformedValue:(id)value { return value ? [NSKeyedArchiver archivedDataWithRootObject:value] : nil; }
@end
@implementation NSSecureUnarchiveFromDataTransformer
+ (NSArray<Class> *)allowedTopLevelClasses {
  return @[ [NSArray class], [NSDictionary class], [NSSet class], [NSString class], [NSNumber class], [NSDate class], [NSData class], [NSURL class],
            [NSUUID class], [NSNull class] ];
}
- (id)transformedValue:(NSData *)value {
  if (!value) return nil;
  NSError *error = nil;
  id object = [NSKeyedUnarchiver unarchivedObjectOfClasses:[NSSet setWithArray:[[self class] allowedTopLevelClasses]] fromData:value error:&error];
  if (error) [NSException raise:NSInvalidUnarchiveOperationException format:@"%@", error.localizedDescription];
  return object;
}
- (id)reverseTransformedValue:(id)value {
  return value ? [NSKeyedArchiver archivedDataWithRootObject:value requiringSecureCoding:YES error:NULL] : nil;
}
@end

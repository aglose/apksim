#import "DYDefaults.h"
#import "DYRuntime.h"

static NSMutableDictionary<NSString *, DYProperty *> *sAccessors;  // selector -> property
static NSUInteger sResolved;

@implementation DYDefaults {
  NSUserDefaults *_store;
}

@dynamic launches, zoom, compact, lastDeal;

+ (instancetype)shared {
  static DYDefaults *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ shared = [[self alloc] initWithSuite:nil]; });
  return shared;
}

+ (void)initialize {
  if (self != DYDefaults.class) return;
  sAccessors = [NSMutableDictionary dictionary];
  for (DYProperty *property in [DYProperty propertiesOfClass:self upTo:NSObject.class]) {
    if (!property.isDynamic) continue;
    sAccessors[NSStringFromSelector(property.getter)] = property;
    sAccessors[NSStringFromSelector(property.setter)] = property;
  }
}

- (instancetype)initWithSuite:(NSString *)suite {
  if ((self = [super init])) {
    _store = suite ? [[NSUserDefaults alloc] initWithSuiteName:suite] : NSUserDefaults.standardUserDefaults;
  }
  return self;
}

- (NSString *)storeKey:(NSString *)name { return [@"dy." stringByAppendingString:name]; }
- (NSUInteger)resolvedCount { return sResolved; }

- (void)removeAll {
  for (DYProperty *property in sAccessors.allValues) [_store removeObjectForKey:[self storeKey:property.name]];
}

+ (BOOL)resolveInstanceMethod:(SEL)selector {
  DYProperty *property = sAccessors[NSStringFromSelector(selector)];
  if (!property) return [super resolveInstanceMethod:selector];
  NSString *name = property.name;
  BOOL setter = selector == property.setter;
  id block = nil;
#define ACCESSORS(TYPE, READ, WRITE)                                                                                   \
  block = setter ? (id) ^(DYDefaults * me, TYPE value) { [me->_store WRITE:value forKey:[me storeKey:name]]; }         \
                 : (id) ^ TYPE(DYDefaults * me) { return [me->_store READ:[me storeKey:name]]; }
  switch ([property.typeEncoding characterAtIndex:0]) {
    case 'q': { ACCESSORS(NSInteger, integerForKey, setInteger); break; }
    case 'd': { ACCESSORS(double, doubleForKey, setDouble); break; }
    case 'B': { ACCESSORS(BOOL, boolForKey, setBool); break; }
    case '@': { ACCESSORS(id, objectForKey, setObject); break; }
    default: return [super resolveInstanceMethod:selector];
  }
#undef ACCESSORS
  NSString *type = [property.typeEncoding substringToIndex:1];
  NSString *encoding = setter ? [NSString stringWithFormat:@"v@:%@", type] : [NSString stringWithFormat:@"%@@:", type];
  sResolved++;
  return class_addMethod(self, selector, imp_implementationWithBlock(block), encoding.UTF8String);
}

@end

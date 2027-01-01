#import "Net_Private.h"
#include <objc/message.h>

@implementation NSSortDescriptor {
  NSString *_key;
  BOOL _ascending;
  SEL _selector;
  NSComparator _comparator;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_initApxWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector comparator:(NSComparator)comparator {
  if ((self = [super init])) {
    _key = [key copy];
    _ascending = ascending;
    _selector = selector;
    _comparator = [comparator copy];
  }
  return self;
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending { return [self initWithKey:key ascending:ascending selector:@selector(compare:)]; }
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending selector:(SEL)selector {
  return [self _initApxWithKey:key ascending:ascending selector:selector ?: @selector(compare:) comparator:nil];
}
- (instancetype)initWithKey:(NSString *)key ascending:(BOOL)ascending comparator:(NSComparator)c {
  return [self _initApxWithKey:key ascending:ascending selector:NULL comparator:c];
}
- (instancetype)init { return [self initWithKey:nil ascending:YES]; }
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)a { return [[self alloc] initWithKey:key ascending:a]; }
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)a selector:(SEL)s { return [[self alloc] initWithKey:key ascending:a selector:s]; }
+ (instancetype)sortDescriptorWithKey:(NSString *)key ascending:(BOOL)a comparator:(NSComparator)c {
  return [[self alloc] initWithKey:key ascending:a comparator:c];
}
- (NSString *)key { return _key; }
- (BOOL)ascending { return _ascending; }
- (SEL)selector { return _selector; }
- (NSComparator)comparator {
  if (_comparator) return _comparator;
  SEL s = _selector;
  return ^NSComparisonResult(id a, id b) { return ((NSComparisonResult(*)(id, SEL, id))objc_msgSend)(a, s, b); };
}
- (id)reversedSortDescriptor { return [[[self class] alloc] _initApxWithKey:_key ascending:!_ascending selector:_selector comparator:_comparator]; }
- (void)allowEvaluation {}

- (NSComparisonResult)compareObject:(id)a toObject:(id)b {
  if (_key.length) {
    a = [a valueForKeyPath:_key];
    b = [b valueForKeyPath:_key];
  }
  NSComparisonResult r;
  if (_comparator) r = _comparator(a, b);
  else if (!a || !b) r = a ? NSOrderedDescending : b ? NSOrderedAscending : NSOrderedSame;  // nil comes first
  else if (a == b || (![a respondsToSelector:_selector] && [a isEqual:b])) r = NSOrderedSame;
  else r = ((NSComparisonResult(*)(id, SEL, id))objc_msgSend)(a, _selector, b);
  return _ascending ? r : -r;
}

- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  if (o == self) return YES;
  if (![o isKindOfClass:[NSSortDescriptor class]]) return NO;
  NSSortDescriptor *d = o;
  return _ascending == d->_ascending && _selector == d->_selector && _comparator == d->_comparator && (_key == d->_key || [_key isEqual:d->_key]);
}
- (NSUInteger)hash { return _key.hash; }
- (NSString *)description {
  return [NSString stringWithFormat:@"(%@, %@, %@)", _key, _ascending ? @"ascending" : @"descending",
                                    _selector ? NSStringFromSelector(_selector) : @"comparator"];
}
- (void)encodeWithCoder:(NSCoder *)c {
  if (_comparator) APXRaise(NSInvalidArgumentException, @"NSSortDescriptors using comparator blocks cannot be encoded");
  [c encodeObject:_key forKey:@"NSKey"];
  [c encodeBool:_ascending forKey:@"NSAscending"];
  [c encodeObject:NSStringFromSelector(_selector) forKey:@"NSSelector"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSString *selector = [c decodeObjectOfClass:[NSString class] forKey:@"NSSelector"];
  return [self initWithKey:[c decodeObjectOfClass:[NSString class] forKey:@"NSKey"] ascending:[c decodeBoolForKey:@"NSAscending"]
                  selector:selector ? NSSelectorFromString(selector) : NULL];
}
@end

static NSArray *sorted(NSArray *all, NSArray<NSSortDescriptor *> *descriptors) {
  return [all sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(id a, id b) {
    for (NSSortDescriptor *d in descriptors) {
      NSComparisonResult r = [d compareObject:a toObject:b];
      if (r) return r;
    }
    return NSOrderedSame;
  }];
}
@implementation NSArray (NSSortDescriptorSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)d { return sorted(self, d); }
@end
@implementation NSSet (NSSortDescriptorSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)d { return sorted(self.allObjects, d); }
@end
@implementation NSOrderedSet (NSKeyValueSorting)
- (NSArray *)sortedArrayUsingDescriptors:(NSArray<NSSortDescriptor *> *)d { return sorted(self.array, d); }
@end
@implementation NSMutableArray (NSSortDescriptorSorting)
- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)d { [self setArray:sorted(self, d)]; }
@end
@implementation NSMutableOrderedSet (NSKeyValueSorting)
- (void)sortUsingDescriptors:(NSArray<NSSortDescriptor *> *)d {
  NSArray *all = sorted(self.array, d);
  [self removeAllObjects];
  [self addObjectsFromArray:all];
}
@end

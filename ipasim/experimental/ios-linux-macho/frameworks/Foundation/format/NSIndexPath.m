#import "Foundation/Foundation_Private.h"

@implementation NSIndexPath {
  NSUInteger _length, _two[2], *_more;  // up to two positions inline: what table and collection views use
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)indexPathWithIndex:(NSUInteger)index { return [[self alloc] initWithIndex:index]; }
+ (instancetype)indexPathWithIndexes:(const NSUInteger[])indexes length:(NSUInteger)length {
  return [[self alloc] initWithIndexes:indexes length:length];
}
- (instancetype)init { return [self initWithIndexes:NULL length:0]; }
- (instancetype)initWithIndex:(NSUInteger)index { return [self initWithIndexes:&index length:1]; }
- (instancetype)initWithIndexes:(const NSUInteger[])indexes length:(NSUInteger)length {
  if (!(self = [super init])) return nil;
  _length = length;
  if (length > 2) _more = malloc(length * sizeof(NSUInteger));
  if (length) memcpy(_more ? _more : _two, indexes, length * sizeof(NSUInteger));
  return self;
}
- (void)dealloc { free(_more); }

- (instancetype)initWithCoder:(NSCoder *)coder {
  NSData *d = [coder decodeObjectOfClass:[NSData class] forKey:@"APXIndexes"];
  return [self initWithIndexes:d.bytes length:d.length / sizeof(NSUInteger)];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:[NSData dataWithBytes:_more ? _more : _two length:_length * sizeof(NSUInteger)]
               forKey:@"APXIndexes"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }

- (NSUInteger)length { return _length; }
- (NSUInteger)indexAtPosition:(NSUInteger)position {
  return position < _length ? (_more ? _more : _two)[position] : NSNotFound;
}
- (void)getIndexes:(NSUInteger *)indexes range:(NSRange)range {
  if (range.location > _length || range.length > _length - range.location)
    APXRaise(NSRangeException, @"*** %@: range %@ beyond bounds (%lu)", APXMethodName(self, _cmd),
             NSStringFromRange(range), _length);
  memcpy(indexes, (_more ? _more : _two) + range.location, range.length * sizeof(NSUInteger));
}
- (void)getIndexes:(NSUInteger *)indexes { [self getIndexes:indexes range:NSMakeRange(0, _length)]; }
- (NSIndexPath *)indexPathByAddingIndex:(NSUInteger)index {
  NSUInteger all[_length + 1];
  [self getIndexes:all range:NSMakeRange(0, _length)];
  all[_length] = index;
  return [NSIndexPath indexPathWithIndexes:all length:_length + 1];
}
- (NSIndexPath *)indexPathByRemovingLastIndex {
  return [NSIndexPath indexPathWithIndexes:_more ? _more : _two length:_length ? _length - 1 : 0];
}
- (NSComparisonResult)compare:(NSIndexPath *)other {
  for (NSUInteger i = 0; i < _length && i < other.length; i++) {
    NSUInteger a = [self indexAtPosition:i], b = [other indexAtPosition:i];
    if (a != b) return a < b ? NSOrderedAscending : NSOrderedDescending;
  }
  return _length == other.length ? NSOrderedSame : _length < other.length ? NSOrderedAscending : NSOrderedDescending;
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[NSIndexPath class]]) return NO;
  NSIndexPath *o = object;
  return o->_length == _length &&
         !memcmp(o->_more ? o->_more : o->_two, _more ? _more : _two, _length * sizeof(NSUInteger));
}
- (NSUInteger)hash {
  NSUInteger h = _length;
  for (NSUInteger i = 0; i < _length; i++) h = h * 1000003 + (_more ? _more : _two)[i];
  return h;
}
- (NSString *)description {
  NSMutableString *path = [NSMutableString string];
  for (NSUInteger i = 0; i < _length; i++) [path appendFormat:i ? @" - %lu" : @"%lu", [self indexAtPosition:i]];
  return [NSString stringWithFormat:@"<%@: %p> {length = %lu, path = %@}", [self class], self, _length, path];
}

- (NSUInteger)apx_position:(NSUInteger)i {
  if (_length != 2)
    APXRaise(
        NSInternalInconsistencyException,
        @"Invalid index path for use with UITableView. Index paths passed to table view must contain exactly two "
        @"indices "
        @"specifying the section and row. Please use the category on NSIndexPath in NSIndexPath+UIKitAdditions.h if "
        @"possible.");
  return _two[i];
}
@end

@implementation NSIndexPath (UITableView)
+ (instancetype)indexPathForRow:(NSInteger)row inSection:(NSInteger)section {
  return [self indexPathWithIndexes:(NSUInteger[]){section, row} length:2];
}
- (NSInteger)section { return [self apx_position:0]; }
- (NSInteger)row { return [self apx_position:1]; }
@end
@implementation NSIndexPath (UICollectionViewAdditions)
+ (instancetype)indexPathForItem:(NSInteger)item inSection:(NSInteger)section {
  return [self indexPathWithIndexes:(NSUInteger[]){section, item} length:2];
}
- (NSInteger)item { return [self apx_position:1]; }
@end

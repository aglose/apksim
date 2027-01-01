// A shape around (0, 0): a circle, a rectangle, everything, or two regions put together.
#include <math.h>
#import <UIKit/UIRegion.h>

typedef NS_ENUM(int, Kind) { Unread, All, Circle, Box, Inverse, Union, Difference, Common };

@implementation UIRegion {
  Kind _kind;
  CGSize _size;  // of a circle: the radius, twice
  UIRegion *_one, *_two;
  int _depth;
}
static UIRegion *made(UIRegion *r, Kind kind, UIRegion *one, UIRegion *two) {
  r->_one = one;
  r->_two = two;
  r->_depth = 1 + MAX(one ? one->_depth : 0, two ? two->_depth : 0);
  if (r->_depth > 1000) [NSException raise:NSInvalidArgumentException format:@"a region of too many regions"];
  r->_kind = kind;
  return r;
}
+ (UIRegion *)infiniteRegion { return made([self new], All, nil, nil); }
- (instancetype)init { return (self = [super init]) ? made(self, Box, nil, nil) : nil; }  // UNDOCUMENTED: empty
- (instancetype)initWithRadius:(CGFloat)radius {
  if ((self = [super init])) {
    _size = CGSizeMake(radius, radius);
    made(self, Circle, nil, nil);
  }
  return self;
}
- (instancetype)initWithSize:(CGSize)size {
  if ((self = [super init])) {
    _size = size;
    made(self, Box, nil, nil);
  }
  return self;
}
- (instancetype)inverseRegion { return made([UIRegion new], Inverse, self, nil); }
- (instancetype)regionByUnionWithRegion:(UIRegion *)r { return r ? made([UIRegion new], Union, self, r) : self; }
- (instancetype)regionByDifferenceFromRegion:(UIRegion *)r {
  return r ? made([UIRegion new], Difference, self, r) : self;
}
- (instancetype)regionByIntersectionWithRegion:(UIRegion *)r { return r ? made([UIRegion new], Common, self, r) : self; }
- (BOOL)containsPoint:(CGPoint)p {
  switch (_kind) {
    case Unread: return NO;
    case All: return YES;
    case Circle: return hypot(p.x, p.y) <= _size.width;
    case Box: return fabs(p.x) <= _size.width / 2 && fabs(p.y) <= _size.height / 2;
    case Inverse: return ![_one containsPoint:p];
    case Union: return [_one containsPoint:p] || [_two containsPoint:p];
    case Difference: return [_one containsPoint:p] && ![_two containsPoint:p];
    case Common: return [_one containsPoint:p] && [_two containsPoint:p];
  }
  return NO;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInt:_kind forKey:@"kind"];
  [c encodeDouble:_size.width forKey:@"width"];
  [c encodeDouble:_size.height forKey:@"height"];
  [c encodeObject:_one forKey:@"one"];
  [c encodeObject:_two forKey:@"two"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  int kind = [c decodeIntForKey:@"kind"];
  _size = CGSizeMake([c decodeDoubleForKey:@"width"], [c decodeDoubleForKey:@"height"]);
  UIRegion *one = [c decodeObjectOfClass:UIRegion.class forKey:@"one"];
  UIRegion *two = [c decodeObjectOfClass:UIRegion.class forKey:@"two"];
  // A region inside itself is still unread here.
  if (kind < All || kind > Common || (kind >= Inverse && (!one || !one->_kind)) ||
      (kind >= Union && (!two || !two->_kind)) || MAX(one ? one->_depth : 0, two ? two->_depth : 0) >= 1000)
    return nil;
  return made(self, kind, one, two);
}
@end

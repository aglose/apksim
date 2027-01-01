#import "CoreImage_Private.h"
#import "CoreGraphics/CGPrivate.h"

@implementation CIColor {
  CGFloat _c[4];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue alpha:(CGFloat)alpha {
  if ((self = [super init])) _c[0] = red, _c[1] = green, _c[2] = blue, _c[3] = alpha;
  return self;
}
- (instancetype)initWithRed:(CGFloat)red green:(CGFloat)green blue:(CGFloat)blue { return [self initWithRed:red green:green blue:blue alpha:1]; }
- (instancetype)initWithCGColor:(CGColorRef)color {
  // UNDOCUMENTED: components here are those of sRGB, whatever the space of the color was.
  CGFloat c[4];
  ApxCGColorGetRGBA(color, c);
  return [self initWithRed:c[0] green:c[1] blue:c[2] alpha:c[3]];
}
+ (instancetype)colorWithCGColor:(CGColorRef)color { return [[self alloc] initWithCGColor:color]; }
+ (instancetype)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b { return [[self alloc] initWithRed:r green:g blue:b alpha:1]; }
+ (instancetype)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a { return [[self alloc] initWithRed:r green:g blue:b alpha:a]; }
+ (instancetype)colorWithString:(NSString *)s {
  NSArray *parts = [s componentsSeparatedByString:@" "];
  CGFloat c[4] = {0, 0, 0, 1};
  for (NSUInteger i = 0; i < 4 && i < parts.count; i++) c[i] = [parts[i] doubleValue];
  return [[self alloc] initWithRed:c[0] green:c[1] blue:c[2] alpha:c[3]];
}
- (instancetype)initWithCoder:(NSCoder *)d {
  return [self initWithRed:[d decodeDoubleForKey:@"r"] green:[d decodeDoubleForKey:@"g"] blue:[d decodeDoubleForKey:@"b"] alpha:[d decodeDoubleForKey:@"a"]];
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeDouble:_c[0] forKey:@"r"];
  [e encodeDouble:_c[1] forKey:@"g"];
  [e encodeDouble:_c[2] forKey:@"b"];
  [e encodeDouble:_c[3] forKey:@"a"];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (size_t)numberOfComponents { return 4; }
- (const CGFloat *)components { return _c; }
- (CGFloat)red { return _c[0]; }
- (CGFloat)green { return _c[1]; }
- (CGFloat)blue { return _c[2]; }
- (CGFloat)alpha { return _c[3]; }
- (CGColorSpaceRef)colorSpace {
  static CGColorSpaceRef rgb;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB); });
  return rgb;
}
- (NSString *)stringRepresentation { return [NSString stringWithFormat:@"%g %g %g %g", _c[0], _c[1], _c[2], _c[3]]; }
- (NSString *)description { return [NSString stringWithFormat:@"(%g %g %g %g)", _c[0], _c[1], _c[2], _c[3]]; }
- (BOOL)isEqual:(CIColor *)o { return [o isKindOfClass:[CIColor class]] && !memcmp(_c, o->_c, sizeof _c); }
- (NSUInteger)hash { return self.stringRepresentation.hash; }
#define NAMED(name, r, g, b, a) + (CIColor *)name { return [CIColor colorWithRed:r green:g blue:b alpha:a]; }
NAMED(blackColor, 0, 0, 0, 1) NAMED(whiteColor, 1, 1, 1, 1) NAMED(grayColor, 0.5, 0.5, 0.5, 1) NAMED(redColor, 1, 0, 0, 1) NAMED(greenColor, 0, 1, 0, 1)
NAMED(blueColor, 0, 0, 1, 1) NAMED(cyanColor, 0, 1, 1, 1) NAMED(magentaColor, 1, 0, 1, 1) NAMED(yellowColor, 1, 1, 0, 1) NAMED(clearColor, 0, 0, 0, 0)
@end

@implementation CIVector {
  NSData *_values;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithValues:(const CGFloat *)values count:(size_t)count {
  if ((self = [super init])) _values = [NSData dataWithBytes:values length:count * sizeof *values];
  return self;
}
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y { return [self initWithValues:(CGFloat[]){x, y} count:2]; }
- (instancetype)initWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z W:(CGFloat)w { return [self initWithValues:(CGFloat[]){x, y, z, w} count:4]; }
+ (instancetype)vectorWithValues:(const CGFloat *)values count:(size_t)count { return [[self alloc] initWithValues:values count:count]; }
+ (instancetype)vectorWithX:(CGFloat)x { return [self vectorWithValues:&x count:1]; }
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y { return [[self alloc] initWithX:x Y:y]; }
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z { return [self vectorWithValues:(CGFloat[]){x, y, z} count:3]; }
+ (instancetype)vectorWithX:(CGFloat)x Y:(CGFloat)y Z:(CGFloat)z W:(CGFloat)w { return [[self alloc] initWithX:x Y:y Z:z W:w]; }
+ (instancetype)vectorWithCGPoint:(CGPoint)p { return [[self alloc] initWithX:p.x Y:p.y]; }
+ (instancetype)vectorWithCGRect:(CGRect)r { return [[self alloc] initWithX:r.origin.x Y:r.origin.y Z:r.size.width W:r.size.height]; }
- (instancetype)initWithCoder:(NSCoder *)d {
  if ((self = [super init])) _values = [d decodeObjectOfClass:[NSData class] forKey:@"values"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e { [e encodeObject:_values forKey:@"values"]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (size_t)count { return _values.length / sizeof(CGFloat); }
- (CGFloat)valueAtIndex:(size_t)i { return i < self.count ? ((const CGFloat *)_values.bytes)[i] : 0; }
- (CGFloat)X { return [self valueAtIndex:0]; }
- (CGFloat)Y { return [self valueAtIndex:1]; }
- (CGFloat)Z { return [self valueAtIndex:2]; }
- (CGFloat)W { return [self valueAtIndex:3]; }
- (CGPoint)CGPointValue { return CGPointMake(self.X, self.Y); }
- (CGRect)CGRectValue { return CGRectMake(self.X, self.Y, self.Z, self.W); }
- (BOOL)isEqual:(CIVector *)o { return [o isKindOfClass:[CIVector class]] && [o->_values isEqual:_values]; }
- (NSUInteger)hash { return _values.hash; }
- (NSString *)description {
  NSMutableArray *all = [NSMutableArray array];
  for (size_t i = 0; i < self.count; i++) [all addObject:[NSString stringWithFormat:@"%g", [self valueAtIndex:i]]];
  return [NSString stringWithFormat:@"[%@]", [all componentsJoinedByString:@" "]];
}
@end

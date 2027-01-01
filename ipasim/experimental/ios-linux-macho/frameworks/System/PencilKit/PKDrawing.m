// A drawing: strokes that do not change. What dataRepresentation() writes is our own form (Apple's is undocumented): a property list after
// a name, so a drawing that another device made is refused, and says why.
#import "PencilKit_Private.h"

CFStringRef const PKAppleDrawingTypeIdentifier = CFSTR("com.apple.drawing");
static const char kName[] = "apksim drawing 1\n";

static NSData *pathData(UIBezierPath *path) { return path ? [NSKeyedArchiver archivedDataWithRootObject:path requiringSecureCoding:YES error:NULL] : nil; }

static BOOL numbers(id a, NSUInteger count) {
  if (![a isKindOfClass:NSArray.class] || [a count] != count) return NO;
  for (id n in a) if (![n isKindOfClass:NSNumber.class] || !isfinite([n doubleValue])) return NO;
  return YES;
}
static PKStroke *strokeOf(NSDictionary *d) {  // nil when anything in it is not what dataRepresentation writes
  if (![d isKindOfClass:NSDictionary.class] || !numbers(d[@"color"], 4) || !numbers(d[@"transform"], 6)) return nil;
  NSArray *c = d[@"color"], *t = d[@"transform"];
  NSData *points = d[@"points"], *cut = d[@"mask"];
  if (![d[@"ink"] isKindOfClass:NSString.class] || !numbers(@[ d[@"date"] ?: @"", d[@"seed"] ?: @"" ], 2)) return nil;
  if (![points isKindOfClass:NSData.class] || points.length % sizeof(ApxPoint) || (cut && ![cut isKindOfClass:NSData.class])) return nil;
  for (size_t i = 0; i < points.length; i += sizeof(double)) {
    double v;
    memcpy(&v, (const char *)points.bytes + i, sizeof v);
    if (!isfinite(v)) return nil;
  }
  UIBezierPath *mask = cut ? [NSKeyedUnarchiver unarchivedObjectOfClass:UIBezierPath.class fromData:cut error:NULL] : nil;
  if (cut && !mask) return nil;
  UIColor *color = [UIColor colorWithRed:[c[0] doubleValue] green:[c[1] doubleValue] blue:[c[2] doubleValue] alpha:[c[3] doubleValue]];
  CGAffineTransform m = {[t[0] doubleValue], [t[1] doubleValue], [t[2] doubleValue], [t[3] doubleValue], [t[4] doubleValue], [t[5] doubleValue]};
  NSDate *date = [NSDate dateWithTimeIntervalSinceReferenceDate:[d[@"date"] doubleValue]];
  return [[PKStroke alloc] initWithInk:[[PKInk alloc] initWithInkType:d[@"ink"] color:color] strokePath:[[PKStrokePath alloc] _initApx:points date:date]
                             transform:m mask:mask randomSeed:[d[@"seed"] unsignedIntValue]];
}

@implementation PKDrawing
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init { return [self initWithStrokes:@[]]; }
- (instancetype)initWithStrokes:(NSArray<PKStroke *> *)strokes {
  if ((self = [super init])) _strokes = [strokes copy];
  return self;
}
- (instancetype)initWithData:(NSData *)data error:(NSError **)error {
  size_t name = sizeof kName - 1;
  NSArray *list = nil;
  if (data.length >= name && !memcmp(data.bytes, kName, name)) {
    id p = [NSPropertyListSerialization propertyListWithData:[data subdataWithRange:NSMakeRange(name, data.length - name)] options:0 format:NULL error:NULL];
    if ([p isKindOfClass:NSArray.class]) list = p;
  } else if (data.length) {
    apx_gap("PencilKit: a drawing in Apple's form is not read");
  }
  NSMutableArray *strokes = [NSMutableArray array];
  for (id d in list) {
    PKStroke *stroke = strokeOf(d);
    if (!stroke) {
      list = nil;
      break;
    }
    [strokes addObject:stroke];
  }
  if (!list) {
    // UNDOCUMENTED: which error.
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:@{NSLocalizedDescriptionKey : @"The data is not a drawing."}];
    return nil;
  }
  return [self initWithStrokes:strokes];
}
- (NSData *)dataRepresentation {
  NSMutableArray *list = [NSMutableArray array];
  for (PKStroke *s in _strokes) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [s.ink.color getRed:&r green:&g blue:&b alpha:&a];
    CGAffineTransform m = s.transform;
    NSMutableDictionary *d = [@{
      @"ink" : s.ink.inkType, @"color" : @[ @(r), @(g), @(b), @(a) ], @"transform" : @[ @(m.a), @(m.b), @(m.c), @(m.d), @(m.tx), @(m.ty) ],
      @"points" : [NSData dataWithBytes:s.path._apxPoints length:s.path.count * sizeof(ApxPoint)],
      @"date" : @(s.path.creationDate.timeIntervalSinceReferenceDate), @"seed" : @(s.randomSeed)
    } mutableCopy];
    d[@"mask"] = pathData(s.mask);
    [list addObject:d];
  }
  NSMutableData *data = [NSMutableData dataWithBytes:kName length:sizeof kName - 1];
  [data appendData:[NSPropertyListSerialization dataWithPropertyList:list format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL]];
  return data;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSData *data = [coder decodeObjectOfClass:NSData.class forKey:@"drawing"];
  return data ? [self initWithData:data error:NULL] : [self init];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:self.dataRepresentation forKey:@"drawing"]; }

- (CGRect)bounds {
  CGRect all = CGRectNull;  // UNDOCUMENTED: of an empty one
  for (PKStroke *s in _strokes) all = CGRectUnion(all, s.renderBounds);
  return all;
}
- (PKContentVersion)requiredContentVersion {
  PKContentVersion v = PKContentVersion1;
  for (PKStroke *s in _strokes) v = MAX(v, s.requiredContentVersion);
  return v;
}
- (UIImage *)imageFromRect:(CGRect)rect scale:(CGFloat)scale {
  if (scale <= 0) scale = UIScreen.mainScreen.scale;
  double w = ceil(rect.size.width * scale - 0.01), h = ceil(rect.size.height * scale - 0.01);
  if (CGRectIsEmpty(rect) || !(w * h > 0) || !isfinite(w * h) || w * h > 16384.0 * 16384) return [UIImage new];
  uint8_t *pixels = calloc((size_t)w * (size_t)h, 5);
  if (!pixels) return [UIImage new];
  ApxInkMask m = {.a = pixels + (size_t)w * (size_t)h * 4, .w = (int)w, .h = (int)h};
  CGAffineTransform to = CGAffineTransformMake(scale, 0, 0, scale, -rect.origin.x * scale, -rect.origin.y * scale);
  BOOL dark = UITraitCollection.currentTraitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
  for (PKStroke *s in _strokes) apx_stroke_over(s, pixels, &m, to, dark);
  CGImageRef image = apx_ink_image(pixels, (int)w, (int)h);
  UIImage *made = [UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp];
  CGImageRelease(image);
  free(pixels);
  return made;
}
- (PKDrawing *)drawingByApplyingTransform:(CGAffineTransform)transform {
  NSMutableArray *all = [NSMutableArray array];
  for (PKStroke *s in _strokes) {
    [all addObject:[[PKStroke alloc] initWithInk:s.ink strokePath:s.path transform:CGAffineTransformConcat(s.transform, transform) mask:s.mask
                                      randomSeed:s.randomSeed]];
  }
  return [[PKDrawing alloc] initWithStrokes:all];
}
- (PKDrawing *)drawingByAppendingDrawing:(PKDrawing *)drawing { return [self drawingByAppendingStrokes:drawing.strokes]; }
- (PKDrawing *)drawingByAppendingStrokes:(NSArray<PKStroke *> *)strokes {
  return [[PKDrawing alloc] initWithStrokes:[_strokes arrayByAddingObjectsFromArray:strokes]];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(PKDrawing *)o { return self == o || ([o isKindOfClass:PKDrawing.class] && [o.strokes isEqual:_strokes]); }
- (NSUInteger)hash { return _strokes.count; }
- (NSString *)description { return [NSString stringWithFormat:@"<PKDrawing: %p %lu strokes>", self, (unsigned long)_strokes.count]; }
@end

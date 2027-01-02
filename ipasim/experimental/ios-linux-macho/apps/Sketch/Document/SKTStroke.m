#import "SKTStroke.h"

static CGPoint SKTMiddle(CGPoint a, CGPoint b) {
    return CGPointMake((a.x + b.x) / 2, (a.y + b.y) / 2);
}

@implementation UIBezierPath (SKTSmoothing)

+ (instancetype)skt_smoothPathWithPoints:(const CGPoint *)points count:(NSUInteger)count {
    UIBezierPath *path = [self bezierPath];
    path.lineCapStyle = kCGLineCapRound;
    path.lineJoinStyle = kCGLineJoinRound;
    if (count == 0) return path;
    [path moveToPoint:points[0]];
    if (count == 1) {
        // A dot: a line of no length has round caps, and those are drawn.
        [path addLineToPoint:points[0]];
        return path;
    }
    [path addLineToPoint:SKTMiddle(points[0], points[1])];
    for (NSUInteger i = 1; i + 1 < count; i++) {
        [path addQuadCurveToPoint:SKTMiddle(points[i], points[i + 1]) controlPoint:points[i]];
    }
    [path addLineToPoint:points[count - 1]];
    return path;
}

@end

@implementation SKTStroke {
    NSMutableData *_points;  // of CGPoint
    UIBezierPath *_path;
}

+ (BOOL)supportsSecureCoding { return YES; }

- (instancetype)initWithColor:(UIColor *)color width:(CGFloat)width {
    if (self = [super init]) {
        _color = color;
        _width = width;
        _points = [NSMutableData data];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    UIColor *color = [coder decodeObjectOfClass:UIColor.class forKey:@"color"];
    NSArray<NSValue *> *points = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSValue.class, nil]
                                                       forKey:@"points"];
    if (!color || !points) return nil;
    if (self = [super init]) {
        _color = color;
        _width = [coder decodeDoubleForKey:@"width"];
        _points = [NSMutableData dataWithCapacity:points.count * sizeof(CGPoint)];
        for (NSValue *value in points) {
            CGPoint p = value.CGPointValue;
            [_points appendBytes:&p length:sizeof p];
        }
    }
    return self;
}

- (void)encodeWithCoder:(NSCoder *)coder {
    [coder encodeObject:self.color forKey:@"color"];
    [coder encodeDouble:self.width forKey:@"width"];
    NSMutableArray<NSValue *> *points = [NSMutableArray arrayWithCapacity:self.pointCount];
    const CGPoint *p = _points.bytes;
    for (NSUInteger i = 0; i < self.pointCount; i++) {
        [points addObject:[NSValue valueWithCGPoint:p[i]]];
    }
    [coder encodeObject:points forKey:@"points"];
}

- (NSUInteger)pointCount {
    return _points.length / sizeof(CGPoint);
}

- (CGRect)addPoint:(CGPoint)point {
    CGPoint last = self.pointCount ? ((const CGPoint *)_points.bytes)[self.pointCount - 1] : point;
    [_points appendBytes:&point length:sizeof point];
    _path = nil;
    // The curve's last piece moves too when a point is added: from the point before the last one.
    CGPoint before = self.pointCount > 2 ? ((const CGPoint *)_points.bytes)[self.pointCount - 3] : last;
    CGRect dirty = CGRectUnion([self squareAround:before], CGRectUnion([self squareAround:last], [self squareAround:point]));
    return CGRectIntegral(dirty);
}

- (CGRect)squareAround:(CGPoint)p {
    CGFloat r = self.width / 2 + 1;
    return CGRectMake(p.x - r, p.y - r, 2 * r, 2 * r);
}

- (UIBezierPath *)path {
    if (!_path) {
        _path = [UIBezierPath skt_smoothPathWithPoints:_points.bytes count:self.pointCount];
        _path.lineWidth = self.width;
    }
    return _path;
}

- (CGRect)bounds {
    CGFloat outset = -(self.width / 2 + 1);
    return CGRectInset(self.path.bounds, outset, outset);
}

- (void)draw {
    [self.color setStroke];
    [self.path stroke];
}

@end

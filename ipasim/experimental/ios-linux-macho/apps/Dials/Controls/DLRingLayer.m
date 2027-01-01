#import "DLRingLayer.h"

@implementation DLRingLayer

@dynamic progress; // Core Animation makes the accessors, and values in between for the presentation layer

- (instancetype)initWithLayer:(id)layer {
	if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:DLRingLayer.class]) {
		_color = ((DLRingLayer *)layer).color;
	}
	return self;
}

+ (BOOL)needsDisplayForKey:(NSString *)key {
	return [key isEqualToString:@"progress"] || [super needsDisplayForKey:key];
}

+ (id)defaultValueForKey:(NSString *)key {
	return [key isEqualToString:@"progress"] ? @0.0 : [super defaultValueForKey:key];
}

- (id<CAAction>)actionForKey:(NSString *)event {
	if (![event isEqualToString:@"progress"]) return [super actionForKey:event];
	CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:event];
	animation.fromValue = @(((DLRingLayer *)(self.presentationLayer ?: self)).progress);
	animation.duration = 0.5;
	return animation;
}

- (void)drawInContext:(CGContextRef)ctx {
	CGRect box = CGRectInset(self.bounds, 2, 2);
	CGPoint middle = CGPointMake(CGRectGetMidX(box), CGRectGetMidY(box));
	CGFloat radius = MIN(box.size.width, box.size.height) / 2;
	CGContextSetFillColorWithColor(ctx, [self.color colorWithAlphaComponent:0.25].CGColor);
	CGContextFillEllipseInRect(ctx, CGRectMake(middle.x - radius, middle.y - radius, 2 * radius, 2 * radius));
	CGContextMoveToPoint(ctx, middle.x, middle.y);
	CGContextAddArc(ctx, middle.x, middle.y, radius, -M_PI_2, -M_PI_2 + self.progress * 2 * M_PI, 0);
	CGContextClosePath(ctx);
	CGContextSetFillColorWithColor(ctx, self.color.CGColor);
	CGContextFillPath(ctx);
}

@end

@implementation DLRingView

+ (Class)layerClass { return DLRingLayer.class; }

- (instancetype)initWithFrame:(CGRect)frame {
	if ((self = [super initWithFrame:frame])) {
		self.backgroundColor = UIColor.clearColor;
		DLRingLayer *ring = (DLRingLayer *)self.layer;
		ring.color = UIColor.systemPinkColor;
		ring.contentsScale = UIScreen.mainScreen.scale;
		ring.needsDisplayOnBoundsChange = YES;
	}
	return self;
}

- (CGFloat)progress { return ((DLRingLayer *)self.layer).progress; }
- (void)setProgress:(CGFloat)progress { ((DLRingLayer *)self.layer).progress = progress; }

@end

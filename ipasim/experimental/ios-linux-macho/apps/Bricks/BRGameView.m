#import "BRGameView.h"
#import "BRLevelPack.h"

@interface BRGameView (Private)
- (CGRect)rectForBox:(BRBox)box;
- (CGRect)ballRect;
- (void)drawBrick:(const BRBrick *)brick inContext:(CGContextRef)context;
@end

@implementation BRGameView

@synthesize world;

- (id)initWithFrame:(CGRect)frame pack:(BRLevelPack *)aPack
{
  self = [super initWithFrame:frame];
  if (self) {
    pack = [aPack retain];
    self.opaque = YES;
    self.contentMode = UIViewContentModeRedraw;
    self.clearsContextBeforeDrawing = NO;   /* the gradient covers everything */
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    const CGFloat parts[8] = { 0.043, 0.075, 0.169, 1.0,  0.110, 0.145, 0.255, 1.0 };
    background = CGGradientCreateWithColorComponents(space, parts, NULL, 2);
    CGColorSpaceRelease(space);
  }
  return self;
}

- (void)dealloc
{
  CGGradientRelease(background);
  [pack release];
  [super dealloc];
}

#pragma mark Geometry

- (CGFloat)scale
{
  return self.bounds.size.width / BR_WIDTH;
}

- (CGRect)rectForBox:(BRBox)box
{
  CGFloat s = [self scale];
  return CGRectMake(box.x * s, box.y * s, box.w * s, box.h * s);
}

- (CGRect)ballRect
{
  BRBox box = { world->ball_x - world->ball_r, world->ball_y - world->ball_r, 2 * world->ball_r, 2 * world->ball_r };
  return [self rectForBox:box];
}

- (float)fieldXForPoint:(CGPoint)point
{
  return point.x / [self scale];
}

- (void)worldMoved
{
  CGRect ball = CGRectInset([self ballRect], -1, -1), paddle = CGRectInset([self rectForBox:world->paddle], -1, -1);
  if (!CGRectEqualToRect(ball, ballDrawn)) {
    [self setNeedsDisplayInRect:ballDrawn];
    [self setNeedsDisplayInRect:ball];
    ballDrawn = ball;
  }
  if (!CGRectEqualToRect(paddle, paddleDrawn)) {
    [self setNeedsDisplayInRect:CGRectUnion(paddle, paddleDrawn)];
    paddleDrawn = paddle;
  }
  if (world->changed.w > 0)
    [self setNeedsDisplayInRect:CGRectIntegral([self rectForBox:world->changed])];
}

#pragma mark Drawing

- (void)drawBrick:(const BRBrick *)brick inContext:(CGContextRef)context
{
  CGRect rect = [self rectForBox:brick->box];
  CGContextSetFillColorWithColor(context, [[pack colorOfBrick:brick->kind] CGColor]);
  CGContextFillRect(context, rect);
  /* Light from above. */
  CGContextSetRGBFillColor(context, 1, 1, 1, 0.35);
  CGContextFillRect(context, CGRectMake(rect.origin.x, rect.origin.y, rect.size.width, 2));
  CGContextSetRGBFillColor(context, 0, 0, 0, 0.25);
  CGContextFillRect(context, CGRectMake(rect.origin.x, CGRectGetMaxY(rect) - 2, rect.size.width, 2));
  if (brick->kind == 'S' && brick->hits == 1) {
    /* cracked */
    CGContextSetRGBStrokeColor(context, 0.2, 0.2, 0.25, 1);
    CGContextSetLineWidth(context, 1.5);
    CGContextMoveToPoint(context, CGRectGetMinX(rect) + 6, CGRectGetMinY(rect) + 2);
    CGContextAddLineToPoint(context, CGRectGetMidX(rect) - 3, CGRectGetMidY(rect) + 2);
    CGContextAddLineToPoint(context, CGRectGetMidX(rect) + 4, CGRectGetMidY(rect) - 3);
    CGContextAddLineToPoint(context, CGRectGetMaxX(rect) - 6, CGRectGetMaxY(rect) - 2);
    CGContextStrokePath(context);
  }
}

- (void)drawRect:(CGRect)rect
{
  CGContextRef context = UIGraphicsGetCurrentContext();
  CGContextDrawLinearGradient(context, background, CGPointZero, CGPointMake(0, CGRectGetHeight(self.bounds)),
                              kCGGradientDrawsAfterEndLocation);
  if (world == NULL)
    return;
  for (int i = 0; i < world->brick_count; i++) {
    const BRBrick *brick = &world->bricks[i];
    if (brick->hits != 0 && CGRectIntersectsRect(rect, [self rectForBox:brick->box]))
      [self drawBrick:brick inContext:context];
  }
  CGRect paddle = [self rectForBox:world->paddle];
  if (CGRectIntersectsRect(rect, paddle)) {
    CGContextSetRGBFillColor(context, 0.95, 0.98, 0.93, 1);
    UIBezierPath *shape = [UIBezierPath bezierPathWithRoundedRect:paddle cornerRadius:paddle.size.height / 2];
    CGContextAddPath(context, shape.CGPath);
    CGContextFillPath(context);
  }
  CGRect ball = [self ballRect];
  if (CGRectIntersectsRect(rect, ball)) {
    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
    CGContextFillEllipseInRect(context, ball);
  }
}

#pragma mark Accessibility

- (UIAccessibilityElement *)elementWithLabel:(NSString *)label rect:(CGRect)rect
{
  UIAccessibilityElement *element = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:self];
  element.accessibilityLabel = label;
  element.accessibilityFrameInContainerSpace = rect;
  element.accessibilityTraits = UIAccessibilityTraitUpdatesFrequently;
  return [element autorelease];
}

- (BOOL)isAccessibilityElement
{
  return NO;
}

/* Made when somebody asks: the game does not pay for them otherwise. */
- (NSArray *)accessibilityElements
{
  if (world == NULL)
    return nil;
  CGRect bricks = CGRectNull;
  for (int i = 0; i < world->brick_count; i++)
    if (world->bricks[i].hits != 0)
      bricks = CGRectUnion(bricks, [self rectForBox:world->bricks[i].box]);
  NSMutableArray *elements = [NSMutableArray array];
  if (!CGRectIsNull(bricks)) {
    NSString *label = [NSString stringWithFormat:@"%d bricks", world->bricks_left];
    [elements addObject:[self elementWithLabel:label rect:bricks]];
  }
  [elements addObject:[self elementWithLabel:@"Ball" rect:[self ballRect]]];
  [elements addObject:[self elementWithLabel:@"Paddle" rect:[self rectForBox:world->paddle]]];
  return elements;
}

@end

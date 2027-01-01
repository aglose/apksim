#import <UIKit/UIKit.h>

@implementation UIPreviewParameters
- (instancetype)init {
  if ((self = [super init])) _backgroundColor = UIColor.systemBackgroundColor;
  return self;
}
- (instancetype)initWithTextLineRects:(NSArray<NSValue *> *)rects {
  if ((self = [super init])) {
    _backgroundColor = UIColor.systemBackgroundColor;
    UIBezierPath *path = [UIBezierPath bezierPath];
    for (NSValue *rect in rects) [path appendPath:[UIBezierPath bezierPathWithRoundedRect:CGRectInset(rect.CGRectValue, -4, -4) cornerRadius:4]];
    _visiblePath = path;
  }
  return self;
}
- (void)setBackgroundColor:(UIColor *)color { _backgroundColor = [color copy] ?: UIColor.systemBackgroundColor; }
- (id)copyWithZone:(NSZone *)zone {
  UIPreviewParameters *copy = [[self.class alloc] init];
  copy.visiblePath = _visiblePath;
  copy.shadowPath = _shadowPath;
  copy.backgroundColor = _backgroundColor;
  return copy;
}
@end

@implementation UIPreviewTarget
- (instancetype)initWithContainer:(UIView *)container center:(CGPoint)center transform:(CGAffineTransform)transform {
  if ((self = [super init])) {
    _container = container;
    _center = center;
    _transform = transform;
  }
  return self;
}
- (instancetype)initWithContainer:(UIView *)container center:(CGPoint)center {
  return [self initWithContainer:container center:center transform:CGAffineTransformIdentity];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation UITargetedPreview
+ (Class)_apxTarget { return UIPreviewTarget.class; }
+ (Class)_apxParameters { return UIPreviewParameters.class; }
- (instancetype)initWithView:(UIView *)view parameters:(UIPreviewParameters *)parameters target:(UIPreviewTarget *)target {
  if ((self = [super init])) {
    _view = view;
    _parameters = [parameters copy];
    _target = target;
  }
  return self;
}
- (instancetype)initWithView:(UIView *)view parameters:(UIPreviewParameters *)parameters {
  if (!view.window) [NSException raise:NSInvalidArgumentException format:@"%@: a view without a target has to be in a window", self.class];
  return [self initWithView:view parameters:parameters target:[[[self.class _apxTarget] alloc] initWithContainer:view.superview ?: view center:view.center]];
}
- (instancetype)initWithView:(UIView *)view { return [self initWithView:view parameters:[[self.class _apxParameters] new]]; }
- (CGSize)size { return _parameters.visiblePath ? _parameters.visiblePath.bounds.size : _view.bounds.size; }
- (UITargetedPreview *)retargetedPreviewWithTarget:(UIPreviewTarget *)target {
  return [[self.class alloc] initWithView:_view parameters:_parameters target:target];
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

static UIView *linkView(NSURL *url, NSString *title) {
  UILabel *label = [UILabel new];
  label.text = title ? [NSString stringWithFormat:@"%@\n%@", title, url.absoluteString] : url.absoluteString;
  label.numberOfLines = 2;
  label.font = [UIFont systemFontOfSize:14];
  label.textAlignment = NSTextAlignmentCenter;
  label.backgroundColor = UIColor.secondarySystemBackgroundColor;
  CGSize size = [label sizeThatFits:CGSizeMake(260, 60)];
  label.frame = CGRectMake(0, 0, MIN(size.width, 260) + 24, size.height + 16);
  return label;
}
@implementation UIDragPreviewParameters
@end
@implementation UIDragPreviewTarget
@end
@implementation UITargetedDragPreview
+ (Class)_apxTarget { return UIDragPreviewTarget.class; }
+ (Class)_apxParameters { return UIDragPreviewParameters.class; }
+ (instancetype)previewForURL:(NSURL *)url target:(UIDragPreviewTarget *)target { return [self previewForURL:url title:nil target:target]; }
+ (instancetype)previewForURL:(NSURL *)url title:(NSString *)title target:(UIDragPreviewTarget *)target {
  return [[self alloc] initWithView:linkView(url, title) parameters:[UIDragPreviewParameters new] target:target];
}
- (UITargetedDragPreview *)retargetedPreviewWithTarget:(UIDragPreviewTarget *)target { return (UITargetedDragPreview *)[super retargetedPreviewWithTarget:target]; }
@end
@implementation UIDragPreview
- (instancetype)initWithView:(UIView *)view parameters:(UIDragPreviewParameters *)parameters {
  if ((self = [super init])) {
    _view = view;
    _parameters = [parameters copy];
  }
  return self;
}
- (instancetype)initWithView:(UIView *)view { return [self initWithView:view parameters:[UIDragPreviewParameters new]]; }
+ (instancetype)previewForURL:(NSURL *)url { return [self previewForURL:url title:nil]; }
+ (instancetype)previewForURL:(NSURL *)url title:(NSString *)title { return [[self alloc] initWithView:linkView(url, title)]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

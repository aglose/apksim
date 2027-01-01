#import "Controls_Private.h"
#import "UIKit/gfx/UIImage_Private.h"
#import "../../QuartzCore/QuartzCore_Private.h"

@implementation UIImageView {
  NSTimer *_timer;
  NSUInteger _frame;
  NSTimeInterval _started;
  CGSize _madeFor;
  BOOL _sized;  // the contents depend on the view's size (resizable images)
}
@dynamic tintColor, userInteractionEnabled;

- (void)_apxSetUp { self.userInteractionEnabled = NO; }
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _image = [c decodeObjectForKey:@"UIImage"];
    _highlightedImage = [c decodeObjectForKey:@"UIHighlightedImage"];
    [self _apxShow];
  }
  return self;
}
// Both are designated: a Swift subclass need only have the one that it calls, and the other ends the app.
- (instancetype)initWithImage:(UIImage *)image {
  CGSize size = image.size;
  if ((self = [super initWithFrame:CGRectMake(0, 0, size.width, size.height)])) {
    [self _apxSetUp];
    self.image = image;
  }
  return self;
}
- (instancetype)initWithImage:(UIImage *)image highlightedImage:(UIImage *)highlighted {
  CGSize size = image.size;
  if ((self = [super initWithFrame:CGRectMake(0, 0, size.width, size.height)])) {
    [self _apxSetUp];
    _highlightedImage = highlighted;
    self.image = image;
  }
  return self;
}

- (void)setImage:(UIImage *)image {
  if (image == _image) return;
  CGSize old = [self intrinsicContentSize];
  _image = image;
  if (!_animationImages.count) {  // the frames of an image run by themselves, and end with it
    [_timer invalidate], _timer = nil, _frame = 0;
    if (image.images.count && self.window) [self startAnimating];
  }
  if (!CGSizeEqualToSize(old, [self intrinsicContentSize])) [self invalidateIntrinsicContentSize];
  if (__apxImageChanged) __apxImageChanged();
  [self _apxShow];
}
- (void)setHighlightedImage:(UIImage *)image {
  _highlightedImage = image;
  if (_highlighted) [self _apxShow];
}
- (void)setHighlighted:(BOOL)highlighted {
  if (highlighted == _highlighted) return;
  _highlighted = highlighted;
  [self _apxShow];
}
- (void)setPreferredSymbolConfiguration:(UIImageSymbolConfiguration *)configuration {
  _preferredSymbolConfiguration = configuration;
  [self invalidateIntrinsicContentSize];
  [self _apxShow];
}

- (void)setSemanticContentAttribute:(UISemanticContentAttribute)attribute {
  [super setSemanticContentAttribute:attribute];
  if (_image.flipsForRightToLeftLayoutDirection) [self _apxShow];
}

- (UIImage *)_apxConfigured:(UIImage *)image {
  if (!image.isSymbolImage || !_preferredSymbolConfiguration) return image;
  return [image imageByApplyingSymbolConfiguration:_preferredSymbolConfiguration] ?: image;
}
- (UIImage *)_apxCurrent {
  NSArray<UIImage *> *frames =
      _highlighted && _highlightedAnimationImages.count ? _highlightedAnimationImages : _animationImages;
  if (_timer && frames.count) return frames[_frame % frames.count];
  UIImage *image = _highlighted && _highlightedImage ? _highlightedImage : _image;
  if (image.images.count) return image.images[_frame % image.images.count];
  return [self _apxConfigured:apx_image_for_traits(image, self.traitCollection)];
}

- (void)_apxShow {
  UIImage *image = [self _apxCurrent];
  CALayer *layer = self.layer;
  _sized = NO;
  if (!image) {
    layer.contents = nil;
    return;
  }
  UIImageRenderingMode mode = image.renderingMode;
  BOOL tinted =
      mode == UIImageRenderingModeAlwaysTemplate || (mode == UIImageRenderingModeAutomatic && image.isSymbolImage);
  if (tinted) image = [image _apxTinted:self.tintColor];
  UIEdgeInsets caps = image.capInsets;
  CGSize size = self.bounds.size;
  BOOL stretched =
      self.contentMode == UIViewContentModeScaleToFill && !UIEdgeInsetsEqualToEdgeInsets(caps, UIEdgeInsetsZero);
  CGImageRef pixels = image._apxPixels;
  BOOL mirrored = image.flipsForRightToLeftLayoutDirection && apx_right_to_left(self);
  if (stretched || !pixels || image.imageOrientation != UIImageOrientationUp || mirrored) {
    // UIImage knows how to draw it: into a bitmap of the view's size when it stretches in parts, else of its own.
    _sized = stretched;
    _madeFor = size;
    CGSize box = stretched ? size : image.size;
    if (box.width <= 0 || box.height <= 0) {
      layer.contents = nil;
      return;
    }
    UIGraphicsBeginImageContextWithOptions(box, NO, stretched ? 0 : image.scale);
    if (mirrored) CGContextConcatCTM(UIGraphicsGetCurrentContext(), CGAffineTransformMake(-1, 0, 0, 1, box.width, 0));
    [image drawInRect:CGRectMake(0, 0, box.width, box.height)];
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    pixels = image._apxPixels;
  }
  layer.contentsScale = image.scale;
  layer.contents = (__bridge id)pixels;
}

- (void)layoutSubviews {
  [super layoutSubviews];
  if (_sized && !CGSizeEqualToSize(_madeFor, self.bounds.size)) [self _apxShow];
}
- (void)setContentMode:(UIViewContentMode)mode {
  BOOL changed = mode != self.contentMode;
  [super setContentMode:mode];
  if (changed && !UIEdgeInsetsEqualToEdgeInsets(_image.capInsets, UIEdgeInsetsZero)) [self _apxShow];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self _apxShow];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  [self _apxShow];
}

- (CGSize)intrinsicContentSize {
  UIImage *image = [self _apxConfigured:_image];
  return image ? image.size : CGSizeMake(UIViewNoIntrinsicMetric, UIViewNoIntrinsicMetric);
}
- (CGSize)sizeThatFits:(CGSize)size { return _image ? [self _apxConfigured:_image].size : self.bounds.size; }

// ---- Animation ----

- (NSUInteger)_apxFrameCount { return _animationImages.count ?: _image.images.count; }
- (void)startAnimating {
  NSUInteger count = [self _apxFrameCount];
  if (_timer || !count) return;
  NSTimeInterval length = _animationDuration > 0 ? _animationDuration
                          : _image.duration > 0  ? _image.duration
                                                 : count / 30.0;
  _frame = 0;
  __weak UIImageView *weak = self;
  _timer = [NSTimer timerWithTimeInterval:length / count repeats:YES block:^(NSTimer *timer) {
    UIImageView *view = weak;
    if (!view) return [timer invalidate];
    view->_frame++;
    if (view->_animationRepeatCount > 0 && view->_frame >= count * (NSUInteger)view->_animationRepeatCount)
      return [view stopAnimating];
    for (UIView *v = view; v; v = v.superview)
      if (v.hidden) return;  // `settle` does not wait for pictures that nobody sees
    BOOL endless = view->_animationRepeatCount <= 0;  // nor for those that never stop
    if (endless) ApxCAEndless(1);
    [view _apxShow];
    if (endless) ApxCAEndless(-1);
  }];
  [NSRunLoop.mainRunLoop addTimer:_timer forMode:NSRunLoopCommonModes];  // it goes on while something scrolls
  [self _apxShow];
}
- (void)stopAnimating {
  if (!_timer) return;
  [_timer invalidate];
  _timer = nil;
  _frame = 0;
  [self _apxShow];
}
- (BOOL)isAnimating { return _timer != nil; }
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (!self.window) [_timer invalidate], _timer = nil;
  else if (_image.images.count && !_timer) [self startAnimating];  // an animated image runs by itself
  if (self.window && __apxImageChanged) __apxImageChanged();
}
- (UIAccessibilityTraits)accessibilityTraits { return [super accessibilityTraits] | UIAccessibilityTraitImage; }
@end

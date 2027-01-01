// Names from before iOS 6 to 10 that iOS keeps for the apps that use them.
#import "Controls_Private.h"

NSString *const UITextAttributeFont = @"NSFont", *const UITextAttributeTextColor = @"NSColor";
NSString *const UITextAttributeTextShadowColor = @"UITextAttributeTextShadowColor";
NSString *const UITextAttributeTextShadowOffset = @"UITextAttributeTextShadowOffset";
NSNotificationName const UITextInputCurrentInputModeDidChangeNotification =
    @"UITextInputCurrentInputModeDidChangeNotification";

@implementation UIButton (ApxDeprecated)
- (UIFont *)font { return self.titleLabel.font; }
- (void)setFont:(UIFont *)font { self.titleLabel.font = font; }
- (NSLineBreakMode)lineBreakMode { return self.titleLabel.lineBreakMode; }
- (void)setLineBreakMode:(NSLineBreakMode)mode { self.titleLabel.lineBreakMode = mode; }
- (CGSize)titleShadowOffset { return self.titleLabel.shadowOffset; }
- (void)setTitleShadowOffset:(CGSize)offset { self.titleLabel.shadowOffset = offset; }
@end

@implementation UITabBar (ApxDeprecated)
- (UIColor *)selectedImageTintColor { return self.tintColor; }
- (void)setSelectedImageTintColor:(UIColor *)color { self.tintColor = color; }
@end

@implementation UITableViewCell (UITableViewCellDeprecated)
- (NSString *)text { return self.textLabel.text; }
- (void)setText:(NSString *)text { self.textLabel.text = text; }
- (UIFont *)font { return self.textLabel.font; }
- (void)setFont:(UIFont *)font { self.textLabel.font = font; }
- (NSTextAlignment)textAlignment { return self.textLabel.textAlignment; }
- (void)setTextAlignment:(NSTextAlignment)alignment { self.textLabel.textAlignment = alignment; }
- (UIColor *)textColor { return self.textLabel.textColor; }
- (void)setTextColor:(UIColor *)color { self.textLabel.textColor = color; }
- (UIColor *)selectedTextColor { return self.textLabel.highlightedTextColor; }
- (void)setSelectedTextColor:(UIColor *)color { self.textLabel.highlightedTextColor = color; }
- (UIImage *)image { return self.imageView.image; }
- (void)setImage:(UIImage *)image {
  self.imageView.image = image;
  [self setNeedsLayout];
}
- (UIImage *)selectedImage { return self.imageView.highlightedImage; }
- (void)setSelectedImage:(UIImage *)image { self.imageView.highlightedImage = image; }
- (NSLineBreakMode)lineBreakMode { return self.textLabel.lineBreakMode; }
- (void)setLineBreakMode:(NSLineBreakMode)mode { self.textLabel.lineBreakMode = mode; }
@end

// ---- The accelerometer before CoreMotion ----
@implementation UIAcceleration
@end
@implementation UIAccelerometer
+ (UIAccelerometer *)sharedAccelerometer {
  static UIAccelerometer *shared;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    shared = [UIAccelerometer new];
    shared->_updateInterval = 0.1;
  });
  return shared;
}
- (void)setDelegate:(id<UIAccelerometerDelegate>)delegate {
  _delegate = delegate;
  if (delegate) apx_gap("UIAccelerometer: there is no accelerometer; the delegate hears nothing");
}
@end

// ---- The keyboard's language ----
// Apps refuse what is typed while there is none, or while it is "emoji".
@implementation UITextInputMode
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
+ (UITextInputMode *)currentInputMode {
  static UITextInputMode *mode;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ mode = [UITextInputMode new]; });
  return mode;
}
+ (NSArray<UITextInputMode *> *)activeInputModes { return @[ [self currentInputMode] ]; }
- (NSString *)primaryLanguage {
  NSString *first = NSLocale.preferredLanguages.firstObject ?: @"en";
  if ([first containsString:@"-"]) return first;
  NSString *region = [NSLocale.currentLocale objectForKey:NSLocaleCountryCode] ?: @"US";
  return [NSString stringWithFormat:@"%@-%@", first, region];
}
@end

// ---- Popovers of the iPad ----
void apx_vc_finish_presentations(UIViewController *vc);
@interface UIPopoverController () <UIPopoverPresentationControllerDelegate>
@end
@implementation UIPopoverController {
  UIViewController *_content;
  UIPopoverController *_kept;  // itself, while it is on the screen
  UIView *_from;
  CGRect _rect;
  UIBarButtonItem *_item;
  __weak UIPresentationController *_shownBy;
  UIPopoverArrowDirection _allowed;
}
@synthesize contentViewController = _content;
- (instancetype)initWithContentViewController:(UIViewController *)content {
  if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad)
    [NSException raise:NSInvalidArgumentException
                format:@"-[UIPopoverController initWithContentViewController:] called when not running under "
                       @"UIUserInterfaceIdiomPad."];
  if ((self = [super init])) {
    _content = content;
    _popoverContentSize = content.preferredContentSize;
    _popoverLayoutMargins = UIEdgeInsetsMake(10, 10, 10, 10);
  }
  return self;
}
- (UIPopoverPresentationController *)_apxShown { return _kept ? _content.popoverPresentationController : nil; }
- (BOOL)isPopoverVisible { return _kept != nil; }
// Whoever dismissed the content.
- (void)_apxGone:(UIPresentationController *)p { if (p == _shownBy) _kept = nil; }
- (UIPopoverArrowDirection)popoverArrowDirection { return _kept ? [self _apxShown].arrowDirection : UIPopoverArrowDirectionUnknown; }
- (void)setContentViewController:(UIViewController *)content { [self setContentViewController:content animated:NO]; }
- (void)setContentViewController:(UIViewController *)content animated:(BOOL)animated {
  if (content == _content) return;
  BOOL shown = _kept != nil;
  if (shown) [self dismissPopoverAnimated:NO];
  _content = content;
  _popoverContentSize = content.preferredContentSize;  // documented: a size of the app's own is for the one before
  if (shown) [self _apxPresent:NO];
}
- (void)setPopoverContentSize:(CGSize)size { [self setPopoverContentSize:size animated:_kept != nil]; }
- (void)setPopoverContentSize:(CGSize)size animated:(BOOL)animated {
  _popoverContentSize = size;
  if (!_kept) return;
  UIView *all = [self _apxShown].containerView;
  void (^change)(void) = ^{
    self->_content.preferredContentSize = size;
    [all setNeedsLayout];
    [all layoutIfNeeded];
  };
  if (animated) [UIView animateWithDuration:.25 animations:change];
  else change();
}
- (void)setBackgroundColor:(UIColor *)color {
  _backgroundColor = [color copy];
  [self _apxShown].backgroundColor = color;
}
- (void)setPassthroughViews:(NSArray<UIView *> *)views {
  _passthroughViews = [views copy];
  [self _apxShown].passthroughViews = views;
}
- (void)presentPopoverFromRect:(CGRect)rect inView:(UIView *)view
      permittedArrowDirections:(UIPopoverArrowDirection)directions animated:(BOOL)animated {
  _from = view, _rect = rect, _item = nil, _allowed = directions;
  [self _apxPresent:animated];
}
- (void)presentPopoverFromBarButtonItem:(UIBarButtonItem *)item
               permittedArrowDirections:(UIPopoverArrowDirection)directions
                               animated:(BOOL)animated {
  _from = nil, _item = item, _allowed = directions;
  [self _apxPresent:animated];
}
- (void)_apxPresent:(BOOL)animated {
  if (_kept) [self dismissPopoverAnimated:NO];  // it moves to its new place
  if (_content.beingDismissed) apx_vc_finish_presentations(_content.presentingViewController);  // it comes back with a new presentation
  UIWindow *window = _from.window ?: ((UIView *)[_item valueForKey:@"view"]).window ?: UIApplication.sharedApplication.keyWindow;
  UIViewController *over = window.rootViewController;
  while (over.presentedViewController && !over.presentedViewController.beingDismissed) over = over.presentedViewController;
  if (!over || !_content || _content.presentingViewController) return;
  if (_popoverContentSize.width > 0 && _popoverContentSize.height > 0) _content.preferredContentSize = _popoverContentSize;
  _content.modalPresentationStyle = UIModalPresentationPopover;
  UIPopoverPresentationController *p = _content.popoverPresentationController;
  p.delegate = self;
  _shownBy = p;
  if (_item) p.barButtonItem = _item;
  else p.sourceView = _from, p.sourceRect = _rect;
  p.permittedArrowDirections = _allowed;
  p.passthroughViews = _passthroughViews;
  p.popoverLayoutMargins = _popoverLayoutMargins;
  if (_backgroundColor) p.backgroundColor = _backgroundColor;
  p.popoverBackgroundViewClass = _popoverBackgroundViewClass;
  _kept = self;
  [over presentViewController:_content animated:animated completion:nil];
}
// The delegate hears only of what the user does.
- (void)dismissPopoverAnimated:(BOOL)animated {
  if (!_kept) return;
  UIPopoverController *me = _kept;
  _kept = nil;
  [me->_content.presentingViewController dismissViewControllerAnimated:animated completion:nil];
}
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)p { return UIModalPresentationNone; }
- (UIModalPresentationStyle)adaptivePresentationStyleForPresentationController:(UIPresentationController *)p traitCollection:(UITraitCollection *)t {
  return UIModalPresentationNone;
}
- (BOOL)presentationControllerShouldDismiss:(UIPresentationController *)p {
  id<UIPopoverControllerDelegate> d = _delegate;
  return ![d respondsToSelector:@selector(popoverControllerShouldDismissPopover:)] || [d popoverControllerShouldDismissPopover:self];
}
- (void)presentationControllerDidDismiss:(UIPresentationController *)p {
  UIPopoverController *me = self;
  _kept = nil;
  id<UIPopoverControllerDelegate> d = me.delegate;
  if ([d respondsToSelector:@selector(popoverControllerDidDismissPopover:)]) [d popoverControllerDidDismissPopover:me];
}
- (void)popoverPresentationController:(UIPopoverPresentationController *)p willRepositionPopoverToRect:(inout CGRect *)rect inView:(inout UIView **)view {
  id<UIPopoverControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(popoverController:willRepositionPopoverToRect:inView:)]) [d popoverController:self willRepositionPopoverToRect:rect inView:view];
}
@end
@implementation UIStoryboardPopoverSegue
@end

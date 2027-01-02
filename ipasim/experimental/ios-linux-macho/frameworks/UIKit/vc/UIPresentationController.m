#import "UITraits_Private.h"
#import "UIKitCore_Private.h"
#import "VC_Private.h"

UISheetPresentationControllerDetentIdentifier const UISheetPresentationControllerDetentIdentifierMedium =
    @"com.apple.UIKit.medium", UISheetPresentationControllerDetentIdentifierLarge = @"com.apple.UIKit.large";
const CGFloat UISheetPresentationControllerDetentInactive = CGFLOAT_MAX;
const CGFloat UISheetPresentationControllerAutomaticDimension = 3.40282346638528860e+38;

@interface UIPopoverController (ApxGone)
- (void)_apxGone:(UIPresentationController *)p;
@end

// Fills the window (or the context's view) above what is presented from. Touches beside the presented view are its own.
@interface ApxPresentationView : UIView
@property(nonatomic, weak) UIPresentationController *owner;
@end
@implementation ApxPresentationView
- (void)layoutSubviews {
  [super layoutSubviews];
  [_owner containerViewWillLayoutSubviews];
  [_owner _apxLayout];
  [_owner containerViewDidLayoutSubviews];
}
@end

@implementation UIPresentationController {
  UITraitCollection *_overrides, *_toldTraits;
}
@synthesize delegate = _delegate;
- (instancetype)initWithPresentedViewController:(UIViewController *)presented
                       presentingViewController:(UIViewController *)presenting {
  if ((self = [super init])) {
    _presentedVC = presented;
    _presentingVC = presenting;
    _style = UIModalPresentationCustom;
  }
  return self;
}
// What it lies in, and what it sets for what it presents.
- (UITraitCollection *)traitCollection {
  UITraitCollection *around = self.containerView ? self.containerView.traitCollection : self.presentingViewController.traitCollection;
  return ApxMergedTraits(around ?: ApxMainTraits(), ApxMergedTraits(self.overrideTraitCollection, ApxOverridesOf(self)));
}
BOOL apx_presentation_tell_traits(UIPresentationController *shown, UITraitCollection *before) {
  return ApxTellOwner(shown, &shown->_toldTraits, before, shown.traitCollection);
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
}
- (UITraitCollection *)overrideTraitCollection {
  return _overrides;
}
- (void)setOverrideTraitCollection:(UITraitCollection *)traits {
  _overrides = [traits copy];
  if (traits) apx_vc_overrides_traits = YES;
  [self.presentedViewController.viewIfLoaded _apxTraitsChanged:ApxMainTraits()];
}
- (UIViewController *)presentedViewController { return _presentedVC; }
- (UIViewController *)presentingViewController { return _presentingVC ?: _presentedVC.presentingViewController; }
- (UIModalPresentationStyle)presentationStyle { return _style; }
- (UIModalPresentationStyle)adaptivePresentationStyle { return UIModalPresentationNone; }
- (UIView *)containerView { return _container; }
- (UIView *)presentedView { return _presentedVC.view; }
- (CGRect)frameOfPresentedViewInContainerView { return _container.bounds; }
- (BOOL)shouldPresentInFullscreen { return YES; }
- (BOOL)shouldRemovePresentersView {
  return _style == UIModalPresentationFullScreen || _style == UIModalPresentationCurrentContext;
}
- (void)containerViewWillLayoutSubviews {}
- (void)containerViewDidLayoutSubviews {}
- (void)presentationTransitionWillBegin {}
- (void)presentationTransitionDidEnd:(BOOL)completed {}
- (void)dismissalTransitionWillBegin {}
- (void)dismissalTransitionDidEnd:(BOOL)completed {}
- (void)_apxLayout {
  UIViewController *presented = _presentedVC, *presenting = self.presentingViewController;
  if (!presented || presented->_transition || (presenting && presenting->_transition)) return;
  CGRect f = self.frameOfPresentedViewInContainerView;
  UIView *view = self.presentedView;
  if (view.superview == _container && !CGRectEqualToRect(view.frame, f) && CGAffineTransformIsIdentity(view.transform))
    view.frame = f;
}
- (void)_apxWillTransition:(ApxTransition *)transition presenting:(BOOL)presenting {}
- (BOOL)_apxUserDismiss {
  if (self.shouldRemovePresentersView || _style == UIModalPresentationOverFullScreen ||
      _style == UIModalPresentationOverCurrentContext || _style == UIModalPresentationCustom) {
    // Nothing on iOS closes these but the app: `back` says so by doing nothing.
    return NO;
  }
  return [self _apxDismissByHand];
}
- (BOOL)_apxDismissByHand {
  id<UIAdaptivePresentationControllerDelegate> d = _delegate;
  if (_presentedVC.modalInPresentation || ([d respondsToSelector:@selector(presentationControllerShouldDismiss:)] &&
                                           ![d presentationControllerShouldDismiss:self])) {
    if ([d respondsToSelector:@selector(presentationControllerDidAttemptToDismiss:)])
      [d presentationControllerDidAttemptToDismiss:self];
    return NO;
  }
  if ([d respondsToSelector:@selector(presentationControllerWillDismiss:)]) [d presentationControllerWillDismiss:self];
  apx_dismiss(_presentedVC.presentingViewController, YES, ^{
    if ([d respondsToSelector:@selector(presentationControllerDidDismiss:)]) [d presentationControllerDidDismiss:self];
  });
  return YES;
}
// UIContentContainer
- (CGSize)preferredContentSize { return _presentedVC.preferredContentSize; }
- (void)preferredContentSizeDidChangeForChildContentContainer:(id<UIContentContainer>)container {
  [_container setNeedsLayout];
}
- (CGSize)sizeForChildContentContainer:(id<UIContentContainer>)container withParentContainerSize:(CGSize)size {
  return size;
}
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  [_presentedVC viewWillTransitionToSize:size withTransitionCoordinator:c];
}
- (void)willTransitionToTraitCollection:(UITraitCollection *)traits
              withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  [_presentedVC willTransitionToTraitCollection:traits withTransitionCoordinator:c];
}
@end

// ---- Sheets ----

@interface UISheetPresentationControllerDetent () {
 @public
  CGFloat (^_resolver)(id<UISheetPresentationControllerDetentResolutionContext>);
}
@end
@implementation UISheetPresentationControllerDetent
+ (instancetype)customDetentWithIdentifier:(UISheetPresentationControllerDetentIdentifier)identifier
                                  resolver:
                                      (CGFloat (^)(id<UISheetPresentationControllerDetentResolutionContext>))resolver {
  UISheetPresentationControllerDetent *d = [[self alloc] init];
  static NSUInteger next;
  d->_identifier =
      [identifier copy] ?: [NSString stringWithFormat:@"com.apple.UIKit.custom.%lu", (unsigned long)++next];
  d->_resolver = [resolver copy];
  return d;
}
+ (instancetype)mediumDetent {
  return [self customDetentWithIdentifier:UISheetPresentationControllerDetentIdentifierMedium
                                 resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> c) {
    return c.maximumDetentValue / 2;
  }];
}
+ (instancetype)largeDetent {
  return [self customDetentWithIdentifier:UISheetPresentationControllerDetentIdentifierLarge
                                 resolver:^CGFloat(id<UISheetPresentationControllerDetentResolutionContext> c) {
    return c.maximumDetentValue;
  }];
}
@end
@interface ApxDetentContext : NSObject <UISheetPresentationControllerDetentResolutionContext>
@property(nonatomic) CGFloat maximumDetentValue;
@property(nonatomic, strong) UITraitCollection *containerTraitCollection;
@end
@implementation ApxDetentContext
@end

@implementation UISheetPresentationController {
  UIView *_dim, *_grabber;
  UIPanGestureRecognizer *_pan;
  double _panStart;
  UIScrollView *_scroll;
  BOOL _dragging;
}
@dynamic delegate;
- (instancetype)initWithPresentedViewController:(UIViewController *)presented
                       presentingViewController:(UIViewController *)presenting {
  if ((self = [super initWithPresentedViewController:presented presentingViewController:presenting])) {
    _style = UIModalPresentationPageSheet;
    _detents = @[ [UISheetPresentationControllerDetent largeDetent] ];
    _preferredCornerRadius = UISheetPresentationControllerAutomaticDimension;
    _prefersScrollingExpandsWhenScrolledToEdge = YES;
  }
  return self;
}
- (BOOL)shouldRemovePresentersView { return NO; }
- (double)_apxTop { return MAX(_container.safeAreaInsets.top, 0) + 10; }
- (NSArray<UISheetPresentationControllerDetent *> *)_apxActive {
  return [_detents filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UISheetPresentationControllerDetent *d, id b) {
    return [self _apxResolve:d] != UISheetPresentationControllerDetentInactive;
  }]];
}
- (CGFloat)_apxResolve:(UISheetPresentationControllerDetent *)detent {
  CGRect b = _container.bounds;
  ApxDetentContext *c = [[ApxDetentContext alloc] init];
  c.maximumDetentValue = b.size.height - [self _apxTop] - _container.safeAreaInsets.bottom;  // which detents do not count
  c.containerTraitCollection = _container.traitCollection;
  return detent->_resolver(c);
}
// UNDOCUMENTED: a detent is a height above the keyboard as it is one above the safe area. Of several sheets the upper one has the keyboard.
- (CGFloat)_apxBottom {
  double bottom = _container.safeAreaInsets.bottom;
  return self.presentedViewController.presentedViewController ? bottom : MAX(bottom, apx_keyboard_overlap(_container));
}
// On the screen: above the keyboard two detents can be as high as each other. Which is the larger one, `_apxResolve:` tells.
- (CGFloat)_apxHeightOf:(UISheetPresentationControllerDetent *)detent {
  double bottom = [self _apxBottom];
  double most = _container.bounds.size.height - [self _apxTop] - bottom;
  return MIN([self _apxResolve:detent], most) + bottom;
}
- (UISheetPresentationControllerDetent *)_apxDetent {
  UISheetPresentationControllerDetent *smallest = nil;
  for (UISheetPresentationControllerDetent *d in [self _apxActive]) {
    if ([d.identifier isEqualToString:_selectedDetentIdentifier]) return d;
    if (!smallest || [self _apxResolve:d] < [self _apxResolve:smallest]) smallest = d;
  }
  return smallest ?: [UISheetPresentationControllerDetent largeDetent];
}
// In a window that is wide and high a sheet stands in the middle, and its detents do not count. UNDOCUMENTED: how large it is when nobody says so.
- (BOOL)_apxIsCard {
  UITraitCollection *t = _container.traitCollection;
  return t.horizontalSizeClass == UIUserInterfaceSizeClassRegular && t.verticalSizeClass == UIUserInterfaceSizeClassRegular;
}
- (CGRect)frameOfPresentedViewInContainerView {
  CGRect b = _container.bounds;
  if (self._apxIsCard) {
    CGSize want = self.presentedViewController.preferredContentSize, most = CGSizeMake(b.size.width, b.size.height - 2 * [self _apxTop]);
    if (want.width <= 0 || want.height <= 0)
      want = self.presentedViewController.modalPresentationStyle == UIModalPresentationFormSheet ? CGSizeMake(540, 620) : CGSizeMake(704, most.height);
    want = CGSizeMake(MIN(want.width, most.width), MIN(want.height, most.height));
    double free = b.size.height - (self.presentedViewController.presentedViewController ? 0 : apx_keyboard_overlap(_container));
    return CGRectMake(round((b.size.width - want.width) / 2), round(MAX([self _apxTop], (free - want.height) / 2)), want.width, want.height);
  }
  if (b.size.width > b.size.height && !_prefersEdgeAttachedInCompactHeight)
    return b;  // full screen when height is compact
  double h = [self _apxHeightOf:[self _apxDetent]];
  return CGRectMake(0, b.size.height - h, b.size.width, h);
}
- (BOOL)_apxUndimmed {
  if (!_largestUndimmedDetentIdentifier) return NO;
  for (UISheetPresentationControllerDetent *d in [self _apxActive])
    if ([d.identifier isEqualToString:_largestUndimmedDetentIdentifier])
      return [self _apxResolve:[self _apxDetent]] <= [self _apxResolve:d];
  return NO;
}
- (void)_apxWillTransition:(ApxTransition *)t presenting:(BOOL)presenting {
  if (presenting && !_dim) {
    _dim = [[UIView alloc] initWithFrame:_container.bounds];
    _dim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.2];
    _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                       action:@selector(_apxTappedOutside)]];
    [_container insertSubview:_dim atIndex:0];
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPan:)];
    _pan.delegate = (id<UIGestureRecognizerDelegate>)self;
    [self.presentedView addGestureRecognizer:_pan];
    UIView *view = self.presentedView;
    view.layer.cornerRadius =
        _preferredCornerRadius == UISheetPresentationControllerAutomaticDimension ? 10 : _preferredCornerRadius;
    view.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | (self._apxIsCard ? kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner : 0);
    view.clipsToBounds = YES;
    [self _apxShowGrabber];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxKeyboardMoved:)
                                               name:UIKeyboardWillChangeFrameNotification object:nil];
  }
  UIView *dim = _dim;
  BOOL dark = presenting && ![self _apxUndimmed];
  if (presenting) dim.alpha = 0;
  dim.userInteractionEnabled = dark;
  [t
      animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        dim.alpha = dark ? 1 : 0;
      }
                      completion:nil];
}
- (void)_apxShowGrabber {
  if (!_prefersGrabberVisible) {
    [_grabber removeFromSuperview];
    _grabber = nil;
    return;
  }
  UIView *view = self.presentedView;
  if (!_grabber) {
    _grabber = [[UIView alloc] initWithFrame:CGRectMake((view.bounds.size.width - 36) / 2, 5, 36, 5)];
    _grabber.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    _grabber.backgroundColor = UIColor.tertiaryLabelColor;
    _grabber.layer.cornerRadius = 2.5;
    _grabber.userInteractionEnabled = NO;
    [view addSubview:_grabber];
  }
}
- (void)setPrefersGrabberVisible:(BOOL)visible {
  _prefersGrabberVisible = visible;
  if (_container) [self _apxShowGrabber];
}
- (void)_apxLayout {
  if (_dragging) return;
  [super _apxLayout];
  if (_grabber) [self.presentedView bringSubviewToFront:_grabber];
}
- (void)_apxKeyboardMoved:(NSNotification *)note {
  if (!_container || _dragging) return;
  NSTimeInterval time = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
  [UIView animateWithDuration:time animations:^{ [self _apxChanged]; }];
}
- (void)_apxChanged {
  if (!_container) return;
  BOOL dark = ![self _apxUndimmed];
  _dim.alpha = dark ? 1 : 0;
  _dim.userInteractionEnabled = dark;
  self.presentedView.frame = self.frameOfPresentedViewInContainerView;
  [self.presentedView layoutIfNeeded];
}
- (void)setDetents:(NSArray<UISheetPresentationControllerDetent *> *)detents {
  if (!detents.count) [NSException raise:NSInvalidArgumentException format:@"A sheet must have at least one detent"];
  _detents = [detents copy];
  [self _apxChanged];
}
- (void)setSelectedDetentIdentifier:(UISheetPresentationControllerDetentIdentifier)identifier {
  _selectedDetentIdentifier = [identifier copy];
  [self _apxChanged];
}
- (void)animateChanges:(void(NS_NOESCAPE ^)(void))changes {
  [UIView animateWithDuration:0.3 animations:changes];
}
- (void)invalidateDetents { [self _apxChanged]; }
- (void)_apxTappedOutside { [self _apxUserDismiss]; }

// The sheet follows the finger down; released far or fast enough it goes, or to the nearest detent. Over a scroll view
// that is a drag only when it starts at the top, downwards.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
  if (recognizer != _pan) return YES;
  CGPoint v = [_pan velocityInView:_container], d = [_pan translationInView:_container];
  if (fabs(v.y) < fabs(v.x) || fabs(d.y) < fabs(d.x)) return NO;
  BOOL down = d.y > 0 || (d.y == 0 && v.y > 0);
  UIView *hit = [self.presentedView hitTest:[_pan locationInView:self.presentedView] withEvent:nil];
  _scroll = nil;
  for (UIView *view = hit; view && view != self.presentedView.superview; view = view.superview) {
    if ([view isKindOfClass:[UIControl class]] && ![view isKindOfClass:[UIButton class]]) return NO;
    if (![view isKindOfClass:[UIScrollView class]] || !((UIScrollView *)view).scrollEnabled) continue;
    UIScrollView *s = (UIScrollView *)view;
    BOOL scrolls =
        s.contentSize.height + s.adjustedContentInset.top + s.adjustedContentInset.bottom > s.bounds.size.height;
    if (scrolls && (!down || s.contentOffset.y > -s.adjustedContentInset.top + 0.5)) return NO;
    _scroll = s;
  }
  // A page that goes back into what it grew from does so under the finger: see ZoomTransition.m.
  if (down && apx_vc_zooms(self.presentedViewController) && self._apxIsSmallest) return NO;
  return down || (_detents.count > 1 && !self._apxIsCard);
}
- (BOOL)_apxIsSmallest {
  if (self._apxIsCard) return YES;
  double now = [self _apxResolve:[self _apxDetent]];
  for (UISheetPresentationControllerDetent *d in [self _apxActive])
    if ([self _apxResolve:d] < now) return NO;
  return YES;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)a shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer *)b {
  return [b.view isKindOfClass:[UIScrollView class]] && [b isKindOfClass:[UIPanGestureRecognizer class]];
}
- (void)_apxPan:(UIPanGestureRecognizer *)pan {
  UIView *view = self.presentedView;
  CGRect rest = self.frameOfPresentedViewInContainerView;
  double dy = [pan translationInView:_container].y;
  switch (pan.state) {
    case UIGestureRecognizerStateBegan: _dragging = YES; break;
    case UIGestureRecognizerStateChanged: {
      BOOL card = self._apxIsCard;
      double y = MAX([self _apxTop], rest.origin.y + (dy < 0 && (card || _detents.count < 2) ? 0 : dy));
      if (_presentedVC.modalInPresentation && dy > 0) y = rest.origin.y + dy / 4;
      CGRect f = rest;
      f.origin.y = y;
      if (y < rest.origin.y) f.size.height = _container.bounds.size.height - y;
      view.frame = f;
      break;
    }
    case UIGestureRecognizerStateEnded: case UIGestureRecognizerStateCancelled: {
      _dragging = NO;
      double speed = [pan velocityInView:_container].y;
      if (self._apxIsCard) {  // it has no detents. UNDOCUMENTED: a third of its height is far enough
        if (pan.state == UIGestureRecognizerStateEnded && dy > 0 && dy + speed * 0.2 > rest.size.height / 3 && [self _apxUserDismiss]) return;
        [UIView animateWithDuration:0.25 animations:^{ [self _apxChanged]; }];
        break;
      }
      double height = _container.bounds.size.height - (rest.origin.y + dy) - speed * 0.2;
      // Of detents that are as high as each other above the keyboard, the one that it had.
      UISheetPresentationControllerDetent *best = [self _apxDetent];
      double nearest = [self _apxHeightOf:best];
      for (UISheetPresentationControllerDetent *d in [self _apxActive]) {
        double h = [self _apxHeightOf:d];
        if (fabs(h - height) < fabs(nearest - height)) best = d, nearest = h;
      }
      double smallest = [self _apxHeightOf:_detents[0]];
      for (UISheetPresentationControllerDetent *d in [self _apxActive]) smallest = MIN(smallest, [self _apxHeightOf:d]);
      double lift = [self _apxBottom] - _container.safeAreaInsets.bottom;  // the keyboard makes the way out no longer
      if (pan.state == UIGestureRecognizerStateEnded && height - lift < (smallest - lift) / 2 && dy > 0 && [self _apxUserDismiss])
        return;
      BOOL changed = _detents.count > 1 && ![best.identifier isEqualToString:[self _apxDetent].identifier];
      if (changed) _selectedDetentIdentifier = best.identifier;
      [UIView animateWithDuration:0.25 animations:^{ [self _apxChanged]; }];
      id<UISheetPresentationControllerDelegate> d = (id)self.delegate;
      if (changed && [d respondsToSelector:@selector(sheetPresentationControllerDidChangeSelectedDetentIdentifier:)])
        [d sheetPresentationControllerDidChangeSelectedDetentIdentifier:self];
      break;
    }
    default: _dragging = NO; break;
  }
}
@end

// ---- Presenting and dismissing ----

static BOOL is_compact(void) { return UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPhone; }

// The style that is really used: automatic is a page sheet, and on an iPhone form sheets and popovers are page sheets
// too.
static UIModalPresentationStyle effective_style(UIViewController *vc) {
  UIModalPresentationStyle s = vc.modalPresentationStyle;
  if ([vc isKindOfClass:[UIAlertController class]]) return UIModalPresentationOverFullScreen;
  if (s == UIModalPresentationAutomatic) return UIModalPresentationPageSheet;
  if (is_compact() && s == UIModalPresentationFormSheet) return UIModalPresentationPageSheet;
  return s;
}

UIPresentationController *apx_alert_presentation(UIViewController *alert, UIViewController *presenting);

UIPresentationController *apx_make_presentation(UIViewController *vc, UIViewController *presenting,
                                                UIViewController *source) {
  UIModalPresentationStyle style = effective_style(vc);
  if ([vc isKindOfClass:[UIAlertController class]]) return apx_alert_presentation(vc, presenting);
  if (style == UIModalPresentationCustom) {
    id<UIViewControllerTransitioningDelegate> d = vc.transitioningDelegate;
    UIPresentationController *own = nil;
    if ([d respondsToSelector:@selector(presentationControllerForPresentedViewController:
                                                                presentingViewController:sourceViewController:)])
      own = [d presentationControllerForPresentedViewController:vc
                                       presentingViewController:presenting
                                           sourceViewController:source];
    if (own) return own;
  }
  Class kind = style == UIModalPresentationPageSheet || style == UIModalPresentationFormSheet
                   ? [UISheetPresentationController class]
               : style == UIModalPresentationPopover ? [UIPopoverPresentationController class]
                                                     : [UIPresentationController class];
  UIPresentationController *c = [[kind alloc] initWithPresentedViewController:vc presentingViewController:presenting];
  c->_style = style;
  return c;
}

// ---- The presenter's view, which a presentation that covers all of it takes away ----

static void keep_view(UIPresentationController *pc, UIView *view) {
  UIView *place = view.superview;
  pc->_keepsView = YES;
  pc->_place = place;
  pc->_placeIndex = (NSInteger)[place.subviews indexOfObjectIdenticalTo:view];
  pc->_placeFrame = view.frame;
  pc->_placeSize = place.bounds.size;
  pc->_placeConstraints = apx_layout_reaching_into(view);
}
// Back where it was: in the window, in the container of its own presentation, among views of the app. What became of
// the place meanwhile (the device was turned) counts for the view too. NO when the place is out of sight itself.
static BOOL put_view_back(UIPresentationController *pc, UIViewController *presenter) {
  UIView *view = presenter->_view, *place = pc->_place;
  [place setNeedsLayout];
  if (!place || view.superview == place) return view.window != nil;
  NSInteger above = (NSInteger)[place.subviews indexOfObjectIdenticalTo:pc->_container];  // NSNotFound is a high one
  [place insertSubview:view atIndex:MIN(pc->_placeIndex, above)];
  UIPresentationController *own = presenter->_presentationController;
  if (own && own->_container == place && own.presentedView == view) {
    view.frame = own.frameOfPresentedViewInContainerView;
  } else {
    view.frame = pc->_placeFrame;
    ApxAutoresize(view, pc->_placeSize, place.bounds.size);
  }
  for (NSLayoutConstraint *k in pc->_placeConstraints) {
    // Without its second item it would be one to a constant.
    BOOL half = k.secondAttribute != NSLayoutAttributeNotAnAttribute && !k.secondItem;
    if (!half && [k _apxCommon]) k.active = YES;
  }
  return view.window != nil;
}
// The presentation is over, or did not come about.
static void end_presentation(UIPresentationController *pc, UIViewController *vc) {
  pc->_keepsView = NO;
  pc->_place = nil;
  pc->_placeConstraints = nil;
  pc->_container = pc->_wrapper = nil;
  pc->_curled = nil;
  pc->_presentingVC = nil;
  BOOL own = vc.modalPresentationStyle == UIModalPresentationCustom && pc->_style == UIModalPresentationCustom;
  if (!own && vc->_presentationController == pc) vc->_presentationController = nil;
}
void apx_vc_present_beside(UIViewController *vc) {
  UIPresentationController *pc = vc->_presented->_presentationController;
  UIView *view = vc->_view;
  pc->_container.frame = view.frame;
  [view.superview insertSubview:pc->_container aboveSubview:view];
  if (!pc->_keepsView) return;
  keep_view(pc, view);
  [view removeFromSuperview];
}
static UIPresentationController *keeper_of_view(UIViewController *vc) {
  UIPresentationController *pc = vc->_presented ? vc->_presented->_presentationController : nil;
  return pc && pc->_keepsView ? pc : nil;
}
BOOL apx_vc_view_is_away(UIViewController *vc) {
  UIPresentationController *pc = keeper_of_view(vc);
  return pc && pc->_place;
}
void apx_vc_release(UIViewController *vc) { vc->_managed = keeper_of_view(vc) != nil; }
void apx_vc_loses_place(UIViewController *vc) {
  UIPresentationController *pc = keeper_of_view(vc);
  if (!pc) return;
  pc->_place = nil;
  pc->_placeConstraints = nil;
}

static NSString *name_of(UIViewController *vc) { return [NSString stringWithFormat:@"<%@: %p>", [vc class], vc]; }

// Code of the app runs all through a transition (viewDidLoad, delegates, callbacks, completions) and may ask for the next
// one there. So presenter->_transition is set from before the first of these calls until after the last, but for the
// completion: meanwhile the place is taken, and a dismissal waits for the next turn.

static void finish(ApxTransition *t) {
  if (!t._apxStarting) [t finishNow];  // its parts are not all there: it would be over with nobody told
}
// Ends those that run on a controller and above it. After that all has to be read anew. While one is being set up, neither
// it nor what is below it can end.
static void finish_from(UIViewController *presenter) {
  for (UIViewController *p = presenter; p; p = p->_presented)
    if (p->_transition._apxStarting) return;
  for (UIViewController *p = presenter; p; p = p->_presented) finish(p->_transition);
}
void apx_vc_finish_presentations(UIViewController *vc) { finish_from(vc); }
static BOOL in_transition(UIViewController *presenter) {
  for (UIViewController *p = presenter; p; p = p->_presented)
    if (p->_transition) return YES;
  return NO;
}
// What it presents has gone. This comes before the app hears of it: what it presents then finds the place free.
static void take_off(UIViewController *presenter) {
  UIViewController *vc = presenter->_presented;
  presenter->_transition = nil;
  presenter->_presented = nil;
  if (vc) vc->_presenting = nil, vc->_beingPresented = NO;
}
// Then what has gone hears of it. It may be presented again in any of these calls, or before them: apx_present does what
// is left of this first, and the end that was going through here finds another container, or none.
static void leave(UIPresentationController *pc, UIViewController *vc, UIView *container, BOOL animated) {
  BOOL (^left)(void) = ^BOOL { return !container || pc->_container != container; };
  if (left()) return;
  // A container has taken it while its dismissal was being set up, and shows it already: only the presentation goes.
  UIView *view = vc->_view;
  BOOL taken = vc->_parent && view.superview && ![view isDescendantOfView:container];
  vc->_managed = !taken;
  if (!taken) {
    apx_vc_begin(vc, NO, animated);
    if (left()) return;
    [pc.presentedView removeFromSuperview];
  }
  [container removeFromSuperview];
  if (taken && vc->_parent.shouldAutomaticallyForwardAppearanceMethods) apx_vc_begin(vc, YES, animated);
  if (taken) apx_vc_arrive(vc);
  else apx_vc_end(vc);
  if (left()) return;
  vc->_managed = NO;
  vc->_beingDismissed = NO;
  int untold = pc->_untold;
  pc->_untold = ApxNothing;
  if (untold == ApxDismissed) {
    [pc dismissalTransitionDidEnd:YES];
    if ([(id)pc.delegate isKindOfClass:[UIPopoverController class]]) [(UIPopoverController *)(id)pc.delegate _apxGone:pc];
  }
  if (untold == ApxCalledOff) [pc presentationTransitionDidEnd:NO];
  if (left()) return;
  end_presentation(pc, vc);
  vc->_view.transform = CGAffineTransformIdentity;
  vc->_view.alpha = 1;
}
static BOOL is_leaving(UIViewController *vc) {
  return !vc->_presenting && vc->_presentationController && vc->_presentationController->_container;
}
void apx_vc_gone_first(UIViewController *vc) {
  for (UIViewController *p = vc->_presenting; p && vc->_beingDismissed; p = p->_presenting) finish_from(p);
  if (is_leaving(vc)) leave(vc->_presentationController, vc, vc->_presentationController->_container, NO);
}
// Its dismissal, or that of one below it, is over, and it is about to be taken off.
static BOOL has_left(UIViewController *vc) {
  for (; vc->_beingDismissed; vc = vc->_presenting) {
    ApxTransition *t = vc->_presenting ? vc->_presenting->_transition : nil;
    if (!vc->_presenting || (t._apxDone && !t.transitionWasCancelled)) return YES;
  }
  return NO;
}

void apx_present(UIViewController *vc, UIViewController *source, BOOL animated, void (^completion)(void)) {
  if (!vc)
    [NSException raise:NSInvalidArgumentException
                format:@"Application tried to present a nil modal view controller on target %@.", source];
  if (vc == source)
    [NSException raise:NSInvalidArgumentException
                format:@"Application tried to present modally a view controller %@ on itself.", name_of(vc)];
  // One that is on its way out has gone before it comes again. What hears of that may present it too.
  BOOL was_leaving = vc->_beingDismissed || is_leaving(vc);
  apx_vc_gone_first(vc);
  if (vc->_presenting && !was_leaving)
    [NSException
         raise:NSInvalidArgumentException
        format:@"Application tried to present modally a view controller %@ that is already being presented by %@.",
               name_of(vc), name_of(vc->_presenting)];
  if (vc->_parent)
    [NSException
         raise:NSInvalidArgumentException
        format:@"Application tried to present modally a view controller %@ that has a parent view controller %@.",
               name_of(vc), name_of(vc->_parent)];

  UIModalPresentationStyle style = effective_style(vc);
  UIViewController *presenter = apx_vc_root(source);
  if (style == UIModalPresentationCurrentContext || style == UIModalPresentationOverCurrentContext)
    for (UIViewController *p = source; p; p = p->_parent)
      if (p.definesPresentationContext || !p->_parent) {
        presenter = p;
        break;
      }
  UIViewController *busy = presenter->_presented;
  if (busy && busy->_beingDismissed) {
    finish_from(presenter);
    busy = presenter->_presented;
  }
  if (busy) {
    NSLog(@"[Presentation] Attempt to present %@ on %@ (from %@) which is already presenting %@.", name_of(vc),
          name_of(presenter), name_of(source), name_of(busy));
    return;
  }
  if (vc->_presenting && !vc->_beingDismissed) {
    NSLog(@"[Presentation] Attempt to present %@ on %@ (from %@) which is already being presented by %@.", name_of(vc),
          name_of(presenter), name_of(source), name_of(vc->_presenting));
    return;
  }
  if (!presenter->_view.window || has_left(presenter)) {
    NSLog(@"[Presentation] Attempt to present %@ on %@ (from %@) whose view is not in the window hierarchy.",
          name_of(vc), name_of(presenter), name_of(source));
    return;
  }
  if (vc->_presenting) {  // its dismissal elsewhere is still being set up
    dispatch_async(dispatch_get_main_queue(), ^{
      if (!vc->_presenting || vc->_beingDismissed) apx_present(vc, source, animated, completion);
    });
    return;
  }
  UIPresentationController *pc = vc->_presentationController;
  ApxTransition *t = [[ApxTransition alloc] init];
  t.from = presenter, t.to = vc;
  t.animates = animated;
  presenter->_transition = t;
  presenter->_presented = vc;
  vc->_presenting = presenter;
  vc->_beingPresented = YES;
  vc->_managed = YES;

  if ([pc isKindOfClass:[UIPopoverPresentationController class]]) {
    id<UIPopoverPresentationControllerDelegate> d = (id)pc.delegate;
    UIModalPresentationStyle adapted = UIModalPresentationPageSheet;
    if ([d respondsToSelector:@selector(adaptivePresentationStyleForPresentationController:traitCollection:)])
      adapted = [d adaptivePresentationStyleForPresentationController:pc traitCollection:presenter.traitCollection];
    else if ([d respondsToSelector:@selector(adaptivePresentationStyleForPresentationController:)])
      adapted = [d adaptivePresentationStyleForPresentationController:pc];
    if (adapted == UIModalPresentationNone || !is_compact()) {
      if ([d respondsToSelector:@selector(prepareForPopoverPresentation:)]) [d prepareForPopoverPresentation:(id)pc];
    } else {
      UIPresentationController *sheet;
      if (adapted == UIModalPresentationPageSheet || adapted == UIModalPresentationFormSheet ||
          adapted == UIModalPresentationAutomatic) {
        sheet = [[UISheetPresentationController alloc] initWithPresentedViewController:vc
                                                              presentingViewController:presenter];
      } else {
        sheet = [[UIPresentationController alloc] initWithPresentedViewController:vc
                                                         presentingViewController:presenter];
        sheet->_style = adapted;
      }
      sheet.delegate = pc.delegate;
      vc->_presentationController = pc = sheet;
    }
  }
  if (!pc) vc->_presentationController = pc = apx_make_presentation(vc, presenter, source);
  BOOL in_context = style == UIModalPresentationCurrentContext || style == UIModalPresentationOverCurrentContext;
  pc->_inContext = in_context;
  // A child is its parent's: held here too it would never be let go of, with what it presents.
  pc->_presentingVC = in_context && presenter->_parent ? nil : presenter;

  // The keyboard goes with the field it types into.
  UIView *top = presenter->_view.window;
  [top endEditing:YES];

  UIView *room = in_context && presenter->_view.superview ? presenter->_view.superview : top;
  ApxPresentationView *container =
      [[ApxPresentationView alloc] initWithFrame:in_context ? presenter->_view.frame : top.bounds];
  container.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  container.owner = pc;
  pc->_container = container;
  // Dark backgrounds are a step brighter in what lies above the screen, so that its edges show.
  if ([pc isKindOfClass:UISheetPresentationController.class] || [pc isKindOfClass:UIPopoverPresentationController.class]) ApxViewElevate(container);
  if (in_context) [room insertSubview:container aboveSubview:presenter->_view];
  else [room addSubview:container];

  apx_input_view_changed(nil);
  UIView *view = pc.presentedView;  // viewDidLoad
  BOOL removes = pc.shouldRemovePresentersView;
  BOOL was_managed = presenter->_managed;
  if (removes) {
    presenter->_managed = YES;
    keep_view(pc, presenter->_view);
  }

  t.fromView = removes ? presenter->_view : nil, t.toView = view;
  t.container = container;
  t.style = pc->_style;
  t.fromStart = t.fromEnd = presenter->_view.frame;
  id<UIViewControllerTransitioningDelegate> d = vc.transitioningDelegate;
  if (animated && [d respondsToSelector:@selector(animationControllerForPresentedController:
                                                                       presentingController:sourceController:)])
    t.animator = [d animationControllerForPresentedController:vc
                                         presentingController:presenter
                                             sourceController:source];
  if (t.animator && [d respondsToSelector:@selector(interactionControllerForPresentation:)])
    t.interactor = [d interactionControllerForPresentation:t.animator];
  if (!t.animator && animated && ![pc isKindOfClass:[UIPopoverPresentationController class]]) t.animator = apx_vc_preferred_animator(vc, source ?: presenter, YES);

  [pc presentationTransitionWillBegin];
  if (removes) apx_vc_begin(presenter, NO, animated);
  apx_vc_begin(vc, YES, animated);
  CGRect end = pc.frameOfPresentedViewInContainerView, start = end;
  start.origin.y = CGRectGetMaxY(container.bounds);
  t.toEnd = end;
  if (!t.animator || !animated) {
    view.frame = end;
    [container addSubview:view];
  }
  [pc _apxWillTransition:t presenting:YES];
  if (!t.animator) {
    if ([vc _apxHasOwnAnimation]) {
      [vc _apxAnimateIn:t];
    } else if (removes && vc.modalTransitionStyle == UIModalTransitionStylePartialCurl) {
      ApxCurledPage *page = pc->_curled = [[ApxCurledPage alloc] initOf:presenter frame:container.bounds];
      [container addSubview:page];
      page.up = YES;
      t.animator = page;
      t.animations = ^{ [page curl:0.001 then:nil]; };
    } else if (vc.modalTransitionStyle == UIModalTransitionStyleCrossDissolve ||
               [pc isKindOfClass:[UIPopoverPresentationController class]]) {
      t.before = ^{ view.alpha = 0; };
      t.animations = ^{ view.alpha = 1; };
    } else {
      t.before = ^{ view.frame = start; [view layoutIfNeeded]; };
      t.animations = ^{ view.frame = end; };
    }
    t.duration = 0.4;
  }
  t.finished = ^(BOOL completed) {
    if (presenter->_transition != t) return;  // it went with its presenter
    if (!completed) {
      if (removes) put_view_back(pc, presenter);  // an animator may have put it among its own views, which go now
      [container removeFromSuperview];
      pc->_untold = ApxCalledOff;
      take_off(presenter);
      presenter->_managed = was_managed;
      apx_vc_begin(vc, NO, animated);
      if (pc->_container == container) apx_vc_end(vc);
      // Unless another one covers it already.
      if (removes && !apx_vc_view_is_away(presenter)) apx_vc_begin(presenter, YES, animated), apx_vc_arrive(presenter);
      leave(pc, vc, container, animated);
      return;
    }
    if (view.superview != container) [container addSubview:view];
    [pc presentationTransitionDidEnd:YES];
    if (removes) [presenter->_view removeFromSuperview];
    apx_vc_arrive(vc);
    vc->_beingPresented = NO;
    if (removes) apx_vc_end(presenter);
    vc->_managed = NO;
    presenter->_transition = nil;
    [container setNeedsLayout];
    if (completion) completion();
  };
  [t run];
}

void apx_dismiss(UIViewController *presenter, BOOL animated, void (^completion)(void)) {
  UIViewController *vc = presenter ? presenter->_presented : nil;
  if (!vc || vc->_beingDismissed) return;
  finish_from(presenter);
  [vc->_presentationController.containerView.window endEditing:YES];
  if (presenter->_presented != vc || vc->_beingDismissed) return;
  if (in_transition(presenter)) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (presenter->_presented == vc) apx_dismiss(presenter, animated, completion);
    });
    return;
  }
  // What the presented controller presents goes too: the top one is what the user sees leaving.
  NSMutableArray<UIViewController *> *leaving = [NSMutableArray array];
  for (UIViewController *p = vc; p; p = p->_presented) [leaving addObject:p];
  for (UIViewController *p in leaving) p->_beingDismissed = YES;
  UIViewController *top = leaving.lastObject;
  UIPresentationController *pc = vc->_presentationController, *top_pc = top->_presentationController;
  UIView *view = top_pc.presentedView;
  top->_managed = YES;
  apx_input_view_changed(nil);
  BOOL kept = pc->_keepsView, removed = kept && put_view_back(pc, presenter);
  ApxTransition *t = [[ApxTransition alloc] init];
  t.from = top, t.to = presenter;
  t.fromView = view, t.toView = removed ? presenter->_view : nil;
  t.container = top_pc->_container;
  t.animates = animated;
  t.style = top_pc->_style;
  t.fromStart = view.frame, t.toStart = t.toEnd = presenter->_view.frame;
  presenter->_transition = t;
  id<UIViewControllerTransitioningDelegate> d = top.transitioningDelegate;
  if (animated && [d respondsToSelector:@selector(animationControllerForDismissedController:)])
    t.animator = [d animationControllerForDismissedController:top];
  if (t.animator && [d respondsToSelector:@selector(interactionControllerForDismissal:)])
    t.interactor = [d interactionControllerForDismissal:t.animator];
  if (!t.animator && animated && ![top_pc isKindOfClass:[UIPopoverPresentationController class]]) {
    t.animator = apx_vc_preferred_animator(top, presenter, NO);
    t.interactor = apx_vc_preferred_hand(top);
  }

  [top_pc dismissalTransitionWillBegin];
  if (top_pc != pc) [pc dismissalTransitionWillBegin];
  apx_vc_begin(top, NO, animated);
  if (removed) apx_vc_begin(presenter, YES, animated);
  [top_pc _apxWillTransition:t presenting:NO];
  // Presentations in between go at once.
  if (top != vc) {
    pc->_container.hidden = !pc.shouldRemovePresentersView && animated ? NO : pc->_container.hidden;
  }
  CGRect end = view.frame;
  end.origin.y = top_pc->_container.bounds.size.height;
  t.fromEnd = end;
  if (!t.animator) {
    if ([top _apxHasOwnAnimation]) [top _apxAnimateOut:t];
    else if (top_pc->_curled) top_pc->_curled.up = NO, t.animator = top_pc->_curled;
    else if (top.modalTransitionStyle == UIModalTransitionStyleCrossDissolve ||
             [top_pc isKindOfClass:[UIPopoverPresentationController class]])
      t.animations = ^{ view.alpha = 0; };
    else t.animations = ^{ view.frame = end; };
    t.duration = 0.35;
  }
  t.finished = ^(BOOL completed) {
    if (presenter->_transition != t) {  // they went with their presenter
      if (completed && completion) completion();
      return;
    }
    if (!completed) {
      for (UIViewController *p in leaving) p->_beingDismissed = NO;
      apx_vc_begin(top, YES, animated), apx_vc_arrive(top);
      if (removed) {
        apx_vc_begin(presenter, NO, animated);
        [presenter->_view removeFromSuperview];
        apx_vc_end(presenter);
      }
      top->_managed = NO;
      [top_pc dismissalTransitionDidEnd:NO];
      presenter->_transition = nil;
      return;
    }
    // One may have presented something on its way out: that ends first.
    NSMutableArray<UIViewController *> *gone = [NSMutableArray array];
    for (UIViewController *p = vc; p; p = p->_presented) {
      finish(p->_transition);
      [gone addObject:p];
    }
    NSMutableArray<void (^)(void)> *rest = [NSMutableArray array];
    for (UIViewController *p in gone) {
      UIPresentationController *c = p->_presentationController;
      UIView *place = c->_container;
      c->_untold = ApxDismissed;
      [rest addObject:^{ leave(c, p, place, NO); }];
    }
    if (kept) put_view_back(pc, presenter), presenter->_managed = NO;
    take_off(presenter);
    for (UIViewController *p in gone) take_off(p);
    if (removed) apx_vc_arrive(presenter);
    for (void (^leaves)(void) in rest.reverseObjectEnumerator) leaves();
    if (completion) completion();
  };
  // A container has taken one of them meanwhile, and is about to show it: nothing is left to be seen of this.
  BOOL taken = NO;
  for (UIViewController *p in leaving) taken = taken || p->_parent;
  if (taken) t.animates = NO, t.animations = nil;
  [t run];
  if (taken) [t finishNow];
}

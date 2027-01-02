// Two controllers over each other or side by side, as the shape of the room and the fold of the device ask for, and the fold as a region of a view.
#import "VC_Private.h"
#import "../core/UIKitCore_Private.h"

// ---- Regions ----

@implementation UIViewReservedRegionIdentifier {
 @package
  NSString *_name;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(UIViewReservedRegionIdentifier *)o { return [o isKindOfClass:UIViewReservedRegionIdentifier.class] && [o->_name isEqualToString:_name]; }
- (NSUInteger)hash { return _name.hash; }
@end
@implementation UIViewReservedRegionKind
+ (instancetype)divisionRegionKind {
  static UIViewReservedRegionKind *one;
  if (!one) one = [(id)[self alloc] init];
  return one;
}
+ (instancetype)occlusionRegionKind {
  static UIViewReservedRegionKind *one;
  if (!one) one = [(id)[self alloc] init];
  return one;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UIViewReservedRegion {
 @package
  UIViewReservedRegionIdentifier *_identifier;
  UIViewReservedRegionKind *_kind;
  CGRect _frame;
  UIEdgeInsets _margins;
  BOOL _active;
}
@synthesize identifier = _identifier, kind = _kind, frame = _frame, margins = _margins, active = _active;
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

static NSHashTable<UIView *> *gAsked;  // those that place what they have by the fold
void ApxHingeMoved(void) {
  for (UIView *v in gAsked.allObjects) [v setNeedsUpdateConstraints], [v setNeedsLayout];
}
// UNDOCUMENTED: where the fold is: here across the middle of the longer side of the window; and its margins.
enum { kMargin = 12 };
@implementation UIView (UIViewReservedRegion)
- (NSArray<UIViewReservedRegion *> *)reservedRegionsOfKind:(UIViewReservedRegionKind *)kind options:(UIViewReservedRegionQueryOptions)options {
  if (!gAsked) gAsked = [NSHashTable weakObjectsHashTable];
  [gAsked addObject:self];
  UIWindow *w = self.window ?: ([self isKindOfClass:UIWindow.class] ? (UIWindow *)self : nil);
  UIHingeStatus fold = ApxHingeStatus();
  if (!w || kind != UIViewReservedRegionKind.divisionRegionKind || fold == UIHingeStatusUnknown) return @[];
  BOOL active = fold == UIHingeStatusPartiallyOpen;
  if (!active && !(options & UIViewReservedRegionQueryOptionsIncludeInactive)) return @[];
  CGRect b = w.bounds, f = b.size.height >= b.size.width ? CGRectMake(0, b.size.height / 2 - kMargin, b.size.width, 2 * kMargin)
                                                         : CGRectMake(b.size.width / 2 - kMargin, 0, 2 * kMargin, b.size.height);
  f = [self convertRect:f fromView:w];
  if (!CGRectIntersectsRect(f, self.bounds)) return @[];
  UIViewReservedRegion *r = [(id)[UIViewReservedRegion alloc] init];
  r->_identifier = [(id)[UIViewReservedRegionIdentifier alloc] init], r->_identifier->_name = @"fold";
  r->_kind = kind, r->_frame = f, r->_active = active;
  r->_margins = b.size.height >= b.size.width ? UIEdgeInsetsMake(kMargin, 0, kMargin, 0) : UIEdgeInsetsMake(0, kMargin, 0, kMargin);
  return @[ r ];
}
@end

// ---- Arrangements ----

@implementation UIOverlayArrangementViewProperties  // no edge: the arrangement's own choice
- (id)copyWithZone:(NSZone *)zone {
  UIOverlayArrangementViewProperties *p = [[self.class allocWithZone:zone] init];
  p->_edge = _edge;
  return p;
}
@end
@implementation UISplitArrangementDimension {
 @package
  enum { ApxAutomatic, ApxIntrinsic, ApxAbsolute, ApxFractional } _kind;
  double _value;
}
static UISplitArrangementDimension *dimension(int kind, double value) {
  UISplitArrangementDimension *d = [(id)[UISplitArrangementDimension alloc] init];
  d->_kind = kind, d->_value = isfinite(value) ? MAX(0, value) : 0;
  return d;
}
+ (instancetype)automaticDimension { return dimension(ApxAutomatic, 0); }
+ (instancetype)intrinsicDimension { return dimension(ApxIntrinsic, 0); }
+ (instancetype)absoluteDimension:(CGFloat)v { return dimension(ApxAbsolute, v); }
+ (instancetype)fractionalDimension:(CGFloat)v { return dimension(ApxFractional, v); }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(UISplitArrangementDimension *)o { return [o isKindOfClass:UISplitArrangementDimension.class] && o->_kind == _kind && o->_value == _value; }
- (NSUInteger)hash { return (NSUInteger)_kind * 31 + (NSUInteger)(_value * 8); }
@end
@implementation UISplitArrangementDimensionRange
- (instancetype)init {
  if ((self = [super init])) _minimum = _preferred = _maximum = UISplitArrangementDimension.automaticDimension;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UISplitArrangementDimensionRange *r = [[self.class allocWithZone:zone] init];
  r->_minimum = _minimum, r->_preferred = _preferred, r->_maximum = _maximum;
  return r;
}
@end
@implementation UISplitArrangementViewProperties
- (instancetype)init {
  if ((self = [super init])) _width = [UISplitArrangementDimensionRange new], _height = [UISplitArrangementDimensionRange new];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UISplitArrangementViewProperties *p = [[self.class allocWithZone:zone] init];
  p->_width = [_width copy], p->_height = [_height copy], p->_layoutPriority = _layoutPriority;
  return p;
}
@end
@implementation UIArrangement {
 @package
  NSMutableDictionary<NSNumber *, id> *_properties;  // by the placement
  UIAxis _along;
}
- (instancetype)_apxInit __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _properties = [NSMutableDictionary new], _along = UIAxisBoth;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIArrangement *a = [[self.class allocWithZone:zone] _apxInit];
  a->_properties = [_properties mutableCopy], a->_along = _along;
  return a;
}
@end
@implementation UIOverlayArrangement
+ (instancetype)overlayArrangement { return [[self alloc] _apxInit]; }
- (UIAxis)axes { return _along; }
- (void)setAxes:(UIAxis)axes { _along = axes; }
- (UIOverlayArrangementViewProperties *)defaultViewProperties { return [UIOverlayArrangementViewProperties new]; }
- (void)setViewProperties:(UIOverlayArrangementViewProperties *)p forPlacement:(UIArrangementViewControllerViewPlacement)placement { _properties[@(placement)] = [p copy]; }
@end
@implementation UISplitArrangement
+ (instancetype)splitArrangement { return [[self alloc] _apxInit]; }
- (UIAxis)axes { return _along; }
- (void)setAxes:(UIAxis)axes { _along = axes; }
- (UISplitArrangementViewProperties *)defaultViewProperties { return [UISplitArrangementViewProperties new]; }
- (void)setViewProperties:(UISplitArrangementViewProperties *)p forPlacement:(UIArrangementViewControllerViewPlacement)placement { _properties[@(placement)] = [p copy]; }
@end
@implementation UIArrangementViewState {
 @package
  BOOL _hidden;
  UIAxis _splitAxis;
  NSInteger _zIndex;
}
@synthesize hidden = _hidden, splitAxis = _splitAxis, zIndex = _zIndex;
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- The controller ----

enum { kPrimary = UIArrangementViewControllerViewPlacementPrimary, kSecondary = UIArrangementViewControllerViewPlacementSecondary };
@implementation UIArrangementViewController {
  UIArrangement *_arrangement;
  UIViewController *_at[3];  // by the placement
  UIArrangementViewState *_states[3];
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) _arrangement = UISplitArrangement.splitArrangement;  // UNDOCUMENTED
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _arrangement = UISplitArrangement.splitArrangement;
  return self;
}
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (void)updateArrangement:(UIArrangement *)a { [self updateArrangement:a animated:NO]; }
- (void)updateArrangement:(UIArrangement *)a animated:(BOOL)animated {
  _arrangement = [a copy] ?: UISplitArrangement.splitArrangement;
  [self _apxAgain:animated];
}
- (void)_apxAgain:(BOOL)animated {
  if (!self.isViewLoaded) return;
  [self.view setNeedsLayout];
  if (animated && self.view.window) [UIView animateWithDuration:.3 animations:^{ [self.view layoutIfNeeded]; }];
}
static BOOL is_place(NSInteger p) { return p == kPrimary || p == kSecondary; }
- (UIViewController *)viewControllerForPlacement:(UIArrangementViewControllerViewPlacement)p { return is_place(p) ? _at[p] : nil; }
- (UIArrangementViewControllerViewPlacement)placementForViewController:(UIViewController *)vc {
  for (int p = kPrimary; p <= kSecondary; p++) if (vc && _at[p] == vc) return p;
  return UIArrangementViewControllerViewPlacementNone;
}
- (UIArrangementViewState *)stateForPlacement:(UIArrangementViewControllerViewPlacement)p {
  if (!is_place(p) || !_at[p]) return nil;
  [self.viewIfLoaded layoutIfNeeded];
  return _states[p];
}
- (void)setViewController:(UIViewController *)vc forPlacement:(UIArrangementViewControllerViewPlacement)p { [self setViewController:vc forPlacement:p animated:NO]; }
- (void)setViewController:(UIViewController *)vc forPlacement:(UIArrangementViewControllerViewPlacement)p animated:(BOOL)animated {
  if (!is_place(p) || _at[p] == vc) return;
  UIArrangementViewControllerViewPlacement before = [self placementForViewController:vc];
  UIViewController *old = _at[p];
  if (before) _at[before] = nil, _states[before] = nil;  // it moves over
  _at[p] = vc, _states[p] = nil;
  if (old) {
    [old willMoveToParentViewController:nil];
    [old.viewIfLoaded removeFromSuperview];
    [old removeFromParentViewController];
  }
  if (vc && !before) {
    [self addChildViewController:vc];
    if (self.isViewLoaded) [self _apxTake:p];
    [vc didMoveToParentViewController:self];
  }
  [self _apxAgain:animated];
}
- (void)_apxTake:(int)p {
  UIView *v = _at[p].view;
  v.translatesAutoresizingMaskIntoConstraints = YES, v.autoresizingMask = 0;
  if (p == kPrimary) [self.view addSubview:v];
  else [self.view insertSubview:v atIndex:0];
}
- (void)loadView {
  ApxContainerView *v = [[ApxContainerView alloc] initWithFrame:UIScreen.mainScreen.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.view = v;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  for (int p = kPrimary; p <= kSecondary; p++) if (_at[p]) [self _apxTake:p];
}
// The points that a dimension stands for; NAN if it is left to the arrangement.
- (double)_apxPoints:(UISplitArrangementDimension *)d of:(double)whole for:(UIViewController *)vc across:(BOOL)across room:(CGSize)room {
  if (!d || d->_kind == ApxAutomatic) return NAN;
  if (d->_kind == ApxAbsolute) return d->_value;
  if (d->_kind == ApxFractional) return d->_value * whole;
  CGSize own = vc.preferredContentSize, fit = own;
  if ((across ? own.width : own.height) <= 0)
    fit = [vc.view systemLayoutSizeFittingSize:across ? CGSizeMake(0, room.height) : CGSizeMake(room.width, 0)
                 withHorizontalFittingPriority:across ? UILayoutPriorityFittingSizeLevel : UILayoutPriorityRequired
                       verticalFittingPriority:across ? UILayoutPriorityRequired : UILayoutPriorityFittingSizeLevel];
  return across ? fit.width : fit.height;
}
// The primary view's part of the whole. UNDOCUMENTED: the one with the higher priority has its wish first, and the primary one among equals; the other
// one takes the rest, and its limits count only as far as they leave the first one within its own.
- (double)_apxPrimaryPart:(double)whole across:(BOOL)across room:(CGSize)room {
  double least[3], most[3], wish[3], size[3], priority[3];
  for (int p = kPrimary; p <= kSecondary; p++) {
    UISplitArrangementViewProperties *of = _arrangement->_properties[@(p)] ?: [UISplitArrangementViewProperties new];
    UISplitArrangementDimensionRange *r = across ? of.width : of.height;
    double a = [self _apxPoints:r.minimum of:whole for:_at[p] across:across room:room], b = [self _apxPoints:r.maximum of:whole for:_at[p] across:across room:room];
    least[p] = isnan(a) ? 0 : MIN(a, whole), most[p] = isnan(b) ? whole : MAX(least[p], MIN(b, whole));
    wish[p] = [self _apxPoints:r.preferred of:whole for:_at[p] across:across room:room], priority[p] = of.layoutPriority;
  }
  int first = priority[kSecondary] > priority[kPrimary] || (priority[kSecondary] == priority[kPrimary] && isnan(wish[kPrimary]) && !isnan(wish[kSecondary])) ? kSecondary : kPrimary, other = 3 - first;
  double want = !isnan(wish[first]) ? wish[first] : !isnan(wish[other]) ? whole - MAX(least[other], MIN(most[other], wish[other])) : whole / 2;
  double rest = MAX(least[other], MIN(most[other], whole - want));
  size[first] = MAX(least[first], MIN(most[first], whole - rest)), size[other] = whole - size[first];
  return size[kPrimary];
}
- (void)_apxSet:(int)p hidden:(BOOL)hidden axis:(UIAxis)axis z:(NSInteger)z frame:(CGRect)f {
  UIArrangementViewState *s = [(id)[UIArrangementViewState alloc] init];
  s->_hidden = hidden, s->_splitAxis = axis, s->_zIndex = z;
  _states[p] = s;
  UIView *v = _at[p].viewIfLoaded;
  if (v.superview != self.view) return;
  v.hidden = hidden;
  if (!hidden) apx_vc_place(_at[p], f), [v _apxInvalidateSafeArea];
}
- (void)_apxLayoutContainer {
  UIView *v = self.view;
  CGRect b = v.bounds, first = b, second = b;
  BOOL over = [_arrangement isKindOfClass:UIOverlayArrangement.class], across = b.size.width > b.size.height;
  UIAxis axis = across ? UIAxisHorizontal : UIAxisVertical;
  UIViewReservedRegion *fold = [v reservedRegionsOfKind:UIViewReservedRegionKind.divisionRegionKind options:0].firstObject;
  if (fold) axis = fold.frame.size.height > fold.frame.size.width ? UIAxisHorizontal : UIAxisVertical, across = axis == UIAxisHorizontal;
  UIViewController *a = _at[kPrimary], *c = _at[kSecondary];
  BOOL both = a && c && (_arrangement->_along & axis);  // documented for both kinds: only the primary view along an axis that is not included
  // Documented: with a closed device held in landscape the split one shows the primary view alone.
  if (!over && across && ApxHingeStatus() == UIHingeStatusClosed) both = NO;
  if (!both || (over && !fold)) {
    BOOL alone = !a && c;  // UNDOCUMENTED: a secondary view without a primary one has all the room
    [self _apxSet:kPrimary hidden:NO axis:UIAxisNeither z:both ? 1 : 0 frame:b];
    [self _apxSet:kSecondary hidden:!both && !alone axis:UIAxisNeither z:0 frame:b];
    return;
  }
  // At the top or the leading edge: the primary view if they are split, the secondary one if they were over each other, or as the edges say.
  BOOL leads = !over, rtl = apx_right_to_left(v);
  if (over) {
    NSDirectionalRectEdge low = across ? NSDirectionalRectEdgeLeading : NSDirectionalRectEdgeTop, high = across ? NSDirectionalRectEdgeTrailing : NSDirectionalRectEdgeBottom;
    NSDirectionalRectEdge one = ((UIOverlayArrangementViewProperties *)_arrangement->_properties[@(kPrimary)]).edge, two = ((UIOverlayArrangementViewProperties *)_arrangement->_properties[@(kSecondary)]).edge;
    leads = one & low ? YES : one & high ? NO : two & high ? YES : NO;
  }
  double whole = across ? b.size.width : b.size.height, from, to;  // of what is between them
  if (fold) from = across ? CGRectGetMinX(fold.frame) : CGRectGetMinY(fold.frame), to = across ? CGRectGetMaxX(fold.frame) : CGRectGetMaxY(fold.frame);
  else {
    double part = [self _apxPrimaryPart:whole across:across room:b.size];
    from = to = leads != (across && rtl) ? part : whole - part;
  }
  from = MAX(0, MIN(whole, from)), to = MAX(from, MIN(whole, to));
  CGRect low = b, high = b;
  if (across) low.size.width = from, high.origin.x += to, high.size.width = whole - to;
  else low.size.height = from, high.origin.y += to, high.size.height = whole - to;
  BOOL lower = leads != (across && rtl);
  first = lower ? low : high, second = lower ? high : low;
  [self _apxSet:kPrimary hidden:NO axis:axis z:0 frame:first];
  [self _apxSet:kSecondary hidden:NO axis:axis z:0 frame:second];
}
- (UIViewController *)childViewControllerForStatusBarStyle { return _at[kPrimary]; }
- (UIViewController *)childViewControllerForStatusBarHidden { return _at[kPrimary]; }
@end
@implementation UIViewController (UIArrangementViewController)
- (UIArrangementViewController *)arrangementViewController {
  UIViewController *vc = self.parentViewController;
  while (vc && ![vc isKindOfClass:UIArrangementViewController.class]) vc = vc.parentViewController;
  return (UIArrangementViewController *)vc;
}
@end

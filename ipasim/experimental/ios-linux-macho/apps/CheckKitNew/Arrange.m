#import "Check.h"

@interface Folded : UIView {
 @public
  int _constraints, _layouts;
}
@end
@implementation Folded
- (void)updateConstraints {
  _constraints++;
  [self reservedRegionsOfKind:UIViewReservedRegionKind.divisionRegionKind options:0];
  [super updateConstraints];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _layouts++;
}
@end
@interface Wide : UIView
@end
@implementation Wide
- (CGSize)intrinsicContentSize { return CGSizeMake(90, 70); }
@end

static const UIArrangementViewControllerViewPlacement kFirst = UIArrangementViewControllerViewPlacementPrimary, kSecond = UIArrangementViewControllerViewPlacementSecondary;
static UISplitArrangementDimensionRange *range(UISplitArrangementDimension *least, UISplitArrangementDimension *wish, UISplitArrangementDimension *most) {
  UISplitArrangementDimensionRange *r = [UISplitArrangementDimensionRange new];
  if (least) r.minimum = least;
  if (wish) r.preferred = wish;
  if (most) r.maximum = most;
  return r;
}
static BOOL box(UIView *v, double x, double y, double w, double h) {
  CGRect f = v.frame;
  return fabs(f.origin.x - x) < 1 && fabs(f.origin.y - y) < 1 && fabs(f.size.width - w) < 1 && fabs(f.size.height - h) < 1;
}

void arrangements(void) {
  UIArrangementViewController *vc = [UIArrangementViewController new];
  UIViewController *a = [UIViewController new], *b = [UIViewController new];
  [vc setViewController:a forPlacement:kFirst], [vc setViewController:b forPlacement:kSecond];
  show(vc);
  CGSize s = vc.view.bounds.size;
  double w = s.width, h = s.height;
  CHECK(h > w && a.arrangementViewController == vc && !vc.arrangementViewController && a.parentViewController == vc && a.view.window);
  CHECK([vc viewControllerForPlacement:kFirst] == a && [vc placementForViewController:b] == kSecond && [vc placementForViewController:vc] == UIArrangementViewControllerViewPlacementNone);
  #define ON(...) [window() layoutIfNeeded], CHECK(__VA_ARGS__)

  // One above the other on a screen that stands, half and half.
  UISplitArrangement *split = UISplitArrangement.splitArrangement;
  [vc updateArrangement:split];
  ON(box(a.view, 0, 0, w, h / 2) && box(b.view, 0, h / 2, w, h / 2));
  UIArrangementViewState *state = [vc stateForPlacement:kSecond];
  CHECK(!state.hidden && state.splitAxis == UIAxisVertical && state.zIndex == [vc stateForPlacement:kFirst].zIndex);
  UISplitArrangementViewProperties *one = split.defaultViewProperties, *two = split.defaultViewProperties;
  one.height = range([UISplitArrangementDimension absoluteDimension:250], [UISplitArrangementDimension fractionalDimension:.25], nil);
  [split setViewProperties:one forPlacement:kFirst];
  ON(box(a.view, 0, 0, w, h / 2));  // the controller has a copy
  [vc updateArrangement:split];
  ON(box(a.view, 0, 0, w, MAX(250, h / 4)) && box(b.view, 0, a.view.frame.size.height, w, h - a.view.frame.size.height));
  two.height = range(nil, [UISplitArrangementDimension fractionalDimension:.9], nil);
  one.height = range(nil, [UISplitArrangementDimension fractionalDimension:.4], nil);
  [split setViewProperties:one forPlacement:kFirst], [split setViewProperties:two forPlacement:kSecond];
  [vc updateArrangement:split];
  ON(box(a.view, 0, 0, w, h * .4));  // the first of equals
  two.layoutPriority = 2;
  [split setViewProperties:two forPlacement:kSecond], [vc updateArrangement:split];
  ON(box(a.view, 0, 0, w, h * .1));
  Wide *inside = [Wide new];
  inside.translatesAutoresizingMaskIntoConstraints = NO;
  [a.view addSubview:inside];
  [NSLayoutConstraint activateConstraints:@[[inside.topAnchor constraintEqualToAnchor:a.view.topAnchor], [inside.bottomAnchor constraintEqualToAnchor:a.view.bottomAnchor],
                                            [inside.leadingAnchor constraintEqualToAnchor:a.view.leadingAnchor]]];
  UISplitArrangement *fits = UISplitArrangement.splitArrangement;
  one = fits.defaultViewProperties, one.height = range(nil, UISplitArrangementDimension.intrinsicDimension, nil);
  [fits setViewProperties:one forPlacement:kFirst], [vc updateArrangement:fits];
  ON(box(a.view, 0, 0, w, 70));
  UISplitArrangementDimension *nothing = nil;  // as if it had not been said
  one.height.preferred = nothing, one.height.minimum = nothing, one.height.maximum = nothing, one.width = (id)nothing;
  [fits setViewProperties:one forPlacement:kFirst], [vc updateArrangement:fits];
  ON(box(a.view, 0, 0, w, h / 2));
  [inside removeFromSuperview];
  fits.axes = UIAxisHorizontal, [vc updateArrangement:fits];
  ON(box(a.view, 0, 0, w, h) && b.view.hidden && [vc stateForPlacement:kSecond].hidden && ![vc stateForPlacement:kFirst].hidden);

  // Over each other.
  UIOverlayArrangement *over = UIOverlayArrangement.overlayArrangement;
  [vc updateArrangement:over animated:YES];
  ON(box(a.view, 0, 0, w, h) && box(b.view, 0, 0, w, h) && !b.view.hidden);
  CHECK([vc stateForPlacement:kFirst].zIndex > [vc stateForPlacement:kSecond].zIndex && [vc.view.subviews indexOfObject:a.view] > [vc.view.subviews indexOfObject:b.view]);

  // The device is folded a little: the secondary view above the fold and the primary one below.
  Folded *f = [[Folded alloc] initWithFrame:CGRectMake(10, h / 2 - 50, 100, 100)];
  [b.view addSubview:f];
  [f setNeedsUpdateConstraints], [window() layoutIfNeeded];
  UIViewReservedRegionKind *division = UIViewReservedRegionKind.divisionRegionKind;
  int constraints = f->_constraints, layouts = f->_layouts;
  CHECK(![f reservedRegionsOfKind:division options:UIViewReservedRegionQueryOptionsIncludeInactive].count);
  PLEASE(@"hinge 100");
  CHECK(waits(^BOOL { return !CGRectEqualToRect(a.view.frame, vc.view.bounds); }));
  ON(b.view.frame.origin.y == 0 && CGRectGetMaxY(b.view.frame) < h / 2 && a.view.frame.origin.y > h / 2 && CGRectGetMaxY(a.view.frame) == h);
  CHECK([vc stateForPlacement:kFirst].splitAxis == UIAxisVertical && f->_constraints > constraints && f->_layouts > layouts);
  UIView *whole = vc.view;
  UIViewReservedRegion *region = [whole reservedRegionsOfKind:division options:0].firstObject;
  CHECK(region.active && region.kind == division && region.frame.size.width == w && region.margins.top > 0 && CGRectGetMidY(region.frame) == h / 2);
  CHECK(![whole reservedRegionsOfKind:UIViewReservedRegionKind.occlusionRegionKind options:0].count);
  UIView *half = [[UIView alloc] initWithFrame:CGRectMake(0, h / 2 - 5, 50, 50)], *corner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 50, 50)];
  [whole addSubview:half], [whole addSubview:corner];
  CHECK(CGRectGetMidY([half reservedRegionsOfKind:division options:0].firstObject.frame) == 5 && ![corner reservedRegionsOfKind:division options:0].count);
  CHECK([[half reservedRegionsOfKind:division options:0].firstObject.identifier isEqual:region.identifier]);
  [half removeFromSuperview], [corner removeFromSuperview];
  UIOverlayArrangementViewProperties *edge = over.defaultViewProperties;
  edge.edge = NSDirectionalRectEdgeTop;
  [over setViewProperties:edge forPlacement:kFirst], [vc updateArrangement:over];
  ON(a.view.frame.origin.y == 0 && b.view.frame.origin.y > h / 2);
  [vc updateArrangement:split];
  ON(a.view.frame.origin.y == 0 && CGRectGetMaxY(a.view.frame) < h / 2 && b.view.frame.origin.y > h / 2);

  PLEASE(@"hinge 180");
  CHECK(waits(^BOOL { return ![whole reservedRegionsOfKind:division options:0].count; }));
  CHECK(![whole reservedRegionsOfKind:division options:UIViewReservedRegionQueryOptionsIncludeInactive].firstObject.active);
  CHECK([whole reservedRegionsOfKind:division options:UIViewReservedRegionQueryOptionsIncludeInactive].count == 1);

  // Beside each other when it lies; closed, only the first one.
  [vc updateArrangement:UISplitArrangement.splitArrangement];
  PLEASE(@"rotate landscape");
  CHECK(waits(^BOOL { return whole.bounds.size.width > whole.bounds.size.height; }));
  double lw = whole.bounds.size.width, lh = whole.bounds.size.height;
  ON(box(a.view, 0, 0, lw / 2, lh) && box(b.view, lw / 2, 0, lw / 2, lh) && [vc stateForPlacement:kFirst].splitAxis == UIAxisHorizontal);
  PLEASE(@"hinge 0");
  CHECK(waits(^BOOL { return b.view.hidden; }));
  ON(box(a.view, 0, 0, lw, lh));
  PLEASE(@"hinge off");
  CHECK(waits(^BOOL { return !b.view.hidden; }));
  PLEASE(@"rotate portrait");
  CHECK(waits(^BOOL { return whole.bounds.size.height > whole.bounds.size.width; }));

  // Controllers come, change places and go.
  [vc setViewController:b forPlacement:kFirst];
  ON([vc viewControllerForPlacement:kFirst] == b && ![vc viewControllerForPlacement:kSecond] && !a.parentViewController && !a.viewIfLoaded.superview && b.view.superview == whole);
  ON(box(b.view, 0, 0, w, h) && ![vc stateForPlacement:kSecond]);
  [vc setViewController:nil forPlacement:kFirst animated:YES];
  CHECK(!vc.childViewControllers.count);
}

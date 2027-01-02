// UIStackView: makes its constraints anew whenever its arrangement changes, in updateConstraints.
#import "Layout_Private.h"
#import "apx.h"

@implementation UIStackView {
  NSMutableArray<UIView *> *_arranged;
  NSArray<NSLayoutConstraint *> *_made;
  BOOL _stale;
}
static char kSpacing;  // associated with an arranged view: the custom space after it

- (void)_apxSetUp {
  _arranged = [NSMutableArray array];
  _stale = YES;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    if (!_arranged) [self _apxSetUp];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    if (!_arranged) [self _apxSetUp];
    _axis = [coder decodeIntegerForKey:@"UIStackViewAxis"];
    _distribution = [coder decodeIntegerForKey:@"UIStackViewDistribution"];
    _alignment = [coder decodeIntegerForKey:@"UIStackViewAlignment"];
    _spacing = [coder decodeDoubleForKey:@"UIStackViewSpacing"];
    _baselineRelativeArrangement = [coder decodeBoolForKey:@"UIStackViewBaselineRelative"];
    _layoutMarginsRelativeArrangement = [coder decodeBoolForKey:@"UIStackViewLayoutMarginsRelative"];
    for (UIView *v in [coder decodeObjectForKey:@"UIStackViewArrangedSubviews"]) [self addArrangedSubview:v];
  }
  return self;
}
- (instancetype)initWithArrangedSubviews:(NSArray<UIView *> *)views {
  if ((self = [self initWithFrame:CGRectZero])) {
    self.translatesAutoresizingMaskIntoConstraints = YES;
    for (UIView *v in views) [self addArrangedSubview:v];
  }
  return self;
}

- (void)_apxStale {
  _stale = YES;
  [self setNeedsUpdateConstraints];
}
- (NSArray<UIView *> *)arrangedSubviews { return [_arranged copy]; }
- (void)addArrangedSubview:(UIView *)view {
  if (!view || _arranged.lastObject == view) return;
  [_arranged removeObjectIdenticalTo:view];
  [self insertArrangedSubview:view atIndex:_arranged.count];
}
- (void)insertArrangedSubview:(UIView *)view atIndex:(NSUInteger)index {
  if (!view) return;
  NSUInteger old = [_arranged indexOfObjectIdenticalTo:view];
  if (index > _arranged.count)
    [NSException raise:NSInternalInconsistencyException
                format:@"Cannot insert arranged subview at index %lu: the stack view has only %lu arranged subviews",
                       (unsigned long)index, (unsigned long)_arranged.count];
  if (old != NSNotFound) {
    [_arranged removeObjectAtIndex:old];
    if (index > _arranged.count) index = _arranged.count;
  }
  view.translatesAutoresizingMaskIntoConstraints = NO;
  if (view.superview != self) [self addSubview:view];
  [_arranged insertObject:view atIndex:index];
  [self _apxStale];
}
- (void)removeArrangedSubview:(UIView *)view {
  NSUInteger at = view ? [_arranged indexOfObjectIdenticalTo:view] : NSNotFound;
  if (at == NSNotFound) return;
  [_arranged removeObjectAtIndex:at];
  objc_setAssociatedObject(view, &kSpacing, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [self _apxStale];
}
- (void)willRemoveSubview:(UIView *)view {
  [super willRemoveSubview:view];
  [self removeArrangedSubview:view];
}

#define CHANGE(setter, type, ivar)  \
  -(void)setter : (type)value {     \
    if (value == ivar) return;      \
    ivar = value;                   \
    [self _apxStale];               \
  }
CHANGE(setAxis, UILayoutConstraintAxis, _axis)
CHANGE(setDistribution, UIStackViewDistribution, _distribution)
CHANGE(setAlignment, UIStackViewAlignment, _alignment)
CHANGE(setSpacing, CGFloat, _spacing)
CHANGE(setBaselineRelativeArrangement, BOOL, _baselineRelativeArrangement)
CHANGE(setLayoutMarginsRelativeArrangement, BOOL, _layoutMarginsRelativeArrangement)

- (void)setCustomSpacing:(CGFloat)spacing afterView:(UIView *)view {
  if (!view || [_arranged indexOfObjectIdenticalTo:view] == NSNotFound) return;
  objc_setAssociatedObject(view, &kSpacing, spacing == UIStackViewSpacingUseDefault ? nil : @(spacing),
                           OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  [self _apxStale];
}
- (CGFloat)customSpacingAfterView:(UIView *)view {
  NSNumber *n = view ? objc_getAssociatedObject(view, &kSpacing) : nil;
  return n ? n.doubleValue : UIStackViewSpacingUseDefault;
}
- (double)_apxSpacingAfter:(UIView *)view {
  double s = [self customSpacingAfterView:view];
  if (s == UIStackViewSpacingUseDefault) s = _spacing;
  return s == UIStackViewSpacingUseSystem ? 8 : s;
}

- (void)updateConstraints {
  if (_stale) {
    _stale = NO;
    [NSLayoutConstraint deactivateConstraints:_made];
    _made = [self _apxMakeConstraints];
    [NSLayoutConstraint activateConstraints:_made];
  }
  [super updateConstraints];
}

- (UIView *)viewForFirstBaselineLayout {
  for (UIView *v in _arranged)
    if (!v.hidden) return v.viewForFirstBaselineLayout;
  return self;
}
- (UIView *)viewForLastBaselineLayout {
  for (NSUInteger i = _arranged.count; i--;)
    if (!_arranged[i].hidden) return _arranged[i].viewForLastBaselineLayout;
  return self;
}

static NSLayoutConstraint *make(NSMutableArray *out, NSString *name, id a, NSLayoutAttribute x, NSLayoutRelation r,
                                id b, NSLayoutAttribute y, double k, double c, float priority) {
  NSLayoutConstraint *n = [NSLayoutConstraint constraintWithItem:a
                                                       attribute:x
                                                       relatedBy:r
                                                          toItem:b
                                                       attribute:y
                                                      multiplier:k
                                                        constant:c];
  n.identifier = name;
  n.priority = priority;
  [out addObject:n];
  return n;
}

- (NSArray<NSLayoutConstraint *> *)_apxMakeConstraints {
  NSMutableArray *out = [NSMutableArray array];
  const NSLayoutRelation eq = NSLayoutRelationEqual, le = NSLayoutRelationLessThanOrEqual,
                         ge = NSLayoutRelationGreaterThanOrEqual;
  const NSLayoutAttribute none = NSLayoutAttributeNotAnAttribute;
  const float required = UILayoutPriorityRequired;
  BOOL v = _axis == UILayoutConstraintAxisVertical, margins = _layoutMarginsRelativeArrangement;
  // m: along the axis, c: across it; canvas: the stack view's own edge, or its margin.
  NSLayoutAttribute start = v ? NSLayoutAttributeTop : NSLayoutAttributeLeading,
                    end = v ? NSLayoutAttributeBottom : NSLayoutAttributeTrailing;
  NSLayoutAttribute cstart = v ? NSLayoutAttributeLeading : NSLayoutAttributeTop,
                    cend = v ? NSLayoutAttributeTrailing : NSLayoutAttributeBottom;
  NSLayoutAttribute size = v ? NSLayoutAttributeHeight : NSLayoutAttributeWidth,
                    csize = v ? NSLayoutAttributeWidth : NSLayoutAttributeHeight;
  NSLayoutAttribute center = v ? NSLayoutAttributeCenterY : NSLayoutAttributeCenterX,
                    ccenter = v ? NSLayoutAttributeCenterX : NSLayoutAttributeCenterY;
  NSLayoutAttribute from = start, to = end, cfrom = cstart, cto = cend, cmid = ccenter;
  if (margins) {
    NSLayoutAttribute l = NSLayoutAttributeLeadingMargin, t = NSLayoutAttributeTrailingMargin;
    from = v ? NSLayoutAttributeTopMargin : l, to = v ? NSLayoutAttributeBottomMargin : t;
    cfrom = v ? l : NSLayoutAttributeTopMargin, cto = v ? t : NSLayoutAttributeBottomMargin;
    cmid = v ? NSLayoutAttributeCenterXWithinMargins : NSLayoutAttributeCenterYWithinMargins;
  }
  NSLayoutAttribute after = v && _baselineRelativeArrangement ? NSLayoutAttributeLastBaseline : end;
  NSLayoutAttribute before = v && _baselineRelativeArrangement ? NSLayoutAttributeFirstBaseline : start;

  NSMutableArray<UIView *> *shown = [NSMutableArray array];
  UIView *previous = nil;
  for (UIView *view in _arranged) {
    if (!view.hidden) {
      [shown addObject:previous = view];
      continue;
    }
    // Hidden views take no room: nothing else depends on them, whatever their own constraints say.
    make(out, @"UISV-hiding", view, size, eq, nil, none, 1, 0, 999);
    if (previous) make(out, @"UISV-hiding", view, start, eq, previous, end, 1, 0, required);
    else make(out, @"UISV-hiding", view, start, eq, self, from, 1, 0, required);
    make(out, @"UISV-hiding", view, cstart, eq, self, cfrom, 1, 0, required);
    if (_alignment == UIStackViewAlignmentFill) make(out, @"UISV-hiding", view, cend, eq, self, cto, 1, 0, 1);
  }
  NSUInteger n = shown.count;
  if (!n) return out;

  // Along the axis
  UIView *first = shown[0], *last = shown[n - 1];
  make(out, @"UISV-canvas-connection", first, start, eq, self, from, 1, 0, required);
  make(out, @"UISV-canvas-connection", self, to, eq, last, end, 1, 0, required);
  UIStackViewDistribution d = _distribution;
  BOOL gaps = d == UIStackViewDistributionEqualSpacing || d == UIStackViewDistributionEqualCentering;
  for (NSUInteger i = 1; i < n; i++) {
    double space = [self _apxSpacingAfter:shown[i - 1]];
    make(out, @"UISV-spacing", shown[i], before, gaps ? ge : eq, shown[i - 1], after, 1, space, required);
    if (gaps)
      make(out, @"UISV-spacing", shown[i], before, eq, shown[i - 1], after, 1, space, 49);  // the size it asks for
  }
  double sizes = 0;
  if (d == UIStackViewDistributionFillProportionally)
    for (UIView *view in shown) {
      CGSize z = view.intrinsicContentSize;
      sizes += MAX(v ? z.height : z.width, 0);
    }
  double base = 0;  // proportional: the first view with a content size
  UIView *reference = nil;
  for (NSUInteger i = 0; i < n; i++) {
    UIView *view = shown[i];
    switch (d) {
      case UIStackViewDistributionFill:
        // Where several views could give way, it is the first that grows and the last that shrinks.
        if (i) make(out, @"UISV-ambiguity-suppression", view, size, le, nil, none, 1, 0, 2 + MIN(i, 2000) * 0.01);
        break;
      case UIStackViewDistributionFillEqually:
        if (i) make(out, @"UISV-fill-equally", view, size, eq, first, size, 1, 0, required);
        break;
      case UIStackViewDistributionFillProportionally: {
        CGSize z = view.intrinsicContentSize;
        double mine = v ? z.height : z.width;
        if (sizes <= 0 || mine <= 0) break;
        if (reference) make(out, @"UISV-fill-proportionally", view, size, eq, reference, size, mine / base, 0, 999);
        else reference = view, base = mine;
        break;
      }
      case UIStackViewDistributionEqualSpacing:
      case UIStackViewDistributionEqualCentering: {
        if (i < 2) break;
        BOOL centers = d == UIStackViewDistributionEqualCentering;
        Class anchor = v ? [NSLayoutYAxisAnchor class] : [NSLayoutXAxisAnchor class];
        NSLayoutAttribute lead = centers ? center : start, trail = centers ? center : end;
        NSLayoutDimension *one = [[anchor _apxAnchorWithItem:shown[0] attribute:trail]
            anchorWithOffsetToAnchor:[anchor _apxAnchorWithItem:shown[1] attribute:lead]];
        NSLayoutDimension *this = [[anchor _apxAnchorWithItem:shown[i - 1] attribute:trail]
            anchorWithOffsetToAnchor:[anchor _apxAnchorWithItem:view attribute:lead]];
        NSLayoutConstraint *k = [this constraintEqualToAnchor:one];
        k.identifier = centers ? @"UISV-distributing-centers" : @"UISV-distributing";
        k.priority = centers ? 149 : 999;
        [out addObject:k];
        break;
      }
    }
  }

  // Across it
  UIStackViewAlignment a = _alignment;
  if (v && (a == UIStackViewAlignmentFirstBaseline || a == UIStackViewAlignmentLastBaseline))
    a = UIStackViewAlignmentFill;
  for (UIView *view in shown) {
    if (a == UIStackViewAlignmentFill) {
      make(out, @"UISV-alignment", view, cstart, eq, self, cfrom, 1, 0, required);
      make(out, @"UISV-alignment", self, cto, eq, view, cend, 1, 0, required);
      continue;
    }
    BOOL starts = a == UIStackViewAlignmentLeading, ends = a == UIStackViewAlignmentTrailing;
    make(out, @"UISV-canvas-connection", view, cstart, starts ? eq : ge, self, cfrom, 1, 0, required);
    make(out, @"UISV-canvas-connection", self, cto, ends ? eq : ge, view, cend, 1, 0, required);
    if (a == UIStackViewAlignmentCenter) make(out, @"UISV-alignment", view, ccenter, eq, self, cmid, 1, 0, required);
    if (view != first && (a == UIStackViewAlignmentFirstBaseline || a == UIStackViewAlignmentLastBaseline)) {
      NSLayoutAttribute b =
          a == UIStackViewAlignmentFirstBaseline ? NSLayoutAttributeFirstBaseline : NSLayoutAttributeLastBaseline;
      make(out, @"UISV-alignment", view, b, eq, first, b, 1, 0, required);
    }
    if (a == UIStackViewAlignmentFirstBaseline)
      make(out, @"UISV-ambiguity-suppression", view, cstart, eq, self, cfrom, 1, 0, 3);
    if (a == UIStackViewAlignmentLastBaseline)
      make(out, @"UISV-ambiguity-suppression", self, cto, eq, view, cend, 1, 0, 3);
  }
  // No taller than its tallest view when nothing else says how tall.
  if (a != UIStackViewAlignmentFill) make(out, @"UISV-spanning-fit", self, csize, eq, nil, none, 1, 0, 25);
  return out;
}
@end

void apx_layout_hidden_changed(UIView *view) {
  UIView *up = view.superview;
  if ([up isKindOfClass:[UIStackView class]] && !view.translatesAutoresizingMaskIntoConstraints)
    [(UIStackView *)up _apxStale];
}

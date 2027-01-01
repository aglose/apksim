#import "../resources/Resources_Private.h"
#import "Layout_Private.h"
#import "apx.h"

static unsigned long next_sequence;

static NSString *attribute_name(NSLayoutAttribute a) {
  static NSString *const names[] = {@"notAnAttribute",
                                    @"left",
                                    @"right",
                                    @"top",
                                    @"bottom",
                                    @"leading",
                                    @"trailing",
                                    @"width",
                                    @"height",
                                    @"centerX",
                                    @"centerY",
                                    @"lastBaseline",
                                    @"firstBaseline",
                                    @"leftMargin",
                                    @"rightMargin",
                                    @"topMargin",
                                    @"bottomMargin",
                                    @"leadingMargin",
                                    @"trailingMargin",
                                    @"centerXWithinMargins",
                                    @"centerYWithinMargins"};
  return a >= 0 && a <= 20 ? names[a] : @"?";
}

static int attribute_axis(NSLayoutAttribute a) {
  switch (a) {
    case NSLayoutAttributeTop:
    case NSLayoutAttributeBottom:
    case NSLayoutAttributeHeight:
    case NSLayoutAttributeCenterY:
    case NSLayoutAttributeLastBaseline: case NSLayoutAttributeFirstBaseline: case NSLayoutAttributeTopMargin:
    case NSLayoutAttributeBottomMargin: case NSLayoutAttributeCenterYWithinMargins:
      return 1;
    default:
      return 0;
  }
}

static BOOL attribute_size(NSLayoutAttribute a) { return a == NSLayoutAttributeWidth || a == NSLayoutAttributeHeight; }

static BOOL directional(NSLayoutAttribute a) {
  return a == NSLayoutAttributeLeading || a == NSLayoutAttributeTrailing || a == NSLayoutAttributeLeadingMargin ||
         a == NSLayoutAttributeTrailingMargin;
}
static BOOL absolute(NSLayoutAttribute a) {
  return a == NSLayoutAttributeLeft || a == NSLayoutAttributeRight || a == NSLayoutAttributeLeftMargin ||
         a == NSLayoutAttributeRightMargin;
}

static UIView *owner_of(id item) {
  return [item isKindOfClass:[UILayoutGuide class]] ? ((UILayoutGuide *)item)->_owner : item;
}

static NSString *item_name(id item) {
  if (!item) return @"(null)";
  if ([item isKindOfClass:[UILayoutGuide class]]) {
    UILayoutGuide *g = item;
    return [NSString stringWithFormat:@"%@:%p'%@'", [item class], item, g.identifier ?: @""];
  }
  NSString *aid = [(UIView *)item accessibilityIdentifier];
  return aid.length ? [NSString stringWithFormat:@"%@:%p'%@'", [item class], item, aid]
                    : [NSString stringWithFormat:@"%@:%p", [item class], item];
}

@implementation NSLayoutConstraint

+ (void)_apxFail:(NSString *)why {
  [NSException
       raise:NSInvalidArgumentException
      format:
          @"*** +[NSLayoutConstraint constraintWithItem:attribute:relatedBy:toItem:attribute:multiplier:constant:]: %@",
          why];
}

+ (instancetype)constraintWithItem:(id)view1 attribute:(NSLayoutAttribute)attr1 relatedBy:(NSLayoutRelation)relation
                            toItem:(id)view2 attribute:(NSLayoutAttribute)attr2 multiplier:(CGFloat)multiplier
                          constant:(CGFloat)c {
  Class view = [UIView class], guide = [UILayoutGuide class];
  if (!view1 || !([view1 isKindOfClass:view] || [view1 isKindOfClass:guide]) ||
      (view2 && !([view2 isKindOfClass:view] || [view2 isKindOfClass:guide])))
    [self _apxFail:@"Constraint items must each be a view or layout guide."];
  if (attr1 == NSLayoutAttributeNotAnAttribute) [self _apxFail:@"Constraints must have a first attribute"];
  if (!view2 || multiplier == 0) attr2 = NSLayoutAttributeNotAnAttribute;
  if (attr2 == NSLayoutAttributeNotAnAttribute) {
    if (!attribute_size(attr1))
      [self
          _apxFail:@"Invalid pairing of layout attributes: a constraint cannot be made that sets a location equal to a "
                   @"constant. Location attributes must be specified in pairs."];
    view2 = nil;
  } else if (attribute_size(attr1) != attribute_size(attr2)) {
    // A top may be tied to a left: Interface Builder does not offer it, but code can (PureLayout's tests do it on iOS).
    [self _apxFail:@"Invalid pairing of layout attributes"];
  } else if ((directional(attr1) && absolute(attr2)) || (absolute(attr1) && directional(attr2))) {
    [self _apxFail:@"A constraint cannot be made between a leading/trailing attribute and a right/left attribute. Use "
                   @"leading/trailing for both or neither."];
  }
  if (isnan(multiplier) || isnan(c) || isinf(c)) [self _apxFail:@"Constant is not finite!  That's illegal."];
  NSLayoutConstraint *k = [[self alloc] init];
  k->_first = view1;
  k->_second = view2;
  k->_guide1 = [view1 isKindOfClass:guide];
  k->_guide2 = [view2 isKindOfClass:guide];
  k->_attribute1 = attr1;
  k->_attribute2 = attr2;
  k->_relation = relation;
  k->_multiplier = view2 ? multiplier : 1;
  k->_constant = c;
  return k;
}

- (instancetype)init {
  if ((self = [super init])) {
    _priority = UILayoutPriorityRequired;
    _multiplier = 1;
  }
  return self;
}

- (id)firstItem { return _first; }
- (id)secondItem { return _second; }
- (NSLayoutAttribute)firstAttribute { return _attribute1; }
- (NSLayoutAttribute)secondAttribute { return _attribute2; }
- (NSLayoutRelation)relation { return _relation; }
- (CGFloat)multiplier { return _multiplier; }
- (CGFloat)constant { return _constant; }
- (UILayoutPriority)priority { return _priority; }
- (NSLayoutAnchor *)firstAnchor { return [NSLayoutAnchor _apxAnchorWithItem:_first attribute:_attribute1]; }
- (NSLayoutAnchor *)secondAnchor {
  id second = _second;
  return second ? [NSLayoutAnchor _apxAnchorWithItem:second attribute:_attribute2] : nil;
}

- (void)setConstant:(CGFloat)constant {
  if (constant == _constant) return;
  if (isnan(constant))
    [NSException raise:NSInternalInconsistencyException
                format:@"Constant is not finite!  That's illegal.  constant:%f", constant];
  _constant = constant;
  [self _apxInvalidate];
}

- (void)setPriority:(UILayoutPriority)priority {
  if (priority == _priority) return;
  if (_installedOn && (priority >= UILayoutPriorityRequired) != (_priority >= UILayoutPriorityRequired))
    [NSException raise:NSInternalInconsistencyException
                format:@"Mutating a priority from required to not on an installed constraint (or vice-versa) is not "
                       @"supported.  You passed priority %g and the existing priority was %g.", priority, _priority];
  _priority = priority;
  [self _apxInvalidate];
}

- (void)_apxInvalidate {
  if (!_installedOn) return;
  _reported = NO;
  if (_selfOnly) apx_invalidate_place(_installedOn);
  else apx_invalidate_content(_installedOn);
}

- (BOOL)isActive { return _installedOn != nil; }

static UIView *common_ancestor(UIView *a, UIView *b) {
  if (!a || !b || a == b) return a && b ? a : nil;
  int da = 0, db = 0;
  for (UIView *v = a; v; v = v.superview) da++;
  for (UIView *v = b; v; v = v.superview) db++;
  while (da > db) a = a.superview, da--;
  while (db > da) b = b.superview, db--;
  while (a != b) a = a.superview, b = b.superview;
  return a;
}

// The view that holds all of a constraint's items, nil when they are in different hierarchies.
- (UIView *)_apxCommon {
  id first = _first, second = _second;
  UIView *a = owner_of(first), *b = second ? owner_of(second) : a;
  if (_minus1) b = common_ancestor(b, owner_of(_minus1->_item));
  if (_minus2) b = common_ancestor(b, owner_of(_minus2->_item));
  return common_ancestor(a, b);
}
- (void)setActive:(BOOL)active {
  if (active == (_installedOn != nil)) return;
  if (!active) return [self _apxUninstall];
  UIView *common = [self _apxCommon];
  if (!common)
    [NSException
         raise:NSGenericException
        format:@"Unable to activate constraint with anchors %@ and %@ because they have no common ancestor.  Does "
               @"the constraint or its anchors reference items in different view hierarchies?  That's illegal.",
               self.firstAnchor, self.secondAnchor];
  [self _apxInstallOn:common];
}

- (void)_apxInstallOn:(UIView *)common {
  id first = _first, second = _second;
  UIView *a = owner_of(first), *b = second ? owner_of(second) : nil;
  _rawFirst = first;
  _rawSecond = second;
  _installedOn = common;
  _reported = NO;
  _sequence = ++next_sequence;
  _selfOnly = first == common && (!second || second == first) && !_minus1 && !_minus2;
  Class scroll = [UIScrollView class];
  _content1 = !_guide1 && second && b != a && [first isKindOfClass:scroll] && [b isDescendantOfView:a];
  _content2 = !_guide2 && second && b != a && [second isKindOfClass:scroll] && [a isDescendantOfView:b];
  NSMutableArray *crossed = nil;
  for (int i = 0; i < 2; i++) {
    UIView *v = i ? b : a;
    if (!v) continue;
    if (!(i ? _guide2 : _guide1) && v != common) {
      apx_state(v)->outside++;
      v = v.superview;
    }
    for (; v && v != common; v = v.superview) {
      ApxLayoutState *s = apx_state(v);
      if (!s->crossed++ && s->translates) s->engine = nil;
      if (!crossed) crossed = [NSMutableArray array];
      [crossed addObject:s];
    }
  }
  _crossed = crossed;
  ApxLayoutState *state = apx_state(common);
  if (!state->constraints) state->constraints = [NSMutableArray array];
  [state->constraints addObject:self];
  [self _apxInvalidate];
}

- (void)_apxUninstall {
  UIView *on = _installedOn;
  if (!on) return;
  [self _apxInvalidate];
  UIView *a = _guide1 ? nil : _rawFirst, *b = _guide2 ? nil : _rawSecond;
  if (a && a != on) apx_state(a)->outside--;
  if (b && b != on) apx_state(b)->outside--;
  for (ApxLayoutState *s in _crossed)
    if (!--s->crossed && s->translates) apx_invalidate_content(s->view);
  _crossed = nil;
  _installedOn = nil;
  _rawFirst = _rawSecond = nil;
  [apx_state(on)->constraints removeObjectIdenticalTo:self];  // may release self: last
}

+ (void)activateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
  for (NSLayoutConstraint *c in constraints) c.active = YES;
}

+ (void)deactivateConstraints:(NSArray<NSLayoutConstraint *> *)constraints {
  for (NSLayoutConstraint *c in constraints) c.active = NO;
}

- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<%@:%p", [self class], self];
  if (_identifier.length) [s appendFormat:@" '%@'", _identifier];
  static NSString *const relations[] = {@"<=", @"==", @">="};
  id second = _second;
  [s appendFormat:@" %@.%@ %@ ", item_name(_first), attribute_name(_attribute1), relations[_relation + 1]];
  if (second) {
    if (_multiplier != 1) [s appendFormat:@"%g*", _multiplier];
    [s appendFormat:@"%@.%@", item_name(second), attribute_name(_attribute2)];
    if (_constant) [s appendFormat:@" %@ %g", _constant < 0 ? @"-" : @"+", fabs(_constant)];
  } else {
    [s appendFormat:@"%g", _constant];
  }
  if (_priority < UILayoutPriorityRequired) [s appendFormat:@" @%g", _priority];
  [s appendString:_installedOn ? @"   (active)>" : @"   (inactive)>"];
  return s;
}
@end

@implementation NSLayoutAnchor
+ (instancetype)_apxAnchorWithItem:(id)item attribute:(NSLayoutAttribute)attribute {
  Class kind = self;
  if (kind == [NSLayoutAnchor class])
    kind = attribute_size(attribute) ? [NSLayoutDimension class]
           : attribute_axis(attribute) ? [NSLayoutYAxisAnchor class] : [NSLayoutXAxisAnchor class];
  NSLayoutAnchor *a = [[kind alloc] init];
  a->_item = item;
  a->_attribute = attribute;
  return a;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
// UNDOCUMENTED: the keys. The view or guide is a part of the same archive, as with a constraint.
- (void)encodeWithCoder:(NSCoder *)c {
  id item = _item;
  if (item) [c encodeObject:item forKey:@"item"];
  [c encodeInteger:_attribute forKey:@"attribute"];
  if (_minus) [c encodeObject:_minus forKey:@"minus"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  id item = [c decodeObjectForKey:@"item"];
  NSInteger attribute = [c decodeIntegerForKey:@"attribute"];
  if (![item isKindOfClass:[UIView class]] && ![item isKindOfClass:[UILayoutGuide class]]) item = nil;
  _item = item;
  _attribute = attribute > 0 && attribute <= NSLayoutAttributeCenterYWithinMargins ? attribute : NSLayoutAttributeNotAnAttribute;
  NSLayoutAnchor *minus = [c decodeObjectForKey:@"minus"];  // a distance is of two places, not of distances
  if ([minus isKindOfClass:[NSLayoutAnchor class]] && !minus->_minus && minus != self) _minus = minus;
  return self;
}
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[NSLayoutAnchor class]]) return NO;
  NSLayoutAnchor *o = other;
  return o->_item == _item && o->_attribute == _attribute && !o->_minus && !_minus;
}
- (NSUInteger)hash { return ((NSUInteger)(__bridge void *)_item >> 4) * 31 + (NSUInteger)_attribute; }
- (id)item { return _item; }
- (NSString *)name { return attribute_name(_attribute); }
- (BOOL)hasAmbiguousLayout {
  id item = _item;
  return item && !_minus && apx_layout_ambiguous(item, [item isKindOfClass:[UILayoutGuide class]], _attribute);
}
- (NSArray<NSLayoutConstraint *> *)constraintsAffectingLayout {
  id item = _item;
  if (!item || _minus) return @[];
  BOOL guide = [item isKindOfClass:[UILayoutGuide class]];
  return apx_layout_affecting(item, guide, _attribute, apx_layout_axis(_attribute));
}
- (NSString *)description {
  return [NSString
      stringWithFormat:@"<%@:%p \"%@.%@\">", [self class], self, item_name(_item), attribute_name(_attribute)];
}

- (NSLayoutConstraint *)_apx:(NSLayoutRelation)relation to:(NSLayoutAnchor *)anchor times:(CGFloat)m plus:(CGFloat)c {
  if (!anchor)
    [NSException raise:NSInvalidArgumentException
                format:@"*** -[%@ constraintEqualToAnchor:]: anchor is nil", [self class]];
  NSLayoutConstraint *k = [NSLayoutConstraint constraintWithItem:_item attribute:_attribute relatedBy:relation
                                                          toItem:anchor->_item attribute:anchor->_attribute
                                                      multiplier:m constant:c];
  k->_minus1 = _minus;
  k->_minus2 = anchor->_minus;
  return k;
}
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)a { return [self _apx:0 to:a times:1 plus:0]; }
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)a {
  return [self _apx:1 to:a times:1 plus:0];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)a {
  return [self _apx:-1 to:a times:1 plus:0];
}
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutAnchor *)a constant:(CGFloat)c {
  return [self _apx:0 to:a times:1 plus:c];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutAnchor *)a constant:(CGFloat)c {
  return [self _apx:1 to:a times:1 plus:c];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutAnchor *)a constant:(CGFloat)c {
  return [self _apx:-1 to:a times:1 plus:c];
}
@end

static NSLayoutDimension *offset_between(NSLayoutAnchor *from, NSLayoutAnchor *to) {
  if (!to)
    [NSException raise:NSInvalidArgumentException
                format:@"*** -[NSLayoutAnchor anchorWithOffsetToAnchor:]: anchor is nil"];
  // Written as a dimension whose value is to - from: the constraint keeps both anchors.
  NSLayoutDimension *d = [[NSLayoutDimension alloc] init];
  d->_item = to->_item;
  d->_attribute = to->_attribute;
  d->_minus = from;
  return d;
}

// The standard distance between two siblings.
static const CGFloat kSystemSpacing = 8;

@implementation NSLayoutXAxisAnchor
- (NSLayoutDimension *)anchorWithOffsetToAnchor:(NSLayoutXAxisAnchor *)other { return offset_between(self, other); }
- (NSLayoutConstraint *)constraintEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)a multiplier:(CGFloat)m {
  return [self _apx:0 to:a times:1 plus:m * kSystemSpacing];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)a
                                                                    multiplier:(CGFloat)m {
  return [self _apx:1 to:a times:1 plus:m * kSystemSpacing];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToSystemSpacingAfterAnchor:(NSLayoutXAxisAnchor *)a
                                                                 multiplier:(CGFloat)m {
  return [self _apx:-1 to:a times:1 plus:m * kSystemSpacing];
}
@end

@implementation NSLayoutYAxisAnchor
- (NSLayoutDimension *)anchorWithOffsetToAnchor:(NSLayoutYAxisAnchor *)other { return offset_between(self, other); }
- (NSLayoutConstraint *)constraintEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)a multiplier:(CGFloat)m {
  return [self _apx:0 to:a times:1 plus:m * kSystemSpacing];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)a
                                                                    multiplier:(CGFloat)m {
  return [self _apx:1 to:a times:1 plus:m * kSystemSpacing];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToSystemSpacingBelowAnchor:(NSLayoutYAxisAnchor *)a
                                                                 multiplier:(CGFloat)m {
  return [self _apx:-1 to:a times:1 plus:m * kSystemSpacing];
}
@end

@implementation NSLayoutDimension
- (NSLayoutConstraint *)_apx:(NSLayoutRelation)relation constant:(CGFloat)c {
  NSLayoutConstraint *k;
  if (_minus) {
    // to - from REL c
    k = [NSLayoutConstraint constraintWithItem:_item attribute:_attribute relatedBy:relation toItem:_minus->_item
                                     attribute:_minus->_attribute multiplier:1 constant:c];
  } else {
    k = [NSLayoutConstraint constraintWithItem:_item attribute:_attribute relatedBy:relation toItem:nil
                                     attribute:NSLayoutAttributeNotAnAttribute multiplier:1 constant:c];
  }
  return k;
}
- (NSLayoutConstraint *)_apx:(NSLayoutRelation)relation to:(NSLayoutAnchor *)anchor times:(CGFloat)m plus:(CGFloat)c {
  if (!anchor || (!_minus && !anchor->_minus)) return [super _apx:relation to:anchor times:m plus:c];
  // One side is a distance: the attributes do not pair up as an ordinary constraint, so build it from its parts.
  NSLayoutConstraint *k = [[NSLayoutConstraint alloc] init];
  k->_first = _item, k->_second = anchor->_item;
  k->_guide1 = [_item isKindOfClass:[UILayoutGuide class]],
  k -> _guide2 = [anchor->_item isKindOfClass:[UILayoutGuide class]];
  k->_attribute1 = _attribute, k->_attribute2 = anchor->_attribute;
  k->_relation = relation, k->_multiplier = m, k->_constant = c;
  k->_minus1 = _minus, k->_minus2 = anchor->_minus;
  return k;
}
- (NSLayoutConstraint *)constraintEqualToConstant:(CGFloat)c { return [self _apx:0 constant:c]; }
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToConstant:(CGFloat)c { return [self _apx:1 constant:c]; }
- (NSLayoutConstraint *)constraintLessThanOrEqualToConstant:(CGFloat)c { return [self _apx:-1 constant:c]; }
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m {
  return [self _apx:0 to:a times:m plus:0];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m {
  return [self _apx:1 to:a times:m plus:0];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m {
  return [self _apx:-1 to:a times:m plus:0];
}
- (NSLayoutConstraint *)constraintEqualToAnchor:(NSLayoutDimension *)a multiplier:(CGFloat)m constant:(CGFloat)c {
  return [self _apx:0 to:a times:m plus:c];
}
- (NSLayoutConstraint *)constraintGreaterThanOrEqualToAnchor:(NSLayoutDimension *)a
                                                  multiplier:(CGFloat)m
                                                    constant:(CGFloat)c {
  return [self _apx:1 to:a times:m plus:c];
}
- (NSLayoutConstraint *)constraintLessThanOrEqualToAnchor:(NSLayoutDimension *)a
                                               multiplier:(CGFloat)m
                                                 constant:(CGFloat)c {
  return [self _apx:-1 to:a times:m plus:c];
}
@end

@implementation UILayoutGuide
+ (instancetype)_apxGuideOfKind:(ApxGuideKind)kind owner:(UIView *)owner {
  UILayoutGuide *g = [[self alloc] init];
  g->_kind = kind;
  g->_owner = owner;
  return g;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  // The guides that a view has by itself are written as whose and which they are.
  UIView *owner = [coder decodeObjectForKey:@"UILayoutGuideOwningView"];
  if (owner) return (id)apx_system_guide(owner, [coder decodeObjectForKey:@"UILayoutGuideIdentifier"]);
  if ((self = [super init])) self.identifier = [coder decodeObjectForKey:@"UIViewLayoutGuideIdentifier"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  static NSString *const names[] = {
      [ApxGuideMargins] = @"UIViewLayoutMarginsGuide", [ApxGuideReadable] = @"UIViewReadableContentGuide",
      [ApxGuideSafeArea] = @"UIViewSafeAreaLayoutGuide", [ApxGuideContent] = @"UIScrollView-contentLayoutGuide",
      [ApxGuideFrame] = @"UIScrollView-frameLayoutGuide", [ApxGuideKeyboard] = @"UIViewKeyboardLayoutGuide"};
  if (_kind == ApxGuideUser) return [coder encodeObject:_identifier forKey:@"UIViewLayoutGuideIdentifier"];
  [coder encodeObject:_owner forKey:@"UILayoutGuideOwningView"];
  [coder encodeObject:names[_kind] forKey:@"UILayoutGuideIdentifier"];
}
- (UIView *)owningView { return _owner; }
- (void)setOwningView:(UIView *)view {
  if (view == _owner) return;
  if (_owner) [_owner removeLayoutGuide:self];
  if (view) [view addLayoutGuide:self];
}
- (CGRect)layoutFrame {
  UIView *v = _owner;
  if (!v) return CGRectZero;
  CGRect b = v.bounds;
  switch (_kind) {
    case ApxGuideMargins: return UIEdgeInsetsInsetRect(b, v.layoutMargins);
    case ApxGuideSafeArea: return UIEdgeInsetsInsetRect(b, v.safeAreaInsets);
    case ApxGuideReadable: {
      CGRect r = UIEdgeInsetsInsetRect(b, v.layoutMargins);
      if (r.size.width > 672) r = CGRectInset(r, (r.size.width - 672) / 2, 0);
      return r;
    }
    case ApxGuideFrame: return b;
    case ApxGuideContent: {
      CGSize s = ((UIScrollView *)v).contentSize;
      return CGRectMake(0, 0, s.width, s.height);
    }
    case ApxGuideKeyboard: {
      CGFloat h = MAX(apx_keyboard_overlap(v), v.safeAreaInsets.bottom);
      return CGRectMake(b.origin.x, CGRectGetMaxY(b) - h, b.size.width, h);
    }
    case ApxGuideUser: break;
  }
  apx_layout_prepare(v);
  ApxLayoutState *s = apx_state(v);
  BOOL host = apx_content_host(v) == v;
  if (!_solution || (!host && s->solution != _solution)) return CGRectZero;
  double px = host ? 0 : s->rect[0] - s->align.left, py = host ? 0 : s->rect[1] - s->align.top;
  CGPoint o = [v isKindOfClass:[UIScrollView class]] ? CGPointZero : b.origin;
  double x = apx_pixel(_rect[0] - px + o.x), y = apx_pixel(_rect[1] - py + o.y);
  return CGRectMake(x, y, apx_pixel(_rect[0] + _rect[2] - px + o.x) - x, apx_pixel(_rect[1] + _rect[3] - py + o.y) - y);
}
- (NSArray<NSLayoutConstraint *> *)constraintsAffectingLayoutForAxis:(UILayoutConstraintAxis)axis {
  return apx_layout_affecting(self, YES, NSLayoutAttributeNotAnAttribute, (int)axis);
}
- (BOOL)hasAmbiguousLayout { return apx_layout_ambiguous(self, YES, NSLayoutAttributeNotAnAttribute); }
#define ANCHOR(name, which, type) \
  - (type *)name { return [type _apxAnchorWithItem:self attribute:which]; }
ANCHOR(leadingAnchor, NSLayoutAttributeLeading, NSLayoutXAxisAnchor)
ANCHOR(trailingAnchor, NSLayoutAttributeTrailing, NSLayoutXAxisAnchor)
ANCHOR(leftAnchor, NSLayoutAttributeLeft, NSLayoutXAxisAnchor)
ANCHOR(rightAnchor, NSLayoutAttributeRight, NSLayoutXAxisAnchor)
ANCHOR(centerXAnchor, NSLayoutAttributeCenterX, NSLayoutXAxisAnchor)
ANCHOR(topAnchor, NSLayoutAttributeTop, NSLayoutYAxisAnchor)
ANCHOR(bottomAnchor, NSLayoutAttributeBottom, NSLayoutYAxisAnchor)
ANCHOR(centerYAnchor, NSLayoutAttributeCenterY, NSLayoutYAxisAnchor)
ANCHOR(widthAnchor, NSLayoutAttributeWidth, NSLayoutDimension)
ANCHOR(heightAnchor, NSLayoutAttributeHeight, NSLayoutDimension)
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p - \"%@\", layoutFrame = %@, owningView = %@>", [self class], self,
                                    _identifier ?: @"", NSStringFromCGRect(self.layoutFrame), _owner];
}
@end

// The keyboard here is always docked: near the bottom edge and away from the others.
@implementation UITrackingLayoutGuide {
  NSMutableDictionary<NSNumber *, NSArray<NSLayoutConstraint *> *> *_tracked;  // by edges; negative: away from them
}
- (void)_apxTrack:(NSArray<NSLayoutConstraint *> *)constraints as:(NSInteger)key active:(BOOL)active {
  if (!_tracked) _tracked = [NSMutableDictionary dictionary];
  [NSLayoutConstraint deactivateConstraints:_tracked[@(key)] ?: @[]];
  _tracked[@(key)] = constraints.count ? [constraints copy] : nil;
  if (active) [NSLayoutConstraint activateConstraints:constraints];
  else [NSLayoutConstraint deactivateConstraints:constraints];
}
- (void)setConstraints:(NSArray<NSLayoutConstraint *> *)constraints activeWhenNearEdge:(NSDirectionalRectEdge)edge {
  [self _apxTrack:constraints as:(NSInteger)edge active:edge && !(edge & ~(NSUInteger)NSDirectionalRectEdgeBottom)];
}
- (void)setConstraints:(NSArray<NSLayoutConstraint *> *)constraints activeWhenAwayFromEdge:(NSDirectionalRectEdge)edge {
  [self _apxTrack:constraints as:-(NSInteger)edge active:!(edge & NSDirectionalRectEdgeBottom)];
}
- (void)removeAllTrackedConstraints {
  for (NSArray *all in _tracked.allValues) [NSLayoutConstraint deactivateConstraints:all];
  _tracked = nil;
}
@end
@implementation UIKeyboardLayoutGuide
- (instancetype)init {
  if ((self = [super init])) _usesBottomSafeArea = YES;
  return self;
}
@end

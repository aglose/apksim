// Between two layouts, as far as a finger says: each element is between its two places. The collection view has this layout while the
// transition runs, and both others stay attached to it, so that they can work out where everything is in them.
#import "UICollectionView_Private.h"

@implementation UICollectionViewTransitionLayout {
  NSMutableDictionary<NSString *, NSNumber *> *_values;
  CGSize _from, _to;  // the content of both
}
- (instancetype)initWithCurrentLayout:(UICollectionViewLayout *)current nextLayout:(UICollectionViewLayout *)next {
  if (!current || !next) [NSException raise:NSInvalidArgumentException format:@"a transition needs two layouts"];
  if ((self = [super init])) {
    _currentLayout = current, _nextLayout = next;
    _values = [NSMutableDictionary dictionary];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    _currentLayout = [coder decodeObjectForKey:@"currentLayout"];
    _nextLayout = [coder decodeObjectForKey:@"nextLayout"];
    _values = [NSMutableDictionary dictionary];
  }
  return _currentLayout && _nextLayout ? self : nil;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  [coder encodeObject:_currentLayout forKey:@"currentLayout"];
  [coder encodeObject:_nextLayout forKey:@"nextLayout"];
}
- (void)updateValue:(CGFloat)value forAnimatedKey:(NSString *)key { _values[key] = @(value); }
- (CGFloat)valueForAnimatedKey:(NSString *)key { return _values[key].doubleValue; }

static double mix(double a, double b, double p) { return a + (b - a) * p; }
- (UICollectionViewLayoutAttributes *)_apxBetween:(UICollectionViewLayoutAttributes *)a and:(UICollectionViewLayoutAttributes *)b {
  double p = _transitionProgress;
  if (!a && !b) return nil;
  UICollectionViewLayoutAttributes *r = [(!b || (a && p < 0.5) ? a : b) copy];
  r->_area = -1;  // sections that scroll by themselves do not while this goes on
  if (!a || !b) {  // only one of them has it: it comes or goes
    r->_alpha *= MIN(1, MAX(0, a ? 1 - p : p));
    return r;
  }
  r->_center = CGPointMake(mix(a->_center.x, b->_center.x, p), mix(a->_center.y, b->_center.y, p));
  r->_size = CGSizeMake(MAX(0, mix(a->_size.width, b->_size.width, p)), MAX(0, mix(a->_size.height, b->_size.height, p)));
  r->_alpha = MIN(1, MAX(0, mix(a->_hidden ? 0 : a->_alpha, b->_hidden ? 0 : b->_alpha, p)));
  r->_hidden = a->_hidden && b->_hidden;
  if (a->_turned || b->_turned) {
    CATransform3D t = a->_transform3D, u = b->_transform3D;
    CGFloat *x = (CGFloat *)&t, *y = (CGFloat *)&u;
    for (size_t i = 0; i < sizeof t / sizeof *x; i++) x[i] = mix(x[i], y[i], p);
    r.transform3D = t;
  }
  return r;
}

- (void)prepareLayout {
  [super prepareLayout];
  for (UICollectionViewLayout *l in @[ _currentLayout, _nextLayout ]) {
    [l prepareLayout];
    [l _apxComplete];
    for (NSString *kind in l->_registered) {
      if (!_registered) _registered = [NSMutableDictionary dictionary];
      _registered[kind] = l->_registered[kind];
    }
  }
  _from = _currentLayout.collectionViewContentSize, _to = _nextLayout.collectionViewContentSize;
}
- (CGSize)collectionViewContentSize { return CGSizeMake(MAX(0, mix(_from.width, _to.width, _transitionProgress)), MAX(0, mix(_from.height, _to.height, _transitionProgress))); }
static UICollectionViewLayoutAttributes *placeIn(UICollectionViewLayout *l, UICollectionViewLayoutAttributes *a) {
  switch (a->_category) {
    case UICollectionElementCategoryCell: return [l layoutAttributesForItemAtIndexPath:a->_indexPath];
    case UICollectionElementCategorySupplementaryView: return [l layoutAttributesForSupplementaryViewOfKind:a->_kind atIndexPath:a->_indexPath];
    default: return [l layoutAttributesForDecorationViewOfKind:a->_kind atIndexPath:a->_indexPath];
  }
}
- (NSArray *)layoutAttributesForElementsInRect:(CGRect)rect {
  // What is in the rectangle between the two may be in neither of them there: they are asked for two of its sizes more around it.
  CGRect wide = CGRectInset(rect, -2 * rect.size.width, -2 * rect.size.height);
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (UICollectionViewLayoutAttributes *a in [_currentLayout layoutAttributesForElementsInRect:wide]) all[[a _apxKey]] = [self _apxBetween:a and:placeIn(_nextLayout, a)];
  for (UICollectionViewLayoutAttributes *b in [_nextLayout layoutAttributesForElementsInRect:wide]) {
    id key = [b _apxKey];
    if (!all[key]) all[key] = [self _apxBetween:placeIn(_currentLayout, b) and:b];
  }
  NSMutableArray *found = [NSMutableArray array];
  for (UICollectionViewLayoutAttributes *a in all.allValues) {
    if (CGRectIntersectsRect(a.frame, rect)) [found addObject:a];
  }
  return found;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
  return [self _apxBetween:[_currentLayout layoutAttributesForItemAtIndexPath:path] and:[_nextLayout layoutAttributesForItemAtIndexPath:path]];
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
  return [self _apxBetween:[_currentLayout layoutAttributesForSupplementaryViewOfKind:kind atIndexPath:path]
                       and:[_nextLayout layoutAttributesForSupplementaryViewOfKind:kind atIndexPath:path]];
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
  return [self _apxBetween:[_currentLayout layoutAttributesForDecorationViewOfKind:kind atIndexPath:path]
                       and:[_nextLayout layoutAttributesForDecorationViewOfKind:kind atIndexPath:path]];
}
- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)bounds {
  return [_currentLayout shouldInvalidateLayoutForBoundsChange:bounds] || [_nextLayout shouldInvalidateLayoutForBoundsChange:bounds];
}
- (BOOL)flipsHorizontallyInOppositeLayoutDirection { return _nextLayout.flipsHorizontallyInOppositeLayoutDirection; }
- (void)_apxDataChanged:(ApxListUpdates *)updates {
  [super _apxDataChanged:updates];
  [_currentLayout _apxDataChanged:updates];
  [_nextLayout _apxDataChanged:updates];
}
- (void)_apxInsetsChanged {
  [_currentLayout _apxInsetsChanged];
  [_nextLayout _apxInsetsChanged];
}
- (void)invalidateLayoutWithContext:(UICollectionViewLayoutInvalidationContext *)context {
  // New data is news for both; a step of the transition is not.
  if (context->_counts) {
    for (UICollectionViewLayout *l in @[ _currentLayout, _nextLayout ]) {
      UICollectionViewLayoutInvalidationContext *c = [[[[l class] invalidationContextClass] alloc] init];
      c->_everything = context->_everything, c->_counts = YES;
      [l invalidateLayoutWithContext:c];
    }
  }
  [super invalidateLayoutWithContext:context];
}
@end

#pragma clang diagnostic push  // the class promises them in its header
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"
@implementation UICollectionView (UICollectionViewInteractiveTransition)
- (UICollectionViewTransitionLayout *)startInteractiveTransitionToCollectionViewLayout:(UICollectionViewLayout *)next
                                                                            completion:(UICollectionViewLayoutInteractiveTransitionCompletion)completion {
  UICollectionViewLayout *old = _layout;
  if (!next || _transition) [NSException raise:NSInternalInconsistencyException format:_transition ? @"the collection view is in an interactive transition already" : @"UICollectionView must have a non-nil layout"];
  id<UICollectionViewDelegate> d = self.delegate;
  UICollectionViewTransitionLayout *t;
  if ([d respondsToSelector:@selector(collectionView:transitionLayoutForOldLayout:newLayout:)]) t = [d collectionView:self transitionLayoutForOldLayout:old newLayout:next];
  if (!t) t = [[UICollectionViewTransitionLayout alloc] initWithCurrentLayout:old nextLayout:next];
  _transition = t;
  _transitionDone = [completion copy];
  UICollectionView *other = next->_collection;
  if (other && other != self) other->_layout = nil;
  [old prepareForTransitionToLayout:next];
  [self _apxAttach:t];
  old->_collection = next->_collection = self;
  [next _apxAttached];
  [next prepareForTransitionFromLayout:old];
  return t;
}
- (void)_apxEndTransition:(BOOL)completed {
  UICollectionViewTransitionLayout *t = _transition;
  if (!t) return;
  UICollectionViewLayoutInteractiveTransitionCompletion done = _transitionDone;
  _transition = nil, _transitionDone = nil;
  UICollectionViewLayout *to = completed ? t.nextLayout : t.currentLayout, *other = completed ? t.currentLayout : t.nextLayout;
  [self setCollectionViewLayout:to
                       animated:YES
                     completion:^(BOOL finished) {
                       [other finalizeLayoutTransition];
                       if (done) done(completed, finished);
                     }];
  if (other->_collection == self) other->_collection = nil;
}
- (void)finishInteractiveTransition { [self _apxEndTransition:YES]; }
- (void)cancelInteractiveTransition { [self _apxEndTransition:NO]; }
@end
#pragma clang diagnostic pop

// Fingers on a collection view: selecting, menus, items that are moved, and the sections that scroll by themselves.
#import "UICollectionView_Private.h"
#import "UIKit/controls/TextEditing_Private.h"
#include <math.h>

@implementation ApxDrag
@end

// UICollectionView.m leaves these to this file.
#pragma clang diagnostic ignored "-Wobjc-protocol-method-implementation"

@implementation UICollectionView (ApxTouch)

// ---- Selection ----

- (NSArray<NSIndexPath *> *)indexPathsForSelectedItems { return [_selection copy]; }
- (BOOL)_apxMaySelect { return self.editing ? self.allowsSelectionDuringEditing : self.allowsSelection; }
- (BOOL)_apxMaySelectMany {
  return self.editing ? self.allowsMultipleSelectionDuringEditing : self.allowsMultipleSelection;
}
- (void)_apxSelect:(NSIndexPath *)path {
  if (![_selection containsObject:path]) [_selection addObject:path];
  [self cellForItemAtIndexPath:path].selected = YES;
}
- (void)_apxDeselect:(NSIndexPath *)path {
  [_selection removeObject:path];
  [self cellForItemAtIndexPath:path].selected = NO;
}
- (void)selectItemAtIndexPath:(NSIndexPath *)path animated:(BOOL)animated
               scrollPosition:(UICollectionViewScrollPosition)position {
  if (!path) {
    for (NSIndexPath *p in [_selection copy]) [self _apxDeselect:p];
    return;
  }
  if (!self._apxMaySelect || ![self _apxHasItem:path]) return;
  if (!self._apxMaySelectMany)
    for (NSIndexPath *p in [_selection copy])
      if (![p isEqual:path]) [self _apxDeselect:p];
  [self _apxSelect:path];
  if (position != UICollectionViewScrollPositionNone)
    [self scrollToItemAtIndexPath:path atScrollPosition:position animated:animated];
}
- (void)deselectItemAtIndexPath:(NSIndexPath *)path animated:(BOOL)animated {
  if (path && [_selection containsObject:path]) [self _apxDeselect:path];
}
- (void)_apxDropSelection {
  for (NSIndexPath *p in [_selection copy]) [self _apxDeselect:p];
}
- (void)_apxUserDeselects:(NSIndexPath *)path {
  id<UICollectionViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(collectionView:shouldDeselectItemAtIndexPath:)] &&
      ![d collectionView:self shouldDeselectItemAtIndexPath:path])
    return;
  [self _apxDeselect:path];
  if ([d respondsToSelector:@selector(collectionView:didDeselectItemAtIndexPath:)])
    [d collectionView:self didDeselectItemAtIndexPath:path];
}
- (void)_apxTapped:(NSIndexPath *)path {
  id<UICollectionViewDelegate> d = self.delegate;
  BOOL many = self._apxMaySelectMany;
  UICollectionViewCell *cell = [self cellForItemAtIndexPath:path];
  if (!self.editing && [cell isKindOfClass:[UICollectionViewListCell class]] &&
      [(UICollectionViewListCell *)cell _apxTappedAsHeader])
    return;
  if (many && [_selection containsObject:path]) return [self _apxUserDeselects:path];
  if ([d respondsToSelector:@selector(collectionView:shouldSelectItemAtIndexPath:)] &&
      ![d collectionView:self shouldSelectItemAtIndexPath:path])
    return;
  if (!many)
    for (NSIndexPath *p in [_selection copy]) {
      if ([p isEqual:path]) continue;
      [self _apxDeselect:p];
      if ([d respondsToSelector:@selector(collectionView:didDeselectItemAtIndexPath:)])
        [d collectionView:self didDeselectItemAtIndexPath:p];
    }
  [self _apxSelect:path];
  apx_cell_segue([self cellForItemAtIndexPath:path], NO);
  if ([d respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)])
    [d collectionView:self didSelectItemAtIndexPath:path];
  if (self.editing || ![d respondsToSelector:@selector(collectionView:performPrimaryActionForItemAtIndexPath:)]) return;
  if ([d respondsToSelector:@selector(collectionView:canPerformPrimaryActionForItemAtIndexPath:)] &&
      ![d collectionView:self canPerformPrimaryActionForItemAtIndexPath:path])
    return;
  [d collectionView:self performPrimaryActionForItemAtIndexPath:path];
}

// ---- Two fingers ----

- (NSIndexPath *)_apxManyAt:(CGPoint)p { return [self indexPathForItemAtPoint:p]; }
- (NSInteger)_apxManyIn:(NSInteger)section { return [self numberOfItemsInSection:section]; }
- (NSArray<NSIndexPath *> *)_apxManySelected { return _selection; }
- (BOOL)_apxManyMayBegin:(NSIndexPath *)path {
  id<UICollectionViewDelegate> d = self.delegate;
  if (!self.allowsMultipleSelectionDuringEditing || _updates || _drag) return NO;
  CGSize room = CGRectInset(UIEdgeInsetsInsetRect(self.bounds, self.adjustedContentInset), -0.5, -0.5).size, all = self.contentSize;
  if (all.width > room.width && all.height > room.height) return NO;  // one that scrolls both ways, as documented
  return [d respondsToSelector:@selector(collectionView:shouldBeginMultipleSelectionInteractionAtIndexPath:)] &&
         [d collectionView:self shouldBeginMultipleSelectionInteractionAtIndexPath:path];
}
- (void)_apxManyBegan:(NSIndexPath *)path {
  id<UICollectionViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(collectionView:didBeginMultipleSelectionInteractionAtIndexPath:)])
    [d collectionView:self didBeginMultipleSelectionInteractionAtIndexPath:path];
}
- (void)_apxMany:(NSIndexPath *)path selected:(BOOL)selected {
  if (!self.editing || ![self _apxHasItem:path] || selected == [_selection containsObject:path]) return;
  if (!selected) return [self _apxUserDeselects:path];
  id<UICollectionViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(collectionView:shouldSelectItemAtIndexPath:)] &&
      ![d collectionView:self shouldSelectItemAtIndexPath:path])
    return;
  [self _apxSelect:path];
  if ([d respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)])
    [d collectionView:self didSelectItemAtIndexPath:path];
}
- (void)_apxManyEnded {
  id<UICollectionViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(collectionViewDidEndMultipleSelectionInteraction:)])
    [d collectionViewDidEndMultipleSelectionInteraction:self];
}

// ---- The index ----

// UNDOCUMENTED: it lies over the right edge of the content, whose layout does not know of it.
- (void)_apxLayoutIndex {
  id<UICollectionViewDataSource> source = self.dataSource;
  if (!_indexLoaded) {
    _indexLoaded = YES;
    NSArray<NSString *> *titles = self.indexDisplayMode != UIScrollViewIndexDisplayModeAlwaysHidden &&
                [source respondsToSelector:@selector(indexTitlesForCollectionView:)]
            ? [source indexTitlesForCollectionView:self] : nil;
    if (!titles.count) {
      [_index removeFromSuperview];
      _index = nil;
      return;
    }
    if (!_index) _index = [[ApxTableIndex alloc] initWithFrame:CGRectZero];
    __weak UICollectionView *weak = self;
    _index->_chosen = ^(NSInteger title) { [weak _apxIndexed:title]; };
    _index->_titles = [titles copy];
    [_index setNeedsDisplay];
  }
  if (!_index) return;
  CGRect b = self.bounds;
  UIEdgeInsets in = self.adjustedContentInset;
  double x = apx_right_to_left(self) ? b.origin.x + self.safeAreaInsets.left
                                     : CGRectGetMaxX(b) - self.safeAreaInsets.right - ApxIndexWidth;
  CGRect f = CGRectMake(x, b.origin.y + in.top, ApxIndexWidth, MAX(0, b.size.height - in.top - in.bottom));
  if (!CGRectEqualToRect(_index.frame, f)) _index.frame = f;
  if (_index.superview != self || self.subviews.lastObject != _index) [self addSubview:_index];
}
- (void)_apxIndexed:(NSInteger)i {
  id<UICollectionViewDataSource> source = self.dataSource;
  if (![source respondsToSelector:@selector(collectionView:indexPathForIndexTitle:atIndex:)] || i >= (NSInteger)_index->_titles.count) return;
  NSIndexPath *path = [source collectionView:self indexPathForIndexTitle:_index->_titles[i] atIndex:i];
  if (![self _apxHasItem:path]) return;
  BOOL across = self.contentSize.width > self.bounds.size.width && self.contentSize.height <= self.bounds.size.height;
  [self scrollToItemAtIndexPath:path
               atScrollPosition:across ? UICollectionViewScrollPositionLeft : UICollectionViewScrollPositionTop animated:NO];
}

// ---- Touches ----

- (UICollectionViewCell *)_apxCellUnder:(UITouch *)touch {
  for (UIView *v = touch.view; v && v != self; v = v.superview)
    if ([v isKindOfClass:[UICollectionViewCell class]] && ((UICollectionReusableView *)v)->_collection == self)
      return (UICollectionViewCell *)v;
  return nil;
}
- (void)_apxUnlight {
  UICollectionViewCell *c = _touchedCell;
  _touchedCell = nil;
  if (!c.highlighted) return;
  c.highlighted = NO;
  NSIndexPath *p = [self indexPathForCell:c];
  id<UICollectionViewDelegate> d = self.delegate;
  if (p && [d respondsToSelector:@selector(collectionView:didUnhighlightItemAtIndexPath:)])
    [d collectionView:self didUnhighlightItemAtIndexPath:p];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesBegan:touches withEvent:event];
  UICollectionViewCell *c = [self _apxCellUnder:touches.anyObject];
  if (_swiped) return [self _apxCloseSwipe:YES];
  NSIndexPath *p = c ? [self indexPathForCell:c] : nil;
  if (!p || _touchedCell || !self._apxMaySelect) return;
  id<UICollectionViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(collectionView:shouldHighlightItemAtIndexPath:)] &&
      ![d collectionView:self shouldHighlightItemAtIndexPath:p])
    return;
  _touchedCell = c;
  c.highlighted = YES;
  if ([d respondsToSelector:@selector(collectionView:didHighlightItemAtIndexPath:)])
    [d collectionView:self didHighlightItemAtIndexPath:p];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesMoved:touches withEvent:event];
  UICollectionViewCell *c = _touchedCell;
  if (c && !CGRectContainsPoint(c.bounds, [touches.anyObject locationInView:c])) [self _apxUnlight];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesEnded:touches withEvent:event];
  UICollectionViewCell *c = _touchedCell;
  NSIndexPath *p = c ? [self indexPathForCell:c] : nil;
  if (p && CGRectContainsPoint(c.bounds, [touches.anyObject locationInView:c])) [self _apxTapped:p];
  [self _apxUnlight];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesCancelled:touches withEvent:event];
  [self _apxUnlight];
}

// ---- Menus ----

- (UIContextMenuInteraction *)contextMenuInteraction { return _menu; }
- (void)_apxMenuNeeded {
  id d = self.delegate;
  BOOL wants =
      [d respondsToSelector:@selector(collectionView:contextMenuConfigurationForItemAtIndexPath:point:)] ||
      [d respondsToSelector:@selector(collectionView:contextMenuConfigurationForItemsAtIndexPaths:point:)];
  // The older way, which takes all three methods.
  apx_set_cell_menus(
      self, !wants && [d respondsToSelector:@selector(collectionView:shouldShowMenuForItemAtIndexPath:)] &&
                [d respondsToSelector:@selector(collectionView:canPerformAction:forItemAtIndexPath:withSender:)] &&
                [d respondsToSelector:@selector(collectionView:performAction:forItemAtIndexPath:withSender:)]);
  if (wants == (_menu != nil)) return;
  if (wants) {
    _menu = [[UIContextMenuInteraction alloc] initWithDelegate:self];
    [self addInteraction:_menu];
  } else {
    [self removeInteraction:_menu];
    _menu = nil;
  }
}
- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)at {
  NSIndexPath *p = [self indexPathForItemAtPoint:at];
  id<UICollectionViewDelegate> d = self.delegate;
  UIContextMenuConfiguration *c = nil;
  if ([d respondsToSelector:@selector(collectionView:contextMenuConfigurationForItemsAtIndexPaths:point:)]) {
    NSArray *paths = !p ? @[] : [_selection containsObject:p] ? [_selection copy] : @[ p ];
    c = [d collectionView:self contextMenuConfigurationForItemsAtIndexPaths:paths point:at];
  } else if (p) {
    c = [d collectionView:self contextMenuConfigurationForItemAtIndexPath:p point:at];
  }
  if (c) [self _apxUnlight];  // the finger holds a menu now, and lifting it selects nothing
  return c;
}
- (UIView *)_apxCellWithMenuAt:(CGPoint)p {
  NSIndexPath *path = [self indexPathForItemAtPoint:p];
  return path && [self.delegate collectionView:self shouldShowMenuForItemAtIndexPath:path]
             ? [self cellForItemAtIndexPath:path]
             : nil;
}
- (BOOL)_apxCell:(UIView *)cell can:(SEL)action sender:(id)sender {
  NSIndexPath *path = [self indexPathForCell:(UICollectionViewCell *)cell];
  return path && [self.delegate collectionView:self canPerformAction:action forItemAtIndexPath:path withSender:sender];
}
- (void)_apxCell:(UIView *)cell perform:(SEL)action sender:(id)sender {
  NSIndexPath *path = [self indexPathForCell:(UICollectionViewCell *)cell];
  if (path) [self.delegate collectionView:self performAction:action forItemAtIndexPath:path withSender:sender];
}

// ---- Moving an item ----

- (void)_apxForgetDrag {
  if (!_drag) return;
  _drag = nil;
  _counts = nil;
}
// While an item is being moved, what the view shows at a path is still elsewhere in the data.
- (NSIndexPath *)_apxModelPath:(NSIndexPath *)p {
  if (!_drag || [_drag->_from isEqual:_drag->_now]) return p;
  if ([p isEqual:_drag->_now]) return _drag->_from;
  NSInteger s = p.section, i = p.item;
  if (s == _drag->_now.section && i > _drag->_now.item) i--;
  if (s == _drag->_from.section && i >= _drag->_from.item) i++;
  return i == p.item ? p : [NSIndexPath indexPathForItem:i inSection:s];
}
- (UICollectionViewLayoutAttributes *)_apxDragged:(UICollectionViewLayoutAttributes *)a {
  return [_layout layoutAttributesForInteractivelyMovingItemAtIndexPath:_drag->_now withTargetPosition:_drag->_at] ?: a;
}
- (BOOL)beginInteractiveMovementForItemAtIndexPath:(NSIndexPath *)path {
  id<UICollectionViewDataSource> d = self.dataSource;
  UICollectionReusableView *v = path ? _elements[path] : nil;
  if (_drag || !v || ![d respondsToSelector:@selector(collectionView:moveItemAtIndexPath:toIndexPath:)]) return NO;
  if ([d respondsToSelector:@selector(collectionView:canMoveItemAtIndexPath:)] &&
      ![d collectionView:self canMoveItemAtIndexPath:path])
    return NO;
  [self _apxUnlight];
  _drag = [[ApxDrag alloc] init];
  _drag->_view = v;
  _drag->_from = _drag->_now = path;
  _drag->_at = v->_attributes->_center;
  [_layout invalidateLayoutWithContext:[_layout invalidationContextForInteractivelyMovingItems:@[ path ]
                                                                             withTargetPosition:_drag->_at
                                                                             previousIndexPaths:@[ path ]
                                                                               previousPosition:_drag->_at]];
  [self _apxPut:v at:v->_attributes];
  return YES;
}
- (void)_apxMoveFrom:(NSIndexPath *)from to:(NSIndexPath *)to context:(UICollectionViewLayoutInvalidationContext *)c {
  NSArray<NSNumber *> *was = _counts;
  NSMutableArray<NSNumber *> *counts = [_counts mutableCopy];
  counts[from.section] = @(counts[from.section].integerValue - 1);
  counts[to.section] = @(counts[to.section].integerValue + 1);
  [self _apxRememberPlaces];
  ApxListUpdates *u = [self _apxNewUpdates];
  [u moveItem:from to:to];
  _counts = counts;
  [u resolveFrom:was to:counts];
  if (c) [_layout invalidateLayoutWithContext:c];
  [self _apxApply:u animated:YES reconfigure:nil completion:^(BOOL finished) {}];
}
- (void)updateInteractiveMovementTargetPosition:(CGPoint)at {
  ApxDrag *g = _drag;
  if (!g) return;
  CGPoint was = g->_at;
  g->_at = at;
  NSIndexPath *now = g->_now, *to = [_layout targetIndexPathForInteractivelyMovingItem:now withPosition:at];
  id<UICollectionViewDelegate> d = self.delegate;
  if (to && ![to isEqual:now]) {
    if ([d respondsToSelector:@selector
           (collectionView:targetIndexPathForMoveOfItemFromOriginalIndexPath:atCurrentIndexPath:toProposedIndexPath:)])
      to = [d collectionView:self targetIndexPathForMoveOfItemFromOriginalIndexPath:g->_from
              atCurrentIndexPath:now toProposedIndexPath:to];
    else if ([d respondsToSelector:@selector(collectionView:
                                       targetIndexPathForMoveFromItemAtIndexPath:toProposedIndexPath:)])
      to = [d collectionView:self targetIndexPathForMoveFromItemAtIndexPath:g->_from toProposedIndexPath:to];
  }
  if (to && ![to isEqual:now]) {
    g->_now = to;
    [self _apxMoveFrom:now to:to
               context:[_layout invalidationContextForInteractivelyMovingItems:@[ to ] withTargetPosition:at
                                                           previousIndexPaths:@[ now ] previousPosition:was]];
  }
  [self _apxPut:g->_view at:g->_view->_attributes];
}
- (void)endInteractiveMovement {
  ApxDrag *g = _drag;
  if (!g) return;
  _drag = nil;
  _counts = nil;
  if (![g->_from isEqual:g->_now])
    [self.dataSource collectionView:self moveItemAtIndexPath:g->_from toIndexPath:g->_now];
  [_layout invalidateLayoutWithContext:
               [_layout invalidationContextForEndingInteractiveMovementOfItemsToFinalIndexPaths:@[ g->_now ]
                                                                             previousIndexPaths:@[ g->_from ]
                                                                              movementCancelled:NO]];
  [self _apxLoadCounts];
  [UIView animateWithDuration:0.25 animations:^{ [self _apxUpdateSight]; }];
}
- (void)cancelInteractiveMovement {
  ApxDrag *g = _drag;
  if (!g) return;
  UICollectionViewLayoutInvalidationContext *c =
      [_layout invalidationContextForEndingInteractiveMovementOfItemsToFinalIndexPaths:@[ g->_from ]
                                                                    previousIndexPaths:@[ g->_now ]
                                                                     movementCancelled:YES];
  _drag = nil;
  if (![g->_from isEqual:g->_now]) return [self _apxMoveFrom:g->_now to:g->_from context:c];
  [_layout invalidateLayoutWithContext:c];
  [UIView animateWithDuration:0.25 animations:^{ [self _apxUpdateSight]; }];
}
- (void)_apxStandardMovement:(BOOL)on {
  BOOL can = on && [self.dataSource respondsToSelector:@selector(collectionView:moveItemAtIndexPath:toIndexPath:)];
  if (can == (_movePress != nil)) return;
  if (can) {
    _movePress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxMovePress:)];
    [self addGestureRecognizer:_movePress];
  } else {
    [self removeGestureRecognizer:_movePress];
    _movePress = nil;
  }
}
- (void)_apxMovePress:(UILongPressGestureRecognizer *)press {  // of UICollectionViewController
  CGPoint p = [press locationInView:self];
  switch (press.state) {
    case UIGestureRecognizerStateBegan: {
      NSIndexPath *path = [self indexPathForItemAtPoint:p];
      if (!path || ![self beginInteractiveMovementForItemAtIndexPath:path]) return;
      _drag->_grip = CGPointMake(_drag->_at.x - p.x, _drag->_at.y - p.y);
      return;
    }
    case UIGestureRecognizerStateChanged:
      if (_drag) [self updateInteractiveMovementTargetPosition:CGPointMake(p.x + _drag->_grip.x, p.y + _drag->_grip.y)];
      return;
    case UIGestureRecognizerStateEnded: return [self endInteractiveMovement];
    case UIGestureRecognizerStateCancelled: return [self cancelInteractiveMovement];
    default: return;
  }
}

// ---- Swiping a list cell aside ----

- (void)_apxSwipesNeeded:(BOOL)on {
  if (on == (_swipePan != nil)) return;
  if (on) {
    _swipePan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxSwiping:)];
    _swipePan.name = ApxRowSwipeName;
    _swipePan.maximumNumberOfTouches = 1;
    [self addGestureRecognizer:_swipePan];
  } else {
    [self removeGestureRecognizer:_swipePan];
    _swipePan = nil;
  }
}
- (BOOL)_apxOpen:(UICollectionViewCell *)c leading:(BOOL)leading {
  NSIndexPath *path = [c isKindOfClass:[UICollectionViewListCell class]] ? [self indexPathForCell:c] : nil;
  if (!path) return NO;
  UICollectionLayoutListConfiguration *list = [_layout _apxListOf:path.section];
  UICollectionLayoutListSwipeActionsConfigurationProvider provider =
      leading ? list.leadingSwipeActionsConfigurationProvider : list.trailingSwipeActionsConfigurationProvider;
  UISwipeActionsConfiguration *actions = provider ? provider(path) : nil;
  if (!actions.actions.count) return NO;
  if (_swiped) [self _apxCloseSwipe:YES];
  __weak UICollectionView *weak = self;
  _swiped = (UICollectionViewListCell *)c;
  [_swiped _apxSetShift:0 actions:[[ApxSwipeActions alloc] initWithConfiguration:actions leading:leading
                                                                            done:^{ [weak _apxCloseSwipe:YES]; }]];
  return YES;
}
static void slide(UICollectionViewListCell *c, double shift, void (^then)(void)) {
  [UIView animateWithDuration:0.25 animations:^{
    [c _apxSetShift:shift actions:c._apxButtons];
    [c layoutIfNeeded];
    [c._apxButtons layoutIfNeeded];
  } completion:^(BOOL finished) {
    if (then) then();
  }];
}
- (void)_apxCloseSwipe:(BOOL)animated {
  UICollectionViewListCell *c = _swiped;
  if (!c) return;
  _swiped = nil;
  ApxSwipeActions *actions = c._apxButtons;
  if (!animated) return [c _apxSetShift:0 actions:nil];
  slide(c, 0, ^{
    if (c._apxButtons == actions) [c _apxSetShift:0 actions:nil];
  });
}
- (void)_apxRevealSwipe:(UICollectionViewListCell *)c {
  if (![self _apxOpen:c leading:NO]) return;
  slide(c, (apx_right_to_left(self) ? 1 : -1) * c._apxButtons.wanted, nil);
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g == _many) return [_many _apxMayBegin];
  if (g == self.panGestureRecognizer && [_many _apxMayBegin]) return NO;
  if (g != _swipePan) return [super gestureRecognizerShouldBegin:g];
  CGPoint moved = [_swipePan translationInView:self], at = [_swipePan locationInView:self];
  if (fabs(moved.x) <= fabs(moved.y) || _updates || _drag) return NO;
  NSIndexPath *path = [self indexPathForItemAtPoint:CGPointMake(at.x - moved.x, at.y - moved.y)];
  UICollectionViewCell *c = path ? [self cellForItemAtIndexPath:path] : nil;
  if (!c) return NO;
  return c == _swiped || [self _apxOpen:c leading:(moved.x > 0) != apx_right_to_left(self)];
}
- (void)_apxSwiping:(UIPanGestureRecognizer *)g {
  UICollectionViewListCell *c = _swiped;
  ApxSwipeActions *actions = c._apxButtons;
  if (!actions) return;
  double way = actions.leading != apx_right_to_left(self) ? 1 : -1, width = c.bounds.size.width;
  switch (g.state) {
    case UIGestureRecognizerStateBegan:
      [self _apxUnlight];
      _swipeFrom = c._apxShift;
      break;
    case UIGestureRecognizerStateChanged: {
      double open = MAX(0, way * (_swipeFrom + [g translationInView:self].x)), over = open - actions.wanted;
      if (over > 0 && !actions.fullSwipe) open = actions.wanted + over / (1 + over / 60);
      [c _apxSetShift:way * MIN(open, width) actions:actions];
      break;
    }
    case UIGestureRecognizerStateEnded: {
      double open = way * c._apxShift, speed = way * [g velocityInView:self].x;
      if (actions.fullSwipe && open > MAX(width * 0.6, actions.wanted + 30)) {
        slide(c, way * width, nil);
        [actions performFirst];
      } else if (open + speed * 0.1 > actions.wanted / 2 && open > 10) {
        slide(c, way * actions.wanted, nil);
      } else {
        [self _apxCloseSwipe:YES];
      }
      break;
    }
    case UIGestureRecognizerStateCancelled: [self _apxCloseSwipe:YES]; break;
    default: break;
  }
}
@end

// ---- A section that scrolls by itself ----

@interface ApxAreaView () <UIScrollViewDelegate>
@end
@implementation ApxAreaView {
  __weak UICollectionView *_of;
  ApxScrollArea *_area;
  BOOL _placing;
}
- (instancetype)initWithCollection:(UICollectionView *)collection section:(NSInteger)section {
  if ((self = [super initWithFrame:CGRectZero])) {
    _of = collection;
    _section = section;
    self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.showsHorizontalScrollIndicator = self.showsVerticalScrollIndicator = NO;
    self.scrollsToTop = NO;
    self.clipsToBounds = NO;  // neighbours may stand out of the section, as its insets let them
    self.delegate = self;
  }
  return self;
}
- (void)place:(ApxScrollArea *)area {
  _placing = YES;
  _area = area;
  if (!CGRectEqualToRect(self.frame, area->_frame)) self.frame = area->_frame;
  if (!CGSizeEqualToSize(self.contentSize, area->_content)) self.contentSize = area->_content;
  self.alwaysBounceHorizontal = !area->_down && area->_always;
  self.alwaysBounceVertical = area->_down && area->_always;
  self.bounces = area->_bounces;
  self.pagingEnabled = area->_paging == UICollectionLayoutSectionOrthogonalScrollingBehaviorPaging;
  self.decelerationRate =
      area->_paging > UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuous ? UIScrollViewDecelerationRateFast
                                                                                     : area->_rate;
  if (!self.dragging && !self.decelerating && !CGPointEqualToPoint(self.contentOffset, area->_offset))
    self.contentOffset = area->_offset;
  _placing = NO;
}
- (void)setBounds:(CGRect)b {
  [super setBounds:b];
  if (!_placing && _area) [_of _apxAreaScrolled:_section to:self.contentOffset];
}
- (void)scrollViewWillEndDragging:(UIScrollView *)scroll withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)target {
  int how = _area->_paging;
  if (how <= UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuous ||
      how == UICollectionLayoutSectionOrthogonalScrollingBehaviorPaging || !_area->_stops.count)
    return;
  BOOL down = _area->_down;
  double to = down ? target->y : target->x, now = down ? self.contentOffset.y : self.contentOffset.x;
  double v = down ? velocity.y : velocity.x;
  double last =
      down ? _area->_content.height - self.bounds.size.height : _area->_content.width - self.bounds.size.width;
  if (how != UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuousGroupLeadingBoundary && fabs(v) > 0.2) {
    // One group further than the one it is at, however hard the flick.
    double next = v > 0 ? last : 0;
    for (NSNumber *n in _area->_stops) {
      double s = n.doubleValue;
      if (v > 0 ? s > now + 0.5 && s < next : s < now - 0.5 && s > next) next = s;
    }
    to = next;
  } else {
    double best = MAX(0, last);
    for (NSNumber *n in _area->_stops)
      if (fabs(n.doubleValue - to) < fabs(best - to)) best = n.doubleValue;
    to = best;
  }
  to = MAX(0, MIN(to, last));
  if (down) target->y = to;
  else target->x = to;
}
@end

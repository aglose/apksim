// Editing of table views: swipe actions, insertion and deletion, reordering, and the section index.
#import "Table_Private.h"

const double ApxIndexWidth = 15;
static const double kIndexStep = 14.5;

@implementation ApxTableIndex
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.opaque = NO;
    self.contentMode = UIViewContentModeRedraw;
    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Section index";
    self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                    action:@selector(_moved:)];
    g.minimumPressDuration = 0;
    [self addGestureRecognizer:g];
    _at = -1;
  }
  return self;
}
- (double)_step { return MIN(kIndexStep, self.bounds.size.height / MAX(1, _titles.count)); }
- (void)drawRect:(CGRect)rect {
  double step = [self _step], y = (self.bounds.size.height - step * _titles.count) / 2, w = self.bounds.size.width;
  NSDictionary *style = @{
    NSFontAttributeName : [UIFont systemFontOfSize:MIN(11, step * 0.85) weight:UIFontWeightSemibold],
    NSForegroundColorAttributeName : _color ?: self.tintColor,
  };
  for (NSString *title in _titles) {
    if ([title isEqualToString:UITableViewIndexSearch]) {
      UIImage *glass = [[UIImage systemImageNamed:@"magnifyingglass"] imageWithTintColor:_color ?: self.tintColor];
      [glass drawInRect:CGRectMake((w - 10) / 2, y + (step - 10) / 2, 10, 10)];
    } else {
      CGSize s = [title sizeWithAttributes:style];
      [title drawAtPoint:CGPointMake((w - s.width) / 2, y + (step - s.height) / 2) withAttributes:style];
    }
    y += step;
  }
}
- (void)_moved:(UIGestureRecognizer *)g {
  BOOL on = g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged;
  self.backgroundColor = on ? _trackingColor : _restColor;
  if (!on) {
    _at = -1;
    return;
  }
  double step = [self _step], top = (self.bounds.size.height - step * _titles.count) / 2;
  NSInteger i = floor(([g locationInView:self].y - top) / step);
  i = MAX(0, MIN((NSInteger)_titles.count - 1, i));
  if (i == _at || !_titles.count) return;
  _at = i;
  if (_chosen) _chosen(i);
}
@end

@implementation UITableView (ApxEditing)

- (void)_apxSetUpEditing {
  _swipe = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxSwiping:)];
  _swipe.name = ApxRowSwipeName;
  _swipe.maximumNumberOfTouches = 1;
  [self addGestureRecognizer:_swipe];
}
- (BOOL)_apxCanEdit:(NSIndexPath *)path {
  id<UITableViewDataSource> source = self.dataSource;
  return ![source respondsToSelector:@selector(tableView:canEditRowAtIndexPath:)] ||
         [source tableView:self canEditRowAtIndexPath:path];
}
- (UITableViewCellEditingStyle)_apxStyle:(NSIndexPath *)path {
  id<UITableViewDelegate> d = self.delegate;
  return [d respondsToSelector:@selector(tableView:editingStyleForRowAtIndexPath:)]
             ? [d tableView:self editingStyleForRowAtIndexPath:path] : UITableViewCellEditingStyleDelete;
}
- (void)_apxDressEditing:(UITableViewCell *)c at:(NSIndexPath *)path {
  id<UITableViewDataSource> source = self.dataSource;
  id<UITableViewDelegate> d = self.delegate;
  if (!self.editing) {
    if (c.editing) [c setEditing:NO animated:NO];
    return;
  }
  BOOL can = [self _apxCanEdit:path];
  c->_editStyle = can ? [self _apxStyle:path] : UITableViewCellEditingStyleNone;
  c->_wantsSelect = can && self.allowsMultipleSelectionDuringEditing;
  c->_canMove = [source respondsToSelector:@selector(tableView:moveRowAtIndexPath:toIndexPath:)] &&
                (![source respondsToSelector:@selector(tableView:canMoveRowAtIndexPath:)] ||
                 [source tableView:self canMoveRowAtIndexPath:path]);
  c.showsReorderControl = c->_canMove;
  if ([d respondsToSelector:@selector(tableView:shouldIndentWhileEditingRowAtIndexPath:)])
    c.shouldIndentWhileEditing = [d tableView:self shouldIndentWhileEditingRowAtIndexPath:path];
  if (can || c->_canMove) [c setEditing:YES animated:NO];
}

// ---- Swiping ----

- (void)_apxCommit:(UITableViewCellEditingStyle)style at:(NSIndexPath *)path {
  id<UITableViewDataSource> source = self.dataSource;
  if ([source respondsToSelector:@selector(tableView:commitEditingStyle:forRowAtIndexPath:)])
    [source tableView:self commitEditingStyle:style forRowAtIndexPath:path];
}
- (UISwipeActionsConfiguration *)_apxActionsAt:(NSIndexPath *)path leading:(BOOL)leading {
  id<UITableViewDelegate> d = self.delegate;
  if (![self _apxCanEdit:path]) return nil;
  if (leading)
    return [d respondsToSelector:@selector(tableView:leadingSwipeActionsConfigurationForRowAtIndexPath:)]
               ? [d tableView:self leadingSwipeActionsConfigurationForRowAtIndexPath:path] : nil;
  if ([d respondsToSelector:@selector(tableView:trailingSwipeActionsConfigurationForRowAtIndexPath:)]) {
    UISwipeActionsConfiguration *c = [d tableView:self trailingSwipeActionsConfigurationForRowAtIndexPath:path];
    if (c) return c;  // nil asks for the default ones
  }
  if ([d respondsToSelector:@selector(tableView:editActionsForRowAtIndexPath:)]) {
    NSArray *actions = [d tableView:self editActionsForRowAtIndexPath:path];
    if (actions) return apx_row_actions(actions, path);
  }
  if (![self.dataSource respondsToSelector:@selector(tableView:commitEditingStyle:forRowAtIndexPath:)] ||
      [self _apxStyle:path] != UITableViewCellEditingStyleDelete)
    return nil;
  NSString *title = nil;
  if ([d respondsToSelector:@selector(tableView:titleForDeleteConfirmationButtonForRowAtIndexPath:)])
    title = [d tableView:self titleForDeleteConfirmationButtonForRowAtIndexPath:path];
  __weak UITableView *weak = self;  // its cell keeps the action for as long as the row is open
  UIContextualAction *delete = [UIContextualAction
      contextualActionWithStyle:UIContextualActionStyleDestructive title:title ?: apx_kit_string(@"Delete")
                        handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
                          [weak _apxCommit:UITableViewCellEditingStyleDelete at:path];
                          done(YES);
                        }];
  return [UISwipeActionsConfiguration configurationWithActions:@[ delete ]];
}
- (ApxSwipeActions *)_apxPrepare:(NSIndexPath *)path leading:(BOOL)leading {
  UISwipeActionsConfiguration *c = [self _apxActionsAt:path leading:leading];
  if (!c.actions.count) return nil;
  __weak UITableView *weak = self;
  return [[ApxSwipeActions alloc] initWithConfiguration:c leading:leading done:^{ [weak _apxCloseSwipe]; }];
}
- (void)_apxOpen:(ApxSwipeActions *)actions at:(NSIndexPath *)path {
  if (_swiped) [self _apxCloseSwipe];
  UITableViewCell *c = _cells[path];
  if (!c) return;
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:willBeginEditingRowAtIndexPath:)])
    [d tableView:self willBeginEditingRowAtIndexPath:path];
  _swiped = path;
  c->_actions = actions;
  actions.frame = CGRectMake(actions.leading ? 0 : c.bounds.size.width, 0, 0, c.bounds.size.height);
  [c addSubview:actions];
}
static void slide(UITableViewCell *c, double shift, void (^then)(void)) {
  [UIView animateWithDuration:0.25 animations:^{
    c->_shift = shift;
    [c setNeedsLayout];
    [c layoutIfNeeded];
    [c->_actions layoutIfNeeded];
  } completion:^(BOOL finished) {
    if (then) then();
  }];
}
- (void)_apxCloseSwipe {
  NSIndexPath *path = _swiped;
  if (!path) return;
  _swiped = nil;
  UITableViewCell *c = _cells[path];
  ApxSwipeActions *actions = c ? c->_actions : nil;
  if (c) slide(c, 0, ^{
    [actions removeFromSuperview];
    if (c->_actions == actions) c->_actions = nil;
  });
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:didEndEditingRowAtIndexPath:)])
    [d tableView:self didEndEditingRowAtIndexPath:[self _apxHas:path] ? path : nil];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g == _many) return [_many _apxMayBegin];
  if (g == self.panGestureRecognizer && [_many _apxMayBegin]) return NO;
  if (g != _swipe) return [super gestureRecognizerShouldBegin:g];
  CGPoint moved = [_swipe translationInView:self], at = [_swipe locationInView:self];
  if (fabs(moved.x) <= fabs(moved.y) || self.editing || _updateDepth) return NO;
  NSIndexPath *path = [self indexPathForRowAtPoint:CGPointMake(at.x - moved.x, at.y - moved.y)];
  UITableViewCell *c = path ? _cells[path] : nil;
  if (!c) return NO;
  if ([path isEqual:_swiped]) return YES;
  BOOL leading = (moved.x > 0) != apx_right_to_left(self);
  ApxSwipeActions *actions = [self _apxPrepare:path leading:leading];
  if (!actions) return NO;
  [self _apxOpen:actions at:path];
  return YES;
}
- (void)_apxSwiping:(UIPanGestureRecognizer *)g {
  UITableViewCell *c = _swiped ? _cells[_swiped] : nil;
  if (!c || !c->_actions) return;
  ApxSwipeActions *actions = c->_actions;
  double way = actions.leading != apx_right_to_left(self) ? 1 : -1, width = c.bounds.size.width;
  switch (g.state) {
    case UIGestureRecognizerStateBegan: _swipeFrom = c->_shift; break;
    case UIGestureRecognizerStateChanged: {
      double open = MAX(0, way * (_swipeFrom + [g translationInView:self].x)), over = open - actions.wanted;
      if (over > 0 && !actions.fullSwipe) open = actions.wanted + over / (1 + over / 60);
      c->_shift = way * MIN(open, width);
      [c setNeedsLayout];
      break;
    }
    case UIGestureRecognizerStateEnded: {
      double open = way * c->_shift, speed = way * [g velocityInView:self].x;
      if (actions.fullSwipe && open > MAX(width * 0.6, actions.wanted + 30)) {
        slide(c, way * width, nil);
        [actions performFirst];
      } else if (open + speed * 0.1 > actions.wanted / 2 && open > 10) {
        slide(c, way * actions.wanted, nil);
      } else {
        [self _apxCloseSwipe];
      }
      break;
    }
    case UIGestureRecognizerStateCancelled: [self _apxCloseSwipe]; break;
    default: break;
  }
}

// ---- Two fingers ----

- (NSIndexPath *)_apxManyAt:(CGPoint)p { return [self indexPathForRowAtPoint:p]; }
- (NSInteger)_apxManyIn:(NSInteger)section { return [self numberOfRowsInSection:section]; }
- (NSArray<NSIndexPath *> *)_apxManySelected { return _selection; }
- (BOOL)_apxManyMayBegin:(NSIndexPath *)path {
  id<UITableViewDelegate> d = self.delegate;
  return self.allowsMultipleSelectionDuringEditing && !_updateDepth && !_moving &&
         [d respondsToSelector:@selector(tableView:shouldBeginMultipleSelectionInteractionAtIndexPath:)] &&
         [d tableView:self shouldBeginMultipleSelectionInteractionAtIndexPath:path];
}
- (void)_apxManyBegan:(NSIndexPath *)path {
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:didBeginMultipleSelectionInteractionAtIndexPath:)])
    [d tableView:self didBeginMultipleSelectionInteractionAtIndexPath:path];
}
- (void)_apxMany:(NSIndexPath *)path selected:(BOOL)selected {
  if ([self _apxHas:path] && selected != [_selection containsObject:path] && self.editing) [self _apxUserSelects:path];
}
- (void)_apxManyEnded {
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableViewDidEndMultipleSelectionInteraction:)])
    [d tableViewDidEndMultipleSelectionInteraction:self];
}

// ---- Reordering ----

// Where a row is shown while another one is dragged: the others make room.
- (double)_apxAside:(NSIndexPath *)p {
  if (!_moving || !_movingTo || [p isEqual:_moving]) return 0;
  double h = [self _apxRect:_moving].size.height, y = 0;
  NSInteger row = p.row;
  if (p.section > _moving.section || (p.section == _moving.section && p.row > _moving.row)) y -= h;
  if (p.section == _moving.section && p.row > _moving.row) row--;
  if (p.section > _movingTo.section || (p.section == _movingTo.section && row >= _movingTo.row)) y += h;
  return y;
}
- (void)_apxDrag:(UITableViewCell *)c to:(CGPoint)at {
  CGPoint center = c.center;
  center.y = at.y - _dragY;
  c.center = center;
  NSIndexPath *over = [self indexPathForRowAtPoint:CGPointMake(at.x, center.y)];
  if (!over) {  // above the first row, below the last one, or an empty section
    for (NSInteger i = 0; i < (NSInteger)_sections.count; i++)
      if (!_sections[i]->rows &&
          CGRectContainsPoint([self rectForSection:i], CGPointMake(CGRectGetMidX(self.bounds), center.y)))
        over = [NSIndexPath indexPathForRow:0 inSection:i];
    NSInteger last = _sections.count - 1;
    if (!over && last >= 0 && center.y >= CGRectGetMaxY([self rectForSection:last]))
      over = [NSIndexPath indexPathForRow:_sections[last]->rows - (last == _moving.section) inSection:last];
  }
  if (!over || [over isEqual:_proposed]) return;
  _proposed = over;
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:targetIndexPathForMoveFromRowAtIndexPath:toProposedIndexPath:)])
    over = [d tableView:self targetIndexPathForMoveFromRowAtIndexPath:_moving toProposedIndexPath:over];
  if (!over || [over isEqual:_movingTo]) return;
  _movingTo = over;
  [UIView animateWithDuration:0.2 animations:^{
    for (NSIndexPath *p in _cells) {
      if ([p isEqual:_moving]) continue;
      CGRect f = _cells[p].frame;
      f.origin.y = [self _apxRect:p].origin.y + [self _apxAside:p];
      _cells[p].frame = f;
    }
  }];
}
// Near an edge the rows scroll by while the finger rests there.
- (void)_apxDragFrame:(CADisplayLink *)link {
  UITableViewCell *c = _moving ? _cells[_moving] : nil;
  if (!c) {
    [link invalidate];
    if (_dragLink == link) _dragLink = nil;
    return;
  }
  CGPoint at = [_dragger locationInView:self], o = self.contentOffset;
  UIEdgeInsets in = self.adjustedContentInset;
  double top = o.y + in.top, bottom = o.y + self.bounds.size.height - in.bottom, by = 0;
  if (at.y < top + 40) by = -MIN(12, (top + 40 - at.y) / 4);
  else if (at.y > bottom - 40) by = MIN(12, (at.y - bottom + 40) / 4);
  double y = MAX(-in.top, MIN(o.y + by, MAX(-in.top, _total + in.bottom - self.bounds.size.height)));
  if (y == o.y) return;
  self.contentOffset = CGPointMake(o.x, y);
  [self _apxDrag:c to:[_dragger locationInView:self]];
}
- (void)_apxStopDrag {
  [_dragLink invalidate];
  _dragLink = nil;
  _dragger = nil;
  _moving = _movingTo = _proposed = nil;
}

// ---- The section index ----

- (void)_apxReloadIndex {
  id<UITableViewDataSource> source = self.dataSource;
  _indexLoaded = YES;
  NSArray *titles = [source respondsToSelector:@selector(sectionIndexTitlesForTableView:)]
                        ? [source sectionIndexTitlesForTableView:self] : nil;
  NSInteger rows = 0;
  for (ApxTableSection *s in _sections) rows += s->rows;
  if (rows < self.sectionIndexMinimumDisplayRowCount || self.indexDisplayMode == UIScrollViewIndexDisplayModeAlwaysHidden) titles = nil;
  BOOL had = _index != nil;
  if (!titles.count) {
    [_index removeFromSuperview];
    _index = nil;
  } else {
    if (!_index) _index = [[ApxTableIndex alloc] initWithFrame:CGRectZero];
    __weak UITableView *weak = self;
    _index->_chosen = ^(NSInteger title) { [weak _apxIndexed:title]; };
    _index->_titles = [titles copy];
    _index->_color = self.sectionIndexColor;
    _index->_restColor = self.sectionIndexBackgroundColor;
    _index->_trackingColor = self.sectionIndexTrackingBackgroundColor;
    _index.backgroundColor = _index->_restColor;
    _index.accessibilityValue = nil;
    [_index setNeedsDisplay];
  }
  if (had != (_index != nil)) [self _apxRestyle];
}
- (double)_apxIndexRoom { return _index ? ApxIndexWidth : 0; }
- (void)_apxLayoutIndex {
  if (!_index) return;
  CGRect b = self.bounds;
  UIEdgeInsets in = self.adjustedContentInset;
  double x = apx_right_to_left(self) ? b.origin.x + self.safeAreaInsets.left
                                     : CGRectGetMaxX(b) - self.safeAreaInsets.right - ApxIndexWidth;
  CGRect f = CGRectMake(x, b.origin.y + in.top, ApxIndexWidth,
                        MAX(0, b.size.height - in.top - in.bottom));
  if (!CGRectEqualToRect(_index.frame, f)) _index.frame = f;
  if (_index.superview != self || self.subviews.lastObject != _index) [self addSubview:_index];
}
- (void)_apxIndexed:(NSInteger)i {
  id<UITableViewDataSource> source = self.dataSource;
  NSInteger section = i;
  if ([source respondsToSelector:@selector(tableView:sectionForSectionIndexTitle:atIndex:)])
    section = [source tableView:self sectionForSectionIndexTitle:_index->_titles[i] atIndex:i];
  if (section < 0 || section >= self.numberOfSections) return;
  [self scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:NSNotFound inSection:section]
              atScrollPosition:UITableViewScrollPositionTop animated:NO];
}
@end

@implementation UITableView (ApxCells)
- (void)_apxSignTapped:(UITableViewCell *)cell {
  NSIndexPath *path = cell->_path;
  if (!path) return;
  if (cell->_editStyle == UITableViewCellEditingStyleInsert) {
    [self _apxCommit:UITableViewCellEditingStyleInsert at:path];
    return;
  }
  BOOL again = [path isEqual:_swiped];
  [self _apxCloseSwipe];
  if (again) return;
  ApxSwipeActions *actions = [self _apxPrepare:path leading:NO];
  if (!actions) return;
  [self _apxOpen:actions at:path];
  slide(cell, apx_right_to_left(self) ? actions.wanted : -actions.wanted, nil);
}
- (void)_apxAccessoryTapped:(UITableViewCell *)cell {
  id<UITableViewDelegate> d = self.delegate;
  if (cell->_path) apx_cell_segue(cell, YES);
  if (cell->_path && [d respondsToSelector:@selector(tableView:accessoryButtonTappedForRowWithIndexPath:)])
    [d tableView:self accessoryButtonTappedForRowWithIndexPath:cell->_path];
}
- (void)_apxReorder:(UIGestureRecognizer *)g cell:(UITableViewCell *)cell {
  CGPoint at = [g locationInView:self];
  if (g.state == UIGestureRecognizerStateBegan) {
    if (_moving || !cell->_path) return;
    [self _apxCloseSwipe];
    _moving = _movingTo = _proposed = cell->_path;
    _dragY = at.y - cell.center.y;
    _dragger = g;
    [self bringSubviewToFront:cell];
    cell.layer.shadowOpacity = 0.25;
    cell.layer.shadowRadius = 6;
    cell.layer.shadowOffset = CGSizeZero;
    _dragLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(_apxDragFrame:)];
    [_dragLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    return;
  }
  if (!_moving || _dragger != g) return;
  if (g.state == UIGestureRecognizerStateChanged) {
    [self _apxDrag:cell to:at];
    return;
  }
  NSIndexPath *from = _moving, *to = _movingTo;
  if (g.state == UIGestureRecognizerStateEnded) [self _apxDrag:cell to:at], to = _movingTo;
  else to = from;
  [self _apxStopDrag];
  cell.layer.shadowOpacity = 0;
  if (![from isEqual:to]) {
    id<UITableViewDataSource> source = self.dataSource;
    [source tableView:self moveRowAtIndexPath:from toIndexPath:to];
    // Unless the data source did it itself, by reloading or updating the table.
    if (cell->_table == self && [cell->_path isEqual:from]) [self moveRowAtIndexPath:from toIndexPath:to];
  }
  [self setNeedsLayout];
  [UIView animateWithDuration:0.2 animations:^{ [self layoutIfNeeded]; }];
}
@end

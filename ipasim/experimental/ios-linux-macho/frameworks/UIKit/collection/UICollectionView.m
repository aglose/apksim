// Which elements are on the screen and where: asks the layout for what is in sight, the data source for the views, and
// takes views that went out of sight for others. Updates are the same step with the places from before remembered.
// Touches, selection and moving items are in CollectionTouch.m.
#import "UICollectionView_Private.h"
#import "../drag/Placeholders_Private.h"
#include <math.h>

static NSString *const kCells = @"UICollectionElementKindCell";

static void fail(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  [NSException raise:NSInternalInconsistencyException format:format arguments:args];
  va_end(args);
}
static NSString *queue_name(UICollectionElementCategory category, NSString *kind, NSString *identifier) {
  if (category == UICollectionElementCategoryCell) return [@"c/" stringByAppendingString:identifier ?: @""];
  if (category == UICollectionElementCategoryDecorationView) return [@"d/" stringByAppendingString:kind];
  return [NSString stringWithFormat:@"s/%@/%@", kind, identifier];
}

#pragma clang diagnostic push  // what the header promises and is in CollectionTouch.m
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wprotocol"
@implementation UICollectionView
#pragma clang diagnostic pop
@synthesize dataSource = _dataSource, prefetchDataSource = _prefetchDataSource, backgroundView = _backgroundView;

- (void)_apxSetUp {
  _makers = [NSMutableDictionary dictionary];
  _pool = [NSMutableDictionary dictionary];
  _elements = [NSMutableDictionary dictionary];
  _stale = [NSMutableArray array];
  _idle = [NSMutableArray array];
  _areas = [NSMutableDictionary dictionary];
  _selection = [NSMutableArray array];
  _allowsSelection = _prefetchingEnabled = _allowsFocus = YES;
  _selfSizingInvalidation = UICollectionViewSelfSizingInvalidationEnabled;
  _queried = CGRectNull;
}
- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame collectionViewLayout:nil]; }
- (instancetype)initWithFrame:(CGRect)frame collectionViewLayout:(UICollectionViewLayout *)layout {
  if (!layout)
    [NSException raise:NSInvalidArgumentException
                format:@"UICollectionView must be initialized with a non-nil layout parameter"];
  if ((self = [super initWithFrame:frame])) {
    [self _apxSetUp];
    self.backgroundColor = UIColor.systemBackgroundColor;
    _ownBackground = NO;
    [self _apxAttach:layout];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    [self _apxAttach:[c decodeObjectForKey:@"UICollectionLayout"] ?: [[UICollectionViewFlowLayout alloc] init]];
    if ([c containsValueForKey:@"UIAllowsSelection"]) _allowsSelection = [c decodeBoolForKey:@"UIAllowsSelection"];
    _allowsMultipleSelection = [c decodeBoolForKey:@"UIAllowsMultipleSelection"];
    apx_nib_decode_prototypes(self, c);
    NSDictionary *others = [c decodeObjectForKey:@"UICollectionViewSupplementaryViewNibDict"];
    for (NSString *key in others) {  // kind/identifier
      NSRange slash = [key rangeOfString:@"/"];
      if (slash.location == NSNotFound) continue;
      [self registerNib:others[key]
          forSupplementaryViewOfKind:[key substringToIndex:slash.location]
                 withReuseIdentifier:[key substringFromIndex:slash.location + 1]];
    }
  }
  return self;
}
- (void)dealloc {
  _layout->_collection = nil;
}
- (void)setBackgroundColor:(UIColor *)color {
  _ownBackground = YES;
  [super setBackgroundColor:color];
}
- (void)_apxSuggestBackground:(UIColor *)color {  // of a list; what the app sets counts more
  if (_ownBackground) return;
  self.backgroundColor = color;
  _ownBackground = NO;
}

- (void)setDelegate:(id<UICollectionViewDelegate>)delegate {
  [super setDelegate:delegate];
  [self _apxMenuNeeded];
}
- (id<UICollectionViewDelegate>)delegate { return (id)[super delegate]; }
- (void)setAllowsSelection:(BOOL)on {
  _allowsSelection = on;
  if (!on) [self _apxDropSelection];
}
- (void)setAllowsMultipleSelection:(BOOL)on {
  _allowsMultipleSelection = on;
  if (!on && _selection.count > 1) [self _apxDropSelection];
}
- (void)setAllowsMultipleSelectionDuringEditing:(BOOL)on {
  _allowsMultipleSelectionDuringEditing = on;
  if (on && !_many) [self addGestureRecognizer:_many = [[ApxManyPan alloc] initWithList:self]];
}
- (void)setEditing:(BOOL)editing {
  if (editing == _editing) return;
  _editing = editing;
  [self _apxDropSelection];
  for (UICollectionViewCell *c in self.visibleCells) [c setNeedsUpdateConfiguration];
}

- (BOOL)_apxEdits:(NSIndexPath *)path {
  id<UICollectionViewDelegate> d = self.delegate;
  return _editing && (![d respondsToSelector:@selector(collectionView:canEditItemAtIndexPath:)] ||
                      [d collectionView:self canEditItemAtIndexPath:path]);
}

// ---- Data ----

- (void)setDataSource:(id<UICollectionViewDataSource>)source {
  if (source == _dataSource) return;
  _dataSource = source;
  [self reloadData];
}
- (void)_apxHold:(ApxHolders *)holders source:(id)source { _holding = holders, _dataSource = source; }
- (id)_apxSource { return _dataSource; }
- (void)_apxLoadCounts {
  if (_counts) return;
  _indexLoaded = NO;
  id<UICollectionViewDataSource> d = _dataSource;
  if (!d) {
    _counts = @[];
    return;
  }
  NSInteger n = [d respondsToSelector:@selector(numberOfSectionsInCollectionView:)]
                    ? [d numberOfSectionsInCollectionView:self]
                    : 1;
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:MAX(0, n)];
  for (NSInteger s = 0; s < n; s++) [all addObject:@(MAX(0, [d collectionView:self numberOfItemsInSection:s]))];
  _counts = all;
}
- (NSInteger)numberOfSections {
  [self _apxLoadCounts];
  return _counts.count;
}
- (NSInteger)numberOfItemsInSection:(NSInteger)section {
  [self _apxLoadCounts];
  if (section < 0 || section >= (NSInteger)_counts.count)
    fail(@"request for number of items in section %ld when there are only %lu sections in the collection view",
         (long)section, (unsigned long)_counts.count);
  return _counts[section].integerValue;
}
- (BOOL)_apxHasItem:(NSIndexPath *)path {
  [self _apxLoadCounts];
  return path.length == 2 && path.section >= 0 && path.section < (NSInteger)_counts.count && path.item >= 0 &&
         path.item < _counts[path.section].integerValue;
}
- (void)reloadData {
  [_holding forget];
  _counts = nil;
  [_selection removeAllObjects];
  [_touchedCell setHighlighted:NO];
  _touchedCell = nil;
  [self _apxForgetDrag];
  // Pools are taken from their end: the first cells come back as the first cells.
  for (id key in [self _apxSortedKeys].reverseObjectEnumerator) [_stale addObject:_elements[key]];
  [_elements removeAllObjects];
  _prefetched = nil;
  if (_updates) _updates = [self _apxNewUpdates], _reloadedInUpdate = YES;
  [_layout _apxDataChanged:nil];
  UICollectionViewLayoutInvalidationContext *c = [[[[_layout class] invalidationContextClass] alloc] init];
  c->_everything = c->_counts = YES;
  [_layout invalidateLayoutWithContext:c];
  [self setNeedsLayout];
}
- (NSArray *)_apxSortedKeys {
  return [_elements.allKeys sortedArrayUsingComparator:^NSComparisonResult(id a, id b) {
    BOOL x = [a isKindOfClass:[NSIndexPath class]], y = [b isKindOfClass:[NSIndexPath class]];
    NSIndexPath *p = x ? a : ((ApxElementKey *)a)->_path, *q = y ? b : ((ApxElementKey *)b)->_path;
    NSComparisonResult r = [p compare:q];
    if (r != NSOrderedSame || (x && y)) return r;
    if (x != y) return x ? NSOrderedDescending : NSOrderedAscending;
    return [((ApxElementKey *)a)->_kind compare:((ApxElementKey *)b)->_kind];
  }];
}

// ---- The layout ----

- (UICollectionViewLayout *)collectionViewLayout { return _layout; }
- (void)_apxAttach:(UICollectionViewLayout *)layout {
  UICollectionView *other = layout->_collection;
  if (other && other != self) other->_layout = nil;
  if (_layout) _layout->_collection = nil;
  _layout = layout;
  layout->_collection = self;
  _ready = NO;
  _queried = CGRectNull;
  _answer = nil;
  [layout _apxAttached];
  [self setNeedsLayout];
}
- (void)_apxInvalidated:(UICollectionViewLayoutInvalidationContext *)context {
  if (_preparing) return;
  _ready = NO;
  _queried = CGRectNull;
  _answer = nil;
  CGPoint p = context.contentOffsetAdjustment;
  _adjust.x += p.x, _adjust.y += p.y;
  [self setNeedsLayout];
}
- (void)_apxPrepare {
  _preparing = YES;
  [_layout prepareLayout];
  [_layout _apxComplete];
  _preparing = NO;
  _ready = YES;
}
// A view that shrank does not stay beyond its end.
- (void)_apxSetContent:(CGSize)content {
  CGSize was = self.contentSize;
  self.contentSize = content;
  if (self.decelerating) return [self _apxFollow:CGPointZero];
  if (self.tracking || self.dragging || (content.width >= was.width && content.height >= was.height)) return;
  UIEdgeInsets in = self.adjustedContentInset;
  CGRect b = self.bounds;
  [self _apxSetOffset:CGPointMake(MIN(b.origin.x, MAX(-in.left, content.width + in.right - b.size.width)),
                                  MIN(b.origin.y, MAX(-in.top, content.height + in.bottom - b.size.height)))];
}
- (void)_apxValidate {
  [self _apxLoadCounts];
  if (_ready || _preparing || !_layout) return;
  [self _apxPrepare];
  CGPoint more = CGPointMake(_adjust.x + _layout->_shift.x, _adjust.y + _layout->_shift.y);
  _adjust = _layout->_shift = CGPointZero;
  CGSize content = [_layout collectionViewContentSize];
  if (!CGSizeEqualToSize(content, self.contentSize)) [self _apxSetContent:content];
  if (more.x != 0 || more.y != 0) [self _apxFollow:more];
}
- (void)_apxBoundsWillBe:(CGRect)b {
  CGRect now = self.bounds;
  if (CGRectEqualToRect(now, b) || !_layout) return;
  if (!CGSizeEqualToSize(now.size, b.size)) {
    _queried = CGRectNull;
    [self setNeedsLayout];
  }
  if (_preparing || ![_layout shouldInvalidateLayoutForBoundsChange:b]) return;
  [_layout invalidateLayoutWithContext:[_layout invalidationContextForBoundsChange:b]];
}
- (void)setBounds:(CGRect)b {
  [self _apxBoundsWillBe:b];
  [super setBounds:b];
}
- (void)setFrame:(CGRect)f {
  [self _apxBoundsWillBe:(CGRect){self.bounds.origin, f.size}];
  [super setFrame:f];
}
- (void)traitCollectionDidChange:(UITraitCollection *)old {
  [super traitCollectionDidChange:old];
  UITraitCollection *now = self.traitCollection;
  if (!old || (now.horizontalSizeClass == old.horizontalSizeClass && now.verticalSizeClass == old.verticalSizeClass &&
               [now.preferredContentSizeCategory isEqual:old.preferredContentSizeCategory] &&
               now.layoutDirection == old.layoutDirection))
    return;
  for (UICollectionReusableView *v in _elements.allValues) v->_askedAt = v->_fitted = CGSizeZero;
  [_layout invalidateLayout];
}
- (void)adjustedContentInsetDidChange {
  [super adjustedContentInsetDidChange];
  [_layout _apxInsetsChanged];
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [_layout _apxInsetsChanged];
}

- (CGPoint)_apxTargetOffset:(CGPoint)target velocity:(CGPoint)velocity {
  return _layout ? [_layout targetContentOffsetForProposedContentOffset:target withScrollingVelocity:velocity] : target;
}

// What the layout says about a rectangle. It is asked for whole pages, so that scrolling does not ask it every time.
- (NSArray<UICollectionViewLayoutAttributes *> *)_apxAttributesIn:(CGRect)rect {
  if (!CGRectContainsRect(_queried, rect)) {
    CGSize page = self.bounds.size;
    if (page.width <= 0 || page.height <= 0) return @[];
    double x = floor(rect.origin.x / page.width) * page.width, y = floor(rect.origin.y / page.height) * page.height;
    CGRect wide = CGRectMake(x, y, ceil((CGRectGetMaxX(rect) - x) / page.width) * page.width,
                             ceil((CGRectGetMaxY(rect) - y) / page.height) * page.height);
    NSArray *all = [_layout layoutAttributesForElementsInRect:wide];
    if (self._apxMirrors) {
      double width = _layout.collectionViewContentSize.width;
      CGRect mirrored = CGRectMake(width - CGRectGetMaxX(wide), wide.origin.y, wide.size.width, wide.size.height);
      all = [_layout layoutAttributesForElementsInRect:mirrored];
    }
    NSMutableArray *unique = [NSMutableArray arrayWithCapacity:all.count];
    NSMutableSet *seen = [NSMutableSet setWithCapacity:all.count];
    for (UICollectionViewLayoutAttributes *a in all) {
      if (a->_indexPath.length != 2 && a->_category == UICollectionElementCategoryCell) continue;
      if (a->_category == UICollectionElementCategoryCell && ![self _apxHasItem:a->_indexPath])
        fail(@"UICollectionView received layout attributes for a cell with an index path that does not exist: %@",
             a->_indexPath);
      id key = [a _apxKey];
      if ([seen containsObject:key]) continue;
      [seen addObject:key];
      [unique addObject:[self _apxTurned:a]];
    }
    _queried = wide;
    _answer = unique;
  }
  NSMutableArray *found = [NSMutableArray arrayWithCapacity:_answer.count];
  for (UICollectionViewLayoutAttributes *a in _answer)
    if (!a->_hidden && CGRectIntersectsRect(a.frame, rect)) [found addObject:a];
  return found;
}
// As the view keeps it: a copy when the layout is an app's, which may change its attributes in place later, and
// mirrored when it wants that in right-to-left interfaces.
- (UICollectionViewLayoutAttributes *)_apxTurned:(UICollectionViewLayoutAttributes *)a {
  BOOL mirrors = self._apxMirrors;
  Class c = [_layout class];
  BOOL ours = c == [UICollectionViewFlowLayout class] || c == [UICollectionViewCompositionalLayout class];
  if (!a || (!mirrors && ours)) return a;
  a = [a copy];
  if (mirrors) a->_center.x = _layout.collectionViewContentSize.width - a->_center.x;
  return a;
}
- (UICollectionViewLayoutAttributes *)_apxPlaceOf:(id)key {
  if (!key) return nil;
  if ([key isKindOfClass:[NSIndexPath class]])
    return [self _apxTurned:[self _apxHasItem:key] ? [_layout layoutAttributesForItemAtIndexPath:key] : nil];
  ApxElementKey *k = key;
  if (k->_path.length == 2 && k->_path.section >= (NSInteger)_counts.count) return nil;
  return [self _apxTurned:k->_category == UICollectionElementCategorySupplementaryView
                              ? [_layout layoutAttributesForSupplementaryViewOfKind:k->_kind atIndexPath:k->_path]
                              : [_layout layoutAttributesForDecorationViewOfKind:k->_kind atIndexPath:k->_path]];
}

// ---- Making views ----

- (void)registerClass:(Class)c forCellWithReuseIdentifier:(NSString *)identifier {
  [self _apxRegister:c
               queue:queue_name(UICollectionElementCategoryCell, nil, identifier)
                base:[UICollectionViewCell class]];
}
- (void)registerNib:(UINib *)nib forCellWithReuseIdentifier:(NSString *)identifier {
  [self _apxRegister:nib queue:queue_name(UICollectionElementCategoryCell, nil, identifier) base:nil];
}
- (void)registerClass:(Class)c forSupplementaryViewOfKind:(NSString *)kind withReuseIdentifier:(NSString *)identifier {
  [self _apxRegister:c queue:queue_name(UICollectionElementCategorySupplementaryView, kind, identifier)
                base:[UICollectionReusableView class]];
}
- (void)registerNib:(UINib *)nib
    forSupplementaryViewOfKind:(NSString *)kind
           withReuseIdentifier:(NSString *)identifier {
  [self _apxRegister:nib queue:queue_name(UICollectionElementCategorySupplementaryView, kind, identifier) base:nil];
}
- (void)_apxRegister:(id)maker queue:(NSString *)queue base:(Class)base {
  if ([queue isEqualToString:@"c/"] || [queue hasSuffix:@"/(null)"])
    [NSException raise:NSInvalidArgumentException
                format:@"must pass a valid reuse identifier to -[%@ %@]", [self class],
                       @"registerClass:forCellWithReuseIdentifier:"];
  if (base && maker && ![maker isSubclassOfClass:base])
    [NSException raise:NSInvalidArgumentException format:@"must pass a class of kind %@", base];
  _makers[queue] = maker;
  [_pool removeObjectForKey:queue];
}
- (UICollectionReusableView *)_apxTake:(NSString *)queue identifier:(NSString *)identifier kind:(NSString *)kind
                            attributes:(UICollectionViewLayoutAttributes *)a maker:(id)maker {
  NSMutableArray *pool = _pool[queue];
  UICollectionReusableView *v = pool.lastObject;
  if (v) {
    [pool removeLastObject];
    [v prepareForReuse];
  } else {
    if (!maker)
      fail(@"could not dequeue a view of kind: %@ with identifier %@ - must register a nib or a class for the "
           @"identifier or connect a prototype cell in a storyboard",
           kind, identifier);
    CGRect f = a ? a.frame : CGRectZero;
    if ([maker isKindOfClass:[UINib class]]) {
      for (id object in [(UINib *)maker instantiateWithOwner:nil options:nil])
        if ([object isKindOfClass:[UICollectionReusableView class]]) {
          v = object;
          break;
        }
      if (!v)
        fail(@"invalid nib registered for identifier (%@) - nib must contain exactly one top level object which must "
             @"be a UICollectionReusableView instance",
             identifier);
      if (v->_reuseIdentifier.length && identifier && ![v->_reuseIdentifier isEqualToString:identifier])
        fail(@"view reuse identifier in nib (%@) does not match the identifier used to register the nib (%@)",
             v->_reuseIdentifier, identifier);
    } else {
      v = [[(Class)maker alloc] initWithFrame:f];
    }
    v->_reuseIdentifier = [identifier copy];
    v->_queue = queue;
    v->_collection = self;
  }
  v->_dequeued = YES;
  v->_shown = NO;
  v->_askedAt = v->_fitted = CGSizeZero;
  if (a) {
    if (!CGSizeEqualToSize(v.bounds.size, a->_size)) v.bounds = (CGRect){v.bounds.origin, a->_size};
    v.center = [self _apxCentre:a];
    [v _apxApply:a];
  }
  return v;
}
- (UICollectionViewLayoutAttributes *)_apxAttributesForDequeue:(id)key {
  if (_making && [[_making _apxKey] isEqual:key]) return _making;
  if ((_drag || _holding) && [key isKindOfClass:[NSIndexPath class]] && _making) return _making;  // the data source's own path
  return _ready ? [self _apxPlaceOf:key] : nil;
}
- (__kindof UICollectionViewCell *)dequeueReusableCellWithReuseIdentifier:(NSString *)identifier
                                                             forIndexPath:(NSIndexPath *)path {
  return [self _apxCell:queue_name(UICollectionElementCategoryCell, nil, identifier)
             identifier:identifier
                     at:path
                  maker:nil];
}
- (UICollectionViewCell *)_apxCell:(NSString *)queue identifier:(NSString *)identifier at:(NSIndexPath *)path
                             maker:(id)maker {
  if (!path)
    fail(@"must pass a non-nil index path to -[UICollectionView dequeueReusableCellWithReuseIdentifier:forIndexPath:]");
  if (_reconfiguring && [path isEqual:_reconfiguring]) {
    UICollectionReusableView *v = _elements[path];
    if (![v->_queue isEqualToString:queue])
      fail(@"attempted to dequeue a cell for a different registration or reuse identifier than the existing cell when "
           @"reconfiguring an item, which is not allowed. You must dequeue a cell using the same registration or reuse "
           @"identifier that was used to dequeue the cell for the item originally. Dequeued reuse identifier: %@; "
           @"Original reuse identifier: %@; Existing cell: %@",
           identifier, v->_reuseIdentifier, v);
    v->_dequeued = YES;
    return (UICollectionViewCell *)v;
  }
  return (UICollectionViewCell *)[self _apxTake:queue identifier:identifier kind:kCells
                                     attributes:[self _apxAttributesForDequeue:path] maker:maker ?: _makers[queue]];
}
- (__kindof UICollectionReusableView *)dequeueReusableSupplementaryViewOfKind:(NSString *)kind
                                                          withReuseIdentifier:(NSString *)identifier
                                                                 forIndexPath:(NSIndexPath *)path {
  NSString *queue = queue_name(UICollectionElementCategorySupplementaryView, kind, identifier);
  return [self _apxSupplementary:queue kind:kind identifier:identifier at:path maker:_makers[queue]];
}
- (UICollectionReusableView *)_apxSupplementary:(NSString *)queue
                                           kind:(NSString *)kind
                                     identifier:(NSString *)identifier
                                             at:(NSIndexPath *)path
                                          maker:(id)maker {
  id key = path ? [ApxElementKey kind:kind path:path category:UICollectionElementCategorySupplementaryView] : nil;
  return [self _apxTake:queue
             identifier:identifier
                   kind:kind
             attributes:[self _apxAttributesForDequeue:key]
                  maker:maker];
}
- (__kindof UICollectionViewCell *)
    dequeueConfiguredReusableCellWithRegistration:(UICollectionViewCellRegistration *)registration
                                     forIndexPath:(NSIndexPath *)path item:(id)item {
  if (!registration) fail(@"Invalid parameter not satisfying: registration != nil");
  NSString *identifier = registration._apxIdentifier;
  UICollectionViewCell *cell = [self _apxCell:queue_name(UICollectionElementCategoryCell, nil, identifier)
                                   identifier:identifier
                                           at:path
                                        maker:registration.cellNib ?: (id)registration.cellClass];
  if (registration.configurationHandler) registration.configurationHandler(cell, path, item);
  return cell;
}
- (__kindof UICollectionReusableView *)
    dequeueConfiguredReusableSupplementaryViewWithRegistration:(UICollectionViewSupplementaryRegistration *)registration
                                                  forIndexPath:(NSIndexPath *)path {
  if (!registration) fail(@"Invalid parameter not satisfying: registration != nil");
  NSString *identifier = registration._apxIdentifier, *kind = registration.elementKind;
  UICollectionReusableView *v =
      [self _apxSupplementary:queue_name(UICollectionElementCategorySupplementaryView, kind, identifier) kind:kind
                   identifier:identifier at:path maker:registration._apxNib ?: (id)registration.supplementaryClass];
  if (registration.configurationHandler) registration.configurationHandler(v, kind, path);
  return v;
}

- (UICollectionReusableView *)_apxDecoration:(UICollectionViewLayoutAttributes *)a {
  id maker = _layout->_registered[a->_kind];
  if (!maker && a->_fill) maker = [ApxFillView class];
  if (!maker)
    fail(@"decoration view of kind %@ has no class or nib registered with its layout: call "
         @"-registerClass:forDecorationViewOfKind: or -registerNib:forDecorationViewOfKind:", a->_kind);
  return [self _apxTake:queue_name(a->_category, a->_kind, nil) identifier:nil kind:a->_kind attributes:a maker:maker];
}
- (UICollectionReusableView *)_apxMake:(UICollectionViewLayoutAttributes *)a {
  id<UICollectionViewDataSource> d = _dataSource;
  UICollectionReusableView *v = nil;
  UICollectionViewLayoutAttributes *outer = _making;
  _making = a;
  if (a->_category == UICollectionElementCategoryCell) {
    NSIndexPath *path = [self _apxModelPath:a->_indexPath];
    v = [d collectionView:self cellForItemAtIndexPath:path];
    if (![v isKindOfClass:[UICollectionViewCell class]])
      fail(@"the collection view's data source did not return a valid cell from "
           @"-collectionView:cellForItemAtIndexPath: for index path %@",
           path);
    if (!v->_dequeued)
      fail(@"the view returned from -collectionView:cellForItemAtIndexPath: (%@) was not retrieved by calling "
           @"-dequeueReusableCellWithReuseIdentifier:forIndexPath:", v);
    UICollectionViewCell *cell = (UICollectionViewCell *)v;
    BOOL selected = [_selection containsObject:a->_indexPath];
    if (cell.selected != selected) cell.selected = selected;
  } else if (a->_category == UICollectionElementCategoryDecorationView) {
    v = [self _apxDecoration:a];
  } else {
    if ([d respondsToSelector:@selector(collectionView:viewForSupplementaryElementOfKind:atIndexPath:)])
      v = [d collectionView:self viewForSupplementaryElementOfKind:a->_kind atIndexPath:a->_indexPath];
    if (![v isKindOfClass:[UICollectionReusableView class]])
      fail(@"the collection view's data source did not return a valid view from "
           @"-collectionView:viewForSupplementaryElementOfKind:atIndexPath: for the element kind '%@' at index path %@",
           a->_kind, a->_indexPath);
    if (!v->_dequeued)
      fail(@"the view returned from -collectionView:viewForSupplementaryElementOfKind:atIndexPath (%@) was not "
           @"retrieved by calling -dequeueReusableSupplementaryViewOfKind:withReuseIdentifier:forIndexPath:",
           v);
  }
  _making = outer;
  v->_dequeued = NO;
  _elements[[a _apxKey]] = v;
  return v;
}

// ---- Where views are ----

- (BOOL)_apxMirrors { return _layout.flipsHorizontallyInOppositeLayoutDirection && apx_right_to_left(self); }
// A section's scroll area as it is on the screen: from right to left it begins at the right, and so does its content.
- (ApxScrollArea *)_apxAreaOf:(NSInteger)section {
  ApxScrollArea *a = section >= 0 ? [_layout _apxArea:section] : nil;
  if (!a || !self._apxMirrors) return a;
  ApxScrollArea *m = [[ApxScrollArea alloc] init];
  m->_frame = a->_frame, m->_content = a->_content, m->_offset = a->_offset;
  m->_paging = a->_paging, m->_rate = a->_rate, m->_down = a->_down;
  m->_bounces = a->_bounces, m->_always = a->_always;
  m->_frame.origin.x = _layout.collectionViewContentSize.width - CGRectGetMaxX(a->_frame);
  if (a->_down) {
    m->_stops = a->_stops;
    return m;
  }
  double last = MAX(0, a->_content.width - a->_frame.size.width);
  m->_offset.x = last - a->_offset.x;
  NSMutableArray *stops = [NSMutableArray arrayWithCapacity:a->_stops.count];
  for (NSNumber *n in a->_stops) [stops addObject:@(last - n.doubleValue)];
  m->_stops = stops;
  return m;
}

- (CGPoint)_apxCentre:(UICollectionViewLayoutAttributes *)a {  // in the view that holds it
  ApxScrollArea *area = [self _apxAreaOf:a->_area];
  if (!area) return a->_center;
  return CGPointMake(a->_center.x - area->_frame.origin.x + area->_offset.x,
                     a->_center.y - area->_frame.origin.y + area->_offset.y);
}
- (UIScrollView *)_apxHost:(UICollectionViewLayoutAttributes *)a {
  ApxScrollArea *area = [self _apxAreaOf:a->_area];
  if (!area) return self;
  ApxAreaView *v = _areas[@(a->_area)];
  if (!v) {
    v = _areas[@(a->_area)] = [[ApxAreaView alloc] initWithCollection:self section:a->_area];
    [UIView performWithoutAnimation:^{ [v place:area]; }];
    [self _apxInsert:v z:0 into:self];
  }
  return v;
}
// Above everything of ours that is not higher, and so below what the app added on top.
- (void)_apxInsert:(UIView *)view z:(NSInteger)z into:(UIScrollView *)host {
  UIView *above = nil, *below = nil;
  for (UIView *s in host->_subviews.reverseObjectEnumerator) {
    if (s == view) continue;
    NSInteger other;
    if ([s isKindOfClass:[UICollectionReusableView class]] && ((UICollectionReusableView *)s)->_collection == self) {
      UICollectionViewLayoutAttributes *a = ((UICollectionReusableView *)s)->_attributes;
      if (!a) continue;  // on its way out
      other = a->_zIndex;
    } else if ([s isKindOfClass:[ApxAreaView class]]) other = 0;
    else continue;
    if (other <= z) {
      above = s;
      break;
    }
    below = s;
  }
  if (above) [host insertSubview:view aboveSubview:above];
  else if (below) [host insertSubview:view belowSubview:below];
  else {
    NSUInteger i = 0;
    for (UIView *s in host->_subviews) {
      if (s != _backgroundView && s != (UIView *)self.refreshControl) break;
      i++;
    }
    [host insertSubview:view atIndex:i];
  }
}
- (void)_apxPut:(UICollectionReusableView *)v at:(UICollectionViewLayoutAttributes *)a {
  if (_drag && v == _drag->_view) a = [self _apxDragged:a];
  UIScrollView *host = [self _apxHost:a];
  UICollectionViewLayoutAttributes *old = v->_attributes;
  if (!CGSizeEqualToSize(v.bounds.size, a->_size)) v.bounds = (CGRect){v.bounds.origin, a->_size};
  CGPoint c = [self _apxCentre:a];
  if (v->_superview && v->_superview != host)  // it keeps its place on the screen while it changes hands
    [UIView performWithoutAnimation:^{ v.center = [host convertPoint:v.center fromView:v->_superview]; }];
  if (!CGPointEqualToPoint(v.center, c)) v.center = c;
  NSInteger z = old ? old->_zIndex : 0;
  [v _apxApply:a];
  if (v->_superview != host || z != a->_zIndex) [self _apxInsert:v z:a->_zIndex into:host];
}

// ---- What is in sight ----

- (void)_apxTellGone:(UICollectionReusableView *)v key:(id)key {
  if (!v->_shown) return;
  v->_shown = NO;
  id<UICollectionViewDelegate> d = self.delegate;
  UICollectionViewLayoutAttributes *a = v->_attributes;
  if ([key isKindOfClass:[NSIndexPath class]]) {
    if ([d respondsToSelector:@selector(collectionView:didEndDisplayingCell:forItemAtIndexPath:)])
      [d collectionView:self didEndDisplayingCell:(UICollectionViewCell *)v forItemAtIndexPath:key];
  } else if (a->_category == UICollectionElementCategorySupplementaryView &&
             [d respondsToSelector:@selector(collectionView:
                                       didEndDisplayingSupplementaryView:forElementOfKind:atIndexPath:)]) {
    [d collectionView:self didEndDisplayingSupplementaryView:v forElementOfKind:a->_kind
          atIndexPath:((ApxElementKey *)key)->_path];
  }
}
- (void)_apxTellShown:(UICollectionReusableView *)v {
  if (v->_shown) return;
  v->_shown = YES;
  id<UICollectionViewDelegate> d = self.delegate;
  UICollectionViewLayoutAttributes *a = v->_attributes;
  if (a->_category == UICollectionElementCategoryCell) {
    ApxFocusShown(self, a->_indexPath);
    if ([d respondsToSelector:@selector(collectionView:willDisplayCell:forItemAtIndexPath:)])
      [d collectionView:self willDisplayCell:(UICollectionViewCell *)v
          forItemAtIndexPath:[self _apxModelPath:a->_indexPath]];
  } else if (a->_category == UICollectionElementCategorySupplementaryView &&
             [d respondsToSelector:@selector(collectionView:
                                       willDisplaySupplementaryView:forElementKind:atIndexPath:)]) {
    [d collectionView:self willDisplaySupplementaryView:v forElementKind:a->_kind atIndexPath:a->_indexPath];
  }
}
// Back to its pool. It leaves the hierarchy only when the pass is over and nobody wanted it.
- (void)_apxRecycle:(UICollectionReusableView *)v key:(id)key {
  [self _apxTellGone:v key:key];
  if ([v isKindOfClass:[UICollectionViewCell class]]) {
    UICollectionViewCell *c = (UICollectionViewCell *)v;
    ApxFocusReused(c);
    if (c == _touchedCell) _touchedCell = nil;
    if (c.highlighted) c.highlighted = NO;
    if (c.selected) c.selected = NO;
    if (c == _swiped) [self _apxCloseSwipe:NO];
  }
  v->_moving = 0;
  v->_attributes = nil;
  NSMutableArray *pool = _pool[v->_queue];
  if (!pool) pool = _pool[v->_queue] = [NSMutableArray array];
  if (![pool containsObject:v]) [pool addObject:v];
  [_idle addObject:v];
}
- (void)_apxClearIdle {
  for (UICollectionReusableView *v in _idle)
    if (!v->_attributes) [v removeFromSuperview];
  [_idle removeAllObjects];
}
// Asks a view for its size and tells the layout when it is another than the layout had in mind.
- (void)_apxFit:(UICollectionReusableView *)v at:(UICollectionViewLayoutAttributes *)a {
  if (CGSizeEqualToSize(a->_size, v->_fitted) || CGSizeEqualToSize(a->_size, v->_askedAt)) return;
  [v _apxConfigure];
  UICollectionViewLayoutAttributes *p = [v preferredLayoutAttributesFittingAttributes:[a copy]];
  v->_askedAt = a->_size;
  v->_fitted = p ? p.size : a->_size;
  if (!p || ![_layout shouldInvalidateLayoutForPreferredLayoutAttributes:p withOriginalAttributes:a]) return;
  [_layout invalidateLayoutWithContext:[_layout invalidationContextForPreferredLayoutAttributes:p
                                                                         withOriginalAttributes:a]];
}
- (void)_apxRefit:(UICollectionReusableView *)v {
  if (!v->_shown || !v->_attributes || _selfSizingInvalidation == UICollectionViewSelfSizingInvalidationDisabled)
    return;
  v->_askedAt = v->_fitted = CGSizeZero;
  if ([_layout _apxAsksViews:v->_attributes]) [self setNeedsLayout];
}
- (void)_apxShow {
  CGRect sight = self.bounds;
  NSArray<UICollectionViewLayoutAttributes *> *wanted = [self _apxAttributesIn:sight];
  unsigned stamp = ++_stamp;
  NSMutableArray<UICollectionViewLayoutAttributes *> *missing = nil;
  for (UICollectionViewLayoutAttributes *a in wanted) {
    UICollectionReusableView *v = _elements[[a _apxKey]];
    if (v) v->_stamp = stamp;
    else [missing ?: (missing = [NSMutableArray array]) addObject:a];
  }
  if (_elements.count + missing.count != wanted.count) {
    for (id key in _elements.allKeys) {
      UICollectionReusableView *v = _elements[key];
      if (v->_stamp == stamp || (_drag && v == _drag->_view)) continue;
      if (_applying) {  // it goes to its new place first
        UICollectionViewLayoutAttributes *a = [self _apxPlaceOf:key];
        v->_moving = _applyingNumber;
        if (a) [self _apxPut:v at:a];
        else v.alpha = 0;
      } else if (v->_moving) {
        UICollectionViewLayoutAttributes *a = [self _apxPlaceOf:key];
        if (a && ![a isEqual:v->_attributes]) [self _apxPut:v at:a];
      } else {
        [_elements removeObjectForKey:key];
        [self _apxRecycle:v key:key];
      }
    }
  }
  for (UICollectionViewLayoutAttributes *a in wanted) {
    UICollectionReusableView *v = _elements[[a _apxKey]];
    if (!v) continue;
    if (v->_attributes != a || a->_area >= 0) [self _apxPut:v at:a];
    if ([_layout _apxAsksViews:a]) [self _apxFit:v at:a];
  }
  for (UICollectionViewLayoutAttributes *a in missing) {
    UICollectionViewLayoutAttributes *from = _applying ? [self _apxAppearing:a] : nil;
    __block UICollectionReusableView *v = nil;
    BOOL asks = [_layout _apxAsksViews:a];
    [UIView performWithoutAnimation:^{
      v = [self _apxMake:a];
      if (asks) [self _apxFit:v at:a];
      else [self _apxTellShown:v];
      [v _apxConfigure];
      [self _apxPut:v at:from ?: a];
      if (from) [v layoutIfNeeded];
    }];
    if (from) {
      v->_moving = _applyingNumber;
      [self _apxPut:v at:a];
    }
  }
}
- (void)_apxUpdateSight {
  if (_showing || !_layout) return;
  if (!_dataSource && !_elements.count && !_stale.count) return;
  _showing = YES;
  [self _apxLoadCounts];
  for (UICollectionReusableView *v in _stale) [self _apxRecycle:v key:[v->_attributes _apxKey]];
  [_stale removeAllObjects];
  for (int pass = 0; pass < 30; pass++) {
    [self _apxValidate];
    CGRect sight = self.bounds;
    [self _apxShow];
    if (_ready && CGRectEqualToRect(sight, self.bounds)) break;
  }
  for (UICollectionReusableView *v in [_elements allValues])
    if (!v->_shown) [self _apxTellShown:v];
  [self _apxClearIdle];
  for (NSNumber *section in _areas.allKeys) {
    ApxScrollArea *area = [self _apxAreaOf:section.integerValue];
    ApxAreaView *v = _areas[section];
    if (area && CGRectIntersectsRect(area->_frame, self.bounds)) [v place:area];
    else if (!_applying && !v->_subviews.count) {
      [v removeFromSuperview];
      [_areas removeObjectForKey:section];
    }
  }
  _showing = NO;
}
- (BOOL)_apxHasRows {
  UICollectionViewLayout *l = self.collectionViewLayout;
  if ([l isKindOfClass:[UICollectionViewFlowLayout class]])
    return ((UICollectionViewFlowLayout *)l).scrollDirection == UICollectionViewScrollDirectionVertical;
  if ([l isKindOfClass:[UICollectionViewCompositionalLayout class]])
    return ((UICollectionViewCompositionalLayout *)l).configuration.scrollDirection == UICollectionViewScrollDirectionVertical;
  return NO;
}
- (BOOL)_apxSizesOwnContent {
  return YES;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  if (_backgroundView) {
    CGRect b = self.bounds;
    if (!CGRectEqualToRect(_backgroundView.frame, b)) _backgroundView.frame = b;
  }
  [self _apxUpdateSight];
  [self _apxLayoutIndex];
  if (_prefetchDataSource) [self _apxPrefetchSoon];
}
- (void)setBackgroundView:(UIView *)view {
  if (view == _backgroundView) return;
  [_backgroundView removeFromSuperview];
  _backgroundView = view;
  if (!view) return;
  view.frame = self.bounds;
  [self insertSubview:view atIndex:0];
}
- (void)_apxAreaScrolled:(NSInteger)section to:(CGPoint)offset {
  ApxScrollArea *area = [_layout _apxArea:section];
  if (area && !area->_down && self._apxMirrors)
    offset.x = MAX(0, area->_content.width - area->_frame.size.width) - offset.x;
  if (!area || CGPointEqualToPoint(area->_offset, offset)) return;
  area->_offset = offset;
  [_layout _apxAreaScrolled:section];
  if (!_ready) return;
  _queried = CGRectNull;
  [self _apxUpdateSight];
}

// ---- Asking the view ----

- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
  [self _apxValidate];
  return [self _apxPlaceOf:path];
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryElementOfKind:(NSString *)kind
                                                                        atIndexPath:(NSIndexPath *)path {
  [self _apxValidate];
  return [self _apxPlaceOf:[ApxElementKey kind:kind path:path category:UICollectionElementCategorySupplementaryView]];
}
- (NSIndexPath *)indexPathForItemAtPoint:(CGPoint)point {
  [self _apxValidate];
  NSArray *all = [self _apxAttributesIn:CGRectMake(point.x - 0.5, point.y - 0.5, 1, 1)];
  UICollectionViewLayoutAttributes *best = nil;
  for (UICollectionViewLayoutAttributes *a in all)
    if (a->_category == UICollectionElementCategoryCell && CGRectContainsPoint(a.frame, point) &&
        (!best || a->_zIndex >= best->_zIndex))
      best = a;
  return best ? best->_indexPath : nil;
}
- (NSIndexPath *)indexPathForCell:(UICollectionViewCell *)cell {
  UICollectionViewLayoutAttributes *a = cell ? ((UICollectionReusableView *)cell)->_attributes : nil;
  return a && a->_category == UICollectionElementCategoryCell && _elements[a->_indexPath] == cell ? a->_indexPath : nil;
}
- (NSIndexPath *)indexPathForSupplementaryView:(UICollectionReusableView *)view {
  UICollectionViewLayoutAttributes *a = view ? view->_attributes : nil;
  return a && a->_category == UICollectionElementCategorySupplementaryView && _elements[[a _apxKey]] == view
             ? a->_indexPath
             : nil;
}
- (UICollectionViewCell *)cellForItemAtIndexPath:(NSIndexPath *)path {
  return path ? (UICollectionViewCell *)_elements[path] : nil;
}
- (NSArray<NSIndexPath *> *)indexPathsForVisibleItems {
  NSMutableArray *paths = [NSMutableArray array];
  for (id key in _elements)
    if ([key isKindOfClass:[NSIndexPath class]]) [paths addObject:key];
  return [paths sortedArrayUsingSelector:@selector(compare:)];
}
- (NSArray<UICollectionViewCell *> *)visibleCells {
  NSMutableArray *cells = [NSMutableArray array];
  for (NSIndexPath *p in self.indexPathsForVisibleItems) [cells addObject:_elements[p]];
  return cells;
}
- (UICollectionReusableView *)supplementaryViewForElementKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
  if (!kind || !path) return nil;
  UICollectionReusableView *v =
      _elements[[ApxElementKey kind:kind path:path category:UICollectionElementCategorySupplementaryView]];
  if (v || path.length != 1) return v;
  // A header of a whole compositional layout: see -_apxGlobalPath: there.
  path = [NSIndexPath indexPathForItem:0 inSection:0];
  return _elements[[ApxElementKey kind:kind path:path category:UICollectionElementCategorySupplementaryView]];
}
- (NSArray<NSIndexPath *> *)indexPathsForVisibleSupplementaryElementsOfKind:(NSString *)kind {
  NSMutableArray *paths = [NSMutableArray array];
  for (id key in _elements) {
    if ([key isKindOfClass:[NSIndexPath class]]) continue;
    ApxElementKey *k = key;
    if (k->_category == UICollectionElementCategorySupplementaryView && [k->_kind isEqualToString:kind])
      [paths addObject:k->_path];
  }
  return [paths sortedArrayUsingSelector:@selector(compare:)];
}
- (NSArray<UICollectionReusableView *> *)visibleSupplementaryViewsOfKind:(NSString *)kind {
  NSMutableArray *views = [NSMutableArray array];
  for (NSIndexPath *p in [self indexPathsForVisibleSupplementaryElementsOfKind:kind])
    [views addObject:[self supplementaryViewForElementKind:kind atIndexPath:p]];
  return views;
}

// ---- Scrolling to an item ----

static double to_place(double low, double high, double start, double end, double now,
                       int where) {  // 1 start 2 middle 3 end
  double room = high - low;
  if (where == 1) return now + start - low;
  if (where == 2) return now + (start + end) / 2 - (low + room / 2);
  if (where == 3) return now + end - high;
  if (start < low) return now + start - low;
  if (end > high) return now + MIN(end - high, start - low);
  return now;
}
- (void)scrollToItemAtIndexPath:(NSIndexPath *)path atScrollPosition:(UICollectionViewScrollPosition)position
                       animated:(BOOL)animated {
  [self _apxLoadCounts];
  if (path && path.length == 2 && path.item == NSNotFound) return;
  if (![self _apxHasItem:path])
    fail(@"Attempted to scroll the collection view to an out-of-bounds item (%ld) when there are only %ld items in "
         @"section %ld. Collection view: %@.",
         (long)path.item, (long)(path.section < (NSInteger)_counts.count ? _counts[path.section].integerValue : 0),
         (long)path.section, self);
  int down = position & UICollectionViewScrollPositionTop                  ? 1
             : position & UICollectionViewScrollPositionCenteredVertically ? 2
             : position & UICollectionViewScrollPositionBottom             ? 3
                                                                           : 0;
  int across = position & UICollectionViewScrollPositionLeft                    ? 1
               : position & UICollectionViewScrollPositionCenteredHorizontally ? 2
               : position & UICollectionViewScrollPositionRight                ? 3
                                                                               : 0;
  // Cells on the way may turn out to have other sizes than the layout thought.
  for (int turn = 0; turn < 4; turn++) {
    [self _apxValidate];
    UICollectionViewLayoutAttributes *a = [self _apxPlaceOf:path];
    if (!a) return;
    CGRect f = a.frame, sight = UIEdgeInsetsInsetRect(self.bounds, self.adjustedContentInset);
    ApxScrollArea *area = [self _apxAreaOf:a->_area];
    if (area) {
      CGRect r = area->_frame;
      CGPoint o = area->_offset;
      if (area->_down)
        o.y = to_place(CGRectGetMinY(r), CGRectGetMaxY(r), CGRectGetMinY(f), CGRectGetMaxY(f), o.y, down);
      else o.x = to_place(CGRectGetMinX(r), CGRectGetMaxX(r), CGRectGetMinX(f), CGRectGetMaxX(f), o.x, across);
      o.x = MIN(MAX(0, o.x), MAX(0, area->_content.width - r.size.width));
      o.y = MIN(MAX(0, o.y), MAX(0, area->_content.height - r.size.height));
      ApxAreaView *v = _areas[@(a->_area)];
      if (v) [v setContentOffset:o animated:animated];
      else [self _apxAreaScrolled:a->_area to:o];
      f = area->_down ? CGRectMake(f.origin.x, r.origin.y, f.size.width, r.size.height)
                      : CGRectMake(r.origin.x, f.origin.y, r.size.width, f.size.height);
    }
    CGPoint p = self.contentOffset, was = p;
    p.x = to_place(CGRectGetMinX(sight), CGRectGetMaxX(sight), CGRectGetMinX(f), CGRectGetMaxX(f), p.x,
                   area ? 0 : across);
    p.y = to_place(CGRectGetMinY(sight), CGRectGetMaxY(sight), CGRectGetMinY(f), CGRectGetMaxY(f), p.y,
                   area && area->_down ? 0 : down);
    UIEdgeInsets i = self.adjustedContentInset;
    CGSize c = self.contentSize, b = self.bounds.size;
    p.x = MAX(-i.left, MIN(p.x, c.width + i.right - b.width));
    p.y = MAX(-i.top, MIN(p.y, c.height + i.bottom - b.height));
    if (CGPointEqualToPoint(p, was)) return;
    [self setContentOffset:p animated:animated];
    if (animated || ![_layout _apxAsksViews:a]) return;
    [self _apxUpdateSight];
  }
}

// ---- Prefetching ----

- (void)_apxPrefetchSoon {
  if (_prefetchPending || !_prefetchingEnabled) return;
  _prefetchPending = YES;
  __weak UICollectionView *weak = self;
  dispatch_async(dispatch_get_main_queue(), ^{ [weak _apxPrefetch]; });
}
- (void)_apxPrefetch {
  _prefetchPending = NO;
  id<UICollectionViewDataSourcePrefetching> d = _prefetchDataSource;
  if (!d || !_prefetchingEnabled || !_ready || !self.window) return;
  CGRect b = self.bounds;
  CGSize content = self.contentSize;
  CGPoint moved = CGPointMake(b.origin.x - _prefetchedAt.x, b.origin.y - _prefetchedAt.y);
  _prefetchedAt = b.origin;
  BOOL across = content.width > b.size.width + 1 && content.height <= b.size.height + 1;
  // One screen further the way it went.
  if (across) b.origin.x += (moved.x < 0 ? -1 : 1) * b.size.width;
  else b.origin.y += (moved.y < 0 ? -1 : 1) * b.size.height;
  NSMutableSet *near = [NSMutableSet set];
  for (UICollectionViewLayoutAttributes *a in [_layout layoutAttributesForElementsInRect:b])
    if (a->_category == UICollectionElementCategoryCell && CGRectIntersectsRect(a.frame, b) &&
        !_elements[a->_indexPath])
      [near addObject:a->_indexPath];
  NSMutableArray *new = [NSMutableArray array], *gone = [NSMutableArray array];
  for (NSIndexPath *p in near)
    if (![_prefetched containsObject:p]) [new addObject:p];
  for (NSIndexPath *p in _prefetched)
    if (![near containsObject:p] && !_elements[p]) [gone addObject:p];
  _prefetched = near;
  BOOL back = across ? moved.x < 0 : moved.y < 0;
  [new sortUsingComparator:^NSComparisonResult(NSIndexPath *p, NSIndexPath *q) {
    return back ? [q compare:p] : [p compare:q];
  }];
  if (new.count) [d collectionView:self prefetchItemsAtIndexPaths:new];
  if (gone.count && [d respondsToSelector:@selector(collectionView:cancelPrefetchingForItemsAtIndexPaths:)])
    [d collectionView:self cancelPrefetchingForItemsAtIndexPaths:gone];
}

// ---- Updates ----

- (ApxListUpdates *)_apxNewUpdates {
  return [[ApxListUpdates alloc] initWithOwner:self noun:@"item" view:@"collection view"];
}
- (BOOL)hasUncommittedUpdates { return _updates != nil || _holding; }
// Where everything is now, in sight and around it, for what an update brings in from there.
- (void)_apxRememberPlaces {
  _before = [NSMutableDictionary dictionary];
  if (_ready && self.window) {
    CGRect b = self.bounds;
    for (UICollectionViewLayoutAttributes *a in
         [_layout layoutAttributesForElementsInRect:CGRectInset(b, -b.size.width / 2, -b.size.height)])
      _before[[a _apxKey]] = [self _apxTurned:a];
  }
  for (id key in _elements) _before[key] = ((UICollectionReusableView *)_elements[key])->_attributes;
}
- (void)performBatchUpdates:(void(NS_NOESCAPE ^)(void))updates completion:(void (^)(BOOL))completion {
  BOOL outer = !_updates;
  if (outer) {
    [self _apxLoadCounts];
    [self _apxRememberPlaces];
    _updates = [self _apxNewUpdates];
    _completions = [NSMutableArray array];
    _reconfigureLater = [NSMutableArray array];
    _reloadedInUpdate = NO;
  }
  if (completion) [_completions addObject:[completion copy]];
  if (updates) updates();
  if (!outer) return;
  ApxListUpdates *u = _updates;
  NSArray *done = _completions, *again = _reconfigureLater;
  _updates = nil, _completions = nil, _reconfigureLater = nil;
  if (_reloadedInUpdate) {
    [self layoutIfNeeded];
    for (void (^block)(BOOL) in done) block(YES);
    return;
  }
  NSArray *was = _counts;
  _counts = nil;
  [self _apxLoadCounts];
  [u resolveFrom:was to:_counts];
  [_holding changed:u];
  NSMutableArray *now = [NSMutableArray array];
  for (NSIndexPath *p in again) {
    NSIndexPath *q = [u reloads:p] ? nil : [u pathAfter:p];
    if (q) [now addObject:q];
  }
  again = now;
  [self _apxApply:u animated:YES reconfigure:again completion:^(BOOL finished) {
    for (void (^block)(BOOL) in done) block(finished);
  }];
}
- (id)_apxKey:(id)key after:(ApxListUpdates *)u of:(UICollectionReusableView *)v {
  if ([key isKindOfClass:[NSIndexPath class]]) return [u reloads:key] ? nil : [u pathAfter:key];
  ApxElementKey *k = key;
  if (k->_path.length < 2) return k;
  if (v && v->_attributes && v->_attributes->_ofItem) {
    NSIndexPath *p = [u reloads:k->_path] ? nil : [u pathAfter:k->_path];
    return p ? [ApxElementKey kind:k->_kind path:p category:k->_category] : nil;
  }
  NSInteger s = [u sectionAfter:k->_path.section];
  if (s == NSNotFound || [u reloadsSection:k->_path.section]) return nil;
  if (s == k->_path.section) return k;
  return [ApxElementKey kind:k->_kind
                        path:[NSIndexPath indexPathForItem:k->_path.item inSection:s]
                    category:k->_category];
}
- (void)_apxApply:(ApxListUpdates *)u animated:(BOOL)animated reconfigure:(NSArray<NSIndexPath *> *)again
       completion:(void (^)(BOOL))completion {
  CGSize size = self.bounds.size;
  animated = animated && self.window && [UIView areAnimationsEnabled] && size.width > 0 && size.height > 0;
  unsigned number = ++_updateNumber;
  if (!u.empty) {
    NSMutableArray *selection = [NSMutableArray array];
    for (NSIndexPath *p in _selection) {
      NSIndexPath *q = [u reloads:p] ? nil : [u pathAfter:p];
      if (q) [selection addObject:q];
    }
    _selection = selection;
    _prefetched = nil;
    [_layout _apxDataChanged:u];
    UICollectionViewLayoutInvalidationContext *c = [[[[_layout class] invalidationContextClass] alloc] init];
    c->_counts = YES;
    [_layout invalidateLayoutWithContext:c];
  }
  if (!_layout) return completion(YES);
  NSMutableArray<UICollectionViewUpdateItem *> *items = [NSMutableArray array];
  [u eachItem:^(NSIndexPath *before, NSIndexPath *after, NSInteger action) {
    UICollectionViewUpdateItem *i = [[UICollectionViewUpdateItem alloc] init];
    i->_before = before, i->_after = after, i->_action = action;
    [items addObject:i];
  }];
  ApxListUpdates *outer = _applying;
  _applying = u;
  _applyingNumber = number;
  if (!_ready) [self _apxPrepare];
  [_layout prepareForCollectionViewUpdates:items];

  NSMutableDictionary *now = [NSMutableDictionary dictionary];
  NSMutableArray *leaving = [NSMutableArray array], *leavingKeys = [NSMutableArray array];
  for (id key in _elements) {
    UICollectionReusableView *v = _elements[key];
    id next = [self _apxKey:key after:u of:v];
    if (next && !now[next]) now[next] = v;
    else [leaving addObject:v], [leavingKeys addObject:key];
  }
  _elements = now;
  _arriving = [NSMutableDictionary dictionary];
  for (id key in _before) {
    id next = [self _apxKey:key after:u of:nil];
    if (next) _arriving[next] = _before[key];
  }

  CGSize content = [_layout collectionViewContentSize];
  UIEdgeInsets in = self.adjustedContentInset;
  CGPoint p = self.contentOffset, was = p;
  if (!self.dragging && !self.decelerating) {
    p.x = MAX(MIN(p.x, content.width + in.right - size.width), MIN(p.x, -in.left));
    p.y = MAX(MIN(p.y, content.height + in.bottom - size.height), MIN(p.y, -in.top));
    id<UICollectionViewDelegate> d = self.delegate;
    p = [d respondsToSelector:@selector(collectionView:targetContentOffsetForProposedContentOffset:)]
            ? [d collectionView:self targetContentOffsetForProposedContentOffset:p]
            : [_layout targetContentOffsetForProposedContentOffset:p];
  }
  void (^changes)(void) = ^{
    if (!CGPointEqualToPoint(p, was)) [self _apxSetOffset:p];
    self.contentSize = content;
    [self _apxUpdateSight];
    [leaving enumerateObjectsUsingBlock:^(UICollectionReusableView *v, NSUInteger i, BOOL *stop) {
      UICollectionViewLayoutAttributes *a = [self _apxDisappearing:leavingKeys[i]] ?: [v->_attributes copy];
      if (!animated) return;
      [self _apxPut:v at:a];
      v.alpha = a->_alpha;
    }];
    [self->_layout finalizeCollectionViewUpdates];
  };
  void (^after)(BOOL) = ^(BOOL finished) {
    [leaving enumerateObjectsUsingBlock:^(UICollectionReusableView *v, NSUInteger i, BOOL *stop) {
      [self _apxRecycle:v key:leavingKeys[i]];
    }];
    for (id key in self->_elements) {
      UICollectionReusableView *v = self->_elements[key];
      if (v->_moving == number) v->_moving = 0;
    }
    [self _apxClearIdle];
    [self setNeedsLayout];
    completion(finished);
  };
  if (animated) {
    [UIView animateWithDuration:0.3 delay:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:changes completion:after];
  } else {
    [UIView performWithoutAnimation:changes];
  }
  _applying = outer;
  _before = nil;
  if (again.count) [self _apxReconfigure:again];
  if (!animated) after(YES);
}
// The attributes that a new element comes from, and a leaving one goes to. The layout decides; what it answers unless
// it is overridden is _apxInitial and _apxFinal below.
- (UICollectionViewLayoutAttributes *)_apxAppearing:(UICollectionViewLayoutAttributes *)a {
  if (a->_category == UICollectionElementCategoryCell)
    return [_layout initialLayoutAttributesForAppearingItemAtIndexPath:a->_indexPath];
  if (a->_category == UICollectionElementCategorySupplementaryView)
    return [_layout initialLayoutAttributesForAppearingSupplementaryElementOfKind:a->_kind atIndexPath:a->_indexPath];
  return [_layout initialLayoutAttributesForAppearingDecorationElementOfKind:a->_kind atIndexPath:a->_indexPath];
}
- (UICollectionViewLayoutAttributes *)_apxDisappearing:(id)key {
  if ([key isKindOfClass:[NSIndexPath class]]) return [_layout finalLayoutAttributesForDisappearingItemAtIndexPath:key];
  ApxElementKey *k = key;
  if (k->_category == UICollectionElementCategorySupplementaryView)
    return [_layout finalLayoutAttributesForDisappearingSupplementaryElementOfKind:k->_kind atIndexPath:k->_path];
  return [_layout finalLayoutAttributesForDisappearingDecorationElementOfKind:k->_kind atIndexPath:k->_path];
}
- (UICollectionViewLayoutAttributes *)_apxInitial:(UICollectionElementCategory)category kind:(NSString *)kind
                                               at:(NSIndexPath *)path {
  id key =
      category == UICollectionElementCategoryCell ? path : (id)[ApxElementKey kind:kind path:path category:category];
  UICollectionViewLayoutAttributes *now = [self _apxPlaceOf:key], *was = _arriving[key];
  if (was) {
    was = [was copy];
    was->_indexPath = path;
    was->_area = now ? now->_area : -1;
    return was;
  }
  now = [now copy];
  now->_alpha = 0;
  return now;
}
- (UICollectionViewLayoutAttributes *)_apxFinal:(UICollectionElementCategory)category kind:(NSString *)kind
                                             at:(NSIndexPath *)path {
  id key =
      category == UICollectionElementCategoryCell ? path : (id)[ApxElementKey kind:kind path:path category:category];
  UICollectionViewLayoutAttributes *was = [_before[key] copy];
  id next = _applying ? [self _apxKey:key after:_applying of:nil] : nil;
  UICollectionViewLayoutAttributes *now = next ? [[self _apxPlaceOf:next] copy] : nil;
  if (now) return now;
  if (was) was->_alpha = 0;
  return was;
}

- (void)_apxSingly:(void (^)(void))update { [self performBatchUpdates:update completion:nil]; }
- (void)insertSections:(NSIndexSet *)s { [self _apxSingly:^{ [self->_updates insertSections:s]; }]; }
- (void)deleteSections:(NSIndexSet *)s { [self _apxSingly:^{ [self->_updates deleteSections:s]; }]; }
- (void)reloadSections:(NSIndexSet *)s { [self _apxSingly:^{ [self->_updates reloadSections:s]; }]; }
- (void)moveSection:(NSInteger)a toSection:(NSInteger)b { [self _apxSingly:^{ [self->_updates moveSection:a to:b]; }]; }
- (void)insertItemsAtIndexPaths:(NSArray<NSIndexPath *> *)p { [self _apxSingly:^{ [self->_updates insertItems:p]; }]; }
- (void)deleteItemsAtIndexPaths:(NSArray<NSIndexPath *> *)p { [self _apxSingly:^{ [self->_updates deleteItems:p]; }]; }
- (void)reloadItemsAtIndexPaths:(NSArray<NSIndexPath *> *)p { [self _apxSingly:^{ [self->_updates reloadItems:p]; }]; }
- (void)moveItemAtIndexPath:(NSIndexPath *)a toIndexPath:(NSIndexPath *)b {
  [self _apxSingly:^{ [self->_updates moveItem:a to:b]; }];
}
- (void)reconfigureItemsAtIndexPaths:(NSArray<NSIndexPath *> *)paths {
  if (_updates) [_reconfigureLater addObjectsFromArray:paths];
  else [self _apxReconfigure:paths];
}
- (void)_apxReconfigure:(NSArray<NSIndexPath *> *)paths {
  for (NSIndexPath *p in paths) {
    if (![self _apxHasItem:p])
      fail(@"attempted to reconfigure an item at an index path that does not exist: %@", p);
    UICollectionReusableView *v = _elements[p];
    if (!v) continue;
    _reconfiguring = p;
    UICollectionViewCell *cell = [_dataSource collectionView:self cellForItemAtIndexPath:p];
    _reconfiguring = nil;
    if (cell != (id)v)
      fail(@"the cell returned for a reconfigured item (%@) is not the existing cell (%@)", cell, v);
    v->_dequeued = NO;
    [self _apxRefit:v];
  }
}

// ---- Another layout ----

- (void)setCollectionViewLayout:(UICollectionViewLayout *)layout { [self setCollectionViewLayout:layout animated:NO]; }
- (void)setCollectionViewLayout:(UICollectionViewLayout *)layout animated:(BOOL)animated {
  [self setCollectionViewLayout:layout animated:animated completion:nil];
}
- (void)setCollectionViewLayout:(UICollectionViewLayout *)layout
                       animated:(BOOL)animated
                     completion:(void (^)(BOOL))completion {
  if (!layout) fail(@"UICollectionView must have a non-nil layout");
  UICollectionViewLayout *old = _layout;
  if (layout == old) {
    if (completion) completion(YES);
    return;
  }
  if (!_elements.count) {
    [self _apxAttach:layout];
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(YES); });
    return;
  }
  [old prepareForTransitionToLayout:layout];
  [self _apxRememberPlaces];
  [self _apxAttach:layout];
  [layout prepareForTransitionFromLayout:old];
  for (id key in _elements) [_elements[key] willTransitionFromLayout:old toLayout:layout];
  ApxListUpdates *same = [self _apxNewUpdates];
  [same resolveFrom:_counts to:_counts];
  NSArray *views = _elements.allValues;
  [self _apxApply:same animated:animated reconfigure:nil completion:^(BOOL finished) {
    for (UICollectionReusableView *v in views) [v didTransitionFromLayout:old toLayout:layout];
    [old finalizeLayoutTransition];
    [layout finalizeLayoutTransition];
    if (completion) completion(finished);
  }];
}
@end

// ---- Registrations ----

static NSString *new_identifier(void) {
  static unsigned long n;
  return [NSString stringWithFormat:@"registration-%lu", ++n];
}
@implementation UICollectionViewCellRegistration
+ (instancetype)_apxClass:(Class)c
                      nib:(UINib *)nib
                  handler:(UICollectionViewCellRegistrationConfigurationHandler)handler {
  UICollectionViewCellRegistration *r = [[self alloc] init];
  r->_cellClass = c, r->_cellNib = nib, r->_configurationHandler = [handler copy];
  r->__apxIdentifier = new_identifier();
  return r;
}
+ (instancetype)registrationWithCellClass:(Class)c
                     configurationHandler:(UICollectionViewCellRegistrationConfigurationHandler)handler {
  return [self _apxClass:c nib:nil handler:handler];
}
+ (instancetype)registrationWithCellNib:(UINib *)nib
                   configurationHandler:(UICollectionViewCellRegistrationConfigurationHandler)handler {
  return [self _apxClass:nil nib:nib handler:handler];
}
@end
@implementation UICollectionViewSupplementaryRegistration
+ (instancetype)_apxClass:(Class)c nib:(UINib *)nib kind:(NSString *)kind
                  handler:(UICollectionViewSupplementaryRegistrationConfigurationHandler)handler {
  UICollectionViewSupplementaryRegistration *r = [[self alloc] init];
  r->_supplementaryClass = c, r->_supplementaryNib = nib, r->_elementKind = [kind copy];
  r->_configurationHandler = [handler copy];
  r->__apxIdentifier = new_identifier();
  return r;
}
+ (instancetype)registrationWithSupplementaryClass:(Class)c
                                       elementKind:(NSString *)kind
                              configurationHandler:
                                  (UICollectionViewSupplementaryRegistrationConfigurationHandler)handler {
  return [self _apxClass:c nib:nil kind:kind handler:handler];
}
+ (instancetype)registrationWithSupplementaryNib:(UINib *)nib
                                     elementKind:(NSString *)kind
                            configurationHandler:
                                (UICollectionViewSupplementaryRegistrationConfigurationHandler)handler {
  return [self _apxClass:nil nib:nib kind:kind handler:handler];
}
- (UINib *)_apxNib { return _supplementaryNib; }
@end

@implementation ApxFillView
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)a {
  self.backgroundColor = a->_fill;
  self.userInteractionEnabled = NO;
}
@end

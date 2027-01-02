// Rows, sections and their places; which cells are on the screen; selection and updates. Editing is in TableEditing.m.
//
// Heights that are not known yet (self-sizing cells, estimates of the delegate) are estimated, and become known when a
// row is shown for the first time.
#import "Table_Private.h"
#import "../drag/Placeholders_Private.h"
#import "VC_Private.h"
#include <stdlib.h>

const CGFloat UITableViewAutomaticDimension = -1;
NSString *const UITableViewIndexSearch = @"{search}";
NSNotificationName const UITableViewSelectionDidChangeNotification = @"UITableViewSelectionDidChangeNotification";

static const double kTopPadding = 22;  // above plain section headers since iOS 15

@implementation ApxTableSection
- (instancetype)initWithRows:(NSInteger)n {
  if ((self = [super init])) {
    rows = MAX(0, n);
    heights = calloc(rows + 1, sizeof *heights);
    tops = calloc(rows + 1, sizeof *tops);
    known = calloc(rows + 1, sizeof *known);
  }
  return self;
}
- (void)dealloc {
  free(heights), free(tops), free(known);
}
@end

@implementation UITableView
@synthesize tableHeaderView = _tableHeaderView, tableFooterView = _tableFooterView, backgroundView = _backgroundView,
            dataSource = _dataSource, separatorInset = _separatorInset, separatorColor = _separatorColor;
@dynamic delegate;

- (void)_apxSetUp:(UITableViewStyle)style {
  _style = style;
  _sections = [NSMutableArray array];
  _cells = [NSMutableDictionary dictionary], _ready = [NSMutableDictionary dictionary];
  _pool = [NSMutableDictionary dictionary], _headerPool = [NSMutableDictionary dictionary];
  _registered = [NSMutableDictionary dictionary], _registeredHeaders = [NSMutableDictionary dictionary];
  _titlePool = [NSMutableArray array];
  _selection = [NSMutableArray array];
  _rowHeight = _sectionHeaderHeight = _sectionFooterHeight = UITableViewAutomaticDimension;
  _estimatedRowHeight = _estimatedSectionHeaderHeight = _estimatedSectionFooterHeight = UITableViewAutomaticDimension;
  _selfSizingInvalidation = UITableViewSelfSizingInvalidationEnabled;
  _sectionHeaderTopPadding = UITableViewAutomaticDimension;
  _separatorInset = UIEdgeInsetsMake(0, -1, 0, 0);
  _separatorStyle = UITableViewCellSeparatorStyleSingleLine;
  _allowsSelection = _allowsFocus = _insetsContentViewsToSafeArea = _prefetchingEnabled = YES;
  self.alwaysBounceVertical = YES;
  [super setBackgroundColor:style == UITableViewStylePlain ? UIColor.systemBackgroundColor
                                                           : UIColor.systemGroupedBackgroundColor];
  [self _apxSetUpEditing];
}
- (instancetype)initWithFrame:(CGRect)frame style:(UITableViewStyle)style {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp:style];
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame style:UITableViewStylePlain]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    UIColor *color = self.backgroundColor;
    [self _apxSetUp:[c decodeIntegerForKey:@"UIStyle"]];
    if (color) self.backgroundColor = color;
    if ([c containsValueForKey:@"UIRowHeight"]) _rowHeight = [c decodeDoubleForKey:@"UIRowHeight"];
    if ([c containsValueForKey:@"UISectionHeaderHeight"])
      _sectionHeaderHeight = [c decodeDoubleForKey:@"UISectionHeaderHeight"];
    if ([c containsValueForKey:@"UISectionFooterHeight"])
      _sectionFooterHeight = [c decodeDoubleForKey:@"UISectionFooterHeight"];
    if ([c containsValueForKey:@"UISeparatorStyle"]) _separatorStyle = [c decodeIntegerForKey:@"UISeparatorStyle"];
    if ([c containsValueForKey:@"UIAllowsSelection"]) _allowsSelection = [c decodeBoolForKey:@"UIAllowsSelection"];
    _allowsMultipleSelection = [c decodeBoolForKey:@"UIAllowsMultipleSelection"];
    UIView *header = [c decodeObjectForKey:@"UITableHeaderView"], *footer = [c decodeObjectForKey:@"UITableFooterView"];
    if (header) self.tableHeaderView = header;
    if (footer) self.tableFooterView = footer;
    if ([c containsValueForKey:@"UIEstimatedRowHeight"])
      _estimatedRowHeight = [c decodeDoubleForKey:@"UIEstimatedRowHeight"];
    if ([c containsValueForKey:@"UISeparatorInset"]) _separatorInset = [c decodeUIEdgeInsetsForKey:@"UISeparatorInset"];
    UIColor *lines = [c decodeObjectForKey:@"UISeparatorColor"];
    if (lines) self.separatorColor = lines;
    apx_nib_decode_prototypes(self, c);
  }
  return self;
}

// ---- Settings ----

- (void)_apxHeightsChanged {
  _loaded = NO;
  _rowsDirty = YES;
  [self setNeedsLayout];
}
- (void)setDataSource:(id<UITableViewDataSource>)source {
  if (source == _dataSource) return;
  _dataSource = source;
  [self _apxHeightsChanged];
}
- (void)_apxHold:(ApxHolders *)holders source:(id)source { _holding = holders, _dataSource = source; }
- (id)_apxSource { return _dataSource; }
- (id<UITableViewDelegate>)delegate { return (id<UITableViewDelegate>)super.delegate; }
- (void)setDelegate:(id<UITableViewDelegate>)delegate {
  if (delegate == self.delegate) return;
  [super setDelegate:delegate];
  [self _apxSetUpMenus];
  [self _apxHeightsChanged];
}
#define HEIGHT(setter, ivar)          \
  -(void)setter : (CGFloat)value {    \
    if (value == ivar) return;        \
    ivar = value;                     \
    [self _apxHeightsChanged];        \
  }
HEIGHT(setRowHeight, _rowHeight)
HEIGHT(setSectionHeaderHeight, _sectionHeaderHeight)
HEIGHT(setSectionFooterHeight, _sectionFooterHeight)
HEIGHT(setEstimatedRowHeight, _estimatedRowHeight)
HEIGHT(setEstimatedSectionHeaderHeight, _estimatedSectionHeaderHeight)
HEIGHT(setEstimatedSectionFooterHeight, _estimatedSectionFooterHeight)
HEIGHT(setSectionHeaderTopPadding, _sectionHeaderTopPadding)
- (void)_apxRestyle {
  _dressAll = YES;
  [self setNeedsLayout];
}
- (void)setSeparatorStyle:(UITableViewCellSeparatorStyle)style {
  _separatorStyle = style;
  [self _apxRestyle];
}
- (void)setSeparatorColor:(UIColor *)color {
  _separatorColor = color;
  [self _apxRestyle];
}
- (UIColor *)separatorColor { return _separatorColor ?: UIColor.separatorColor; }
- (void)setSeparatorInset:(UIEdgeInsets)inset {
  _separatorInset = inset;
  [self _apxRestyle];
}
- (UIEdgeInsets)separatorInset {
  UIEdgeInsets i = _separatorInset;
  if (i.left < 0) i.left = [self _apxMargin];
  return i;
}
- (void)setInsetsContentViewsToSafeArea:(BOOL)insets {
  _insetsContentViewsToSafeArea = insets;
  [self _apxRestyle];
}
- (void)setBackgroundView:(UIView *)view {
  if (view == _backgroundView) return;
  [_backgroundView removeFromSuperview];
  _backgroundView = view;
  if (view) [self insertSubview:view atIndex:0];
  [self setNeedsLayout];
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [self _apxRestyle];
}
- (void)setTableHeaderView:(UIView *)view {
  if (view != _tableHeaderView) [_tableHeaderView removeFromSuperview];
  _tableHeaderView = view;
  [self _apxAccessoryChanged:view];
}
- (void)setTableFooterView:(UIView *)view {
  if (view != _tableFooterView) [_tableFooterView removeFromSuperview];
  _tableFooterView = view;
  [self _apxAccessoryChanged:view];
}
- (void)_apxAccessoryChanged:(UIView *)view {
  if (view) [self addSubview:view];
  if (_loaded && _style != UITableViewStylePlain && _sections.count) [self _apxHeightsChanged];  // the first gap
  _placed = NO;
  if (_loaded) [self _apxPlace];
  [self setNeedsLayout];
}

// ---- Counts and heights ----

- (double)_apxMargin { return apx_side_margin(self.bounds.size.width); }
// What the content views of rows, headers and footers leave free at the sides.
- (UIEdgeInsets)_apxContentSafe {
  if (!_insetsContentViewsToSafeArea || _style == UITableViewStyleInsetGrouped) return UIEdgeInsetsZero;
  UIEdgeInsets s = self.safeAreaInsets;
  return UIEdgeInsetsMake(0, s.left, 0, s.right);
}
- (double)_apxSide {  // how far rows are from the sides
  if (_style != UITableViewStyleInsetGrouped) return 0;
  UIEdgeInsets s = self.safeAreaInsets;
  return MAX(s.left, s.right) + [self _apxMargin];
}
- (double)_apxRowWidth { return MAX(0, self.bounds.size.width - 2 * [self _apxSide]); }
- (BOOL)_apxHas:(NSIndexPath *)p {
  return p && p.section >= 0 && p.section < (NSInteger)_sections.count && p.row >= 0 &&
         p.row < _sections[p.section]->rows;
}
static NSArray<NSNumber *> *counts(UITableView *t) {
  id<UITableViewDataSource> d = t->_dataSource;
  if (!d) return @[];
  NSInteger n = [d respondsToSelector:@selector(numberOfSectionsInTableView:)] ? [d numberOfSectionsInTableView:t] : 1;
  NSMutableArray *all = [NSMutableArray array];
  for (NSInteger i = 0; i < n; i++) [all addObject:@([d tableView:t numberOfRowsInSection:i])];
  return all;
}
- (void)_apxLoadIfNeeded {
  if (_loaded) return;
  _loaded = YES;
  [self _apxTake:counts(self)];
}
- (void)_apxTake:(NSArray<NSNumber *> *)now {
  for (ApxTableSection *s in _sections) [self _apxDropHeadersOf:s];
  [_sections removeAllObjects];
  for (NSNumber *n in now) [_sections addObject:[[ApxTableSection alloc] initWithRows:n.integerValue]];
  for (NSUInteger i = 0; i < _sections.count; i++) [self _apxFill:i];
  _placed = NO;
}
- (void)_apxFill:(NSInteger)i {
  ApxTableSection *s = _sections[i];
  id<UITableViewDelegate> d = self.delegate;
  BOOL asks = [d respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)];
  BOOL guesses = [d respondsToSelector:@selector(tableView:estimatedHeightForRowAtIndexPath:)];
  double guess = _estimatedRowHeight > 0 ? _estimatedRowHeight : 44;
  for (NSInteger r = 0; r < s->rows; r++) {
    NSIndexPath *p = asks || guesses ? [NSIndexPath indexPathForRow:r inSection:i] : nil;
    double h = -1;
    if (asks && !guesses && _estimatedRowHeight <= 0) h = [d tableView:self heightForRowAtIndexPath:p];
    else if (!asks && _rowHeight >= 0) h = _rowHeight;
    s->known[r] = h >= 0;
    if (h < 0 && guesses) h = [d tableView:self estimatedHeightForRowAtIndexPath:p];
    s->heights[r] = h >= 0 ? h : guess;
  }
  s->header = [self _apxHeightOf:i footer:NO known:&s->headerKnown];
  s->footer = [self _apxHeightOf:i footer:YES known:&s->footerKnown];
}
- (NSString *)_apxTitle:(NSInteger)i footer:(BOOL)footer {
  id<UITableViewDataSource> d = _dataSource;
  if (footer) return [d respondsToSelector:@selector(tableView:titleForFooterInSection:)]
                         ? [d tableView:self titleForFooterInSection:i] : nil;
  return [d respondsToSelector:@selector(tableView:titleForHeaderInSection:)]
             ? [d tableView:self titleForHeaderInSection:i] : nil;
}
// The room a grouped section has above or below without any text.
- (double)_apxGap:(NSInteger)i footer:(BOOL)footer {
  double half = apx_ceil(17.5);
  return !footer && i == 0 && !_tableHeaderView ? 35 : half;
}
- (double)_apxHeightOf:(NSInteger)i footer:(BOOL)footer known:(BOOL *)known {
  id<UITableViewDelegate> d = self.delegate;
  BOOL grouped = _style != UITableViewStylePlain;
  double h = footer ? _sectionFooterHeight : _sectionHeaderHeight;
  *known = YES;
  if (footer ? [d respondsToSelector:@selector(tableView:heightForFooterInSection:)]
             : [d respondsToSelector:@selector(tableView:heightForHeaderInSection:)]) {
    h = footer ? [d tableView:self heightForFooterInSection:i] : [d tableView:self heightForHeaderInSection:i];
    if (h == 0 && grouped) return [self _apxGap:i footer:footer];  // apps return a tiny height for none
    if (h >= 0) return h;
  }
  BOOL views = footer ? [d respondsToSelector:@selector(tableView:viewForFooterInSection:)]
                      : [d respondsToSelector:@selector(tableView:viewForHeaderInSection:)];
  if (h == 0 && grouped) h = -1;
  if (views) {
    *known = h >= 0;
    if (h >= 0) return h;
    double guess = -1;
    if (footer) {
      if ([d respondsToSelector:@selector(tableView:estimatedHeightForFooterInSection:)])
        guess = [d tableView:self estimatedHeightForFooterInSection:i];
      else guess = _estimatedSectionFooterHeight;
    } else if ([d respondsToSelector:@selector(tableView:estimatedHeightForHeaderInSection:)]) {
      guess = [d tableView:self estimatedHeightForHeaderInSection:i];
    } else {
      guess = _estimatedSectionHeaderHeight;
    }
    return guess > 0 ? guess : 28;
  }
  NSString *title = [self _apxTitle:i footer:footer];
  if (!title.length) return !grouped ? 0 : h >= 0 ? h : [self _apxGap:i footer:footer];
  if (h >= 0) return h;
  UITableViewHeaderFooterView *v = [self _apxTitleView:footer];
  [v _apxSetTitle:title];
  h = [v _apxHeightFor:[self _apxRowWidth]];
  [_titlePool addObject:v];
  if (!grouped) return MAX(28, h);
  if (footer) return h;
  return MAX(38, h) + (i == 0 && !_tableHeaderView ? [self _apxGap:0 footer:NO] - apx_ceil(17.5) : 0);
}
- (UITableViewHeaderFooterView *)_apxTitleView:(BOOL)footer {
  UITableViewHeaderFooterView *v = nil;
  for (UITableViewHeaderFooterView *old in _titlePool)
    if (old->_footer == footer) v = old;
  if (v) [_titlePool removeObjectIdenticalTo:v];
  else v = [[UITableViewHeaderFooterView alloc] initWithReuseIdentifier:nil];
  v->_footer = footer;
  [self _apxDressHeader:v];
  return v;
}
- (void)_apxDressHeader:(UITableViewHeaderFooterView *)v {
  UIEdgeInsets safe = [self _apxContentSafe];
  double margin = [self _apxMargin];
  v->_grouped = _style != UITableViewStylePlain;
  if (v->_margin == margin && UIEdgeInsetsEqualToEdgeInsets(v->_safe, safe)) return;
  v->_margin = margin;
  v->_safe = safe;
  [v setNeedsLayout];
}

- (void)_apxPlaceSection:(ApxTableSection *)s {
  if (s->placed) return;
  double y = 0;
  for (NSInteger r = 0; r < s->rows; r++) s->tops[r] = y, y += s->heights[r];
  s->tops[s->rows] = y;
  s->placed = YES;
}
static double rows_top(ApxTableSection *s) { return s->top + s->pad + s->header; }
static double rows_end(ApxTableSection *s) { return rows_top(s) + s->tops[s->rows]; }
static double section_end(ApxTableSection *s) { return rows_end(s) + s->footer; }
- (void)_apxPlace {
  if (_placed) return;
  _placed = YES;
  double width = self.bounds.size.width, y = 0;
  UIView *header = _tableHeaderView, *footer = _tableFooterView;
  if (header) y = [self _apxPlaceAccessory:header at:0 width:width];
  double pad = _sectionHeaderTopPadding >= 0 ? _sectionHeaderTopPadding : kTopPadding;
  for (ApxTableSection *s in _sections) {
    [self _apxPlaceSection:s];
    s->top = y;
    s->pad = _style == UITableViewStylePlain && s->header > 0.01 ? pad : 0;
    y = section_end(s);
  }
  if (footer) y += [self _apxPlaceAccessory:footer at:y width:width];
  _total = y;
  CGSize size = CGSizeMake(width, y);
  if (!CGSizeEqualToSize(size, self.contentSize)) self.contentSize = size;
}
- (double)_apxPlaceAccessory:(UIView *)v at:(double)y width:(double)width {
  double h = v.frame.size.height;
  if (!v.translatesAutoresizingMaskIntoConstraints) {
    h = [v systemLayoutSizeFittingSize:CGSizeMake(width, 0) withHorizontalFittingPriority:UILayoutPriorityRequired
               verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
  }
  CGRect f = CGRectMake(0, y, width, h);
  if (!CGRectEqualToRect(v.frame, f)) v.frame = f;
  return h;
}
- (void)_apxSet:(double)h row:(NSInteger)r of:(ApxTableSection *)s {
  s->known[r] = YES;
  if (s->heights[r] == h) return;
  s->heights[r] = h;
  s->placed = _placed = NO;
}

// ---- Cells ----

- (void)registerClass:(Class)c forCellReuseIdentifier:(NSString *)identifier { _registered[identifier] = c; }
- (void)registerNib:(UINib *)nib forCellReuseIdentifier:(NSString *)identifier { _registered[identifier] = nib; }
- (void)registerClass:(Class)c forHeaderFooterViewReuseIdentifier:(NSString *)identifier {
  _registeredHeaders[identifier] = c;
}
- (void)registerNib:(UINib *)nib forHeaderFooterViewReuseIdentifier:(NSString *)identifier {
  _registeredHeaders[identifier] = nib;
}
static BOOL is_class(id object) { return [object class] == object; }
static id from_nib(id nib) {
  for (id object in [(UINib *)nib instantiateWithOwner:nil options:nil])
    if ([object isKindOfClass:[UIView class]]) return object;
  return nil;
}
- (__kindof UITableViewCell *)dequeueReusableCellWithIdentifier:(NSString *)identifier {
  if (!identifier) return nil;
  UITableViewCell *c = _reconfiguring ? _cells[_reconfiguring] : nil;
  if ([c.reuseIdentifier isEqual:identifier]) return c;  // as it is, without prepareForReuse
  c = _pool[identifier].lastObject;
  if (c) {
    [_pool[identifier] removeLastObject];
    [c prepareForReuse];
    return c;
  }
  id source = _registered[identifier];
  if (!source) return nil;
  if (is_class(source))
    c = [[source alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier];
  else if ((c = from_nib(source)) && !c.reuseIdentifier)
    [c _apxSetReuseIdentifier:identifier];
  return c;
}
- (__kindof UITableViewCell *)dequeueReusableCellWithIdentifier:(NSString *)identifier
                                                   forIndexPath:(NSIndexPath *)path {
  UITableViewCell *c = [self dequeueReusableCellWithIdentifier:identifier];
  if (!c)
    [NSException
         raise:NSInternalInconsistencyException
        format:@"unable to dequeue a cell with identifier %@ - must register a nib or a class for the identifier "
               @"or connect a prototype cell in a storyboard",
               identifier];
  double width = [self _apxRowWidth];
  if (c.bounds.size.width != width) c.frame = CGRectMake(0, 0, width, 44);
  return c;
}
- (__kindof UITableViewHeaderFooterView *)dequeueReusableHeaderFooterViewWithIdentifier:(NSString *)identifier {
  if (!identifier) return nil;
  UITableViewHeaderFooterView *v = _headerPool[identifier].lastObject;
  if (v) {
    [_headerPool[identifier] removeLastObject];
    [v prepareForReuse];
  } else {
    id source = _registeredHeaders[identifier];
    if (!source) return nil;
    v = is_class(source) ? [[source alloc] initWithReuseIdentifier:identifier] : from_nib(source);
  }
  if ([v isKindOfClass:[UITableViewHeaderFooterView class]]) [self _apxDressHeader:v];
  return v;
}
// Out of sight: the delegate is told, and the cell can be used again.
- (void)_apxRecycle:(UITableViewCell *)c from:(NSIndexPath *)path shown:(BOOL)shown {
  ApxFocusReused(c);
  id<UITableViewDelegate> d = self.delegate;
  c->_path = nil;
  if (c->_actions) [c->_actions removeFromSuperview], c->_actions = nil;
  c->_shift = 0;
  if (c.superview == self) [c removeFromSuperview];
  if (shown && [d respondsToSelector:@selector(tableView:didEndDisplayingCell:forRowAtIndexPath:)])
    [d tableView:self didEndDisplayingCell:c forRowAtIndexPath:path];
  NSString *identifier = c.reuseIdentifier;
  if (!identifier) return;
  if (!_pool[identifier]) _pool[identifier] = [NSMutableArray array];
  if (![_pool[identifier] containsObject:c]) [_pool[identifier] addObject:c];
}
- (UITableViewCell *)_apxShown:(NSIndexPath *)path { return path ? _cells[path] : nil; }
- (void)_apxDress:(UITableViewCell *)c at:(NSIndexPath *)path {
  ApxTableSection *s = _sections[path.section];
  BOOL grouped = _style != UITableViewStylePlain;
  UIEdgeInsets safe = [self _apxContentSafe];
  c->_table = self;
  c->_path = path;
  c->_grouped = grouped;
  c->_first = path.row == 0, c->_last = path.row == s->rows - 1;
  c->_lines = _separatorStyle != UITableViewCellSeparatorStyleNone;
  c->_corners = _style == UITableViewStyleInsetGrouped ? (c->_first ? 1 : 0) | (c->_last ? 2 : 0) : 0;
  c->_margin = [self _apxMargin];
  c->_tableInset = _separatorInset;
  c->_lineColor = _separatorColor;
  safe.right += [self _apxIndexRoom];
  c->_safe = safe;
  if (!c->_ownBackground) {
    c.backgroundColor = grouped ? UIColor.secondarySystemGroupedBackgroundColor : UIColor.systemBackgroundColor;
    c->_ownBackground = NO;
  }
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:indentationLevelForRowAtIndexPath:)])
    c.indentationLevel = [d tableView:self indentationLevelForRowAtIndexPath:path];
  [self _apxDressEditing:c at:path];
  BOOL selected = [_selection containsObject:path];
  if (c.selected != selected) [c setSelected:selected animated:NO];
  [c _apxTableChanged];
}
- (UITableViewCell *)_apxMake:(NSIndexPath *)path {
  UITableViewCell *c = _ready[path];
  if (c) {
    [_ready removeObjectForKey:path];
    return c;
  }
  c = [_dataSource tableView:self cellForRowAtIndexPath:path];
  if (!c)
    [NSException raise:NSInternalInconsistencyException
                format:@"UITableView (%@) failed to obtain a cell from its dataSource (%@)", self, _dataSource];
  // Static cells: one that is asked for again under another path moves there.
  if (c->_path && _cells[c->_path] == c) [_cells removeObjectForKey:c->_path];
  [self _apxDress:c at:path];
  return c;
}
// For UI tests, which see the rows that are out of sight too: the cell that the app has for one, for as long as the block runs.
- (void)_apxAway:(NSIndexPath *)path with:(void (NS_NOESCAPE ^)(UITableViewCell *cell))block {
  UITableViewCell *c = _cells[path];
  if (c) return block(c);
  BOOL ready = _ready[path] != nil;
  c = [self _apxMake:path];
  c.bounds = (CGRect){CGPointZero, [self rectForRowAtIndexPath:path].size};
  [c layoutIfNeeded];
  block(c);
  if (ready) _ready[path] = c;
  else [self _apxRecycle:c from:path shown:NO];
}
// The height of a row, asking the delegate or measuring its cell when it is not known yet.
- (void)_apxMeasure:(UITableViewCell *)c at:(NSIndexPath *)path {
  ApxTableSection *s = _sections[path.section];
  if (s->known[path.row]) return;
  id<UITableViewDelegate> d = self.delegate;
  double h = -1;
  if ([d respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)])
    h = [d tableView:self heightForRowAtIndexPath:path];
  else if (_rowHeight >= 0) h = _rowHeight;
  if (h < 0) {
    double width = [self _apxRowWidth];
    if (c.bounds.size.width != width) c.bounds = CGRectMake(0, 0, width, c.bounds.size.height);
    h = [c systemLayoutSizeFittingSize:CGSizeMake(width, 0) withHorizontalFittingPriority:UILayoutPriorityRequired
               verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
    h = apx_ceil(h + [c _apxLine]);
  }
  [self _apxSet:h row:path.row of:s];
}

// ---- Layout ----

- (BOOL)_apxHasRows {
  return YES;
}
- (BOOL)_apxSizesOwnContent {
  return YES;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  [self _apxLayoutRows];
}
- (void)_apxLayoutNow {
  if (_rowsDirty || !_loaded || _dressAll) [self _apxLayoutRows];
}
// The first section whose end is below y.
- (NSInteger)_apxSectionAt:(double)y {
  NSInteger low = 0, high = _sections.count;
  while (low < high) {
    NSInteger middle = (low + high) / 2;
    if (section_end(_sections[middle]) <= y) low = middle + 1;
    else high = middle;
  }
  return low;
}
static NSInteger row_at(ApxTableSection *s, double y) {  // the first row that ends below y
  NSInteger low = 0, high = s->rows;
  double from = y - rows_top(s);
  while (low < high) {
    NSInteger middle = (low + high) / 2;
    if (s->tops[middle + 1] <= from) low = middle + 1;
    else high = middle;
  }
  return low;
}
- (void)_apxLayoutRows {
  if (_laying || _updateDepth) return;
  _laying = YES;
  double width = self.bounds.size.width;
  if (width != _laidWidth) {
    if (_laidWidth > 0 && _loaded) [self _apxWidthChanged];
    _laidWidth = width;
    _placed = NO;
    _dressAll = YES;
  }
  [self _apxLoadIfNeeded];
  if (_swiped && self.dragging) [self _apxCloseSwipe];
  if (!_indexLoaded) [self _apxReloadIndex];
  [self _apxDropDirtyRows];
  [self _apxPlace];
  if (_dressAll) {
    _dressAll = NO;
    for (NSIndexPath *p in _cells) [self _apxDress:_cells[p] at:p];
    for (ApxTableSection *s in _sections) {
      UITableViewHeaderFooterView *top = [self _apxHeaderView:s->headerView],
                                  *end = [self _apxHeaderView:s->footerView];
      if (top) [self _apxDressHeader:top];
      if (end) [self _apxDressHeader:end];
    }
  }
  [self _apxShowRows];
  [self _apxPlace];
  [self _apxShowHeaders];
  CGRect b = self.bounds;
  if (_backgroundView && !CGRectEqualToRect(_backgroundView.frame, b)) _backgroundView.frame = b;
  [self _apxLayoutIndex];
  _laying = NO;
  [self _apxPrefetch];
}
- (void)_apxDropDirtyRows {  // after reloadData nothing on the screen can be trusted
  if (!_rowsDirty) return;
  _rowsDirty = NO;
  NSDictionary *old = _cells;
  _cells = [NSMutableDictionary dictionary];
  for (NSIndexPath *p in old) [self _apxRecycle:old[p] from:p shown:YES];
  [self _apxEmptyReady];
}
- (void)_apxEmptyReady {
  NSDictionary *ready = _ready;
  _ready = [NSMutableDictionary dictionary];
  for (NSIndexPath *p in ready) [self _apxRecycle:ready[p] from:p shown:NO];
}
- (void)_apxWidthChanged {  // heights that came from a width do not hold for another
  id<UITableViewDelegate> d = self.delegate;
  BOOL given = _rowHeight >= 0 && ![d respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)];
  if (given) return;
  for (NSUInteger i = 0; i < _sections.count; i++) {
    ApxTableSection *s = _sections[i];
    for (NSInteger r = 0; r < s->rows; r++) s->known[r] = NO;
    BOOL h = NO, f = NO;
    double header = [self _apxHeightOf:i footer:NO known:&h], footer = [self _apxHeightOf:i footer:YES known:&f];
    if (h) s->header = header;
    if (f) s->footer = footer;
    s->headerKnown = h, s->footerKnown = f;
  }
}
- (NSInteger)_apxLowest { return _backgroundView && _backgroundView.superview == self ? 1 : 0; }
- (void)_apxShowRows {
  CGRect b = self.bounds;
  double top = b.origin.y, bottom = top + b.size.height;
  // First what is out of sight, so that its cells can be used again.
  for (NSIndexPath *p in _cells.allKeys) {
    CGRect r = [self _apxRect:p];
    if (CGRectGetMaxY(r) > top && r.origin.y < bottom && r.size.height > 0) continue;
    if ([p isEqual:_moving]) continue;
    UITableViewCell *c = _cells[p];
    [_cells removeObjectForKey:p];
    [self _apxRecycle:c from:p shown:YES];
  }
  if (b.size.height <= 0 || b.size.width <= 0) return;
  double side = [self _apxSide], width = [self _apxRowWidth];
  id<UITableViewDelegate> d = self.delegate;
  BOOL tells = [d respondsToSelector:@selector(tableView:willDisplayCell:forRowAtIndexPath:)];
  NSInteger n = _sections.count;
  // Rows above what was already there push it down when they turn out taller than estimated: the offset follows.
  NSIndexPath *anchor = [_cells.allKeys sortedArrayUsingSelector:@selector(compare:)].firstObject;
  double anchor_y = anchor ? [self _apxRect:anchor].origin.y : 0;
  UITableViewCell *above = nil;  // in the order of the rows
  for (NSInteger i = [self _apxSectionAt:top]; i < n; i++) {
    ApxTableSection *s = _sections[i];
    if (s->top >= bottom) break;
    [self _apxMeasureHeadersOf:i];
    [self _apxPlace];
    for (NSInteger r = row_at(s, top); r < s->rows; r++) {
      double y = rows_top(s) + s->tops[r];
      if (y >= bottom) break;
      NSIndexPath *p = [NSIndexPath indexPathForRow:r inSection:i];
      if (_moving) y += [self _apxAside:p];
      UITableViewCell *c = _cells[p];
      BOOL new = !c;
      if (new) c = _cells[p] = [self _apxMake:p];
      if (!s->known[r]) {
        [self _apxMeasure:c at:p];
        if (!s->placed) {
          // Only what follows this row in its section moves; the rest is placed when the loop is done.
          for (NSInteger k = r + 1; k <= s->rows; k++) s->tops[k] = s->tops[k - 1] + s->heights[k - 1];
          s->placed = YES;
        }
      }
      CGRect f = CGRectMake(side, y, width, s->heights[r]);
      if (![p isEqual:_moving] && !CGRectEqualToRect(c.frame, f)) {
        if (new) [UIView performWithoutAnimation:^{ c.frame = f; }];
        else c.frame = f;
      }
      if (new) {
        if (tells) [d tableView:self willDisplayCell:c forRowAtIndexPath:p];
        ApxFocusShown(self, p);
        if (above) [self insertSubview:c aboveSubview:above];
        else [self insertSubview:c atIndex:[self _apxLowest]];
      }
      above = c;
    }
    [self _apxPlace];
  }
  if (!anchor || self.dragging || self.decelerating) return;
  double moved = [self _apxHas:anchor] ? [self _apxRect:anchor].origin.y - anchor_y : 0;
  if (fabs(moved) < 0.01 || anchor_y <= top) return;
  for (NSIndexPath *p in _cells) {
    CGRect f = _cells[p].frame;
    f.origin.y = [self _apxRect:p].origin.y;
    _cells[p].frame = f;
  }
  b = self.bounds;
  double least = -self.adjustedContentInset.top;
  if (b.origin.y <= least + 0.01) return;  // a table at its top stays there
  b.origin.y = MAX(least, b.origin.y + moved);
  self.bounds = b;
}

// ---- Headers and footers ----

- (UIView *)_apxHeader:(NSInteger)i footer:(BOOL)footer {
  id<UITableViewDelegate> d = self.delegate;
  UIView *v = nil;
  if (footer) {
    if ([d respondsToSelector:@selector(tableView:viewForFooterInSection:)])
      v = [d tableView:self viewForFooterInSection:i];
  } else if ([d respondsToSelector:@selector(tableView:viewForHeaderInSection:)]) {
    v = [d tableView:self viewForHeaderInSection:i];
  }
  if (!v) {
    NSString *title = [self _apxTitle:i footer:footer];
    if (!title.length) return nil;
    UITableViewHeaderFooterView *t = [self _apxTitleView:footer];
    [t _apxSetTitle:title];
    v = t;
  }
  if ([v isKindOfClass:[UITableViewHeaderFooterView class]]) {
    UITableViewHeaderFooterView *h = (UITableViewHeaderFooterView *)v;
    h->_footer = footer;
    [self _apxDressHeader:h];
    // Pinned plain headers cover the rows below them.
    if (!h->_grouped && !h.backgroundColor && !h.backgroundView && !h.backgroundConfiguration)
      h.backgroundColor = self.backgroundColor;
  }
  return v;
}
- (void)_apxMeasureHeadersOf:(NSInteger)i {
  ApxTableSection *s = _sections[i];
  double width = [self _apxRowWidth];
  for (int footer = 0; footer < 2; footer++) {
    if (footer ? s->footerKnown : s->headerKnown) continue;
    UIView *v = (footer ? s->footerView : s->headerView) ?: [self _apxHeader:i footer:footer];
    double h = 0;
    if ([v isKindOfClass:[UITableViewHeaderFooterView class]]) {
      h = [(UITableViewHeaderFooterView *)v _apxHeightFor:width] ?: 28;
    } else if (v) {
      if (apx_has_constraints(v))
        h = [v systemLayoutSizeFittingSize:CGSizeMake(width, 0) withHorizontalFittingPriority:UILayoutPriorityRequired
                   verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
      if (h <= 0) h = [v sizeThatFits:CGSizeMake(width, 0)].height;
      if (h <= 0) h = 28;
    } else if (_style != UITableViewStylePlain) {
      h = [self _apxGap:i footer:footer];
    }
    h = apx_ceil(h);
    if (footer) s->footerView = v, s->footer = h, s->footerKnown = YES;
    else s->headerView = v, s->header = h, s->headerKnown = YES;
    _placed = NO;
  }
}
- (void)_apxDrop:(UIView *)v section:(NSInteger)i footer:(BOOL)footer {
  if (!v) return;
  id<UITableViewDelegate> d = self.delegate;
  BOOL shown = v.superview == self;
  if (shown) [v removeFromSuperview];
  if (shown && footer && [d respondsToSelector:@selector(tableView:didEndDisplayingFooterView:forSection:)])
    [d tableView:self didEndDisplayingFooterView:v forSection:i];
  if (shown && !footer && [d respondsToSelector:@selector(tableView:didEndDisplayingHeaderView:forSection:)])
    [d tableView:self didEndDisplayingHeaderView:v forSection:i];
  if (![v isKindOfClass:[UITableViewHeaderFooterView class]]) return;
  UITableViewHeaderFooterView *h = (UITableViewHeaderFooterView *)v;
  NSString *identifier = h.reuseIdentifier;
  if (!identifier) {
    if (h->_titled) [_titlePool addObject:h];
    return;
  }
  if (!_headerPool[identifier]) _headerPool[identifier] = [NSMutableArray array];
  [_headerPool[identifier] addObject:h];
}
- (void)_apxDropHeadersOf:(ApxTableSection *)s {
  NSInteger i = [_sections indexOfObjectIdenticalTo:s];
  [self _apxDrop:s->headerView section:i footer:NO];
  [self _apxDrop:s->footerView section:i footer:YES];
  s->headerView = s->footerView = nil;
}
- (void)_apxPut:(UIView *)v at:(CGRect)f section:(NSInteger)i footer:(BOOL)footer {
  if (!CGRectEqualToRect(v.frame, f)) v.frame = f;
  if (v.superview == self) return;
  id<UITableViewDelegate> d = self.delegate;
  if (footer && [d respondsToSelector:@selector(tableView:willDisplayFooterView:forSection:)])
    [d tableView:self willDisplayFooterView:v forSection:i];
  if (!footer && [d respondsToSelector:@selector(tableView:willDisplayHeaderView:forSection:)])
    [d tableView:self willDisplayHeaderView:v forSection:i];
  [self addSubview:v];
}
- (void)_apxShowHeaders {
  CGRect b = self.bounds;
  double top = b.origin.y, bottom = top + b.size.height, side = [self _apxSide], width = [self _apxRowWidth];
  double pin = top + apx_vc_visible_top(self), low = bottom - self.adjustedContentInset.bottom;
  BOOL plain = _style == UITableViewStylePlain;
  NSInteger first = [self _apxSectionAt:top], n = _sections.count;
  for (NSInteger i = 0; i < n; i++) {
    ApxTableSection *s = _sections[i];
    if (i < first || s->top >= bottom || b.size.height <= 0) {
      if (s->headerView || s->footerView) [self _apxDropHeadersOf:s];
      continue;
    }
    double y = s->top + s->pad, end = rows_end(s);
    if (plain) y = MAX(y, MIN(pin, end - s->header));
    if (s->header > 0.01 && y < bottom && y + s->header > top) {
      if (!s->headerView) s->headerView = [self _apxHeader:i footer:NO];
      if (s->headerView)
        [self _apxPut:s->headerView at:CGRectMake(side, y, width, s->header) section:i footer:NO];
    } else if (s->headerView) {
      [self _apxDrop:s->headerView section:i footer:NO];
      s->headerView = nil;
    }
    y = end;
    if (plain) y = MIN(y, MAX(low - s->footer, rows_top(s)));
    if (s->footer > 0.01 && y < bottom && y + s->footer > top) {
      if (!s->footerView) s->footerView = [self _apxHeader:i footer:YES];
      if (s->footerView)
        [self _apxPut:s->footerView at:CGRectMake(side, y, width, s->footer) section:i footer:YES];
    } else if (s->footerView) {
      [self _apxDrop:s->footerView section:i footer:YES];
      s->footerView = nil;
    }
  }
}
- (UITableViewHeaderFooterView *)_apxHeaderView:(UIView *)v {
  return [v isKindOfClass:[UITableViewHeaderFooterView class]] ? (UITableViewHeaderFooterView *)v : nil;
}
- (UITableViewHeaderFooterView *)headerViewForSection:(NSInteger)i {
  [self _apxLayoutNow];
  return i >= 0 && i < (NSInteger)_sections.count ? [self _apxHeaderView:_sections[i]->headerView] : nil;
}
- (UITableViewHeaderFooterView *)footerViewForSection:(NSInteger)i {
  [self _apxLayoutNow];
  return i >= 0 && i < (NSInteger)_sections.count ? [self _apxHeaderView:_sections[i]->footerView] : nil;
}

- (void)_apxPrefetch {
  id<UITableViewDataSourcePrefetching> source = _prefetchDataSource;
  NSIndexPath *last = [_cells.allKeys sortedArrayUsingSelector:@selector(compare:)].lastObject;
  if (!source || !_prefetchingEnabled || !last || [last isEqual:_prefetched]) return;
  // The rows after the last one on the screen, once each.
  NSMutableArray *next = [NSMutableArray array];
  NSIndexPath *from = _prefetched && [_prefetched compare:last] == NSOrderedDescending ? _prefetched : last;
  NSInteger s = from.section, r = from.row + 1, budget = MAX(1, (NSInteger)_cells.count);
  if (from != last && from.section == last.section && from.row - last.row >= budget) return;
  while (s < (NSInteger)_sections.count && (NSInteger)next.count < budget) {
    if (r >= _sections[s]->rows) {
      s++, r = 0;
      continue;
    }
    [next addObject:[NSIndexPath indexPathForRow:r++ inSection:s]];
  }
  if (!next.count) return;
  _prefetched = next.lastObject;
  dispatch_async(dispatch_get_main_queue(), ^{ [source tableView:self prefetchRowsAtIndexPaths:next]; });
}

// ---- Questions ----

- (UITableViewStyle)style { return _style; }
- (NSInteger)numberOfSections {
  [self _apxLoadIfNeeded];
  return _sections.count;
}
- (NSInteger)numberOfRowsInSection:(NSInteger)i {
  [self _apxLoadIfNeeded];
  return i >= 0 && i < (NSInteger)_sections.count ? _sections[i]->rows : 0;
}
- (ApxTableSection *)_apxPlaced:(NSInteger)i {
  [self _apxLoadIfNeeded];
  [self _apxPlace];
  return i >= 0 && i < (NSInteger)_sections.count ? _sections[i] : nil;
}
- (CGRect)_apxRect:(NSIndexPath *)p {
  ApxTableSection *s = [self _apxPlaced:p.section];
  if (!s || p.row < 0 || p.row >= s->rows) return CGRectZero;
  return CGRectMake([self _apxSide], rows_top(s) + s->tops[p.row], [self _apxRowWidth], s->heights[p.row]);
}
- (CGRect)rectForRowAtIndexPath:(NSIndexPath *)path { return [self _apxRect:path]; }
- (CGRect)rectForSection:(NSInteger)i {
  ApxTableSection *s = [self _apxPlaced:i];
  return s ? CGRectMake([self _apxSide], s->top, [self _apxRowWidth], section_end(s) - s->top) : CGRectZero;
}
- (CGRect)rectForHeaderInSection:(NSInteger)i {
  ApxTableSection *s = [self _apxPlaced:i];
  return s ? CGRectMake([self _apxSide], s->top + s->pad, [self _apxRowWidth], s->header) : CGRectZero;
}
- (CGRect)rectForFooterInSection:(NSInteger)i {
  ApxTableSection *s = [self _apxPlaced:i];
  return s ? CGRectMake([self _apxSide], rows_end(s), [self _apxRowWidth], s->footer) : CGRectZero;
}
- (NSArray<NSIndexPath *> *)indexPathsForRowsInRect:(CGRect)rect {
  [self _apxPlaced:0];
  NSMutableArray *found = [NSMutableArray array];
  double top = rect.origin.y, bottom = CGRectGetMaxY(rect);
  for (NSInteger i = [self _apxSectionAt:top]; i < (NSInteger)_sections.count; i++) {
    ApxTableSection *s = _sections[i];
    if (s->top >= bottom) break;
    for (NSInteger r = row_at(s, top); r < s->rows && rows_top(s) + s->tops[r] < bottom; r++)
      [found addObject:[NSIndexPath indexPathForRow:r inSection:i]];
  }
  return found;
}
- (NSIndexPath *)indexPathForRowAtPoint:(CGPoint)p {
  [self _apxPlaced:0];
  NSInteger i = [self _apxSectionAt:p.y];
  if (i >= (NSInteger)_sections.count) return nil;
  ApxTableSection *s = _sections[i];
  if (p.y < rows_top(s) || p.y >= rows_end(s)) return nil;
  NSInteger r = row_at(s, p.y);
  return r < s->rows ? [NSIndexPath indexPathForRow:r inSection:i] : nil;
}
- (NSIndexPath *)indexPathForCell:(UITableViewCell *)cell {
  if (!cell || cell->_table != self) return nil;
  return cell->_path;
}
- (NSArray<NSIndexPath *> *)indexPathsForVisibleRows {
  [self _apxLayoutNow];
  NSMutableArray *found = [NSMutableArray array];
  CGRect b = self.bounds;
  for (NSIndexPath *p in [_cells.allKeys sortedArrayUsingSelector:@selector(compare:)])
    if (CGRectIntersectsRect(_cells[p].frame, b)) [found addObject:p];
  return found;
}
- (NSArray<__kindof UITableViewCell *> *)visibleCells {
  NSMutableArray *found = [NSMutableArray array];
  for (NSIndexPath *p in self.indexPathsForVisibleRows) [found addObject:_cells[p]];
  return found;
}
- (__kindof UITableViewCell *)cellForRowAtIndexPath:(NSIndexPath *)path {
  if (!_laying && !_updateDepth) [self _apxLayoutNow];
  return path ? _cells[path] : nil;
}

// ---- Scrolling ----

- (void)_apxCheckRow:(NSIndexPath *)p {
  long rows = p.section >= 0 && p.section < self.numberOfSections ? [self numberOfRowsInSection:p.section] : -1;
  if (rows >= 0 && (p.row == NSNotFound || (p.row >= 0 && p.row < rows))) return;
  if (rows < 0)
    [NSException raise:NSRangeException
                format:@"-[UITableView _contentOffsetForScrollingToRowAtIndexPath:atScrollPosition:]: section (%ld) "
                       @"beyond bounds (%ld).", (long)p.section, (long)self.numberOfSections];
  [NSException raise:NSRangeException
              format:@"-[UITableView _contentOffsetForScrollingToRowAtIndexPath:atScrollPosition:]: row (%ld) beyond "
                     @"bounds (%ld) for section (%ld).", (long)p.row, rows, (long)p.section];
}
- (CGPoint)_apxOffsetFor:(NSIndexPath *)p at:(UITableViewScrollPosition)position {
  BOOL whole = p.row == NSNotFound;
  CGRect r = whole ? [self rectForSection:p.section] : [self _apxRect:p], b = self.bounds;
  UIEdgeInsets i = self.adjustedContentInset;
  ApxTableSection *s = _sections[p.section];
  double head = !whole && _style == UITableViewStylePlain ? s->header : 0;
  double top = CGRectGetMinY(r) - i.top - head, bottom = CGRectGetMaxY(r) - b.size.height + i.bottom;
  double y = b.origin.y;
  switch (position) {
    case UITableViewScrollPositionTop: y = top; break;
    case UITableViewScrollPositionBottom: y = bottom; break;
    case UITableViewScrollPositionMiddle:
      y = CGRectGetMidY(r) - (i.top + b.size.height - i.bottom) / 2;
      break;
    case UITableViewScrollPositionNone:
      if (y > top) y = top;
      else if (y < bottom) y = bottom;
      break;
  }
  return CGPointMake(b.origin.x, MAX(-i.top, MIN(y, _total + i.bottom - b.size.height)));
}
// Rows around a destination get their real heights before the way there is worked out.
- (void)_apxMeasureAround:(NSIndexPath *)p at:(UITableViewScrollPosition)position {
  double screen = self.bounds.size.height;
  if (p.row == NSNotFound || screen <= 0 || _laying) return;
  _laying = YES;
  for (int step = -1; step <= 1; step += 2) {
    if (position == (step < 0 ? UITableViewScrollPositionTop : UITableViewScrollPositionBottom)) continue;
    double sum = 0;
    NSInteger i = p.section, r = step < 0 ? p.row - 1 : p.row;
    while (sum < screen && i >= 0 && i < (NSInteger)_sections.count) {
      ApxTableSection *s = _sections[i];
      if (r < 0 || r >= s->rows) {
        i += step;
        if (i < 0 || i >= (NSInteger)_sections.count) break;
        r = step < 0 ? _sections[i]->rows - 1 : 0;
        continue;
      }
      if (!s->known[r]) {
        NSIndexPath *at = [NSIndexPath indexPathForRow:r inSection:i];
        UITableViewCell *c = _cells[at] ?: [self _apxMake:at];
        if (!_cells[at]) _ready[at] = c;
        [self _apxMeasure:c at:at];
      }
      sum += s->heights[r];
      r += step;
    }
  }
  _laying = NO;
  [self _apxPlace];
}
- (void)scrollToRowAtIndexPath:(NSIndexPath *)path atScrollPosition:(UITableViewScrollPosition)position
                      animated:(BOOL)animated {
  if (!path) return;
  [self _apxCheckRow:path];
  [self _apxLayoutNow];
  if (path.row == NSNotFound) {
    position = UITableViewScrollPositionTop;
    if (_sections[path.section]->rows) path = [NSIndexPath indexPathForRow:0 inSection:path.section];
  }
  // Up to here an estimate may have been off for what is far away.
  [self _apxMeasureAround:path at:position];
  _scrollingTo = animated ? path : nil;
  _scrollingAt = position;
  [self setContentOffset:[self _apxOffsetFor:path at:position] animated:animated];
  if (!animated) [self layoutIfNeeded];
  [self _apxDropReadyLater];
}
// Rows that were measured on the way have moved the destination.
- (void)_apxAnimationOver {
  NSIndexPath *to = _scrollingTo;
  _scrollingTo = nil;
  if (to && [self _apxHas:to]) {
    CGPoint o = [self _apxOffsetFor:to at:_scrollingAt];
    if (fabs(o.y - self.contentOffset.y) > 0.01) [self setContentOffset:o animated:NO];
  }
  [super _apxAnimationOver];
}
- (void)_apxDropReadyLater {
  if (!_ready.count) return;
  __weak UITableView *weak = self;
  dispatch_async(dispatch_get_main_queue(), ^{
    UITableView *t = weak;
    if (t && !t->_laying) [t _apxEmptyReady];
  });
}
- (void)scrollToNearestSelectedRowAtScrollPosition:(UITableViewScrollPosition)position animated:(BOOL)animated {
  NSIndexPath *best = nil;
  double middle = CGRectGetMidY(self.bounds), distance = INFINITY;
  for (NSIndexPath *p in _selection) {
    double d = fabs(CGRectGetMidY([self _apxRect:p]) - middle);
    if (d < distance) best = p, distance = d;
  }
  if (best) [self scrollToRowAtIndexPath:best atScrollPosition:position animated:animated];
}

// ---- Selection ----

- (NSIndexPath *)indexPathForSelectedRow { return _selection.firstObject; }
- (NSArray<NSIndexPath *> *)indexPathsForSelectedRows { return _selection.count ? [_selection copy] : nil; }
- (BOOL)_apxMultiple { return _editing ? _allowsMultipleSelectionDuringEditing : _allowsMultipleSelection; }
- (void)_apxSet:(NSIndexPath *)path selected:(BOOL)selected animated:(BOOL)animated {
  if (!selected) [_selection removeObject:path];
  else if (![_selection containsObject:path]) [_selection addObject:path];
  [_cells[path] setSelected:selected animated:animated];
}
- (void)selectRowAtIndexPath:(NSIndexPath *)path animated:(BOOL)animated
              scrollPosition:(UITableViewScrollPosition)position {
  if (!path || ![self _apxMultiple])
    for (NSIndexPath *old in [_selection copy])
      if (![old isEqual:path]) [self _apxSet:old selected:NO animated:animated];
  if (!path) return;
  [self _apxSet:path selected:YES animated:animated];
  if (position != UITableViewScrollPositionNone)
    [self scrollToRowAtIndexPath:path atScrollPosition:position animated:animated];
}
- (void)deselectRowAtIndexPath:(NSIndexPath *)path animated:(BOOL)animated {
  if (path) [self _apxSet:path selected:NO animated:animated];
}
- (void)setAllowsSelection:(BOOL)allows {
  _allowsSelection = allows;
  if (!allows) [self selectRowAtIndexPath:nil animated:NO scrollPosition:UITableViewScrollPositionNone];
}
- (void)setAllowsMultipleSelection:(BOOL)allows {
  _allowsMultipleSelection = allows;
  if (!allows && !_editing) [self selectRowAtIndexPath:nil animated:NO scrollPosition:UITableViewScrollPositionNone];
}
- (void)setAllowsMultipleSelectionDuringEditing:(BOOL)allows {
  _allowsMultipleSelectionDuringEditing = allows;
  if (allows && !_many) [self addGestureRecognizer:_many = [[ApxManyPan alloc] initWithList:self]];
  [self _apxRestyle];
}
// By the user: the delegate is asked and told.
- (BOOL)_apxUserDeselects:(NSIndexPath *)path {
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:willDeselectRowAtIndexPath:)]) {
    path = [d tableView:self willDeselectRowAtIndexPath:path];
    if (!path) return NO;
  }
  [self _apxSet:path selected:NO animated:NO];
  if ([d respondsToSelector:@selector(tableView:didDeselectRowAtIndexPath:)])
    [d tableView:self didDeselectRowAtIndexPath:path];
  return YES;
}
- (void)_apxUserSelects:(NSIndexPath *)path {
  id<UITableViewDelegate> d = self.delegate;
  if ([self _apxMultiple] && [_selection containsObject:path]) {
    [self _apxUserDeselects:path];
  } else {
    if ([d respondsToSelector:@selector(tableView:willSelectRowAtIndexPath:)]) {
      path = [d tableView:self willSelectRowAtIndexPath:path];
      if (!path) return;
    }
    if (![self _apxMultiple])
      for (NSIndexPath *old in [_selection copy])
        if (![old isEqual:path]) [self _apxUserDeselects:old];
    [self _apxSet:path selected:YES animated:NO];
    apx_cell_segue([self _apxShown:path], NO);
    if ([d respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)])
      [d tableView:self didSelectRowAtIndexPath:path];
  }
  [NSNotificationCenter.defaultCenter postNotificationName:UITableViewSelectionDidChangeNotification object:self];
}

// Touches that nothing in the cell takes come here along the responder chain.
- (NSIndexPath *)_apxRowOf:(UITouch *)touch {
  for (UIView *v = touch.view; v && v != self; v = v.superview)
    if ([v isKindOfClass:[UITableViewCell class]]) return ((UITableViewCell *)v)->_table == self
                                                              ? ((UITableViewCell *)v)->_path : nil;
  return nil;
}
- (void)_apxRelease {
  NSIndexPath *p = _pressed;
  _pressed = nil;
  if (!p) return;
  [_cells[p] setHighlighted:NO animated:NO];
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:didUnhighlightRowAtIndexPath:)])
    [d tableView:self didUnhighlightRowAtIndexPath:p];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesBegan:touches withEvent:event];
  UITouch *touch = touches.anyObject;
  if (_swiped) {  // a touch anywhere closes the open row, and does nothing else
    UITableViewCell *c = _cells[_swiped];
    if (!c || !c->_actions || ![touch.view isDescendantOfView:c->_actions]) [self _apxCloseSwipe];
    return;
  }
  BOOL allowed = _editing ? _allowsSelectionDuringEditing || _allowsMultipleSelectionDuringEditing : _allowsSelection;
  NSIndexPath *p = [self _apxRowOf:touch];
  if (!allowed || !p || _pressed) return;
  id<UITableViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(tableView:shouldHighlightRowAtIndexPath:)] &&
      ![d tableView:self shouldHighlightRowAtIndexPath:p])
    return;
  _pressed = p;
  [_cells[p] setHighlighted:YES animated:NO];
  if ([d respondsToSelector:@selector(tableView:didHighlightRowAtIndexPath:)])
    [d tableView:self didHighlightRowAtIndexPath:p];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesEnded:touches withEvent:event];
  NSIndexPath *p = _pressed;
  if (!p) return;
  BOOL inside = CGRectContainsPoint([self _apxRect:p], [touches.anyObject locationInView:self]);
  [self _apxRelease];
  if (inside && [self _apxHas:p]) [self _apxUserSelects:p];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesCancelled:touches withEvent:event];
  [self _apxRelease];
}

- (void)setEditing:(BOOL)editing { [self setEditing:editing animated:NO]; }
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
  if (editing == _editing) return;
  [self _apxCloseSwipe];
  _editing = editing;
  if (!editing || !_allowsSelectionDuringEditing)
    [self selectRowAtIndexPath:nil animated:NO scrollPosition:UITableViewScrollPositionNone];
  for (NSIndexPath *p in _cells) {
    UITableViewCell *c = _cells[p];
    [self _apxDressEditing:c at:p];
    [c setNeedsLayout];
    if (animated && self.window) [UIView animateWithDuration:0.25 animations:^{ [c layoutIfNeeded]; }];
  }
}
- (void)reloadSectionIndexTitles { [self _apxReloadIndex]; }

// ---- Updates ----

- (void)reloadData {
  [_holding forget];
  [self _apxCloseSwipe];
  [self _apxStopDrag];
  _indexLoaded = NO;
  [_selection removeAllObjects];
  _pressed = _prefetched = nil;
  _rowsDirty = YES;
  _loaded = NO;
  if (_dataSource) {
    [self _apxLoadIfNeeded];
    [self _apxPlace];
  }
  [self setNeedsLayout];
}
- (BOOL)hasUncommittedUpdates { return _holding || (_updateDepth > 0 && !_updates.empty); }
- (void)beginUpdates {
  if (_updateDepth++) return;
  [self _apxLoadIfNeeded];
  _updates = [[ApxListUpdates alloc] initWithOwner:self noun:@"row" view:@"table view"];
}
- (void)endUpdates {
  if (!_updateDepth || --_updateDepth) return;
  ApxListUpdates *u = _updates;
  _updates = nil;
  [self _apxApply:u];
}
- (void)_apxUpdate:(void (^)(ApxListUpdates *u))change {
  [self beginUpdates];
  change(_updates);
  [self endUpdates];
}
- (void)insertSections:(NSIndexSet *)s withRowAnimation:(UITableViewRowAnimation)animation {
  [self _apxUpdate:^(ApxListUpdates *u) { [u insertSections:s]; }];
}
- (void)deleteSections:(NSIndexSet *)s withRowAnimation:(UITableViewRowAnimation)animation {
  [self _apxUpdate:^(ApxListUpdates *u) { [u deleteSections:s]; }];
}
- (void)reloadSections:(NSIndexSet *)s withRowAnimation:(UITableViewRowAnimation)animation {
  [self _apxUpdate:^(ApxListUpdates *u) { [u reloadSections:s]; }];
}
- (void)moveSection:(NSInteger)from toSection:(NSInteger)to {
  [self _apxUpdate:^(ApxListUpdates *u) { [u moveSection:from to:to]; }];
}
- (void)insertRowsAtIndexPaths:(NSArray<NSIndexPath *> *)paths withRowAnimation:(UITableViewRowAnimation)animation {
  [self _apxUpdate:^(ApxListUpdates *u) { [u insertItems:paths]; }];
}
- (void)deleteRowsAtIndexPaths:(NSArray<NSIndexPath *> *)paths withRowAnimation:(UITableViewRowAnimation)animation {
  [self _apxUpdate:^(ApxListUpdates *u) { [u deleteItems:paths]; }];
}
- (void)reloadRowsAtIndexPaths:(NSArray<NSIndexPath *> *)paths withRowAnimation:(UITableViewRowAnimation)animation {
  [self _apxUpdate:^(ApxListUpdates *u) { [u reloadItems:paths]; }];
}
- (void)moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
  [self _apxUpdate:^(ApxListUpdates *u) { [u moveItem:from to:to]; }];
}
- (void)performBatchUpdates:(void(NS_NOESCAPE ^)(void))updates completion:(void (^)(BOOL finished))completion {
  [self beginUpdates];
  if (updates) updates();
  [self endUpdates];
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(YES); });
}
// The same cell object stays and is configured again.
- (void)reconfigureRowsAtIndexPaths:(NSArray<NSIndexPath *> *)paths {
  [self _apxLayoutNow];
  for (NSIndexPath *p in paths) {
    UITableViewCell *c = _cells[p];
    if (!c || ![self _apxHas:p]) continue;
    _laying = YES;
    _reconfiguring = p;
    UITableViewCell *now = [_dataSource tableView:self cellForRowAtIndexPath:p];
    _reconfiguring = nil;
    _laying = NO;
    if (now && now != c) {
      now.frame = c.frame;
      [_cells removeObjectForKey:p];
      [self _apxRecycle:c from:p shown:YES];
      _cells[p] = now;
      [self insertSubview:now atIndex:[self _apxLowest]];
    }
    [self _apxDress:_cells[p] at:p];
    [self _apxForget:p];
  }
  [self setNeedsLayout];
}
- (void)_apxRefit:(UITableViewCell *)c {  // its content says that it needs another height
  NSIndexPath *p = c->_path;
  if (_laying || _selfSizingInvalidation == UITableViewSelfSizingInvalidationDisabled || !p || _cells[p] != c || ![self _apxHas:p]) return;
  [self _apxForget:p];
  [self setNeedsLayout];
}
// Its height is measured again, unless it was given.
- (void)_apxForget:(NSIndexPath *)p {
  if (_rowHeight >= 0 && ![self.delegate respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)]) return;
  ApxTableSection *s = _sections[p.section];
  s->known[p.row] = NO;
  if (_cells[p]) [self _apxMeasure:_cells[p] at:p];
  if (!_laying) [self _apxPlace];
}

- (void)_apxApply:(ApxListUpdates *)u {
  if (_swiped) [self _apxCloseSwipe];
  [self _apxStopDrag];
  _indexLoaded = NO;
  [self _apxDropDirtyRows];  // reloadData came just before; the data has changed since, so no row can be asked for
  NSMutableArray *before = [NSMutableArray array];
  for (ApxTableSection *s in _sections) [before addObject:@(s->rows)];
  NSArray<NSNumber *> *after = counts(self);
  [u resolveFrom:before to:after];
  [_holding changed:u];

  _prefetched = nil;
  [self _apxEmptyReady];
  NSArray<ApxTableSection *> *old = [_sections copy];
  [_sections removeAllObjects];
  for (NSNumber *n in after) [_sections addObject:[[ApxTableSection alloc] initWithRows:n.integerValue]];
  for (NSUInteger i = 0; i < _sections.count; i++) [self _apxFill:i];
  _placed = NO;

  // Measured heights of rows that stay, and header views of sections that stay.
  BOOL measured = !(_rowHeight >= 0 &&
                    ![self.delegate respondsToSelector:@selector(tableView:heightForRowAtIndexPath:)]) && !u.empty;
  for (NSUInteger i = 0; i < old.count; i++) {
    ApxTableSection *a = old[i];
    NSInteger to = [u sectionAfter:i];
    BOOL stays = to != NSNotFound && ![u reloadsSection:i];
    if (measured && stays) {
      for (NSInteger r = 0; r < a->rows; r++) {
        NSIndexPath *p = a->known[r] ? [NSIndexPath indexPathForRow:r inSection:i] : nil;
        NSIndexPath *q = p && ![u reloads:p] ? [u pathAfter:p] : nil;
        if (q && !_sections[q.section]->known[q.row]) {
          _sections[q.section]->known[q.row] = YES;
          _sections[q.section]->heights[q.row] = a->heights[r];
        }
      }
    }
    if (stays) {
      ApxTableSection *b = _sections[to];
      b->headerView = a->headerView, b->footerView = a->footerView;
      if (!b->headerKnown && a->headerKnown) b->header = a->header, b->headerKnown = YES;
      if (!b->footerKnown && a->footerKnown) b->footer = a->footer, b->footerKnown = YES;
      a->headerView = a->footerView = nil;
    } else {
      [self _apxDrop:a->headerView section:i footer:NO];
      [self _apxDrop:a->footerView section:i footer:YES];
      a->headerView = a->footerView = nil;
    }
  }

  NSDictionary<NSIndexPath *, UITableViewCell *> *cells = _cells;
  _cells = [NSMutableDictionary dictionary];
  NSMutableArray<NSIndexPath *> *gone = [NSMutableArray array];
  for (NSIndexPath *p in cells) {
    NSIndexPath *q = [u reloads:p] ? nil : [u pathAfter:p];
    if (!q) {
      [gone addObject:p];
      continue;
    }
    _cells[q] = cells[p];
  }
  for (NSIndexPath *p in gone) [self _apxRecycle:cells[p] from:p shown:YES];
  NSMutableArray *selection = [NSMutableArray array];
  for (NSIndexPath *p in _selection) {
    NSIndexPath *q = [u reloads:p] ? nil : [u pathAfter:p];
    if (q) [selection addObject:q];
  }
  _selection = selection;
  if (_pressed) _pressed = [u pathAfter:_pressed];
  for (NSIndexPath *p in _cells) [self _apxDress:_cells[p] at:p];
  if (u.empty)  // beginUpdates and endUpdates alone: only heights changed
    for (NSIndexPath *p in _cells.allKeys) [self _apxForget:p];
  [self _apxPlace];
  [self setNeedsLayout];
  if (self.window) [self layoutIfNeeded];
}
@end

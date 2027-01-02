// Lines of items. Everything is computed once in plain arrays, "along" the scrolling and "across" it, and attributes
// are made for what is asked for.
#import "UICollectionView_Private.h"
#include <math.h>
#include <stdlib.h>

const CGSize UICollectionViewFlowLayoutAutomaticSize = {CGFLOAT_MAX, CGFLOAT_MAX};

typedef struct { double along, across, length, breadth; } Box;  // an item's place in its section
typedef struct { NSInteger first, count; double start, length; } Line;

@interface ApxFlowSection : NSObject {
 @public
  NSInteger _count, _lineCount;
  CGSize *_sizes;  // as the app gave them, or as the cells asked for
  Box *_boxes;
  Line *_lines;
  UIEdgeInsets _inset;
  double _lineSpacing, _itemSpacing;
  CGSize _headerSize, _footerSize;
  double _start, _end, _header, _footer;  // _header, _footer: lengths
}
@end
@implementation ApxFlowSection
- (void)dealloc {
  free(_sizes);
  free(_boxes);
  free(_lines);
}
@end

@implementation UICollectionViewFlowLayoutInvalidationContext
@end

@implementation UICollectionViewFlowLayout {
  NSMutableArray<ApxFlowSection *> *_sections;
  BOOL _asked, _placed, _estimates;  // the delegate answered; the boxes are right
  BOOL _asking;  // the delegate, which may ask the layout something before it answers: it gets what there was
  double _across, _length;
  CGSize _madeFor;
}
- (instancetype)init {
  if ((self = [super init])) {
    _minimumLineSpacing = _minimumInteritemSpacing = 10;
    _itemSize = CGSizeMake(50, 50);
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    if ([c containsValueForKey:@"UILineSpacing"]) _minimumLineSpacing = [c decodeDoubleForKey:@"UILineSpacing"];
    if ([c containsValueForKey:@"UIInteritemSpacing"])
      _minimumInteritemSpacing = [c decodeDoubleForKey:@"UIInteritemSpacing"];
    if ([c containsValueForKey:@"UIItemSize"]) _itemSize = [c decodeCGSizeForKey:@"UIItemSize"];
    if ([c containsValueForKey:@"UIEstimatedItemSize"])
      _estimatedItemSize = [c decodeCGSizeForKey:@"UIEstimatedItemSize"];
    if ([c containsValueForKey:@"UIHeaderReferenceSize"])
      _headerReferenceSize = [c decodeCGSizeForKey:@"UIHeaderReferenceSize"];
    if ([c containsValueForKey:@"UIFooterReferenceSize"])
      _footerReferenceSize = [c decodeCGSizeForKey:@"UIFooterReferenceSize"];
    if ([c containsValueForKey:@"UISectionInset"]) _sectionInset = [c decodeUIEdgeInsetsForKey:@"UISectionInset"];
    _scrollDirection = [c decodeIntegerForKey:@"UIScrollDirection"];
  }
  return self;
}
+ (Class)invalidationContextClass { return [UICollectionViewFlowLayoutInvalidationContext class]; }

#define SETTER(name, type, ivar, same) \
  -(void)name : (type)value {          \
    if (same) return;                  \
    ivar = value;                      \
    [self invalidateLayout];           \
  }
SETTER(setMinimumLineSpacing, CGFloat, _minimumLineSpacing, value == _minimumLineSpacing)
SETTER(setMinimumInteritemSpacing, CGFloat, _minimumInteritemSpacing, value == _minimumInteritemSpacing)
SETTER(setItemSize, CGSize, _itemSize, CGSizeEqualToSize(value, _itemSize))
SETTER(setEstimatedItemSize, CGSize, _estimatedItemSize, CGSizeEqualToSize(value, _estimatedItemSize))
SETTER(setScrollDirection, UICollectionViewScrollDirection, _scrollDirection, value == _scrollDirection)
SETTER(setHeaderReferenceSize, CGSize, _headerReferenceSize, CGSizeEqualToSize(value, _headerReferenceSize))
SETTER(setFooterReferenceSize, CGSize, _footerReferenceSize, CGSizeEqualToSize(value, _footerReferenceSize))
SETTER(setSectionInset, UIEdgeInsets, _sectionInset, UIEdgeInsetsEqualToEdgeInsets(value, _sectionInset))
SETTER(setSectionInsetReference, UICollectionViewFlowLayoutSectionInsetReference, _sectionInsetReference,
       value == _sectionInsetReference)
SETTER(setSectionHeadersPinToVisibleBounds, BOOL, _sectionHeadersPinToVisibleBounds,
       value == _sectionHeadersPinToVisibleBounds)
SETTER(setSectionFootersPinToVisibleBounds, BOOL, _sectionFootersPinToVisibleBounds,
       value == _sectionFootersPinToVisibleBounds)

- (void)invalidateLayoutWithContext:(UICollectionViewLayoutInvalidationContext *)context {
  UICollectionViewFlowLayoutInvalidationContext *f =
      [context isKindOfClass:[UICollectionViewFlowLayoutInvalidationContext class]] ? (id)context : nil;
  if (!f || context.invalidateEverything || context.invalidateDataSourceCounts || f.invalidateFlowLayoutDelegateMetrics)
    _asked = _placed = NO;
  else if (f.invalidateFlowLayoutAttributes || context->_items.count)
    _placed = NO;
  [super invalidateLayoutWithContext:context];
}
- (void)_apxDataChanged:(ApxListUpdates *)updates {
  _asked = _placed = NO;
  [super _apxDataChanged:updates];
}

- (void)_apxInsetsChanged { [self invalidateLayout]; }

// ---- Computing ----

- (void)_apxAsk {
  UICollectionView *v = _collection;
  id<UICollectionViewDelegateFlowLayout> d = (id)v.delegate;
  BOOL sizes = [d respondsToSelector:@selector(collectionView:layout:sizeForItemAtIndexPath:)];
  BOOL insets = [d respondsToSelector:@selector(collectionView:layout:insetForSectionAtIndex:)];
  BOOL lines = [d respondsToSelector:@selector(collectionView:layout:minimumLineSpacingForSectionAtIndex:)];
  BOOL items = [d respondsToSelector:@selector(collectionView:layout:minimumInteritemSpacingForSectionAtIndex:)];
  BOOL headers = [d respondsToSelector:@selector(collectionView:layout:referenceSizeForHeaderInSection:)];
  BOOL footers = [d respondsToSelector:@selector(collectionView:layout:referenceSizeForFooterInSection:)];
  CGSize e = _estimatedItemSize, first = _itemSize;
  _estimates = e.width != 0 || e.height != 0;
  if (_estimates && !CGSizeEqualToSize(e, UICollectionViewFlowLayoutAutomaticSize)) first = e;
  UIEdgeInsets more = UIEdgeInsetsZero, a = v.adjustedContentInset;
  if (_sectionInsetReference == UICollectionViewFlowLayoutSectionInsetFromSafeArea) more = v.safeAreaInsets;
  if (_sectionInsetReference == UICollectionViewFlowLayoutSectionInsetFromLayoutMargins) more = v.layoutMargins;
  // Only across the scrolling, and only what the content inset does not keep free already.
  BOOL across = _scrollDirection == UICollectionViewScrollDirectionHorizontal;
  if (_sectionInsetReference == UICollectionViewFlowLayoutSectionInsetFromContentInset) more = UIEdgeInsetsZero;
  else if (across) more = UIEdgeInsetsMake(MAX(0, more.top - a.top), 0, MAX(0, more.bottom - a.bottom), 0);
  else more = UIEdgeInsetsMake(0, MAX(0, more.left - a.left), 0, MAX(0, more.right - a.right));

  _sections = [NSMutableArray array];
  NSInteger n = v.numberOfSections;
  for (NSInteger s = 0; s < n; s++) {
    ApxFlowSection *f = [[ApxFlowSection alloc] init];
    f->_count = [v numberOfItemsInSection:s];
    f->_sizes = malloc((f->_count + 1) * sizeof *f->_sizes);
    for (NSInteger i = 0; i < f->_count; i++) {
      f->_sizes[i] = sizes ? [d collectionView:v layout:self
                                 sizeForItemAtIndexPath:[NSIndexPath indexPathForItem:i inSection:s]]
                           : first;
    }
    f->_inset = insets ? [d collectionView:v layout:self insetForSectionAtIndex:s] : _sectionInset;
    f->_inset.top += more.top, f->_inset.left += more.left;
    f->_inset.bottom += more.bottom, f->_inset.right += more.right;
    f->_lineSpacing =
        lines ? [d collectionView:v layout:self minimumLineSpacingForSectionAtIndex:s] : _minimumLineSpacing;
    f->_itemSpacing =
        items ? [d collectionView:v layout:self minimumInteritemSpacingForSectionAtIndex:s] : _minimumInteritemSpacing;
    f->_headerSize =
        headers ? [d collectionView:v layout:self referenceSizeForHeaderInSection:s] : _headerReferenceSize;
    f->_footerSize =
        footers ? [d collectionView:v layout:self referenceSizeForFooterInSection:s] : _footerReferenceSize;
    [_sections addObject:f];
  }
}

static void placeLine(ApxFlowSection *f, Line *line, double breadth, double before, BOOL last) {
  Box *b = f->_boxes + line->first;
  double left = breadth, longest = 0;
  NSInteger used = 0;
  // The last line is spaced as if it went on with more items like its last one, so that columns stay columns.
  while (used < line->count || last) {
    double w = b[MIN(used, line->count - 1)].breadth + (used ? f->_itemSpacing : 0);
    if (left + 0.001 < w || (last && used >= line->count && w <= 0)) break;
    left -= w;
    used++;
  }
  if (used < line->count) used = line->count, left = 0;  // one item that is too large
  double gap = used > 1 ? f->_itemSpacing + left / (used - 1) : 0, x = before + (used == 1 ? left / 2 : 0);
  for (NSInteger i = 0; i < line->count; i++) longest = MAX(longest, b[i].length);
  line->length = longest;
  for (NSInteger i = 0; i < line->count; i++) {
    b[i].across = apx_pixel(x);
    b[i].along = apx_pixel(line->start + (longest - b[i].length) / 2);
    x += b[i].breadth + gap;
  }
}
- (double)_apxPlace:(ApxFlowSection *)f from:(double)at down:(BOOL)down {
  double before = down ? f->_inset.left : f->_inset.top, after = down ? f->_inset.right : f->_inset.bottom;
  double breadth = MAX(0, _across - before - after);
  f->_start = at;
  f->_header = MAX(0, down ? f->_headerSize.height : f->_headerSize.width);
  f->_footer = MAX(0, down ? f->_footerSize.height : f->_footerSize.width);
  at += f->_header + (down ? f->_inset.top : f->_inset.left);
  free(f->_boxes);
  free(f->_lines);
  f->_boxes = malloc((f->_count + 1) * sizeof *f->_boxes);
  f->_lines = NULL;
  f->_lineCount = 0;
  NSInteger room = 0;
  double used = 0;
  BOOL wide = NO;
  for (NSInteger i = 0; i < f->_count; i++) {
    CGSize s = f->_sizes[i];
    Box *b = &f->_boxes[i];
    b->breadth = down ? s.width : s.height;
    b->length = down ? s.height : s.width;
    wide |= b->breadth > breadth + 0.001;
    BOOL fits = f->_lineCount && used + f->_itemSpacing + b->breadth <= breadth + 0.001;
    if (!fits) {
      if (f->_lineCount == room) f->_lines = realloc(f->_lines, (room = room ? room * 2 : 8) * sizeof *f->_lines);
      f->_lines[f->_lineCount++] = (Line){.first = i};
      used = 0;
    }
    Line *l = &f->_lines[f->_lineCount - 1];
    used += b->breadth + (l->count ? f->_itemSpacing : 0);
    l->count++;
  }
  for (NSInteger i = 0; i < f->_lineCount; i++) {
    f->_lines[i].start = at;
    placeLine(f, &f->_lines[i], breadth, before, i == f->_lineCount - 1);
    at += f->_lines[i].length + (i + 1 < f->_lineCount ? f->_lineSpacing : 0);
  }
  if (wide && _across > 0) {
    static BOOL told;
    if (!told)
      NSLog(
          @"The behavior of the UICollectionViewFlowLayout is not defined because:\nthe item %@ must be less than the "
          @"%@ of the UICollectionView minus the section insets %@ values, minus the content insets %@ values.",
          down ? @"width" : @"height", down ? @"width" : @"height", down ? @"left and right" : @"top and bottom",
          down ? @"left and right" : @"top and bottom");
    told = YES;
  }
  at += (down ? f->_inset.bottom : f->_inset.right) + f->_footer;
  return f->_end = at;
}
- (void)prepareLayout {
  [super prepareLayout];
  [self _apxComplete];
}
// Subclasses set itemSize and the like in their prepareLayout after they called this class's, and may go on with
// asking it for attributes: what they get already fits the new sizes.
- (void)_apxLate {
  UICollectionView *v = _collection;
  if (!_placed && !_asking && v && v->_preparing) [self _apxComplete];
}
- (void)_apxComplete {
  UICollectionView *v = _collection;
  if (!v) return;
  BOOL down = _scrollDirection == UICollectionViewScrollDirectionVertical;
  UIEdgeInsets a = v.adjustedContentInset;
  CGSize size = v.bounds.size;
  double across = down ? size.width - a.left - a.right : size.height - a.top - a.bottom;
  if (across < 0) across = 0;
  if (_asked && _placed && across == _across) return;
  if (!_asked) {
    _asking = YES;
    [self _apxAsk];
    _asking = NO;
  }
  _asked = _placed = YES;
  _across = across;
  [_measured enumerateKeysAndObjectsUsingBlock:^(id key, NSValue *value, BOOL *stop) {
    if (![key isKindOfClass:[NSIndexPath class]]) return;
    NSIndexPath *p = key;
    if (p.section >= (NSInteger)self->_sections.count || p.item >= self->_sections[p.section]->_count) return;
    self->_sections[p.section]->_sizes[p.item] = value.CGSizeValue;
  }];
  double at = 0;
  for (ApxFlowSection *f in _sections) at = [self _apxPlace:f from:at down:down];
  _length = at;
}
- (CGSize)collectionViewContentSize {
  [self _apxLate];
  return _scrollDirection == UICollectionViewScrollDirectionVertical ? CGSizeMake(_across, _length)
                                                                     : CGSizeMake(_length, _across);
}

// ---- Answering ----

static CGRect rectOf(BOOL down, double along, double across, double length, double breadth) {
  return down ? CGRectMake(across, along, breadth, length) : CGRectMake(along, across, length, breadth);
}
- (UICollectionViewLayoutAttributes *)_apxItem:(NSInteger)i of:(NSInteger)s {
  Box *b = &_sections[s]->_boxes[i];
  UICollectionViewLayoutAttributes *a = [[[self class] layoutAttributesClass]
      layoutAttributesForCellWithIndexPath:[NSIndexPath indexPathForItem:i inSection:s]];
  a.frame =
      rectOf(_scrollDirection == UICollectionViewScrollDirectionVertical, b->along, b->across, b->length, b->breadth);
  a->_fitsWidth = a->_fitsHeight = _estimates;
  return a;
}
// A pinned view stays in sight as long as its section does.
- (UICollectionViewLayoutAttributes *)_apxEnd:(BOOL)footer of:(NSInteger)s {
  ApxFlowSection *f = _sections[s];
  double length = footer ? f->_footer : f->_header, at = footer ? f->_end - length : f->_start;
  if (length <= 0) return nil;
  BOOL down = _scrollDirection == UICollectionViewScrollDirectionVertical, pinned = NO;
  if (footer ? _sectionFootersPinToVisibleBounds : _sectionHeadersPinToVisibleBounds) {
    CGRect b = UIEdgeInsetsInsetRect(_collection.bounds, _collection.adjustedContentInset);
    double low = down ? CGRectGetMinY(b) : CGRectGetMinX(b), high = down ? CGRectGetMaxY(b) : CGRectGetMaxX(b),
           was = at;
    if (footer) at = MAX(MIN(at, high - length), f->_start + f->_header);
    else at = MIN(MAX(at, low), MAX(f->_start, f->_end - f->_footer - length));
    pinned = at != was;
  }
  UICollectionViewLayoutAttributes *a = [[[self class] layoutAttributesClass]
      layoutAttributesForSupplementaryViewOfKind:footer ? UICollectionElementKindSectionFooter
                                                        : UICollectionElementKindSectionHeader
                                   withIndexPath:[NSIndexPath indexPathForItem:0 inSection:s]];
  a.frame = rectOf(down, at, 0, length, _across);
  if (pinned || (footer ? _sectionFootersPinToVisibleBounds : _sectionHeadersPinToVisibleBounds)) a.zIndex = 10;
  return a;
}
- (NSArray *)layoutAttributesForElementsInRect:(CGRect)rect {
  [self _apxLate];
  NSMutableArray *found = [NSMutableArray array];
  BOOL down = _scrollDirection == UICollectionViewScrollDirectionVertical;
  double low = down ? CGRectGetMinY(rect) : CGRectGetMinX(rect),
         high = down ? CGRectGetMaxY(rect) : CGRectGetMaxX(rect);
  double left = down ? CGRectGetMinX(rect) : CGRectGetMinY(rect),
         right = down ? CGRectGetMaxX(rect) : CGRectGetMaxY(rect);
  NSInteger from = 0, to = _sections.count, all = to;
  while (from < to) {
    NSInteger mid = (from + to) / 2;
    if (_sections[mid]->_end < low) from = mid + 1;
    else to = mid;
  }
  for (NSInteger s = from; s < all && _sections[s]->_start <= high; s++) {
    ApxFlowSection *f = _sections[s];
    for (int footer = 0; footer < 2; footer++) {
      if (footer) {
        NSInteger a = 0, b = f->_lineCount;
        while (a < b) {
          NSInteger mid = (a + b) / 2;
          if (f->_lines[mid].start + f->_lines[mid].length < low) a = mid + 1;
          else b = mid;
        }
        for (; a < f->_lineCount && f->_lines[a].start <= high; a++) {
          Line *l = &f->_lines[a];
          for (NSInteger i = l->first; i < l->first + l->count; i++) {
            Box *box = &f->_boxes[i];
            if (box->along < high && box->along + box->length > low && box->across < right &&
                box->across + box->breadth > left)
              [found addObject:[self _apxItem:i of:s]];
          }
        }
      }
      UICollectionViewLayoutAttributes *end = [self _apxEnd:footer of:s];
      if (end && CGRectIntersectsRect(end.frame, rect)) [found addObject:end];
    }
  }
  return found;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
  [self _apxLate];
  if (path.section < 0 || path.section >= (NSInteger)_sections.count) return nil;
  if (path.item < 0 || path.item >= _sections[path.section]->_count || !_sections[path.section]->_boxes) return nil;
  return [self _apxItem:path.item of:path.section];
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind
                                                                     atIndexPath:(NSIndexPath *)path {
  BOOL footer = [kind isEqualToString:UICollectionElementKindSectionFooter];
  if (!footer && ![kind isEqualToString:UICollectionElementKindSectionHeader]) return nil;
  [self _apxLate];
  if (path.section < 0 || path.section >= (NSInteger)_sections.count || path.item != 0) return nil;
  return [self _apxEnd:footer of:path.section];
}

- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)bounds {
  CGRect now = _collection.bounds;
  if ((_sectionHeadersPinToVisibleBounds || _sectionFootersPinToVisibleBounds) && !CGRectEqualToRect(bounds, now))
    return YES;
  return _scrollDirection == UICollectionViewScrollDirectionVertical ? bounds.size.width != now.size.width
                                                                     : bounds.size.height != now.size.height;
}
- (UICollectionViewLayoutInvalidationContext *)invalidationContextForBoundsChange:(CGRect)bounds {
  UICollectionViewFlowLayoutInvalidationContext *c = (id)[super invalidationContextForBoundsChange:bounds];
  if ([c isKindOfClass:[UICollectionViewFlowLayoutInvalidationContext class]] &&
      !CGSizeEqualToSize(bounds.size, _collection.bounds.size))
    c.invalidateFlowLayoutDelegateMetrics = c.invalidateFlowLayoutAttributes = YES;
  return c;
}
- (BOOL)_apxAsksViews:(UICollectionViewLayoutAttributes *)attributes {
  return (_estimates && attributes->_category == UICollectionElementCategoryCell) || [self _apxSubclassAsks:attributes];
}
- (BOOL)_apxSubclassAsks:(UICollectionViewLayoutAttributes *)attributes {
  SEL sel = @selector(shouldInvalidateLayoutForPreferredLayoutAttributes:withOriginalAttributes:);
  return [[self class] instanceMethodForSelector:sel] != [UICollectionViewFlowLayout instanceMethodForSelector:sel];
}
- (BOOL)shouldInvalidateLayoutForPreferredLayoutAttributes:(UICollectionViewLayoutAttributes *)preferred
                                    withOriginalAttributes:(UICollectionViewLayoutAttributes *)original {
  return _estimates && original->_category == UICollectionElementCategoryCell &&
         (fabs(preferred.size.width - original.size.width) > 0.01 ||
          fabs(preferred.size.height - original.size.height) > 0.01);
}
- (UICollectionViewLayoutInvalidationContext *)
    invalidationContextForPreferredLayoutAttributes:(UICollectionViewLayoutAttributes *)preferred
                             withOriginalAttributes:(UICollectionViewLayoutAttributes *)original {
  [self _apxRemember:preferred];
  return [super invalidationContextForPreferredLayoutAttributes:preferred withOriginalAttributes:original];
}
@end

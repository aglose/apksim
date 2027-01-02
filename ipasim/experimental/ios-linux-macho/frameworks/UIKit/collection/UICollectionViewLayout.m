// The base class of layouts: the contract that subclasses fill in, and what an update does to elements unless they say
// something else.
#import "Collection_Private.h"
#include <math.h>
#include <objc/runtime.h>

NSString *const UICollectionElementKindSectionHeader = @"UICollectionElementKindSectionHeader",
                *const UICollectionElementKindSectionFooter = @"UICollectionElementKindSectionFooter";

@implementation ApxScrollArea
@end

@implementation ApxElementKey
+ (instancetype)kind:(NSString *)kind path:(NSIndexPath *)path category:(UICollectionElementCategory)category {
  ApxElementKey *k = [[self alloc] init];
  k->_kind = kind, k->_path = path, k->_category = category;
  return k;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return _path.hash * 31 + _kind.hash + _category; }
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[ApxElementKey class]]) return NO;
  ApxElementKey *k = other;
  return k->_category == _category && [k->_path isEqual:_path] && [k->_kind isEqualToString:_kind];
}
@end

// ---- Attributes ----

@implementation UICollectionViewLayoutAttributes
+ (instancetype)_apxAt:(NSIndexPath *)path category:(UICollectionElementCategory)category kind:(NSString *)kind {
  UICollectionViewLayoutAttributes *a = [[self alloc] init];
  a->_indexPath = path, a->_category = category, a->_kind = [kind copy];
  return a;
}
+ (instancetype)layoutAttributesForCellWithIndexPath:(NSIndexPath *)path {
  return [self _apxAt:path category:UICollectionElementCategoryCell kind:nil];
}
+ (instancetype)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind withIndexPath:(NSIndexPath *)path {
  return [self _apxAt:path category:UICollectionElementCategorySupplementaryView kind:kind];
}
+ (instancetype)layoutAttributesForDecorationViewOfKind:(NSString *)kind withIndexPath:(NSIndexPath *)path {
  return [self _apxAt:path category:UICollectionElementCategoryDecorationView kind:kind];
}
- (instancetype)init {
  if ((self = [super init])) {
    _alpha = 1;
    _transform3D = CATransform3DIdentity;
    _area = -1;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICollectionViewLayoutAttributes *a = [[[self class] allocWithZone:zone] init];
  a->_center = _center, a->_size = _size, a->_transform3D = _transform3D, a->_alpha = _alpha, a->_zIndex = _zIndex;
  a->_indexPath = _indexPath, a->_category = _category, a->_kind = _kind, a->_hidden = _hidden, a->_turned = _turned;
  a->_fitsWidth = _fitsWidth, a->_fitsHeight = _fitsHeight, a->_ofItem = _ofItem, a->_area = _area, a->_list = _list;
  a->_fill = _fill, a->_lineColor = _lineColor;
  return a;
}
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[UICollectionViewLayoutAttributes class]]) return NO;
  UICollectionViewLayoutAttributes *a = other;
  if (!CGPointEqualToPoint(a->_center, _center) || !CGSizeEqualToSize(a->_size, _size) || a->_alpha != _alpha ||
      a->_zIndex != _zIndex || a->_hidden != _hidden || a->_category != _category || a->_area != _area)
    return NO;
  if ((a->_turned || _turned) && !CATransform3DEqualToTransform(a->_transform3D, _transform3D)) return NO;
  struct ApxListPlace *p = &_list, *q = &a->_list;
  if (p->inList != q->inList || p->first != q->first || p->last != q->last || p->line != q->line ||
      p->topLine != q->topLine || p->header != q->header || p->footer != q->footer || p->appearance != q->appearance ||
      p->lineLeading != q->lineLeading || p->lineTrailing != q->lineTrailing || p->topLeading != q->topLeading ||
      p->topTrailing != q->topTrailing || a->_lineColor != _lineColor)
    return NO;
  return (a->_indexPath == _indexPath || [a->_indexPath isEqual:_indexPath]) &&
         (a->_kind == _kind || [a->_kind isEqualToString:_kind]);
}
- (NSUInteger)hash { return _indexPath.hash * 31 + _kind.hash + _category; }
- (NSString *)description {
  NSString *what = _category == UICollectionElementCategoryCell ? @""
                   : _category == UICollectionElementCategorySupplementaryView
                       ? [NSString stringWithFormat:@"element kind: (%@); ", _kind]
                       : [NSString stringWithFormat:@"decoration kind: (%@); ", _kind];
  NSMutableString *s = [NSMutableString
      stringWithFormat:@"<%@: %p; %@index path: (%ld-%ld); frame = %@", [self class], self, what,
                       (long)[_indexPath indexAtPosition:0], (long)[_indexPath indexAtPosition:1],
                       NSStringFromCGRect(self.frame)];
  if (_alpha != 1) [s appendFormat:@"; alpha = %g", _alpha];
  if (_turned) [s appendFormat:@"; transform = %@", NSStringFromCGAffineTransform(self.transform)];
  [s appendFormat:@"; zIndex = %ld;%@>", (long)_zIndex, _hidden ? @" hidden;" : @""];
  return s;
}
- (id)_apxKey {
  if (_category == UICollectionElementCategoryCell) return _indexPath;
  return [ApxElementKey kind:_kind path:_indexPath category:_category];
}
- (UICollectionElementCategory)representedElementCategory { return _category; }
- (NSString *)representedElementKind { return _kind; }
- (CGRect)frame {
  CGRect r = CGRectMake(-_size.width / 2, -_size.height / 2, _size.width, _size.height);
  if (_turned) r = CGRectApplyAffineTransform(r, self.transform);
  return CGRectOffset(r, _center.x, _center.y);
}
- (void)setFrame:(CGRect)f {
  if (_turned && !CGAffineTransformIsIdentity(self.transform))
    _size = CGRectApplyAffineTransform((CGRect){CGPointZero, f.size}, CGAffineTransformInvert(self.transform)).size;
  else
    _size = f.size;
  _center = CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f));
}
- (CGRect)bounds { return (CGRect){CGPointZero, _size}; }
- (void)setBounds:(CGRect)b {
  if (!CGPointEqualToPoint(b.origin, CGPointZero))
    [NSException raise:NSInternalInconsistencyException
                format:@"UICollectionViewLayoutAttributes: -setBounds: only supported with a zero origin, not %@",
                       NSStringFromCGRect(b)];
  _size = b.size;
}
- (CGPoint)center { return _center; }
- (void)setCenter:(CGPoint)c { _center = c; }
- (CGSize)size { return _size; }
- (void)setSize:(CGSize)s { _size = s; }
- (CATransform3D)transform3D { return _transform3D; }
- (void)setTransform3D:(CATransform3D)t {
  _transform3D = t;
  _turned = !CATransform3DIsIdentity(t);
}
- (CGAffineTransform)transform { return CATransform3DGetAffineTransform(_transform3D); }
- (void)setTransform:(CGAffineTransform)t { self.transform3D = CATransform3DMakeAffineTransform(t); }
- (CGFloat)alpha { return _alpha; }
- (void)setAlpha:(CGFloat)alpha { _alpha = alpha; }
- (NSInteger)zIndex { return _zIndex; }
- (void)setZIndex:(NSInteger)z { _zIndex = z; }
- (BOOL)isHidden { return _hidden; }
- (void)setHidden:(BOOL)hidden { _hidden = hidden; }
- (NSIndexPath *)indexPath { return _indexPath; }
- (void)setIndexPath:(NSIndexPath *)path { _indexPath = path; }
@end

// ---- Invalidation ----

@implementation UICollectionViewLayoutInvalidationContext
- (BOOL)invalidateEverything { return _everything; }
- (BOOL)invalidateDataSourceCounts { return _counts; }
- (void)invalidateItemsAtIndexPaths:(NSArray<NSIndexPath *> *)paths {
  if (!_items) _items = [NSMutableArray array];
  [_items addObjectsFromArray:paths];
}
static void addPaths(NSMutableDictionary<NSString *, NSMutableArray<NSIndexPath *> *> *__strong *all, NSString *kind,
                     NSArray *paths) {
  if (!*all) *all = [NSMutableDictionary dictionary];
  if (!(*all)[kind]) (*all)[kind] = [NSMutableArray array];
  [(*all)[kind] addObjectsFromArray:paths];
}
- (void)invalidateSupplementaryElementsOfKind:(NSString *)kind atIndexPaths:(NSArray<NSIndexPath *> *)paths {
  addPaths(&_supplementary, kind, paths);
}
- (void)invalidateDecorationElementsOfKind:(NSString *)kind atIndexPaths:(NSArray<NSIndexPath *> *)paths {
  addPaths(&_decorations, kind, paths);
}
- (NSArray<NSIndexPath *> *)invalidatedItemIndexPaths { return [_items copy]; }
- (NSDictionary *)invalidatedSupplementaryIndexPaths { return [_supplementary copy]; }
- (NSDictionary *)invalidatedDecorationIndexPaths { return [_decorations copy]; }
- (NSArray<NSIndexPath *> *)previousIndexPathsForInteractivelyMovingItems { return _movingFrom; }
- (NSArray<NSIndexPath *> *)targetIndexPathsForInteractivelyMovingItems { return _movingTo; }
- (CGPoint)interactiveMovementTarget { return _movingAt; }
@end

@implementation UICollectionViewUpdateItem
- (NSIndexPath *)indexPathBeforeUpdate { return _before; }
- (NSIndexPath *)indexPathAfterUpdate { return _after; }
- (UICollectionUpdateAction)updateAction { return _action; }
- (NSString *)description {
  static NSString *const names[] = {@"insert", @"delete", @"reload", @"move", @"none"};
  return [NSString stringWithFormat:@"<%@: %p; index path before update: %@, index path after update: %@, action: %@>",
                                    [self class], self, _before, _after, names[MIN(4, MAX(0, _action))]];
}
@end

// ---- Layouts ----

@implementation UICollectionViewLayout
+ (Class)layoutAttributesClass { return [UICollectionViewLayoutAttributes class]; }
+ (Class)invalidationContextClass { return [UICollectionViewLayoutInvalidationContext class]; }
- (instancetype)init { return [super init]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (UICollectionView *)collectionView { return _collection; }

- (void)invalidateLayout {
  UICollectionViewLayoutInvalidationContext *c = [[[[self class] invalidationContextClass] alloc] init];
  c->_everything = YES;
  [self invalidateLayoutWithContext:c];
}
- (void)invalidateLayoutWithContext:(UICollectionViewLayoutInvalidationContext *)context {
  if (!context)
    [NSException raise:NSInternalInconsistencyException format:@"-[%@ %@]: the context is nil", [self class],
                       NSStringFromSelector(_cmd)];
  [_collection _apxInvalidated:context];
}
- (void)registerClass:(Class)c forDecorationViewOfKind:(NSString *)kind {
  if (!_registered) _registered = [NSMutableDictionary dictionary];
  _registered[kind] = c;
}
- (void)registerNib:(UINib *)nib forDecorationViewOfKind:(NSString *)kind {
  if (!_registered) _registered = [NSMutableDictionary dictionary];
  _registered[kind] = nib;
}

- (void)prepareLayout {}
- (void)_apxComplete {}
- (NSArray *)layoutAttributesForElementsInRect:(CGRect)rect { return nil; }
- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path { return nil; }
- (UICollectionViewLayoutAttributes *)layoutAttributesForSupplementaryViewOfKind:(NSString *)kind
                                                                     atIndexPath:(NSIndexPath *)path {
  return nil;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForDecorationViewOfKind:(NSString *)kind
                                                                  atIndexPath:(NSIndexPath *)path {
  return nil;
}
- (CGSize)collectionViewContentSize { return CGSizeZero; }
- (BOOL)shouldInvalidateLayoutForBoundsChange:(CGRect)bounds { return NO; }
- (UICollectionViewLayoutInvalidationContext *)invalidationContextForBoundsChange:(CGRect)bounds {
  return [[[[self class] invalidationContextClass] alloc] init];
}
- (BOOL)shouldInvalidateLayoutForPreferredLayoutAttributes:(UICollectionViewLayoutAttributes *)preferred
                                    withOriginalAttributes:(UICollectionViewLayoutAttributes *)original {
  return NO;
}
- (UICollectionViewLayoutInvalidationContext *)
    invalidationContextForPreferredLayoutAttributes:(UICollectionViewLayoutAttributes *)preferred
                             withOriginalAttributes:(UICollectionViewLayoutAttributes *)original {
  UICollectionViewLayoutInvalidationContext *c = [[[[self class] invalidationContextClass] alloc] init];
  if (original->_category == UICollectionElementCategoryCell)
    [c invalidateItemsAtIndexPaths:@[ original.indexPath ]];
  else if (original->_category == UICollectionElementCategorySupplementaryView)
    [c invalidateSupplementaryElementsOfKind:original->_kind atIndexPaths:@[ original.indexPath ]];
  return c;
}
- (CGPoint)targetContentOffsetForProposedContentOffset:(CGPoint)offset withScrollingVelocity:(CGPoint)velocity {
  return offset;
}
- (CGPoint)targetContentOffsetForProposedContentOffset:(CGPoint)offset { return offset; }
- (UIUserInterfaceLayoutDirection)developmentLayoutDirection { return UIUserInterfaceLayoutDirectionLeftToRight; }
- (BOOL)flipsHorizontallyInOppositeLayoutDirection { return NO; }

// ---- Updates ----
- (void)prepareForCollectionViewUpdates:(NSArray<UICollectionViewUpdateItem *> *)items {}
- (void)finalizeCollectionViewUpdates {}
- (void)prepareForAnimatedBoundsChange:(CGRect)old {}
- (void)finalizeAnimatedBoundsChange {}
- (void)prepareForTransitionToLayout:(UICollectionViewLayout *)layout {}
- (void)prepareForTransitionFromLayout:(UICollectionViewLayout *)layout {}
- (void)finalizeLayoutTransition {}
- (UICollectionViewLayoutAttributes *)initialLayoutAttributesForAppearingItemAtIndexPath:(NSIndexPath *)path {
  return [_collection _apxInitial:UICollectionElementCategoryCell kind:nil at:path];
}
- (UICollectionViewLayoutAttributes *)finalLayoutAttributesForDisappearingItemAtIndexPath:(NSIndexPath *)path {
  return [_collection _apxFinal:UICollectionElementCategoryCell kind:nil at:path];
}
- (UICollectionViewLayoutAttributes *)
    initialLayoutAttributesForAppearingSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
  return [_collection _apxInitial:UICollectionElementCategorySupplementaryView kind:kind at:path];
}
- (UICollectionViewLayoutAttributes *)
    finalLayoutAttributesForDisappearingSupplementaryElementOfKind:(NSString *)kind atIndexPath:(NSIndexPath *)path {
  return [_collection _apxFinal:UICollectionElementCategorySupplementaryView kind:kind at:path];
}
- (UICollectionViewLayoutAttributes *)initialLayoutAttributesForAppearingDecorationElementOfKind:(NSString *)kind
                                                                                     atIndexPath:(NSIndexPath *)path {
  return [_collection _apxInitial:UICollectionElementCategoryDecorationView kind:kind at:path];
}
- (UICollectionViewLayoutAttributes *)finalLayoutAttributesForDisappearingDecorationElementOfKind:(NSString *)kind
                                                                                      atIndexPath:(NSIndexPath *)path {
  return [_collection _apxFinal:UICollectionElementCategoryDecorationView kind:kind at:path];
}
- (NSArray<NSIndexPath *> *)indexPathsToDeleteForSupplementaryViewOfKind:(NSString *)kind { return @[]; }
- (NSArray<NSIndexPath *> *)indexPathsToDeleteForDecorationViewOfKind:(NSString *)kind { return @[]; }
- (NSArray<NSIndexPath *> *)indexPathsToInsertForSupplementaryViewOfKind:(NSString *)kind { return @[]; }
- (NSArray<NSIndexPath *> *)indexPathsToInsertForDecorationViewOfKind:(NSString *)kind { return @[]; }

// ---- Moving items with the finger ----
- (NSIndexPath *)targetIndexPathForInteractivelyMovingItem:(NSIndexPath *)from withPosition:(CGPoint)position {
  return [_collection indexPathForItemAtPoint:position] ?: from;
}
- (UICollectionViewLayoutAttributes *)layoutAttributesForInteractivelyMovingItemAtIndexPath:(NSIndexPath *)path
                                                                         withTargetPosition:(CGPoint)position {
  UICollectionViewLayoutAttributes *a = [[self layoutAttributesForItemAtIndexPath:path] copy];
  a.center = position;
  a.zIndex = NSIntegerMax;
  return a;
}
- (UICollectionViewLayoutInvalidationContext *)
    invalidationContextForInteractivelyMovingItems:(NSArray<NSIndexPath *> *)to
                                withTargetPosition:(CGPoint)position
                                previousIndexPaths:(NSArray<NSIndexPath *> *)from
                                  previousPosition:(CGPoint)previousPosition {
  UICollectionViewLayoutInvalidationContext *c = [[[[self class] invalidationContextClass] alloc] init];
  c->_movingFrom = [from copy], c->_movingTo = [to copy], c->_movingAt = position;
  return c;
}
- (UICollectionViewLayoutInvalidationContext *)
    invalidationContextForEndingInteractiveMovementOfItemsToFinalIndexPaths:(NSArray<NSIndexPath *> *)to
                                                         previousIndexPaths:(NSArray<NSIndexPath *> *)from
                                                          movementCancelled:(BOOL)cancelled {
  UICollectionViewLayoutInvalidationContext *c = [[[[self class] invalidationContextClass] alloc] init];
  c->_movingFrom = [from copy], c->_movingTo = [to copy];
  return c;
}

// ---- Sizes that views ask for ----
- (BOOL)_apxAsksViews:(UICollectionViewLayoutAttributes *)attributes {
  if (attributes->_category == UICollectionElementCategoryDecorationView) return NO;
  static IMP base;
  SEL sel = @selector(shouldInvalidateLayoutForPreferredLayoutAttributes:withOriginalAttributes:);
  if (!base) base = class_getMethodImplementation([UICollectionViewLayout class], sel);
  return class_getMethodImplementation(object_getClass(self), sel) != base;
}
- (void)_apxRemember:(UICollectionViewLayoutAttributes *)a {
  if (!_measured) _measured = [NSMutableDictionary dictionary];
  _measured[[a _apxKey]] = [NSValue valueWithCGSize:a->_size];
}
- (void)_apxDataChanged:(ApxListUpdates *)u {
  if (!_measured.count) return;
  if (!u) return [_measured removeAllObjects];
  NSMutableDictionary *now = [NSMutableDictionary dictionaryWithCapacity:_measured.count];
  [_measured enumerateKeysAndObjectsUsingBlock:^(id key, NSValue *size, BOOL *stop) {
    if ([key isKindOfClass:[NSIndexPath class]]) {
      if ([u reloads:key]) return;
      NSIndexPath *p = [u pathAfter:key];
      if (p) now[p] = size;
      return;
    }
    ApxElementKey *k = key;
    if (k->_path.length < 2) {
      now[k] = size;
      return;
    }
    NSInteger s = [u sectionAfter:k->_path.section];
    if (s == NSNotFound || [u reloadsSection:k->_path.section]) return;
    NSIndexPath *p = k->_path.section == s ? k->_path : [NSIndexPath indexPathForItem:k->_path.item inSection:s];
    now[[ApxElementKey kind:k->_kind path:p category:k->_category]] = size;
  }];
  _measured = now;
}
- (ApxScrollArea *)_apxArea:(NSInteger)section { return nil; }
- (void)_apxAreaScrolled:(NSInteger)section {}
- (void)_apxInsetsChanged {}
- (void)_apxAttached {}
- (UICollectionLayoutListConfiguration *)_apxListOf:(NSInteger)section { return nil; }
@end

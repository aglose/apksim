// What a compositional layout is described with: plain values for UICollectionViewCompositionalLayout.m.
#import "Compositional_Private.h"

@implementation NSCollectionLayoutDimension {
 @public
  ApxDim _dim;
}
static NSCollectionLayoutDimension *dimension(Class c, int type, double value) {
  NSCollectionLayoutDimension *d = [[c alloc] init];
  d->_dim = (ApxDim){type, value};
  return d;
}
+ (instancetype)fractionalWidthDimension:(CGFloat)v { return dimension(self, ApxFractionOfWidth, v); }
+ (instancetype)fractionalHeightDimension:(CGFloat)v { return dimension(self, ApxFractionOfHeight, v); }
+ (instancetype)absoluteDimension:(CGFloat)v { return dimension(self, ApxAbsolute, v); }
+ (instancetype)estimatedDimension:(CGFloat)v { return dimension(self, ApxEstimated, v); }
+ (instancetype)uniformAcrossSiblingsWithEstimate:(CGFloat)v { return dimension(self, ApxUniform, v); }
- (BOOL)isFractionalWidth { return _dim.type == ApxFractionOfWidth; }
- (BOOL)isFractionalHeight { return _dim.type == ApxFractionOfHeight; }
- (BOOL)isAbsolute { return _dim.type == ApxAbsolute; }
- (BOOL)isEstimated { return _dim.type == ApxEstimated; }
- (BOOL)isUniformAcrossSiblings { return _dim.type == ApxUniform; }
- (CGFloat)dimension { return _dim.value; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return (NSUInteger)(_dim.value * 1000) * 8 + _dim.type; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:[NSCollectionLayoutDimension class]]) return NO;
  ApxDim d = ((NSCollectionLayoutDimension *)o)->_dim;
  return d.type == _dim.type && d.value == _dim.value;
}
- (NSString *)description {
  static NSString *const names[] = {@"containerWidthFactor", @"containerHeightFactor", @"absolute", @"estimated",
                                    @"uniform"};
  return [NSString stringWithFormat:@"%@: %g", names[_dim.type], _dim.value];
}
@end
ApxDim apx_dim(NSCollectionLayoutDimension *d) { return d ? d->_dim : (ApxDim){ApxFractionOfWidth, 1}; }
double apx_length(ApxDim d, const double room[2]) {
  if (d.type == ApxFractionOfWidth) return d.value * room[0];
  if (d.type == ApxFractionOfHeight) return d.value * room[1];
  return d.value;
}

@implementation NSCollectionLayoutSize
+ (instancetype)sizeWithWidthDimension:(NSCollectionLayoutDimension *)w
                       heightDimension:(NSCollectionLayoutDimension *)h {
  NSCollectionLayoutSize *s = [[self alloc] init];
  s->_widthDimension = w, s->_heightDimension = h;
  return s;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (NSUInteger)hash { return _widthDimension.hash * 31 + _heightDimension.hash; }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[NSCollectionLayoutSize class]] &&
         [((NSCollectionLayoutSize *)o)->_widthDimension isEqual:_widthDimension] &&
         [((NSCollectionLayoutSize *)o)->_heightDimension isEqual:_heightDimension];
}
- (NSString *)description {
  return [NSString
      stringWithFormat:@"<%@: %p; width=%@; height=%@>", [self class], self, _widthDimension, _heightDimension];
}
@end

@implementation NSCollectionLayoutSpacing
+ (instancetype)flexibleSpacing:(CGFloat)v {
  NSCollectionLayoutSpacing *s = [[self alloc] init];
  s->_spacing = v, s->_isFlexibleSpacing = YES;
  return s;
}
+ (instancetype)fixedSpacing:(CGFloat)v {
  NSCollectionLayoutSpacing *s = [[self alloc] init];
  s->_spacing = v;
  return s;
}
- (BOOL)isFixedSpacing { return !_isFlexibleSpacing; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEqual:(id)o {
  return [o isKindOfClass:[NSCollectionLayoutSpacing class]] &&
         ((NSCollectionLayoutSpacing *)o)->_spacing == _spacing &&
         ((NSCollectionLayoutSpacing *)o)->_isFlexibleSpacing == _isFlexibleSpacing;
}
- (NSUInteger)hash { return (NSUInteger)(_spacing * 1000) * 2 + _isFlexibleSpacing; }
@end
static ApxGap gap(NSCollectionLayoutSpacing *s) { return (ApxGap){s.isFlexibleSpacing, s.spacing}; }

@implementation NSCollectionLayoutEdgeSpacing
+ (instancetype)spacingForLeading:(NSCollectionLayoutSpacing *)leading top:(NSCollectionLayoutSpacing *)top
                         trailing:(NSCollectionLayoutSpacing *)trailing bottom:(NSCollectionLayoutSpacing *)bottom {
  NSCollectionLayoutEdgeSpacing *s = [[self alloc] init];
  s->_leading = leading, s->_top = top, s->_trailing = trailing, s->_bottom = bottom;
  return s;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

@implementation NSCollectionLayoutAnchor
+ (instancetype)layoutAnchorWithEdges:(NSDirectionalRectEdge)edges {
  return [self layoutAnchorWithEdges:edges absoluteOffset:CGPointZero];
}
+ (instancetype)layoutAnchorWithEdges:(NSDirectionalRectEdge)edges absoluteOffset:(CGPoint)offset {
  NSCollectionLayoutAnchor *a = [[self alloc] init];
  a->_edges = edges, a->_offset = offset;
  return a;
}
+ (instancetype)layoutAnchorWithEdges:(NSDirectionalRectEdge)edges fractionalOffset:(CGPoint)offset {
  NSCollectionLayoutAnchor *a = [self layoutAnchorWithEdges:edges absoluteOffset:offset];
  a->_isFractionalOffset = YES;
  return a;
}
- (BOOL)isAbsoluteOffset { return !_isFractionalOffset; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Items ----

@implementation NSCollectionLayoutItem
@synthesize layoutSize = _layoutSize, supplementaryItems = _supplementaryItems;
+ (instancetype)itemWithLayoutSize:(NSCollectionLayoutSize *)size {
  return [self itemWithLayoutSize:size supplementaryItems:@[]];
}
+ (instancetype)itemWithLayoutSize:(NSCollectionLayoutSize *)size
                supplementaryItems:(NSArray<NSCollectionLayoutSupplementaryItem *> *)extras {
  NSCollectionLayoutItem *i = [[self alloc] init];
  i->_layoutSize = size;
  i->_supplementaryItems = [extras copy];
  return i;
}
- (id)copyWithZone:(NSZone *)zone {
  NSCollectionLayoutItem *i = [[[self class] alloc] init];
  i->_layoutSize = _layoutSize, i->_supplementaryItems = _supplementaryItems;
  i->_contentInsets = _contentInsets, i->_edgeSpacing = _edgeSpacing;
  return i;
}
- (void)_apxCompile:(ApxNode *)n {
  n->size[0] = apx_dim(_layoutSize.widthDimension), n->size[1] = apx_dim(_layoutSize.heightDimension);
  NSDirectionalEdgeInsets i = _contentInsets;
  // Along an estimated axis the view decides, and insets do not count.
  if (n->size[0].type < ApxEstimated) n->inset[0][0] = i.leading, n->inset[0][1] = i.trailing;
  if (n->size[1].type < ApxEstimated) n->inset[1][0] = i.top, n->inset[1][1] = i.bottom;
  if (_edgeSpacing) {
    n->edge[0][0] = gap(_edgeSpacing.leading), n->edge[0][1] = gap(_edgeSpacing.trailing);
    n->edge[1][0] = gap(_edgeSpacing.top), n->edge[1][1] = gap(_edgeSpacing.bottom);
  }
  if (_supplementaryItems.count) n->extras = _supplementaryItems;
}
@end

@implementation NSCollectionLayoutSupplementaryItem
+ (instancetype)supplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)size elementKind:(NSString *)kind
                                containerAnchor:(NSCollectionLayoutAnchor *)anchor {
  return [self supplementaryItemWithLayoutSize:size elementKind:kind containerAnchor:anchor itemAnchor:nil];
}
+ (instancetype)supplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)size elementKind:(NSString *)kind
                                containerAnchor:(NSCollectionLayoutAnchor *)anchor
                                     itemAnchor:(NSCollectionLayoutAnchor *)itemAnchor {
  NSCollectionLayoutSupplementaryItem *i = [self itemWithLayoutSize:size];
  i->_elementKind = [kind copy], i->_containerAnchor = anchor, i->_itemAnchor = itemAnchor;
  return i;
}
- (id)copyWithZone:(NSZone *)zone {
  NSCollectionLayoutSupplementaryItem *i = [super copyWithZone:zone];
  i->_elementKind = _elementKind, i->_containerAnchor = _containerAnchor, i->_itemAnchor = _itemAnchor;
  i->_zIndex = _zIndex;
  return i;
}
@end

@implementation NSCollectionLayoutBoundarySupplementaryItem
+ (instancetype)boundarySupplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)size elementKind:(NSString *)kind
                                              alignment:(NSRectAlignment)alignment {
  return [self boundarySupplementaryItemWithLayoutSize:size
                                           elementKind:kind
                                             alignment:alignment
                                        absoluteOffset:CGPointZero];
}
+ (instancetype)boundarySupplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)size elementKind:(NSString *)kind
                                              alignment:(NSRectAlignment)alignment absoluteOffset:(CGPoint)offset {
  NSCollectionLayoutBoundarySupplementaryItem *i = [self supplementaryItemWithLayoutSize:size elementKind:kind
                                                                         containerAnchor:nil];
  i->_alignment = alignment, i->_offset = offset;
  i->_extendsBoundary = YES;
  return i;
}
- (id)copyWithZone:(NSZone *)zone {
  NSCollectionLayoutBoundarySupplementaryItem *i = [super copyWithZone:zone];
  i->_alignment = _alignment, i->_offset = _offset;
  i->_extendsBoundary = _extendsBoundary, i->_pinToVisibleBounds = _pinToVisibleBounds;
  return i;
}
@end

@implementation NSCollectionLayoutDecorationItem
+ (instancetype)backgroundDecorationItemWithElementKind:(NSString *)kind {
  NSCollectionLayoutDimension *all = [NSCollectionLayoutDimension fractionalWidthDimension:1],
                              *high = [NSCollectionLayoutDimension fractionalHeightDimension:1];
  NSCollectionLayoutDecorationItem *i =
      [self itemWithLayoutSize:[NSCollectionLayoutSize sizeWithWidthDimension:all heightDimension:high]];
  i->_elementKind = [kind copy];
  i->_zIndex = -1;
  return i;
}
- (id)copyWithZone:(NSZone *)zone {
  NSCollectionLayoutDecorationItem *i = [super copyWithZone:zone];
  i->_elementKind = _elementKind, i->_zIndex = _zIndex;
  return i;
}
@end

@implementation NSCollectionLayoutGroupCustomItem
+ (instancetype)customItemWithFrame:(CGRect)frame { return [self customItemWithFrame:frame zIndex:0]; }
+ (instancetype)customItemWithFrame:(CGRect)frame zIndex:(NSInteger)z {
  NSCollectionLayoutGroupCustomItem *i = [[self alloc] init];
  i->_frame = frame, i->_zIndex = z;
  return i;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Groups ----

@implementation NSCollectionLayoutGroup {
  int _axis, _repeat;
  BOOL _equal;
  NSCollectionLayoutGroupCustomItemProvider _provider;
}
@dynamic supplementaryItems;
static NSCollectionLayoutGroup *group(Class c, NSCollectionLayoutSize *size, NSArray *subitems, int axis,
                                      NSInteger count, BOOL equal) {
  if (!subitems.count)
    [NSException raise:NSInternalInconsistencyException
                format:@"NSCollectionLayoutGroup must have at least one subitem"];
  if (count < 0 || (equal && !count))
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: count > 0"];
  NSCollectionLayoutGroup *g = [c itemWithLayoutSize:size];
  g->_subitems = [subitems copy];
  g->_axis = axis, g->_repeat = (int)count, g->_equal = equal;
  return g;
}
+ (instancetype)horizontalGroupWithLayoutSize:(NSCollectionLayoutSize *)size subitem:(NSCollectionLayoutItem *)item
                                        count:(NSInteger)count {
  return group(self, size, @[ item ], 0, count, YES);
}
+ (instancetype)horizontalGroupWithLayoutSize:(NSCollectionLayoutSize *)size
                             repeatingSubitem:(NSCollectionLayoutItem *)item count:(NSInteger)count {
  return group(self, size, @[ item ], 0, count, NO);
}
+ (instancetype)horizontalGroupWithLayoutSize:(NSCollectionLayoutSize *)size
                                     subitems:(NSArray<NSCollectionLayoutItem *> *)items {
  return group(self, size, items, 0, 0, NO);
}
+ (instancetype)verticalGroupWithLayoutSize:(NSCollectionLayoutSize *)size subitem:(NSCollectionLayoutItem *)item
                                      count:(NSInteger)count {
  return group(self, size, @[ item ], 1, count, YES);
}
+ (instancetype)verticalGroupWithLayoutSize:(NSCollectionLayoutSize *)size
                           repeatingSubitem:(NSCollectionLayoutItem *)item count:(NSInteger)count {
  return group(self, size, @[ item ], 1, count, NO);
}
+ (instancetype)verticalGroupWithLayoutSize:(NSCollectionLayoutSize *)size
                                   subitems:(NSArray<NSCollectionLayoutItem *> *)items {
  return group(self, size, items, 1, 0, NO);
}
+ (instancetype)customGroupWithLayoutSize:(NSCollectionLayoutSize *)size
                             itemProvider:(NSCollectionLayoutGroupCustomItemProvider)provider {
  NSCollectionLayoutGroup *g = [self itemWithLayoutSize:size];
  g->_provider = [provider copy];
  g->_subitems = @[];
  return g;
}
- (NSArray<NSCollectionLayoutSupplementaryItem *> *)supplementaryItems { return _supplementaryItems; }
- (void)setSupplementaryItems:(NSArray<NSCollectionLayoutSupplementaryItem *> *)items {
  _supplementaryItems = [items copy];
}
- (id)copyWithZone:(NSZone *)zone {
  NSCollectionLayoutGroup *g = [super copyWithZone:zone];
  g->_subitems = _subitems, g->_interItemSpacing = _interItemSpacing, g->_provider = _provider;
  g->_axis = _axis, g->_repeat = _repeat, g->_equal = _equal;
  return g;
}
- (void)_apxCompile:(ApxNode *)n {
  [super _apxCompile:n];
  n->kind = _provider ? ApxCustom : ApxGroup;
  n->axis = _axis, n->repeat = _repeat, n->equal = _equal;
  n->provider = _provider;
  n->between = gap(_interItemSpacing);
  n->childCount = (int)_subitems.count;
  n->children = calloc(MAX(1, n->childCount), sizeof(ApxNode));
  for (int i = 0; i < n->childCount; i++) [_subitems[i] _apxCompile:&n->children[i]];
}
- (NSString *)visualDescription {
  NSMutableString *s = [NSMutableString stringWithFormat:@"%@ group %@",
                                                         _provider ? @"custom"
                                                         : _axis   ? @"vertical"
                                                                   : @"horizontal",
                                                         self.layoutSize];
  for (NSCollectionLayoutItem *i in _subitems) [s appendFormat:@"\n  %@", i.layoutSize];
  return s;
}
@end
void apx_free_node(ApxNode *n) {
  for (int i = 0; i < n->childCount; i++) apx_free_node(&n->children[i]);
  free(n->children);
  free(n->custom);
  free(n->customZ);
  n->children = NULL, n->custom = NULL, n->customZ = NULL, n->childCount = 0;
}

// ---- Sections ----

@implementation UICollectionLayoutSectionOrthogonalScrollingProperties
- (instancetype)init {
  if ((self = [super init])) _decelerationRate = UIScrollViewDecelerationRateNormal;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICollectionLayoutSectionOrthogonalScrollingProperties *p = [[[self class] alloc] init];
  p->_decelerationRate = _decelerationRate, p->_bounce = _bounce;
  return p;
}
@end

@implementation NSCollectionLayoutSection
+ (instancetype)sectionWithGroup:(NSCollectionLayoutGroup *)group {
  if (!group)
    [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: group != nil"];
  NSCollectionLayoutSection *s = [[self alloc] init];
  s->_group = group;
  s->_supplementariesFollowContentInsets = YES;
  s->_boundarySupplementaryItems = @[], s->_decorationItems = @[];
  s->_orthogonalScrollingProperties = [[UICollectionLayoutSectionOrthogonalScrollingProperties alloc] init];
  return s;
}
- (id)copyWithZone:(NSZone *)zone {
  NSCollectionLayoutSection *s = [[self class] sectionWithGroup:_group];
  s->_list = _list;
  s->_contentInsets = _contentInsets, s->_interGroupSpacing = _interGroupSpacing;
  s->_contentInsetsReference = _contentInsetsReference;
  s->_supplementaryContentInsetsReference = _supplementaryContentInsetsReference;
  s->_supplementariesFollowContentInsets = _supplementariesFollowContentInsets;
  s->_orthogonalScrollingBehavior = _orthogonalScrollingBehavior;
  s->_orthogonalScrollingProperties = [_orthogonalScrollingProperties copy];
  s->_boundarySupplementaryItems = _boundarySupplementaryItems, s->_decorationItems = _decorationItems;
  s->_visibleItemsInvalidationHandler = _visibleItemsInvalidationHandler;
  return s;
}
@end

@implementation UICollectionViewCompositionalLayoutConfiguration
- (instancetype)init {
  if ((self = [super init])) {
    _boundarySupplementaryItems = @[];
    _contentInsetsReference = UIContentInsetsReferenceSafeArea;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICollectionViewCompositionalLayoutConfiguration *c = [[[self class] alloc] init];
  c->_scrollDirection = _scrollDirection, c->_interSectionSpacing = _interSectionSpacing;
  c->_boundarySupplementaryItems = _boundarySupplementaryItems, c->_contentInsetsReference = _contentInsetsReference;
  return c;
}
@end

@implementation ApxEnvironment {
  UITraitCollection *_traits;
}
@synthesize contentSize = _contentSize, contentInsets = _contentInsets;
- (instancetype)initWithSize:(CGSize)size insets:(NSDirectionalEdgeInsets)insets traits:(UITraitCollection *)traits {
  if ((self = [super init])) _contentSize = size, _contentInsets = insets, _traits = traits;
  return self;
}
- (NSDirectionalEdgeInsets)effectiveContentInsets { return _contentInsets; }
- (CGSize)effectiveContentSize {
  return CGSizeMake(MAX(0, _contentSize.width - _contentInsets.leading - _contentInsets.trailing),
                    MAX(0, _contentSize.height - _contentInsets.top - _contentInsets.bottom));
}
- (id<NSCollectionLayoutContainer>)container { return self; }
- (UITraitCollection *)traitCollection { return _traits; }
@end

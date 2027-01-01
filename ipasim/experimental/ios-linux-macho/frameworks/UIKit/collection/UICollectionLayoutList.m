// Lists: sections of the compositional layout that look like table views.
#import "Compositional_Private.h"
#include <math.h>

static const double kPlainPadding = 22, kGroupedGap = 35;  // as UITableView has them

const NSDirectionalEdgeInsets UIListSeparatorAutomaticInsets = {CGFLOAT_MAX, CGFLOAT_MAX, CGFLOAT_MAX, CGFLOAT_MAX};

@implementation UIListSeparatorConfiguration
- (instancetype)initWithListAppearance:(UICollectionLayoutListAppearance)appearance {
  if ((self = [super init])) {
    _topSeparatorInsets = _bottomSeparatorInsets = UIListSeparatorAutomaticInsets;
    _color = _multipleSelectionColor = UIColor.separatorColor;
  }
  return self;
}
- (instancetype)init { return [self initWithListAppearance:UICollectionLayoutListAppearancePlain]; }
- (id)copyWithZone:(NSZone *)zone {
  UIListSeparatorConfiguration *c = [[[self class] alloc] init];
  c->_topSeparatorVisibility = _topSeparatorVisibility, c->_bottomSeparatorVisibility = _bottomSeparatorVisibility;
  c->_topSeparatorInsets = _topSeparatorInsets, c->_bottomSeparatorInsets = _bottomSeparatorInsets;
  c->_color = _color, c->_multipleSelectionColor = _multipleSelectionColor, c->_visualEffect = _visualEffect;
  return c;
}
@end

@implementation UICollectionLayoutListConfiguration
- (instancetype)initWithAppearance:(UICollectionLayoutListAppearance)appearance {
  if ((self = [super init])) {
    _appearance = appearance;
    _showsSeparators = appearance != UICollectionLayoutListAppearanceSidebar &&
                       appearance != UICollectionLayoutListAppearanceSidebarPlain;
    _separatorConfiguration = [[UIListSeparatorConfiguration alloc] initWithListAppearance:appearance];
    _headerTopPadding = UITableViewAutomaticDimension;
    switch (appearance) {
      case UICollectionLayoutListAppearanceGrouped:
      case UICollectionLayoutListAppearanceInsetGrouped: _backgroundColor = UIColor.systemGroupedBackgroundColor; break;
      case UICollectionLayoutListAppearanceSidebar: _backgroundColor = UIColor.secondarySystemBackgroundColor; break;
      default: _backgroundColor = UIColor.systemBackgroundColor;
    }
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UICollectionLayoutListConfiguration *c = [[[self class] alloc] initWithAppearance:_appearance];
  c->_showsSeparators = _showsSeparators, c->_separatorConfiguration = [_separatorConfiguration copy];
  c->_itemSeparatorHandler = _itemSeparatorHandler, c->_backgroundColor = _backgroundColor;
  c->_headerMode = _headerMode, c->_footerMode = _footerMode, c->_headerTopPadding = _headerTopPadding;
  c->_leadingSwipeActionsConfigurationProvider = _leadingSwipeActionsConfigurationProvider;
  c->_trailingSwipeActionsConfigurationProvider = _trailingSwipeActionsConfigurationProvider;
  return c;
}
- (BOOL)_apxGrouped {
  return _appearance == UICollectionLayoutListAppearanceGrouped ||
         _appearance == UICollectionLayoutListAppearanceInsetGrouped;
}
- (BOOL)_apxSwipes { return _leadingSwipeActionsConfigurationProvider || _trailingSwipeActionsConfigurationProvider; }
- (double)_apxSpaceAbove:(NSInteger)section {
  if (_headerMode != UICollectionLayoutListHeaderModeSupplementary) return 0;
  if (_headerTopPadding != UITableViewAutomaticDimension) return MAX(0, _headerTopPadding);
  if (self._apxGrouped) return section ? 0 : kGroupedGap - apx_ceil(kGroupedGap / 2);
  return _appearance == UICollectionLayoutListAppearancePlain ? kPlainPadding : 0;
}
- (void)_apxDress:(UICollectionViewLayoutAttributes *)a
             item:(NSInteger)item
               of:(NSInteger)count
          section:(NSInteger)section {
  struct ApxListPlace *p = &a->_list;
  BOOL headed = _headerMode == UICollectionLayoutListHeaderModeFirstItemInSection;
  BOOL inset = _appearance == UICollectionLayoutListAppearanceInsetGrouped;
  p->inList = YES;
  p->appearance = _appearance;
  p->header = item < 0 ? [a->_kind isEqualToString:UICollectionElementKindSectionHeader] : headed && !item;
  p->footer = item < 0 && !p->header;
  if (p->header || p->footer) return;
  p->first = item == headed, p->last = item == count - 1;
  if (!_showsSeparators) return;
  UIListSeparatorConfiguration *c = _separatorConfiguration;
  if (_itemSeparatorHandler) c = _itemSeparatorHandler(a->_indexPath, [c copy]) ?: c;
  BOOL grouped = self._apxGrouped, closing = p->last && grouped;
  p->line = c.bottomSeparatorVisibility == UIListSeparatorVisibilityVisible ||
            (c.bottomSeparatorVisibility == UIListSeparatorVisibilityAutomatic && !(p->last && inset));
  p->topLine = c.topSeparatorVisibility == UIListSeparatorVisibilityVisible ||
               (c.topSeparatorVisibility == UIListSeparatorVisibilityAutomatic && p->first && grouped && !inset);
  NSDirectionalEdgeInsets low = c.bottomSeparatorInsets, high = c.topSeparatorInsets;
  // CGFLOAT_MAX is left to the cell, which knows where its text begins.
  p->lineLeading = low.leading == CGFLOAT_MAX && closing ? 0 : low.leading;
  p->lineTrailing = low.trailing == CGFLOAT_MAX ? 0 : low.trailing;
  p->topLeading = high.leading == CGFLOAT_MAX && p->first && grouped ? 0 : high.leading;
  p->topTrailing = high.trailing == CGFLOAT_MAX ? 0 : high.trailing;
  a->_lineColor = c.color;
}
@end

@implementation NSCollectionLayoutSection (UICollectionLayoutListSection)
+ (instancetype)sectionWithListConfiguration:(UICollectionLayoutListConfiguration *)configuration
                           layoutEnvironment:(id<NSCollectionLayoutEnvironment>)environment {
  UICollectionLayoutListConfiguration *c = [configuration copy];
  NSCollectionLayoutSize *row = [NSCollectionLayoutSize
      sizeWithWidthDimension:[NSCollectionLayoutDimension fractionalWidthDimension:1]
             heightDimension:[NSCollectionLayoutDimension estimatedDimension:44]];
  NSCollectionLayoutGroup *g =
      [NSCollectionLayoutGroup verticalGroupWithLayoutSize:row
                                                  subitems:@[ [NSCollectionLayoutItem itemWithLayoutSize:row] ]];
  NSCollectionLayoutSection *s = [self sectionWithGroup:g];
  s->_list = c;
  BOOL cards = c.appearance == UICollectionLayoutListAppearanceInsetGrouped ||
               c.appearance == UICollectionLayoutListAppearanceSidebar;
  BOOL above = c.headerMode == UICollectionLayoutListHeaderModeSupplementary;
  double side = cards ? environment.container.contentSize.width >= 414 ? 20 : 16 : 0;
  s.contentInsets = NSDirectionalEdgeInsetsMake(c._apxGrouped && !above ? kGroupedGap : 0, side, 0, side);
  NSMutableArray *edges = [NSMutableArray array];
  BOOL sticks = c.appearance == UICollectionLayoutListAppearancePlain;
  if (above) {
    NSCollectionLayoutBoundarySupplementaryItem *b = [NSCollectionLayoutBoundarySupplementaryItem
        boundarySupplementaryItemWithLayoutSize:row elementKind:UICollectionElementKindSectionHeader
                                      alignment:NSRectAlignmentTop];
    b.pinToVisibleBounds = sticks;
    [edges addObject:b];
  }
  if (c.footerMode == UICollectionLayoutListFooterModeSupplementary) {
    NSCollectionLayoutBoundarySupplementaryItem *b = [NSCollectionLayoutBoundarySupplementaryItem
        boundarySupplementaryItemWithLayoutSize:row elementKind:UICollectionElementKindSectionFooter
                                      alignment:NSRectAlignmentBottom];
    b.pinToVisibleBounds = sticks;
    [edges addObject:b];
  }
  s.boundarySupplementaryItems = edges;
  return s;
}
@end
@implementation UICollectionViewCompositionalLayout (UICollectionLayoutListSection)
+ (instancetype)layoutWithListConfiguration:(UICollectionLayoutListConfiguration *)configuration {
  UICollectionLayoutListConfiguration *c = [configuration copy];
  return [[self alloc] initWithSectionProvider:^(NSInteger section, id<NSCollectionLayoutEnvironment> environment) {
    return [NSCollectionLayoutSection sectionWithListConfiguration:c layoutEnvironment:environment];
  }];
}
@end

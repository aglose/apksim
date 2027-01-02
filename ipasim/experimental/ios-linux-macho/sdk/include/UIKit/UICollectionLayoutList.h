#ifndef APX_UICOLLECTIONLAYOUTLIST_H
#define APX_UICOLLECTIONLAYOUTLIST_H
#import <UIKit/UICollectionViewCompositionalLayout.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, UICollectionLayoutListAppearance) {
  UICollectionLayoutListAppearancePlain, UICollectionLayoutListAppearanceGrouped, UICollectionLayoutListAppearanceInsetGrouped,
  UICollectionLayoutListAppearanceSidebar, UICollectionLayoutListAppearanceSidebarPlain,
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, UICollectionLayoutListHeaderMode) {
  UICollectionLayoutListHeaderModeNone, UICollectionLayoutListHeaderModeSupplementary,
  UICollectionLayoutListHeaderModeFirstItemInSection,
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, UICollectionLayoutListFooterMode) {
  UICollectionLayoutListFooterModeNone, UICollectionLayoutListFooterModeSupplementary,
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, UIListSeparatorVisibility) {
  UIListSeparatorVisibilityAutomatic, UIListSeparatorVisibilityVisible, UIListSeparatorVisibilityHidden,
} NS_REFINED_FOR_SWIFT;
// An inset of this value is chosen by the list.
UIKIT_EXTERN const NSDirectionalEdgeInsets UIListSeparatorAutomaticInsets NS_REFINED_FOR_SWIFT;
NS_REFINED_FOR_SWIFT
@interface UIListSeparatorConfiguration : NSObject <NSCopying>
- (instancetype)initWithListAppearance:(UICollectionLayoutListAppearance)listAppearance;
@property (nonatomic) UIListSeparatorVisibility topSeparatorVisibility;
@property (nonatomic) UIListSeparatorVisibility bottomSeparatorVisibility;
@property (nonatomic) NSDirectionalEdgeInsets topSeparatorInsets;
@property (nonatomic) NSDirectionalEdgeInsets bottomSeparatorInsets;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, strong) UIColor *multipleSelectionColor;
@property(nonatomic, copy, nullable) UIVisualEffect *visualEffect;
@end
typedef UISwipeActionsConfiguration *_Nullable (^UICollectionLayoutListSwipeActionsConfigurationProvider)(NSIndexPath *indexPath);
typedef UIListSeparatorConfiguration *_Nonnull (^UICollectionLayoutListItemSeparatorHandler)(
    NSIndexPath *indexPath, UIListSeparatorConfiguration *sectionSeparatorConfiguration);
NS_REFINED_FOR_SWIFT
@interface UICollectionLayoutListConfiguration : NSObject <NSCopying>
- (instancetype)initWithAppearance:(UICollectionLayoutListAppearance)appearance;
@property (nonatomic, readonly) UICollectionLayoutListAppearance appearance;
@property (nonatomic) BOOL showsSeparators;
@property (nonatomic, copy) UIListSeparatorConfiguration *separatorConfiguration;
@property(nonatomic, copy, nullable) UICollectionLayoutListItemSeparatorHandler itemSeparatorHandler;
@property(nonatomic, strong, nullable) UIColor *backgroundColor;
@property (nonatomic) UICollectionLayoutListHeaderMode headerMode;
@property (nonatomic) UICollectionLayoutListFooterMode footerMode;
@property (nonatomic) CGFloat headerTopPadding;
@property(nonatomic, copy, nullable) UICollectionLayoutListSwipeActionsConfigurationProvider leadingSwipeActionsConfigurationProvider;
@property(nonatomic, copy, nullable) UICollectionLayoutListSwipeActionsConfigurationProvider trailingSwipeActionsConfigurationProvider;
@end
@interface NSCollectionLayoutSection (UICollectionLayoutListSection)
+ (instancetype)sectionWithListConfiguration:(UICollectionLayoutListConfiguration *)configuration
                           layoutEnvironment:(id<NSCollectionLayoutEnvironment>)layoutEnvironment
    NS_SWIFT_NAME(init(__listConfiguration:layoutEnvironment:));
@end
@interface UICollectionViewCompositionalLayout (UICollectionLayoutListSection)
+ (instancetype)layoutWithListConfiguration:(UICollectionLayoutListConfiguration *)configuration
    NS_SWIFT_NAME(init(__listConfiguration:));
@end
NS_ASSUME_NONNULL_END
#endif

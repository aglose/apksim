#ifndef APX_UICOLLECTIONVIEWCOMPOSITIONALLAYOUT_H
#define APX_UICOLLECTIONVIEWCOMPOSITIONALLAYOUT_H
#import <UIKit/UICollectionViewLayout.h>
#import <UIKit/UITraitCollection.h>
NS_ASSUME_NONNULL_BEGIN
@class NSCollectionLayoutSupplementaryItem, NSCollectionLayoutGroupCustomItem, UICollectionLayoutListConfiguration,
    UISwipeActionsConfiguration, UIVisualEffect;
@protocol NSCollectionLayoutEnvironment;
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutDimension : NSObject <NSCopying>
+ (instancetype)fractionalWidthDimension:(CGFloat)fractionalWidth NS_SWIFT_NAME(fractionalWidth(_:));
+ (instancetype)fractionalHeightDimension:(CGFloat)fractionalHeight NS_SWIFT_NAME(fractionalHeight(_:));
+ (instancetype)absoluteDimension:(CGFloat)absoluteDimension NS_SWIFT_NAME(absolute(_:));
+ (instancetype)estimatedDimension:(CGFloat)estimatedDimension NS_SWIFT_NAME(estimated(_:));
+ (instancetype)uniformAcrossSiblingsWithEstimate:(CGFloat)estimatedDimension NS_SWIFT_NAME(uniformAcrossSiblings(estimate:));
@property (nonatomic, readonly) BOOL isFractionalWidth;
@property (nonatomic, readonly) BOOL isFractionalHeight;
@property (nonatomic, readonly) BOOL isAbsolute;
@property (nonatomic, readonly) BOOL isEstimated;
@property (nonatomic, readonly) BOOL isUniformAcrossSiblings;
@property (nonatomic, readonly) CGFloat dimension;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutSize : NSObject <NSCopying>
+ (instancetype)sizeWithWidthDimension:(NSCollectionLayoutDimension *)width heightDimension:(NSCollectionLayoutDimension *)height;
@property (nonatomic, readonly) NSCollectionLayoutDimension *widthDimension;
@property (nonatomic, readonly) NSCollectionLayoutDimension *heightDimension;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutSpacing : NSObject <NSCopying>
+ (instancetype)flexibleSpacing:(CGFloat)flexibleSpacing NS_SWIFT_NAME(flexible(_:));
+ (instancetype)fixedSpacing:(CGFloat)fixedSpacing NS_SWIFT_NAME(fixed(_:));
@property (nonatomic, readonly) CGFloat spacing;
@property (nonatomic, readonly) BOOL isFlexibleSpacing;
@property (nonatomic, readonly) BOOL isFixedSpacing;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutEdgeSpacing : NSObject <NSCopying>
+ (instancetype)spacingForLeading:(nullable NSCollectionLayoutSpacing *)leading top:(nullable NSCollectionLayoutSpacing *)top
                         trailing:(nullable NSCollectionLayoutSpacing *)trailing bottom:(nullable NSCollectionLayoutSpacing *)bottom NS_SWIFT_NAME(init(leading:top:trailing:bottom:));
@property(nonatomic, readonly, nullable) NSCollectionLayoutSpacing *leading;
@property(nonatomic, readonly, nullable) NSCollectionLayoutSpacing *top;
@property(nonatomic, readonly, nullable) NSCollectionLayoutSpacing *trailing;
@property(nonatomic, readonly, nullable) NSCollectionLayoutSpacing *bottom;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutAnchor : NSObject <NSCopying>
+ (instancetype)layoutAnchorWithEdges:(NSDirectionalRectEdge)edges;
+ (instancetype)layoutAnchorWithEdges:(NSDirectionalRectEdge)edges absoluteOffset:(CGPoint)absoluteOffset;
+ (instancetype)layoutAnchorWithEdges:(NSDirectionalRectEdge)edges fractionalOffset:(CGPoint)fractionalOffset;
@property (nonatomic, readonly) NSDirectionalRectEdge edges;
@property (nonatomic, readonly) CGPoint offset;
@property (nonatomic, readonly) BOOL isAbsoluteOffset;
@property (nonatomic, readonly) BOOL isFractionalOffset;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutItem : NSObject <NSCopying>
+ (instancetype)itemWithLayoutSize:(NSCollectionLayoutSize *)layoutSize;
+ (instancetype)itemWithLayoutSize:(NSCollectionLayoutSize *)layoutSize
                supplementaryItems:(NSArray<NSCollectionLayoutSupplementaryItem *> *)supplementaryItems;
@property (nonatomic) NSDirectionalEdgeInsets contentInsets;
@property(nonatomic, copy, nullable) NSCollectionLayoutEdgeSpacing *edgeSpacing;
@property (nonatomic, readonly) NSCollectionLayoutSize *layoutSize;
@property (nonatomic, readonly) NSArray<NSCollectionLayoutSupplementaryItem *> *supplementaryItems;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutSupplementaryItem : NSCollectionLayoutItem
+ (instancetype)supplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)layoutSize elementKind:(NSString *)elementKind
                                containerAnchor:(NSCollectionLayoutAnchor *)containerAnchor;
+ (instancetype)supplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)layoutSize elementKind:(NSString *)elementKind
                                containerAnchor:(NSCollectionLayoutAnchor *)containerAnchor
                                     itemAnchor:(NSCollectionLayoutAnchor *)itemAnchor;
@property (nonatomic) NSInteger zIndex;
@property (nonatomic, readonly) NSString *elementKind;
@property (nonatomic, readonly) NSCollectionLayoutAnchor *containerAnchor;
@property (nonatomic, readonly) NSCollectionLayoutAnchor *itemAnchor;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutBoundarySupplementaryItem : NSCollectionLayoutSupplementaryItem
+ (instancetype)boundarySupplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)layoutSize elementKind:(NSString *)elementKind
                                              alignment:(NSRectAlignment)alignment;
+ (instancetype)boundarySupplementaryItemWithLayoutSize:(NSCollectionLayoutSize *)layoutSize elementKind:(NSString *)elementKind
                                              alignment:(NSRectAlignment)alignment absoluteOffset:(CGPoint)absoluteOffset;
@property (nonatomic) BOOL extendsBoundary;
@property (nonatomic) BOOL pinToVisibleBounds;
@property (nonatomic, readonly) NSRectAlignment alignment;
@property (nonatomic, readonly) CGPoint offset;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutDecorationItem : NSCollectionLayoutItem
+ (instancetype)backgroundDecorationItemWithElementKind:(NSString *)elementKind NS_SWIFT_NAME(background(elementKind:));
@property (nonatomic) NSInteger zIndex;
@property (nonatomic, readonly) NSString *elementKind;
@end
typedef NSArray<NSCollectionLayoutGroupCustomItem *> *_Nonnull (^NSCollectionLayoutGroupCustomItemProvider)(
    id<NSCollectionLayoutEnvironment> layoutEnvironment);
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutGroupCustomItem : NSObject <NSCopying>
+ (instancetype)customItemWithFrame:(CGRect)frame;
+ (instancetype)customItemWithFrame:(CGRect)frame zIndex:(NSInteger)zIndex;
@property (nonatomic, readonly) CGRect frame;
@property (nonatomic, readonly) NSInteger zIndex;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutGroup : NSCollectionLayoutItem
+ (instancetype)horizontalGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize subitem:(NSCollectionLayoutItem *)subitem
                                        count:(NSInteger)count NS_SWIFT_NAME(horizontal(layoutSize:subitem:count:));
+ (instancetype)horizontalGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize
                             repeatingSubitem:(NSCollectionLayoutItem *)subitem count:(NSInteger)count
    NS_SWIFT_NAME(horizontal(layoutSize:repeatingSubitem:count:));
+ (instancetype)horizontalGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize
                                     subitems:(NSArray<NSCollectionLayoutItem *> *)subitems NS_SWIFT_NAME(horizontal(layoutSize:subitems:));
+ (instancetype)verticalGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize subitem:(NSCollectionLayoutItem *)subitem
                                      count:(NSInteger)count NS_SWIFT_NAME(vertical(layoutSize:subitem:count:));
+ (instancetype)verticalGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize
                           repeatingSubitem:(NSCollectionLayoutItem *)subitem count:(NSInteger)count
    NS_SWIFT_NAME(vertical(layoutSize:repeatingSubitem:count:));
+ (instancetype)verticalGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize
                                   subitems:(NSArray<NSCollectionLayoutItem *> *)subitems NS_SWIFT_NAME(vertical(layoutSize:subitems:));
+ (instancetype)customGroupWithLayoutSize:(NSCollectionLayoutSize *)layoutSize
                             itemProvider:(NSCollectionLayoutGroupCustomItemProvider)itemProvider
    NS_SWIFT_NAME(custom(layoutSize:itemProvider:));
@property (nonatomic, copy) NSArray<NSCollectionLayoutSupplementaryItem *> *supplementaryItems;
@property(nonatomic, copy, nullable) NSCollectionLayoutSpacing *interItemSpacing;
@property (nonatomic, readonly) NSArray<NSCollectionLayoutItem *> *subitems;
- (NSString *)visualDescription;
@end
typedef NS_ENUM(NSInteger, UICollectionLayoutSectionOrthogonalScrollingBehavior) {
  UICollectionLayoutSectionOrthogonalScrollingBehaviorNone,
  UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuous,
  UICollectionLayoutSectionOrthogonalScrollingBehaviorContinuousGroupLeadingBoundary,
  UICollectionLayoutSectionOrthogonalScrollingBehaviorPaging,
  UICollectionLayoutSectionOrthogonalScrollingBehaviorGroupPaging,
  UICollectionLayoutSectionOrthogonalScrollingBehaviorGroupPagingCentered,
};
typedef NS_ENUM(NSInteger, UIContentInsetsReference) {
  UIContentInsetsReferenceAutomatic, UIContentInsetsReferenceNone, UIContentInsetsReferenceSafeArea,
  UIContentInsetsReferenceLayoutMargins, UIContentInsetsReferenceReadableContent,
};
@protocol NSCollectionLayoutContainer <NSObject>
@property (nonatomic, readonly) CGSize contentSize;
@property (nonatomic, readonly) CGSize effectiveContentSize;
@property (nonatomic, readonly) NSDirectionalEdgeInsets contentInsets;
@property (nonatomic, readonly) NSDirectionalEdgeInsets effectiveContentInsets;
@end
@protocol NSCollectionLayoutEnvironment <NSObject>
@property (nonatomic, readonly) id<NSCollectionLayoutContainer> container;
@property (nonatomic, readonly) UITraitCollection *traitCollection;
@end
// A cell or another view of a section, as its handler sees and changes it.
@protocol NSCollectionLayoutVisibleItem <NSObject>
@property (nonatomic) CGFloat alpha;
@property (nonatomic) NSInteger zIndex;
@property (nonatomic, getter=isHidden) BOOL hidden;
@property (nonatomic) CGPoint center;
@property (nonatomic) CGAffineTransform transform;
@property (nonatomic) CATransform3D transform3D;
@property (nonatomic, readonly) NSString *name;
@property (nonatomic, readonly) NSIndexPath *indexPath;
@property (nonatomic, readonly) CGRect frame;
@property (nonatomic, readonly) CGRect bounds;
@property (nonatomic, readonly) UICollectionElementCategory representedElementCategory;
@property(nonatomic, readonly, nullable) NSString *representedElementKind;
@end
typedef void (^NSCollectionLayoutSectionVisibleItemsInvalidationHandler)(
    NSArray<id<NSCollectionLayoutVisibleItem>> *visibleItems, CGPoint contentOffset,
    id<NSCollectionLayoutEnvironment> layoutEnvironment);
typedef NS_ENUM(NSInteger, UICollectionLayoutSectionOrthogonalScrollingBounce) {
  UICollectionLayoutSectionOrthogonalScrollingBounceAutomatic, UICollectionLayoutSectionOrthogonalScrollingBounceAlways,
  UICollectionLayoutSectionOrthogonalScrollingBounceNever,
};
NS_SWIFT_UI_ACTOR
@interface UICollectionLayoutSectionOrthogonalScrollingProperties : NSObject <NSCopying>
@property (nonatomic) CGFloat decelerationRate;
@property (nonatomic) UICollectionLayoutSectionOrthogonalScrollingBounce bounce;
@end
NS_SWIFT_UI_ACTOR
@interface NSCollectionLayoutSection : NSObject <NSCopying>
+ (instancetype)sectionWithGroup:(NSCollectionLayoutGroup *)group;
@property (nonatomic) NSDirectionalEdgeInsets contentInsets;
@property (nonatomic) CGFloat interGroupSpacing;
@property (nonatomic) UIContentInsetsReference contentInsetsReference;
@property (nonatomic) UICollectionLayoutSectionOrthogonalScrollingBehavior orthogonalScrollingBehavior;
@property (nonatomic, copy) NSArray<NSCollectionLayoutBoundarySupplementaryItem *> *boundarySupplementaryItems;
@property (nonatomic, copy) NSArray<NSCollectionLayoutDecorationItem *> *decorationItems;
@property (nonatomic) BOOL supplementariesFollowContentInsets;
@property (nonatomic) UIContentInsetsReference supplementaryContentInsetsReference;
@property (nonatomic, readonly) UICollectionLayoutSectionOrthogonalScrollingProperties *orthogonalScrollingProperties;
@property(nonatomic, copy, nullable) NSCollectionLayoutSectionVisibleItemsInvalidationHandler visibleItemsInvalidationHandler;
@end
NS_SWIFT_UI_ACTOR
@interface UICollectionViewCompositionalLayoutConfiguration : NSObject <NSCopying>
@property (nonatomic) UICollectionViewScrollDirection scrollDirection;
@property (nonatomic) CGFloat interSectionSpacing;
@property (nonatomic, copy) NSArray<NSCollectionLayoutBoundarySupplementaryItem *> *boundarySupplementaryItems;
@property (nonatomic) UIContentInsetsReference contentInsetsReference;
@end
typedef NSCollectionLayoutSection *_Nullable (^UICollectionViewCompositionalLayoutSectionProvider)(
    NSInteger section, id<NSCollectionLayoutEnvironment> layoutEnvironment);
NS_SWIFT_UI_ACTOR
@interface UICollectionViewCompositionalLayout : UICollectionViewLayout
- (instancetype)initWithSection:(NSCollectionLayoutSection *)section NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithSection:(NSCollectionLayoutSection *)section
                  configuration:(UICollectionViewCompositionalLayoutConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)sectionProvider NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)sectionProvider
                          configuration:(UICollectionViewCompositionalLayoutConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
@property (nonatomic, copy) UICollectionViewCompositionalLayoutConfiguration *configuration;
@end
NS_ASSUME_NONNULL_END
#import <UIKit/UICollectionLayoutList.h>
#endif

#ifndef APX_UIDIFFABLEDATASOURCE_H
#define APX_UIDIFFABLEDATASOURCE_H
#import <UIKit/UITableView.h>
NS_ASSUME_NONNULL_BEGIN
@class UICollectionView, UICollectionViewCell, UICollectionReusableView;
@protocol UICollectionViewDataSource;
NS_SWIFT_NAME(NSDiffableDataSourceSnapshotReference)  // without type arguments in Swift: overlays/modules.py
@interface NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> : NSObject <NSCopying>
@property (nonatomic, readonly) NSInteger numberOfItems;
@property (nonatomic, readonly) NSInteger numberOfSections;
@property (nonatomic, readonly) NSArray<SectionIdentifierType> *sectionIdentifiers;
@property (nonatomic, readonly) NSArray<ItemIdentifierType> *itemIdentifiers;
@property (nonatomic, readonly) NSArray<SectionIdentifierType> *reloadedSectionIdentifiers;
@property (nonatomic, readonly) NSArray<ItemIdentifierType> *reloadedItemIdentifiers;
@property (nonatomic, readonly) NSArray<ItemIdentifierType> *reconfiguredItemIdentifiers;
- (NSInteger)numberOfItemsInSection:(SectionIdentifierType)sectionIdentifier;
- (NSArray<ItemIdentifierType> *)itemIdentifiersInSectionWithIdentifier:(SectionIdentifierType)sectionIdentifier;
- (SectionIdentifierType)sectionIdentifierForSectionContainingItemIdentifier:(ItemIdentifierType)itemIdentifier;
- (NSInteger)indexOfItemIdentifier:(ItemIdentifierType)itemIdentifier;
- (NSInteger)indexOfSectionIdentifier:(SectionIdentifierType)sectionIdentifier;
- (void)appendItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers;
- (void)appendItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers
         intoSectionWithIdentifier:(SectionIdentifierType)sectionIdentifier;
- (void)insertItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers
          beforeItemWithIdentifier:(ItemIdentifierType)itemIdentifier;
- (void)insertItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers
           afterItemWithIdentifier:(ItemIdentifierType)itemIdentifier;
- (void)deleteItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers;
- (void)deleteAllItems;
- (void)moveItemWithIdentifier:(ItemIdentifierType)from beforeItemWithIdentifier:(ItemIdentifierType)to;
- (void)moveItemWithIdentifier:(ItemIdentifierType)from afterItemWithIdentifier:(ItemIdentifierType)to;
- (void)reloadItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers;
- (void)reconfigureItemsWithIdentifiers:(NSArray<ItemIdentifierType> *)identifiers;
- (void)appendSectionsWithIdentifiers:(NSArray *)sectionIdentifiers;
- (void)insertSectionsWithIdentifiers:(NSArray<SectionIdentifierType> *)identifiers
          beforeSectionWithIdentifier:(SectionIdentifierType)toSectionIdentifier;
- (void)insertSectionsWithIdentifiers:(NSArray<SectionIdentifierType> *)identifiers
           afterSectionWithIdentifier:(SectionIdentifierType)toSectionIdentifier;
- (void)deleteSectionsWithIdentifiers:(NSArray<SectionIdentifierType> *)sectionIdentifiers;
- (void)moveSectionWithIdentifier:(SectionIdentifierType)from beforeSectionWithIdentifier:(SectionIdentifierType)to;
- (void)moveSectionWithIdentifier:(SectionIdentifierType)from afterSectionWithIdentifier:(SectionIdentifierType)to;
- (void)reloadSectionsWithIdentifiers:(NSArray<SectionIdentifierType> *)sectionIdentifiers;
@end
typedef UITableViewCell *_Nullable (^UITableViewDiffableDataSourceCellProvider)(UITableView *tableView, NSIndexPath *indexPath, id itemIdentifier);
NS_REFINED_FOR_SWIFT
@interface UITableViewDiffableDataSource<SectionIdentifierType, ItemIdentifierType> : NSObject <UITableViewDataSource>
- (instancetype)initWithTableView:(UITableView *)tableView cellProvider:(UITableViewDiffableDataSourceCellProvider)cellProvider;
- (NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot;
- (void)applySnapshot:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot
    animatingDifferences:(BOOL)animatingDifferences;
- (void)applySnapshot:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot
    animatingDifferences:(BOOL)animatingDifferences completion:(void (^_Nullable)(void))completion;
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot;
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot
                          completion:(void (^_Nullable)(void))completion;
- (nullable ItemIdentifierType)itemIdentifierForIndexPath:(NSIndexPath *)indexPath;
- (nullable NSIndexPath *)indexPathForItemIdentifier:(ItemIdentifierType)identifier;
- (SectionIdentifierType)sectionIdentifierForIndex:(NSInteger)index;
- (NSInteger)indexForSectionIdentifier:(SectionIdentifierType)identifier;
@property (nonatomic) UITableViewRowAnimation defaultRowAnimation;
@end
// The items of one section as an outline. Children of an item that is not expanded are not visible.
NS_REFINED_FOR_SWIFT
@interface NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> : NSObject <NSCopying>
@property (nonatomic, readonly) NSArray<ItemIdentifierType> *items;
@property (nonatomic, readonly) NSArray<ItemIdentifierType> *rootItems;
@property (nonatomic, readonly) NSArray<ItemIdentifierType> *visibleItems;
- (void)appendItems:(NSArray<ItemIdentifierType> *)items;
- (void)appendItems:(NSArray<ItemIdentifierType> *)items intoParentItem:(nullable ItemIdentifierType)parentItem;
- (void)insertItems:(NSArray<ItemIdentifierType> *)items beforeItem:(ItemIdentifierType)beforeIdentifier;
- (void)insertItems:(NSArray<ItemIdentifierType> *)items afterItem:(ItemIdentifierType)afterIdentifier;
- (void)deleteItems:(NSArray<ItemIdentifierType> *)items;
- (void)deleteAllItems;
- (void)expandItems:(NSArray<ItemIdentifierType> *)items;
- (void)collapseItems:(NSArray<ItemIdentifierType> *)items;
- (void)replaceChildrenOfParentItem:(ItemIdentifierType)parentItem
                       withSnapshot:(NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshot;
- (void)insertSnapshot:(NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshot beforeItem:(ItemIdentifierType)item;
- (ItemIdentifierType)insertSnapshot:(NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshot
                           afterItem:(ItemIdentifierType)item;
- (BOOL)isExpanded:(ItemIdentifierType)item;
- (BOOL)isVisible:(ItemIdentifierType)item;
- (BOOL)containsItem:(ItemIdentifierType)item;
- (NSInteger)levelOfItem:(ItemIdentifierType)item;
- (NSInteger)indexOfItem:(ItemIdentifierType)item;
- (ItemIdentifierType)parentOfChildItem:(ItemIdentifierType)childItem;
- (NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshotOfParentItem:(ItemIdentifierType)parentItem
    NS_SWIFT_NAME(snapshot(ofParentItem:));
- (NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshotOfParentItem:(ItemIdentifierType)parentItem
                                                              includingParentItem:(BOOL)includingParentItem
    NS_SWIFT_NAME(snapshot(ofParentItem:includingParentItem:));
- (NSString *)visualDescription;
@end
NS_REFINED_FOR_SWIFT
@interface NSDiffableDataSourceSectionTransaction<SectionIdentifierType, ItemIdentifierType> : NSObject
@property (nonatomic, readonly) SectionIdentifierType sectionIdentifier;
@property (nonatomic, readonly) NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *initialSnapshot;
@property (nonatomic, readonly) NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *finalSnapshot;
@property (nonatomic, readonly) NSOrderedCollectionDifference<ItemIdentifierType> *difference;
@end
NS_REFINED_FOR_SWIFT
@interface NSDiffableDataSourceTransaction<SectionIdentifierType, ItemIdentifierType> : NSObject
@property (nonatomic, readonly) NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *initialSnapshot;
@property (nonatomic, readonly) NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *finalSnapshot;
@property (nonatomic, readonly) NSOrderedCollectionDifference<ItemIdentifierType> *difference;
@property (nonatomic, readonly)
    NSArray<NSDiffableDataSourceSectionTransaction<SectionIdentifierType, ItemIdentifierType> *> *sectionTransactions;
@end
NS_REFINED_FOR_SWIFT
@interface UICollectionViewDiffableDataSourceReorderingHandlers<SectionType, ItemType> : NSObject <NSCopying>
@property(nonatomic, copy) BOOL (^_Nullable canReorderItemHandler)(ItemType item);
@property(nonatomic, copy) void (^_Nullable willReorderHandler)(NSDiffableDataSourceTransaction<SectionType, ItemType> *transaction);
@property(nonatomic, copy) void (^_Nullable didReorderHandler)(NSDiffableDataSourceTransaction<SectionType, ItemType> *transaction);
@end
NS_REFINED_FOR_SWIFT
@interface UICollectionViewDiffableDataSourceSectionSnapshotHandlers<ItemType> : NSObject <NSCopying>
@property(nonatomic, copy) BOOL (^_Nullable shouldExpandItemHandler)(ItemType item);
@property(nonatomic, copy) void (^_Nullable willExpandItemHandler)(ItemType item);
@property(nonatomic, copy) BOOL (^_Nullable shouldCollapseItemHandler)(ItemType item);
@property(nonatomic, copy) void (^_Nullable willCollapseItemHandler)(ItemType item);
@property(nonatomic, copy) NSDiffableDataSourceSectionSnapshot<ItemType> * (^_Nullable snapshotForExpandingParentItemHandler)(
    ItemType item, NSDiffableDataSourceSectionSnapshot<ItemType> *currentChildSnapshot);
@end
typedef UICollectionViewCell *_Nullable (^UICollectionViewDiffableDataSourceCellProvider)(UICollectionView *collectionView,
                                                                                 NSIndexPath *indexPath, id itemIdentifier);
typedef UICollectionReusableView *_Nullable (^UICollectionViewDiffableDataSourceSupplementaryViewProvider)(
    UICollectionView *collectionView, NSString *elementKind, NSIndexPath *indexPath);
NS_REFINED_FOR_SWIFT
@interface UICollectionViewDiffableDataSource<SectionIdentifierType, ItemIdentifierType> : NSObject <UICollectionViewDataSource>
- (instancetype)initWithCollectionView:(UICollectionView *)collectionView
                          cellProvider:(UICollectionViewDiffableDataSourceCellProvider)cellProvider;
@property(nonatomic, copy, nullable) UICollectionViewDiffableDataSourceSupplementaryViewProvider supplementaryViewProvider;
- (NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot;
- (void)applySnapshot:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot
    animatingDifferences:(BOOL)animatingDifferences;
- (void)applySnapshot:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot
    animatingDifferences:(BOOL)animatingDifferences completion:(void (^_Nullable)(void))completion;
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot;
- (void)applySnapshotUsingReloadData:(NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> *)snapshot
                          completion:(void (^_Nullable)(void))completion;
@property (nonatomic, copy) UICollectionViewDiffableDataSourceReorderingHandlers<SectionIdentifierType, ItemIdentifierType>
    *reorderingHandlers;
@property (nonatomic, copy) UICollectionViewDiffableDataSourceSectionSnapshotHandlers<ItemIdentifierType>
    *sectionSnapshotHandlers;
- (void)applySnapshot:(NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshot
               toSection:(SectionIdentifierType)sectionIdentifier
    animatingDifferences:(BOOL)animatingDifferences;
- (void)applySnapshot:(NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshot
               toSection:(SectionIdentifierType)sectionIdentifier
    animatingDifferences:(BOOL)animatingDifferences completion:(void (^_Nullable)(void))completion;
- (NSDiffableDataSourceSectionSnapshot<ItemIdentifierType> *)snapshotForSection:(SectionIdentifierType)section;
- (nullable ItemIdentifierType)itemIdentifierForIndexPath:(NSIndexPath *)indexPath;
- (nullable NSIndexPath *)indexPathForItemIdentifier:(ItemIdentifierType)identifier;
- (SectionIdentifierType)sectionIdentifierForIndex:(NSInteger)index;
- (NSInteger)indexForSectionIdentifier:(SectionIdentifierType)identifier;
@end
NS_ASSUME_NONNULL_END
#endif

// What the diffable data sources of table and collection views share: looking things up in a snapshot, and the updates
// that lead from one snapshot to another.
#import <UIKit/UIKit.h>

@interface ApxSnapshotDiff : NSObject
// "Old" places are those before the updates, "new" ones those after them, as performBatchUpdates: takes them.
@property(nonatomic, readonly) NSIndexSet *deletedSections, *insertedSections, *reloadedSections;  // old, new, old
@property(nonatomic, readonly) NSArray<NSArray<NSNumber *> *> *movedSections;                      // @[ old, new ]
@property(nonatomic, readonly) NSArray<NSIndexPath *> *deletedItems, *insertedItems, *reloadedItems;  // old, new, old
@property(nonatomic, readonly) NSArray<NSArray<NSIndexPath *> *> *movedItems;                         // @[ old, new ]
@property(nonatomic, readonly) NSArray<NSIndexPath *> *reconfiguredItems;  // new; not updates of the view: call
                                                                           // reconfigure... after the others
@property(nonatomic, readonly) BOOL empty;  // no updates; there may still be items to configure again
@end

@interface NSDiffableDataSourceSnapshot<SectionIdentifierType, ItemIdentifierType> (ApxLookup)
// Constant time. nil or NSNotFound when there is no such thing.
- (NSIndexPath *)_apxPathOfItem:(ItemIdentifierType)item;
- (ItemIdentifierType)_apxItemAt:(NSIndexPath *)path;
- (SectionIdentifierType)_apxSectionAt:(NSInteger)index;
- (NSInteger)_apxCountOfSection:(NSInteger)index;
// The least that has to be deleted, inserted and moved in what shows `before` for it to show this snapshot. Reloaded
// sections are left to the reload: nothing is said about the items that stay in them.
- (ApxSnapshotDiff *)_apxDiffFrom:(NSDiffableDataSourceSnapshot *)before;
// The same without what is to be reloaded or configured again: what a data source keeps once it is applied.
- (NSDiffableDataSourceSnapshot *)_apxSettled;
@end

// The positions in `values` (n of them, all different) of a longest rising run, as YES in `keep`. NSNotFound: left out.
void apx_longest_rising(const NSInteger *values, NSInteger n, BOOL *keep);

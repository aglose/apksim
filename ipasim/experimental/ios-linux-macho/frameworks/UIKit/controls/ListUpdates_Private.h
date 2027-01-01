// Batch updates of table and collection views: what was asked, checked as iOS checks it, and where everything went.
#import <UIKit/UIKit.h>

@interface ApxListUpdates : NSObject
// noun: what the messages call an item ("row" or "item"); owner: the view they name.
- (instancetype)initWithOwner:(UIView *)owner noun:(NSString *)noun view:(NSString *)view;
// Deletions and reloads name places before the updates, insertions places after them.
- (void)insertSections:(NSIndexSet *)sections;
- (void)deleteSections:(NSIndexSet *)sections;
- (void)reloadSections:(NSIndexSet *)sections;
- (void)moveSection:(NSInteger)from to:(NSInteger)to;
- (void)insertItems:(NSArray<NSIndexPath *> *)paths;
- (void)deleteItems:(NSArray<NSIndexPath *> *)paths;
- (void)reloadItems:(NSArray<NSIndexPath *> *)paths;
- (void)moveItem:(NSIndexPath *)from to:(NSIndexPath *)to;
@property(nonatomic, readonly) BOOL empty;
// The number of items of each section before and after. Raises NSInternalInconsistencyException when they do not agree
// with the updates.
- (void)resolveFrom:(NSArray<NSNumber *> *)before to:(NSArray<NSNumber *> *)after;
// After resolving. NSNotFound or nil: deleted.
- (NSInteger)sectionAfter:(NSInteger)before;
- (NSIndexPath *)pathAfter:(NSIndexPath *)before;
- (BOOL)reloads:(NSIndexPath *)before;  // it gets a new cell; nothing of it is kept
- (BOOL)reloadsSection:(NSInteger)before;
// What appears and disappears, for a collection layout: UICollectionViewUpdateItem's three values.
- (void)eachItem:(void (^)(NSIndexPath *before, NSIndexPath *after, NSInteger action))block;
@end

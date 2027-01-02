// The placeholders of a list: rows and items that the data source does not know. While there are any, the list asks stand-ins for its data
// source and its delegate, which take the placeholders out of every index path that the app gets.
#import <UIKit/UIKit.h>
@class ApxListUpdates;
@interface ApxHolder : NSObject {
 @public
  NSIndexPath *_path;  // in the list; nil when it is gone
  NSString *_reuse;
  double _height;      // of a row
  void (^_update)(id cell);
}
@end
@interface ApxHolders : NSObject
- (instancetype)initWithList:(UIScrollView *)list;
- (void)add:(ApxHolder *)holder;
- (BOOL)remove:(ApxHolder *)holder;                                              // NO: it is gone already
- (BOOL)commit:(ApxHolder *)holder updates:(void(NS_NOESCAPE ^)(NSIndexPath *path))updates;  // the data source has an item for it now
- (void)dress:(ApxHolder *)holder;
- (NSIndexPath *)known:(NSIndexPath *)path;  // the data source's path; for a placeholder where it would be there
- (NSIndexPath *)shown:(NSIndexPath *)path;  // and back
// From the lists: the data was loaded again, and something was changed by the app.
- (void)forget;
- (void)changed:(ApxListUpdates *)updates;
@end
@interface UITableView (ApxHolding)
- (void)_apxHold:(ApxHolders *)holders source:(id)source;
- (id)_apxSource;
@end
@interface UICollectionView (ApxHolding)
- (void)_apxHold:(ApxHolders *)holders source:(id)source;
- (id)_apxSource;
@end
@interface UITableViewPlaceholder () {
 @package
  NSIndexPath *_apxPath;
  NSString *_apxReuse;
  double _apxHeight;
}
@end
@interface UICollectionViewPlaceholder () {
 @package
  NSIndexPath *_apxPath;
  NSString *_apxReuse;
}
@end

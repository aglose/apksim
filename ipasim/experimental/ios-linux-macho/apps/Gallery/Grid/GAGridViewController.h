#import <UIKit/UIKit.h>

#import "GAZoomTransition.h"

@class GAPhotoLibrary;

NS_ASSUME_NONNULL_BEGIN

@interface GAGridViewController : UICollectionViewController <GAZoomTransitionEnd>
- (instancetype)initWithLibrary:(GAPhotoLibrary *)library;
@end

NS_ASSUME_NONNULL_END

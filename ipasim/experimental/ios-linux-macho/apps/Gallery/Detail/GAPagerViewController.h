#import <UIKit/UIKit.h>

#import "GAZoomTransition.h"

@class GAImageLoader, GAPagerViewController, GAPhoto;

NS_ASSUME_NONNULL_BEGIN

@protocol GAPagerViewControllerDelegate <NSObject>
- (void)pager:(GAPagerViewController *)pager didShowPhoto:(GAPhoto *)photo;
@end

/// One photo a page, swiped sideways; each page zooms.
@interface GAPagerViewController : UIViewController <GAZoomTransitionEnd>
@property (nonatomic, weak, nullable) id<GAPagerViewControllerDelegate> pagerDelegate;
- (instancetype)initWithPhotos:(NSArray<GAPhoto *> *)photos first:(GAPhoto *)first loader:(GAImageLoader *)loader;
@end

NS_ASSUME_NONNULL_END

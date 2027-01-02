#import <UIKit/UIKit.h>

// Pages through the banners by itself every few seconds, until somebody touches it.
@interface BannerView : UICollectionReusableView
@property (nonatomic, readonly) NSInteger page;
@end

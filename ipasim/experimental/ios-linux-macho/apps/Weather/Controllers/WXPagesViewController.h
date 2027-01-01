#import <UIKit/UIKit.h>
#import "WXCityListController.h"

// The current location and the chosen cities, side by side.
@interface WXPagesViewController : UIViewController <UIPageViewControllerDataSource, UIPageViewControllerDelegate, WXCityListDelegate>
{
    UIPageViewController *_pager;
    UIPageControl *_pageControl;
    UIButton *_unitsButton, *_listButton;
    CAGradientLayer *_sky;
    NSMutableDictionary *_pages; // WXCityViewController by city identifier
}
- (void)reloadAllPages;
@end

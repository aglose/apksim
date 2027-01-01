#import <UIKit/UIKit.h>
#import "WXCitySearchController.h"

@class WXCityListController;

@protocol WXCityListDelegate <NSObject>
// The page to show, counted with the current location as 0, or NSNotFound for the one before.
- (void)cityList:(WXCityListController *)list didFinishAtIndex:(NSInteger)index;
@end

@interface WXCityListController : UITableViewController <WXCitySearchDelegate>
{
    id <WXCityListDelegate> _delegate;
}
@property (nonatomic, assign) id <WXCityListDelegate> delegate;
@end

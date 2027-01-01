#import <UIKit/UIKit.h>
#import "WXFeedLoader.h"

@class WXCitySearchController;

@protocol WXCitySearchDelegate <NSObject>
- (void)citySearch:(WXCitySearchController *)search didChooseCity:(WXCity *)city;
@end

@interface WXCitySearchController : UITableViewController <UISearchBarDelegate, WXFeedLoaderDelegate>
{
    id <WXCitySearchDelegate> _delegate;
    UISearchBar *_searchBar;
    WXFeedLoader *_loader;
    NSArray *_results;
    UILabel *_messageLabel;
}
@property (nonatomic, assign) id <WXCitySearchDelegate> delegate;
@end

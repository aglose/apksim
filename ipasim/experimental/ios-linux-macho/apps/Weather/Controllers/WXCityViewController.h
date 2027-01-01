#import <UIKit/UIKit.h>
#import "WXCity.h"
#import "WXFeedLoader.h"
#import "WXLocator.h"
#import "WXSkeletonView.h"

// One page: the weather of a city, or of the place where the device is.
@interface WXCityViewController : UIViewController <WXFeedLoaderDelegate, WXLocatorDelegate, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout>
{
    WXCity *_city;
    WXForecast *_forecast;
    WXFeedLoader *_loader;
    WXLocator *_locator;

    UIScrollView *_scrollView;
    UILabel *_nameLabel, *_timeLabel, *_temperatureLabel, *_conditionLabel, *_rangeLabel, *_summaryLabel;
    UICollectionView *_hoursView;
    UIStackView *_daysView;
    UILabel *_humidityLabel, *_windLabel;
    UIStackView *_noticeView;
    UILabel *_noticeLabel;
    UIButton *_noticeButton;
    WXSkeletonView *_skeleton;
}
@property (nonatomic, readonly) WXCity *city;
- (id)initWithCity:(WXCity *)city;
- (void)reload;
@end

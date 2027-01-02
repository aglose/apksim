#import <UIKit/UIKit.h>

// Laid out by hand: a day has 24 of them, and nothing in them depends on the text's size.
@interface WXHourCell : UICollectionViewCell
{
    UILabel *_hourLabel;
    UIImageView *_iconView;
    UILabel *_temperatureLabel;
}
@property (nonatomic, readonly) UILabel *hourLabel;
@property (nonatomic, readonly) UIImageView *iconView;
@property (nonatomic, readonly) UILabel *temperatureLabel;
@end

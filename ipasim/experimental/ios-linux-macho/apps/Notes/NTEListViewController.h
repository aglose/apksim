#import <UIKit/UIKit.h>

@class NTENoteStore;

NS_ASSUME_NONNULL_BEGIN

@interface NTEListViewController : UIViewController
- (instancetype)initWithStore:(NTENoteStore *)store NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;
- (instancetype)initWithNibName:(nullable NSString *)name bundle:(nullable NSBundle *)bundle NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END

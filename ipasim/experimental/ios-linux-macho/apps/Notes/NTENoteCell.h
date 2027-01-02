#import <UIKit/UIKit.h>

@class NTENote;

NS_ASSUME_NONNULL_BEGIN

@interface NTENoteCell : UITableViewCell
@property (class, nonatomic, readonly) NSString *reuseIdentifier;
- (void)configureWithNote:(NTENote *)note highlighting:(nullable NSString *)query;
@end

NS_ASSUME_NONNULL_END

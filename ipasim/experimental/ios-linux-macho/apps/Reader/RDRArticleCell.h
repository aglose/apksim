#import <UIKit/UIKit.h>
#import "RDRArticle.h"

NS_ASSUME_NONNULL_BEGIN

@interface RDRArticleCell : UITableViewCell
@property (class, nonatomic, readonly) NSString *reuseIdentifier;
- (void)configureWithArticle:(RDRArticle *)article read:(BOOL)read;
@end

/// The count above the list, and the notice that the list is the saved copy.
@interface RDRListHeaderView : UITableViewHeaderFooterView
@property (nonatomic, readonly) UILabel *countLabel;
@end

NS_ASSUME_NONNULL_END

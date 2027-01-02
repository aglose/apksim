#import <UIKit/UIKit.h>
#import "RDRArticleStore.h"

@interface RDRArticleViewController : UIViewController
- (instancetype)initWithArticle:(RDRArticle *)article store:(RDRArticleStore *)store;
@end

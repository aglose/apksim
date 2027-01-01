#import <Foundation/Foundation.h>
#import "RDRArticle.h"

NS_ASSUME_NONNULL_BEGIN

typedef void (^RDRFeedCompletion)(RDRFeedPage *_Nullable page, NSError *_Nullable error);

@interface RDRFeedClient : NSObject
- (instancetype)initWithFeedURL:(NSURL *)feedURL;
/// The completion block runs on the main queue, and not at all when the task was cancelled.
- (NSURLSessionTask *)fetchPage:(NSInteger)page completion:(RDRFeedCompletion)completion;
@end

NS_ASSUME_NONNULL_END

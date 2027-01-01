#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// SHA-256 of a file in hexadecimal, read in pieces; nil when the file cannot be read.
extern NSString *_Nullable FTDigestOfFile(NSURL *file, NSError **error);

/// Digests and folder sizes, computed off the main thread and remembered until a file changes.
@interface FTFileInspector : NSObject
@property (class, nonatomic, readonly) FTFileInspector *sharedInspector;
/// Both blocks run on the main queue.
- (void)digestOfFile:(NSURL *)file completion:(void (^)(NSString *_Nullable digest))completion;
- (void)measureFolder:(NSURL *)folder completion:(void (^)(NSUInteger files, unsigned long long bytes))completion;
@end

NS_ASSUME_NONNULL_END

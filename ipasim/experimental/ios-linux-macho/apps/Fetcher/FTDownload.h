#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, FTDownloadState) {
	FTDownloadStateWaiting,
	FTDownloadStateRunning,
	FTDownloadStatePaused,
	FTDownloadStateChecking,
	FTDownloadStateFinished,
	FTDownloadStateFailed,
};

/// One row of the list. `state` and `progress.fractionCompleted` can be observed; both change on any thread.
/// Every transfer has a progress of its own, as one can be the child of a single parent only.
@interface FTDownload : NSObject

@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, strong, readonly) NSURL *URL;
@property (atomic, strong, readonly) NSProgress *progress;
@property (atomic) FTDownloadState state;
@property (atomic, copy) NSString *fileName;		// the address's last part until the server names the file
@property (atomic, copy, nullable) NSString *problem;	// why it failed
@property (atomic, copy, nullable) NSData *resumeData;
/// From an address that ends in #sha256=..., as package lists have them.
@property (nonatomic, readonly, nullable) NSString *expectedDigest;
@property (nonatomic, readonly) NSString *statusText;

- (instancetype)initWithURL:(NSURL *)URL;
/// A new `progress`, which starts where the old one is, or from nothing.
- (void)renewProgressKeepingAmount:(BOOL)keep;
- (nullable instancetype)initWithPropertyList:(NSDictionary<NSString *, id> *)list;
- (NSDictionary<NSString *, id> *)propertyList;
- (instancetype)init NS_UNAVAILABLE;

@end

/// "1.5 MB"
extern NSString *FTStringFromByteCount(long long count);

NS_ASSUME_NONNULL_END

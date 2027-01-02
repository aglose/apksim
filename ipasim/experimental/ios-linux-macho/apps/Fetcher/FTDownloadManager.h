#import <Foundation/Foundation.h>
#import "FTDownload.h"

NS_ASSUME_NONNULL_BEGIN

/// The list or a state changed; the object is the manager. Main thread.
extern NSNotificationName const FTDownloadsDidChangeNotification;

/// Two transfers at a time, the rest wait their turn. Use it from the main thread.
@interface FTDownloadManager : NSObject
@property (class, nonatomic, readonly) FTDownloadManager *defaultManager;
@property (nonatomic, readonly) NSArray<FTDownload *> *downloads;
@property (nonatomic, readonly) NSUInteger activeCount;		// waiting, running or being checked
@property (nonatomic, readonly) NSURL *folder;
@property (nonatomic, readonly) NSProgress *overallProgress;	// of the transfers since the list was last idle

- (void)addURL:(NSURL *)URL;
- (void)pause:(FTDownload *)download;
- (void)resume:(FTDownload *)download;
- (void)remove:(FTDownload *)download;
- (void)removeFinished;

/// Pauses what runs, until -wake.
- (void)suspendWithCompletion:(void (^)(void))completion;
- (void)wake;
@end

NS_ASSUME_NONNULL_END

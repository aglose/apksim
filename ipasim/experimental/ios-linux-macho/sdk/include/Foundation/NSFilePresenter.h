#ifndef APX_NSFILEPRESENTER_H
#define APX_NSFILEPRESENTER_H
#include <Foundation/NSError.h>
#include <Foundation/NSOperation.h>
#include <Foundation/NSSet.h>
#include <Foundation/NSURL.h>
NS_ASSUME_NONNULL_BEGIN
@protocol NSFilePresenter <NSObject>
@property (nullable, readonly, copy) NSURL *presentedItemURL;
@property (readonly, retain) NSOperationQueue *presentedItemOperationQueue;
@optional
- (void)relinquishPresentedItemToReader:(void (^)(void (^_Nullable reacquirer)(void)))reader;
- (void)relinquishPresentedItemToWriter:(void (^)(void (^_Nullable reacquirer)(void)))writer;
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *_Nullable errorOrNil))completionHandler;
- (void)accommodatePresentedItemDeletionWithCompletionHandler:(void (^)(NSError *_Nullable errorOrNil))completionHandler;
- (void)presentedItemDidMoveToURL:(NSURL *)newURL;
- (void)presentedItemDidChange;
- (void)accommodatePresentedSubitemDeletionAtURL:(NSURL *)url completionHandler:(void (^)(NSError *_Nullable errorOrNil))completionHandler;
- (void)presentedSubitemDidAppearAtURL:(NSURL *)url;
- (void)presentedSubitemAtURL:(NSURL *)oldURL didMoveToURL:(NSURL *)newURL;
- (void)presentedSubitemDidChangeAtURL:(NSURL *)url;
@end
NS_ASSUME_NONNULL_END
#endif

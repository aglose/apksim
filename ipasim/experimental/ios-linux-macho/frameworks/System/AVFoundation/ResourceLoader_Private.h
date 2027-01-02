// Between a source of bytes and the app that delivers them.
#ifndef APX_RESOURCELOADER_PRIVATE_H
#define APX_RESOURCELOADER_PRIVATE_H
#import <AVFoundation/AVFoundation.h>
@interface AVAssetResourceLoadingRequest () {
 @package
  NSMutableData *_apxData;  // what has come so far
  NSURLRequest *_apxRedirect;
  BOOL _apxAsked;  // the delegate knows of it
}
- (instancetype)_initApxWithURL:(NSURL *)url at:(int64_t)at length:(int64_t)n toEnd:(BOOL)toEnd info:(BOOL)info;
@end
@interface AVAssetResourceLoader () {
 @package
  dispatch_block_t _apxAsksMain;  // called when a server's challenge goes to a delegate on the main thread
}
@property(atomic, readonly) BOOL _apxAskedMain;  // whether that has happened
- (instancetype)_initApx;
- (NSError *)_apxLoad:(AVAssetResourceLoadingRequest *)request;  // waits until it is finished; not from the delegate's queue
- (NSString *)_apxSession;                                      // of the asset, for a server
- (void)_apxChallenge:(NSURLAuthenticationChallenge *)challenge answer:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))answer;  // the delegate's, or the usual one
- (void)_apxCancel:(AVAssetResourceLoadingRequest *)request;     // any thread
@end
#endif

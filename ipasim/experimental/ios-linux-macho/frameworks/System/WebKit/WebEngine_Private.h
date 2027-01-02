// The plugin `web` under WKWebView: one engine for each data store, a page of it for each view. webengine/README.md says what the engine is and
// what of its word can be relied on; webengine/protocol.h has the messages.
#import "WebKit_Private.h"
#include "protocol.h"
@class APXWebPage;
NS_ASSUME_NONNULL_BEGIN

// NULL: the engine, or the page's process, has ended before it answered. *op says which message it is.
typedef void (^APXWebAnswer)(ApxWebIn *_Nullable in);

NSString *APXWebString(ApxWebIn *in);
id _Nullable APXWebValue(ApxWebIn *in);      // nil for undefined, NSNull for null
BOOL APXWebPutValue(ApxWebOut *o, id _Nullable value);  // NO: something that scripts have no form for
void APXWebPutString(ApxWebOut *o, NSString *_Nullable s);
void APXWebPutList(ApxWebOut *o, NSArray<NSString *> *list);
NSString *APXWebPhoneAgent(void);
NSError *APXWebError(NSString *domain, NSInteger code, NSString *_Nullable why, NSURL *_Nullable url);

@interface APXWebEngine : NSObject
+ (BOOL)there;
+ (APXWebEngine *)engineOf:(WKWebsiteDataStore *)store schemes:(NSArray<NSString *> *)schemes;  // started now if it is not running
@property (nonatomic, readonly) BOOL runs;
- (uint32_t)addPage:(APXWebPage *)page;  // main thread, as all below
- (void)removePage:(uint32_t)number;
- (nullable APXWebPage *)page:(uint32_t)number;
- (nullable APXWebPage *)pageOfRequest:(uint32_t)number;  // the same from any thread
- (void)send:(ApxWebOut)message;  // any thread
- (void)ask:(ApxWebOut (^)(uint64_t number))message page:(uint32_t)page answer:(APXWebAnswer)answer;
- (BOOL)picture:(ApxWebPicture *)picture of:(uint32_t)page;
- (void)size:(CGSize)size scale:(CGFloat)scale of:(uint32_t)page;
// Goes on with what a waiting script of a page needs, and nothing else, until `done`: for UIWebView's scripts, which answer at once.
- (void)waitUntil:(BOOL (^)(void))done;
- (void)waitUntil:(BOOL (^)(void))done seconds:(NSTimeInterval)seconds;
- (nullable NSString *)folder:(NSString *)folder of:(NSString *)file;  // what of a folder an app's page may read: its bundle and its data; nil: nothing
- (uint64_t)keep:(NSData *)body of:(uint32_t)page;  // see APXWebRequests
- (void)stop:(NSString *)url of:(uint32_t)page;  // what an app's handler loads there
- (void)storeGone;
- (void)cookies:(void (^)(NSArray<NSHTTPCookie *> *))done;
- (void)setCookie:(NSHTTPCookie *)cookie done:(void (^_Nullable)(void))done;
@end

// The answers to a view's requests. Any thread; the engine's own network comes from here and from nowhere else.
@interface APXWebRequests : NSObject
- (instancetype)initWithEngine:(APXWebEngine *)engine;
- (void)part:(uint64_t)number in:(ApxWebIn)in;  // of the body of a request that begins next
- (void)begin:(uint64_t)number view:(uint32_t)view in:(ApxWebIn)in;
// Bodies that are too long for a message stay here, and the engine's request names them. 0: there is no room for so much.
- (uint64_t)keep:(NSData *)body of:(uint32_t)view;
- (void)forgetKeptOf:(uint32_t)view;
- (void)taken:(uint32_t)bytes of:(uint64_t)number;
- (void)stop:(uint64_t)number;
- (void)stop:(NSString *)url of:(uint32_t)view;
- (void)end;
@end

// One view's page. Main thread.
@interface APXWebPage : NSObject
- (instancetype)initWithView:(WKWebView *)view;
@property (nonatomic, readonly, weak) WKWebView *view;
@property (nonatomic, readonly) uint32_t number;  // 0: not opened
- (WKNavigation *)load:(NSURLRequest *)request reads:(nullable NSURL *)folder;
- (WKNavigation *)load:(NSData *)data type:(NSString *)type encoding:(NSString *)encoding base:(NSURL *)base;
- (nullable WKNavigation *)go:(WKBackForwardListItem *)item;
- (nullable WKNavigation *)reload:(BOOL)fromOrigin;
- (void)stop;
@property (nonatomic, readonly) BOOL blanks;  // the empty page of a view that has loaded nothing is on its way
- (void)evaluate:(NSString *)script arguments:(nullable NSDictionary *)arguments frame:(nullable WKFrameInfo *)frame world:(WKContentWorld *)world
      completion:(void (^_Nullable)(id _Nullable, NSError *_Nullable))completion;
- (nullable NSString *)stringOf:(NSString *)script;
- (void)snapshot:(nullable WKSnapshotConfiguration *)configuration completion:(void (^)(UIImage *_Nullable, NSError *_Nullable))completion;
- (void)resize;
- (void)changed;   // the settings of the view
- (void)zoomChanged;
- (void)backgroundChanged;
- (void)safeAreaChanged;
- (void)mediaTypeChanged;
- (void)handlersChanged;
- (void)scriptsChanged;
- (void)filtersChanged;
- (void)delegateChanged;  // another one says which certificates are fine
- (void)close;
- (void)touch:(UITouch *)touch phase:(uint32_t)phase finger:(uint32_t)finger;
- (void)text:(NSString *)text;
- (void)key:(uint32_t)sym modifiers:(uint32_t)modifiers;
- (void)blur;
- (void)scrollAt:(CGPoint)point by:(CGPoint)delta;
- (void)scrollTo:(CGPoint)offset;
- (BOOL)revealRect:(CGRect)rect;
- (NSArray *)accessibilityElements;
// From the engine
- (void)said:(int)op number:(uint64_t)number in:(ApxWebIn *)in;
- (void)engineEnded:(BOOL)asked;
- (void)challenge:(NSURLAuthenticationChallenge *)challenge completion:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *_Nullable))completion;
- (id<NSURLSessionTaskDelegate>)trust;  // any thread: who is asked about a server; another one for another delegate, so that they share no connections
- (void)answered:(nullable NSURLResponse *)response error:(nullable NSError *)error url:(NSString *)url;  // any thread
@property (nonatomic, readonly) UIView *surface;
@end

// Scroll view of a WKWebView backed by the web engine: keeps contentOffset/contentSize in step with the page, forwards wheel/reveal, and lets touches reach the page first.
@interface APXWebScrollView : UIScrollView
@property (nonatomic, weak) APXWebPage *page;
- (void)_apxSyncOffset:(CGPoint)offset;
@end

@interface WKUserContentController ()
@property (nonatomic, readonly) NSHashTable<APXWebPage *> *_apxPages;  // weak
- (NSArray<NSArray *> *)_apxAllHandlers;  // [name, world, whether it replies]
@end
@interface WKPreferences ()
@property (nonatomic) BOOL allowFileAccessFromFileURLs, developerExtrasEnabled;
@end
@interface WKWebViewConfiguration ()
- (NSArray<NSString *> *)_apxSchemes;
@property (nonatomic, weak) APXWebPage *_apxOpener;  // for a window that a page opens; copies have it too
@property (nonatomic) BOOL allowUniversalAccessFromFileURLs;
@end
@interface WKWebsiteDataStore ()
@property (nonatomic, nullable) APXWebEngine *_apxEngine;
@property (nonatomic, copy, nullable) NSArray<NSHTTPCookie *> *_apxKept;  // cookies of the session, while no engine runs
@end
@interface WKHTTPCookieStore ()
@property (nonatomic, weak) WKWebsiteDataStore *_apxStore;
- (void)_apxChanged;
@end
NS_ASSUME_NONNULL_END

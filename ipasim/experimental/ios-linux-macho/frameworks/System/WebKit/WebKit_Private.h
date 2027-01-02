#import <WebKit/WebKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "ApxSystem_Private.h"

@interface NSURLSessionTask (ApxInternal)
- (void)_apxResume;
@end

// Where the scripts of the app run in one page: a context of JavaScriptCore for each world, made when the first script comes.
@interface APXPageScripts : NSObject
- (instancetype)initWithView:(WKWebView *)view;
- (void)start;  // the app's scripts for the start and for the end of a document
- (void)end;
// Gives the answer on the main thread, later. A function's body if there are arguments.
- (nullable NSString *)stringOf:(NSString *)script;  // at once, for UIWebView; nil when it fails
- (void)evaluate:(NSString *)script arguments:(nullable NSDictionary *)arguments world:(WKContentWorld *)world completion:(void (^_Nullable)(id _Nullable, NSError *_Nullable))completion;
@property (nonatomic, readonly) BOOL used;
@end
// The load of one page by a handler of the app. `finished` comes on the main thread, once.
@interface APXSchemeTask : NSObject <WKURLSchemeTask>
// Every step as it comes, on the handler's thread: a response, data, or at the end an error or nothing.
- (instancetype)initWithRequest:(NSURLRequest *)request steps:(void (^)(NSURLResponse *_Nullable, NSData *_Nullable, NSError *_Nullable, BOOL ended))steps;
- (instancetype)initWithRequest:(NSURLRequest *)request finished:(void (^)(NSURLResponse *_Nullable, NSData *, NSError *_Nullable))finished;
- (BOOL)stop;     // whether the handler still works on it: it is then to be told
- (void)abandon;  // nobody waits any more, and nobody can tell the handler
@end
@class APXWebPage;
@interface WKWebView ()
@property (nonatomic, readwrite, copy) NSString *title;
@property (nonatomic, readwrite, copy) NSURL *URL;
@property (nonatomic, readwrite, getter=isLoading) BOOL loading;
@property (nonatomic, readwrite) double estimatedProgress;
@property (nonatomic, readwrite) BOOL canGoBack, canGoForward;
@property (nonatomic, readonly) APXWebPage *_apxPage;  // nil without the plugin
- (id)_apxWebAnswer:(NSString *)question;  // what is known of the page
- (WKFrameInfo *)_apxWebFrame;
- (nullable NSString *)_apxWebString:(NSString *)script;
@end
@interface WKUserScript ()
@property (nonatomic, readonly) WKContentWorld *_apxWorld;
@end
@interface WKScriptMessage ()
@property (nonatomic, readwrite, copy) id body;
@property (nonatomic, readwrite, weak) WKWebView *webView;
@property (nonatomic, readwrite, copy) WKFrameInfo *frameInfo;
@property (nonatomic, readwrite, copy) NSString *name;
@property (nonatomic, readwrite) WKContentWorld *world;
@end
@interface WKContentRuleList ()
@property (nonatomic, readonly, copy) NSString *_apxText;
- (instancetype)_initApxNamed:(NSString *)name text:(NSString *)text;
@end
@interface WKDownload ()
- (instancetype)_initApxWithRequest:(NSURLRequest *)request webView:(WKWebView *)webView frame:(WKFrameInfo *)frame;
- (void)_apxStart;
@end
@interface WKUserContentController ()
- (id)_apxHandler:(NSString *)name world:(WKContentWorld *)world replies:(nullable BOOL *)replies;
- (NSArray<WKContentRuleList *> *)_apxRuleLists;
@end
@interface WKFindResult ()
@property (nonatomic, readwrite) BOOL matchFound;
@end
@interface WKFrameInfo ()
@property (nonatomic, readwrite, getter=isMainFrame) BOOL mainFrame;
@property (nonatomic, readwrite) WKSecurityOrigin *securityOrigin;
@property (nonatomic) uint64_t _apxFrame;  // the engine's number: 0 the main frame, UINT64_MAX not known
@property (nonatomic, readwrite, copy) NSURLRequest *request;
@property (nonatomic, readwrite, weak) WKWebView *webView;
@end
@interface WKSecurityOrigin ()
+ (WKSecurityOrigin *)_apxOriginOf:(NSString *)address;  // of a text such as https://host:8443/path; anything else has no name
@end
@interface WKNavigationAction ()
@property (nonatomic, readwrite) BOOL shouldPerformDownload;
@property (nonatomic, readwrite, copy) WKFrameInfo *sourceFrame, *targetFrame;
@property (nonatomic, readwrite) WKNavigationType navigationType;
@property (nonatomic, readwrite, copy) NSURLRequest *request;
@end
@interface WKNavigationResponse ()
@property (nonatomic, readwrite, getter=isForMainFrame) BOOL forMainFrame;
@property (nonatomic, readwrite, copy) NSURLResponse *response;
@property (nonatomic, readwrite) BOOL canShowMIMEType;
@end
@interface WKBackForwardListItem ()
@property (readwrite, copy) NSURL *URL, *initialURL;
@property (readwrite, copy) NSString *title;
@property (nonatomic, copy) NSURLRequest *request;
@property (nonatomic, copy) NSData *data;  // of a page that the app gave
@property (nonatomic, copy) NSString *type;
@property (nonatomic) NSStringEncoding _apxEncoding;
@property (nonatomic) id _apxPage;  // the same for all #places in a page
@end
@interface WKBackForwardList ()
@property (nonatomic, readonly) NSMutableArray<WKBackForwardListItem *> *items;
@property (nonatomic) NSInteger index;
@end

#ifndef APX_WEBKIT_H
#define APX_WEBKIT_H
#import <UIKit/UIKit.h>
// With the plugin `web`, pages are WPE WebKit's (webengine/README.md). Without it a web view loads documents and tells its delegates as WebKit does,
// and shows their text with links: style sheets, scripts of the page, images and forms are not there, and the app's own scripts run with the little of
// a document that is known: its title, text, source and size.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const WKErrorDomain;
typedef NS_ENUM(NSInteger, WKErrorCode) {
  WKErrorUnknown = 1,
  WKErrorWebContentProcessTerminated,
  WKErrorWebViewInvalidated,
  WKErrorJavaScriptExceptionOccurred,
  WKErrorJavaScriptResultTypeIsUnsupported,
  WKErrorContentRuleListStoreCompileFailed,
  WKErrorContentRuleListStoreLookUpFailed,
  WKErrorContentRuleListStoreRemoveFailed,
  WKErrorContentRuleListStoreVersionMismatch,
  WKErrorAttributedStringContentFailedToLoad,
  WKErrorAttributedStringContentLoadTimedOut,
  WKErrorJavaScriptInvalidFrameTarget,
  WKErrorNavigationAppBoundDomain,
  WKErrorJavaScriptAppBoundDomain,
};
@class WKWebExtensionController, WKWebView, WKUserContentController, WKHTTPCookieStore, WKSecurityOrigin, WKDownload;
NS_SWIFT_UI_ACTOR
@interface WKPreferences : NSObject
@property (nonatomic, getter=isFraudulentWebsiteWarningEnabled) BOOL fraudulentWebsiteWarningEnabled;
@property (nonatomic) BOOL shouldPrintBackgrounds;
@property (nonatomic, getter=isTextInteractionEnabled) BOOL textInteractionEnabled;
@property (nonatomic, getter=isSiteSpecificQuirksModeEnabled) BOOL siteSpecificQuirksModeEnabled;
@property (nonatomic, getter=isElementFullscreenEnabled) BOOL elementFullscreenEnabled;
@property (nonatomic) CGFloat minimumFontSize;
@property (nonatomic) BOOL javaScriptEnabled;
@property (nonatomic) BOOL javaScriptCanOpenWindowsAutomatically;
@end
typedef NS_ENUM(NSInteger, WKContentMode) { WKContentModeRecommended, WKContentModeMobile, WKContentModeDesktop };
NS_SWIFT_UI_ACTOR
@interface WKWebpagePreferences : NSObject
@property (nonatomic) WKContentMode preferredContentMode;
@property (nonatomic, getter=isLockdownModeEnabled) BOOL lockdownModeEnabled;
@property (nonatomic) BOOL allowsContentJavaScript;
@end
NS_SWIFT_UI_ACTOR
@interface WKProcessPool : NSObject
@end
NS_SWIFT_UI_ACTOR
@protocol WKHTTPCookieStoreObserver <NSObject>
@optional
- (void)cookiesDidChangeInCookieStore:(WKHTTPCookieStore *)cookieStore;
@end
NS_SWIFT_UI_ACTOR
@interface WKHTTPCookieStore : NSObject
- (void)addObserver:(id<WKHTTPCookieStoreObserver>)observer;  // weak
- (void)removeObserver:(id<WKHTTPCookieStoreObserver>)observer;
- (void)getAllCookies:(void (^)(NSArray<NSHTTPCookie *> *))completionHandler;
- (void)setCookie:(NSHTTPCookie *)cookie completionHandler:(nullable void (^)(void))completionHandler;
- (void)deleteCookie:(NSHTTPCookie *)cookie completionHandler:(nullable void (^)(void))completionHandler;
@end
NS_SWIFT_UI_ACTOR
@interface WKWebsiteDataRecord : NSObject
@property (nonatomic, readonly, copy) NSString *displayName;
@property (nonatomic, readonly, copy) NSSet<NSString *> *dataTypes;
@end
NS_SWIFT_UI_ACTOR
@interface WKWebsiteDataStore : NSObject
+ (WKWebsiteDataStore *)defaultDataStore;
+ (WKWebsiteDataStore *)nonPersistentDataStore;
+ (NSSet<NSString *> *)allWebsiteDataTypes;
@property (nonatomic, readonly, getter=isPersistent) BOOL persistent;
@property (nonatomic, readonly) WKHTTPCookieStore *httpCookieStore;
- (void)fetchDataRecordsOfTypes:(NSSet<NSString *> *)dataTypes
              completionHandler:(void (^)(NSArray<WKWebsiteDataRecord *> *))completionHandler;
- (void)removeDataOfTypes:(NSSet<NSString *> *)dataTypes
           forDataRecords:(NSArray<WKWebsiteDataRecord *> *)dataRecords
        completionHandler:(void (^)(void))completionHandler;
- (void)removeDataOfTypes:(NSSet<NSString *> *)dataTypes
            modifiedSince:(NSDate *)date
        completionHandler:(void (^)(void))completionHandler;
@end
FOUNDATION_EXPORT NSString *const WKWebsiteDataTypeDiskCache,
    *const WKWebsiteDataTypeMemoryCache, *const WKWebsiteDataTypeCookies, *const WKWebsiteDataTypeLocalStorage,
                                                                              *const WKWebsiteDataTypeSessionStorage;
FOUNDATION_EXPORT NSString *const WKWebsiteDataTypeFetchCache, *const WKWebsiteDataTypeFileSystem,
    *const WKWebsiteDataTypeHashSalt, *const WKWebsiteDataTypeIndexedDBDatabases, *const WKWebsiteDataTypeMediaKeys,
    *const WKWebsiteDataTypeOfflineWebApplicationCache, *const WKWebsiteDataTypeSearchFieldRecentSearches,
    *const WKWebsiteDataTypeServiceWorkerRegistrations, *const WKWebsiteDataTypeWebSQLDatabases;
typedef NS_ENUM(NSInteger, WKUserScriptInjectionTime) {
  WKUserScriptInjectionTimeAtDocumentStart,
  WKUserScriptInjectionTimeAtDocumentEnd,
};
NS_SWIFT_UI_ACTOR
@interface WKContentWorld : NSObject
+ (WKContentWorld *)worldWithName:(NSString *)name NS_SWIFT_NAME(world(name:));
@property (class, nonatomic, readonly) WKContentWorld *pageWorld;
@property (class, nonatomic, readonly) WKContentWorld *defaultClientWorld;
@property (nonatomic, readonly, copy, nullable) NSString *name;
@end
NS_SWIFT_UI_ACTOR
@interface WKUserScript : NSObject <NSCopying>
@property (nonatomic, readonly, copy) NSString *source;
@property (nonatomic, readonly) WKUserScriptInjectionTime injectionTime;
@property (nonatomic, readonly, getter=isForMainFrameOnly) BOOL forMainFrameOnly;
- (instancetype)initWithSource:(NSString *)source
                 injectionTime:(WKUserScriptInjectionTime)injectionTime
              forMainFrameOnly:(BOOL)forMainFrameOnly;
- (instancetype)initWithSource:(NSString *)source
                 injectionTime:(WKUserScriptInjectionTime)injectionTime
              forMainFrameOnly:(BOOL)forMainFrameOnly
                inContentWorld:(WKContentWorld *)contentWorld;
@end
NS_SWIFT_UI_ACTOR
@interface WKSecurityOrigin : NSObject
@property (nonatomic, readonly, copy) NSString *protocol;
@property (nonatomic, readonly, copy) NSString *host;
@property (nonatomic, readonly) NSInteger port;  // 0: the usual one of the protocol
@end
NS_SWIFT_UI_ACTOR
@interface WKFrameInfo : NSObject <NSCopying>
@property (nonatomic, readonly) WKSecurityOrigin *securityOrigin;
@property (nonatomic, readonly, getter=isMainFrame) BOOL mainFrame;
@property (nonatomic, readonly, copy) NSURLRequest *request;
@property (nonatomic, readonly, weak, nullable) WKWebView *webView;
@end
NS_SWIFT_UI_ACTOR
@interface WKScriptMessage : NSObject
@property (nonatomic, readonly, copy) id body;
@property (nonatomic, readonly, weak, nullable) WKWebView *webView;
@property (nonatomic, readonly, copy) WKFrameInfo *frameInfo;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly) WKContentWorld *world;
@end
NS_SWIFT_UI_ACTOR
@protocol WKScriptMessageHandlerWithReply <NSObject>
- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message
                 replyHandler:(void (^)(id _Nullable reply, NSString *_Nullable errorMessage))replyHandler NS_SWIFT_ASYNC(3);
@end
NS_SWIFT_UI_ACTOR
@protocol WKScriptMessageHandler <NSObject>
- (void)userContentController:(WKUserContentController *)userContentController
      didReceiveScriptMessage:(WKScriptMessage *)message;
@end
// Rules for what a page may load beside itself. Without an engine such things are not loaded at all; with one, a list is a gap.
NS_SWIFT_UI_ACTOR
@interface WKContentRuleList : NSObject
@property (nonatomic, readonly, copy) NSString *identifier;
@end
NS_SWIFT_UI_ACTOR
@interface WKContentRuleListStore : NSObject
+ (instancetype)defaultStore;
+ (instancetype)storeWithURL:(NSURL *)url;
- (void)compileContentRuleListForIdentifier:(NSString *)identifier
                     encodedContentRuleList:(NSString *)encodedContentRuleList
                          completionHandler:(void (^)(WKContentRuleList *_Nullable, NSError *_Nullable))completionHandler;
- (void)lookUpContentRuleListForIdentifier:(NSString *)identifier
                         completionHandler:(void (^)(WKContentRuleList *_Nullable, NSError *_Nullable))completionHandler;
- (void)removeContentRuleListForIdentifier:(NSString *)identifier
                         completionHandler:(void (^_Nullable)(NSError *_Nullable))completionHandler;
- (void)getAvailableContentRuleListIdentifiers:(void (^)(NSArray<NSString *> *_Nullable))completionHandler;
@end
NS_SWIFT_UI_ACTOR
@interface WKUserContentController : NSObject
- (void)addContentRuleList:(WKContentRuleList *)contentRuleList;
- (void)removeContentRuleList:(WKContentRuleList *)contentRuleList;
- (void)removeAllContentRuleLists;
@property (nonatomic, readonly, copy) NSArray<WKUserScript *> *userScripts;
- (void)addUserScript:(WKUserScript *)userScript;
- (void)removeAllUserScripts;
- (void)addScriptMessageHandler:(id<WKScriptMessageHandler>)scriptMessageHandler name:(NSString *)name;
- (void)removeScriptMessageHandlerForName:(NSString *)name;
- (void)addScriptMessageHandler:(id<WKScriptMessageHandler>)scriptMessageHandler contentWorld:(WKContentWorld *)world name:(NSString *)name;
- (void)addScriptMessageHandlerWithReply:(id<WKScriptMessageHandlerWithReply>)scriptMessageHandlerWithReply
                            contentWorld:(WKContentWorld *)contentWorld
                                    name:(NSString *)name NS_SWIFT_NAME(addScriptMessageHandler(_:contentWorld:name:));
- (void)removeScriptMessageHandlerForName:(NSString *)name contentWorld:(WKContentWorld *)contentWorld;
- (void)removeAllScriptMessageHandlersFromContentWorld:(WKContentWorld *)contentWorld;
- (void)removeAllScriptMessageHandlers;
@end
// What a page of a scheme of the app's own is loaded with. The methods of the task can be called on any thread; in the wrong order, or once the
// handler was told to stop, they raise an exception.
@protocol WKURLSchemeTask <NSObject>
@property (nonatomic, readonly, copy) NSURLRequest *request;
- (void)didReceiveResponse:(NSURLResponse *)response;
- (void)didReceiveData:(NSData *)data;
- (void)didFinish;
- (void)didFailWithError:(NSError *)error;
@end
NS_SWIFT_UI_ACTOR
@protocol WKURLSchemeHandler <NSObject>
- (void)webView:(WKWebView *)webView startURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask;
- (void)webView:(WKWebView *)webView stopURLSchemeTask:(id<WKURLSchemeTask>)urlSchemeTask;
@end
typedef NS_OPTIONS(NSUInteger, WKAudiovisualMediaTypes) {
  WKAudiovisualMediaTypeNone = 0,
  WKAudiovisualMediaTypeAudio = 1 << 0,
  WKAudiovisualMediaTypeVideo = 1 << 1,
  WKAudiovisualMediaTypeAll = NSUIntegerMax,
};
typedef NS_OPTIONS(NSUInteger, WKDataDetectorTypes) {
  WKDataDetectorTypeNone = 0,
  WKDataDetectorTypePhoneNumber = 1 << 0,
  WKDataDetectorTypeLink = 1 << 1,
  WKDataDetectorTypeAll = NSUIntegerMax,
};
NS_SWIFT_UI_ACTOR
@interface WKWebViewConfiguration : NSObject <NSCopying>
@property (nonatomic) WKProcessPool *processPool;
@property (nonatomic) WKPreferences *preferences;
@property (nonatomic) WKUserContentController *userContentController;
@property (nonatomic) WKWebsiteDataStore *websiteDataStore;
@property (nonatomic, copy) WKWebpagePreferences *defaultWebpagePreferences;
@property (nonatomic, copy, nullable) NSString *applicationNameForUserAgent;
@property (nonatomic) BOOL suppressesIncrementalRendering;
@property (nonatomic) BOOL allowsInlineMediaPlayback;
@property (nonatomic) BOOL allowsAirPlayForMediaPlayback;
@property (nonatomic) BOOL allowsPictureInPictureMediaPlayback;
@property (nonatomic) WKAudiovisualMediaTypes mediaTypesRequiringUserActionForPlayback;
@property (nonatomic) WKDataDetectorTypes dataDetectorTypes;
@property (nonatomic) BOOL limitsNavigationsToAppBoundDomains;
@property (nonatomic, strong, nullable) WKWebExtensionController *webExtensionController;
@property (nonatomic) BOOL upgradeKnownHostsToHTTPS;
- (void)setURLSchemeHandler:(nullable id<WKURLSchemeHandler>)urlSchemeHandler forURLScheme:(NSString *)urlScheme;
- (nullable id<WKURLSchemeHandler>)urlSchemeHandlerForURLScheme:(NSString *)urlScheme;
@end
NS_SWIFT_UI_ACTOR
@interface WKNavigation : NSObject
@end
typedef NS_ENUM(NSInteger, WKNavigationType) {
  WKNavigationTypeLinkActivated,
  WKNavigationTypeFormSubmitted,
  WKNavigationTypeBackForward,
  WKNavigationTypeReload,
  WKNavigationTypeFormResubmitted,
  WKNavigationTypeOther = -1,
};
NS_SWIFT_UI_ACTOR
@interface WKNavigationAction : NSObject
@property (nonatomic, readonly, copy) WKFrameInfo *sourceFrame;
@property (nonatomic, readonly, copy, nullable) WKFrameInfo *targetFrame;
@property (nonatomic, readonly) WKNavigationType navigationType;
@property (nonatomic, readonly, copy) NSURLRequest *request;
@property (nonatomic, readonly) BOOL shouldPerformDownload;
@end
NS_SWIFT_UI_ACTOR
@interface WKNavigationResponse : NSObject
@property (nonatomic, readonly, getter=isForMainFrame) BOOL forMainFrame;
@property (nonatomic, readonly, copy) NSURLResponse *response;
@property (nonatomic, readonly) BOOL canShowMIMEType;
@end
typedef NS_ENUM(NSInteger, WKNavigationActionPolicy) {
  WKNavigationActionPolicyCancel,
  WKNavigationActionPolicyAllow,
  WKNavigationActionPolicyDownload API_AVAILABLE(ios(14.5)),
};
typedef NS_ENUM(NSInteger, WKNavigationResponsePolicy) {
  WKNavigationResponsePolicyCancel,
  WKNavigationResponsePolicyAllow,
  WKNavigationResponsePolicyDownload API_AVAILABLE(ios(14.5)),
};
typedef NS_ENUM(NSInteger, WKDownloadRedirectPolicy) {
  WKDownloadRedirectPolicyCancel,
  WKDownloadRedirectPolicyAllow,
} API_AVAILABLE(ios(14.5));
NS_SWIFT_UI_ACTOR
@protocol WKDownloadDelegate <NSObject>
- (void)download:(WKDownload *)download
    decideDestinationUsingResponse:(NSURLResponse *)response
                 suggestedFilename:(NSString *)suggestedFilename
                 completionHandler:(void (^)(NSURL *_Nullable destination))completionHandler;
@optional
- (void)download:(WKDownload *)download
    willPerformHTTPRedirection:(NSHTTPURLResponse *)response
                    newRequest:(NSURLRequest *)request
               decisionHandler:(void (^)(WKDownloadRedirectPolicy))decisionHandler;
- (void)download:(WKDownload *)download
    didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
                    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *_Nullable))completionHandler;
- (void)downloadDidFinish:(WKDownload *)download;
- (void)download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(nullable NSData *)resumeData;
@end
NS_SWIFT_UI_ACTOR
@interface WKDownload : NSObject <NSProgressReporting>
@property (nonatomic, readonly, nullable) NSURLRequest *originalRequest;
@property (nonatomic, readonly, weak, nullable) WKWebView *webView;
@property (nonatomic, weak, nullable) id<WKDownloadDelegate> delegate;
@property (nonatomic, readonly, getter=isUserInitiated) BOOL userInitiated API_AVAILABLE(ios(18.2));
@property (nonatomic, readonly) WKFrameInfo *originatingFrame API_AVAILABLE(ios(18.2));
@property (nonatomic, readonly) NSProgress *progress;
- (void)cancel:(nullable void (^)(NSData *_Nullable resumeData))completionHandler;
@end
NS_SWIFT_UI_ACTOR
@protocol WKNavigationDelegate <NSObject>
@optional
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                    decisionHandler:(void (^)(WKNavigationActionPolicy))decisionHandler;
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationAction:(WKNavigationAction *)navigationAction
                        preferences:(WKWebpagePreferences *)preferences
                    decisionHandler:(void (^)(WKNavigationActionPolicy, WKWebpagePreferences *))decisionHandler;
- (void)webView:(WKWebView *)webView
    decidePolicyForNavigationResponse:(WKNavigationResponse *)navigationResponse
                      decisionHandler:(void (^)(WKNavigationResponsePolicy))decisionHandler;
- (void)webView:(WKWebView *)webView didStartProvisionalNavigation:(null_unspecified WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView
    didReceiveServerRedirectForProvisionalNavigation:(null_unspecified WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView
    didFailProvisionalNavigation:(null_unspecified WKNavigation *)navigation
                       withError:(NSError *)error;
- (void)webView:(WKWebView *)webView didCommitNavigation:(null_unspecified WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView didFinishNavigation:(null_unspecified WKNavigation *)navigation;
- (void)webView:(WKWebView *)webView
    didFailNavigation:(null_unspecified WKNavigation *)navigation
            withError:(NSError *)error;
- (void)webView:(WKWebView *)webView
    didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
                    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition disposition,
                                                NSURLCredential *_Nullable credential))completionHandler;
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)webView;
- (void)webView:(WKWebView *)webView
    navigationAction:(WKNavigationAction *)navigationAction
    didBecomeDownload:(WKDownload *)download API_AVAILABLE(ios(14.5));
- (void)webView:(WKWebView *)webView
    navigationResponse:(WKNavigationResponse *)navigationResponse
     didBecomeDownload:(WKDownload *)download API_AVAILABLE(ios(14.5));
@end
NS_SWIFT_UI_ACTOR
@interface WKWindowFeatures : NSObject
@property (nullable, nonatomic, readonly) NSNumber *menuBarVisibility, *statusBarVisibility, *toolbarsVisibility, *allowsResizing, *x, *y, *width, *height;
@end
NS_SWIFT_UI_ACTOR
@interface WKContextMenuElementInfo : NSObject
@property (nonatomic, readonly, nullable) NSURL *linkURL;
@end
NS_SWIFT_UI_ACTOR
@protocol WKUIDelegate <NSObject>
@optional
- (nullable WKWebView *)webView:(WKWebView *)webView
    createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
               forNavigationAction:(WKNavigationAction *)navigationAction
                    windowFeatures:(WKWindowFeatures *)windowFeatures;
- (void)webViewDidClose:(WKWebView *)webView;
- (void)webView:(WKWebView *)webView contextMenuConfigurationForElement:(WKContextMenuElementInfo *)elementInfo completionHandler:(void (^)(UIContextMenuConfiguration *_Nullable configuration))completionHandler;
- (void)webView:(WKWebView *)webView contextMenuWillPresentForElement:(WKContextMenuElementInfo *)elementInfo;
- (void)webView:(WKWebView *)webView contextMenuDidEndForElement:(WKContextMenuElementInfo *)elementInfo;
- (void)webView:(WKWebView *)webView
    runJavaScriptAlertPanelWithMessage:(NSString *)message
                      initiatedByFrame:(WKFrameInfo *)frame
                     completionHandler:(void (^)(void))completionHandler;
- (void)webView:(WKWebView *)webView
    runJavaScriptConfirmPanelWithMessage:(NSString *)message
                        initiatedByFrame:(WKFrameInfo *)frame
                       completionHandler:(void (^)(BOOL result))completionHandler;
- (void)webView:(WKWebView *)webView
    runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt
                              defaultText:(nullable NSString *)defaultText
                         initiatedByFrame:(WKFrameInfo *)frame
                        completionHandler:(void (^)(NSString *_Nullable result))completionHandler;
@end
NS_SWIFT_UI_ACTOR
@interface WKSnapshotConfiguration : NSObject <NSCopying>
@property (nonatomic) CGRect rect;  // null: all that can be seen
@property (nullable, nonatomic, copy) NSNumber *snapshotWidth;
@property (nonatomic) BOOL afterScreenUpdates;
@end
NS_SWIFT_UI_ACTOR
@interface WKPDFConfiguration : NSObject <NSCopying>
@property (nonatomic) CGRect rect NS_REFINED_FOR_SWIFT;  // null: all that can be seen
@property (nonatomic) BOOL allowTransparentBackground;
@end
NS_SWIFT_UI_ACTOR
@interface WKFindConfiguration : NSObject <NSCopying>
@property (nonatomic) BOOL backwards;
@property (nonatomic) BOOL caseSensitive;
@property (nonatomic) BOOL wraps;
@end
NS_SWIFT_UI_ACTOR
@interface WKFindResult : NSObject <NSCopying>
@property (nonatomic, readonly) BOOL matchFound;
@end
NS_SWIFT_UI_ACTOR
@interface WKBackForwardListItem : NSObject
@property (readonly, copy) NSURL *URL;
@property (nullable, readonly, copy) NSString *title;
@property (readonly, copy) NSURL *initialURL;
@end
NS_SWIFT_UI_ACTOR
@interface WKBackForwardList : NSObject
@property (nullable, nonatomic, readonly) WKBackForwardListItem *currentItem, *backItem, *forwardItem;
@property (nonatomic, readonly, copy) NSArray<WKBackForwardListItem *> *backList, *forwardList;
- (nullable WKBackForwardListItem *)itemAtIndex:(NSInteger)index;
@end
NS_SWIFT_UI_ACTOR
@interface WKWebView : UIView
@property (nonatomic, readonly, copy) WKWebViewConfiguration *configuration;
@property (nullable, nonatomic, weak) id<WKNavigationDelegate> navigationDelegate;
@property (nullable, nonatomic, weak) id<WKUIDelegate> UIDelegate;
@property (nonatomic, readonly) WKBackForwardList *backForwardList;
- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
- (nullable WKNavigation *)loadRequest:(NSURLRequest *)request;
- (nullable WKNavigation *)loadFileURL:(NSURL *)URL allowingReadAccessToURL:(NSURL *)readAccessURL;
- (nullable WKNavigation *)loadHTMLString:(NSString *)string baseURL:(nullable NSURL *)baseURL;
- (nullable WKNavigation *)loadData:(NSData *)data
                           MIMEType:(NSString *)MIMEType
              characterEncodingName:(NSString *)characterEncodingName
                            baseURL:(NSURL *)baseURL;
- (nullable WKNavigation *)goToBackForwardListItem:(WKBackForwardListItem *)item;
@property (nullable, nonatomic, readonly, copy) NSString *title;
@property (nullable, nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly, getter=isLoading) BOOL loading;
@property (nonatomic, readonly) double estimatedProgress;
@property (nonatomic, readonly) BOOL hasOnlySecureContent;
@property (nonatomic, readonly) BOOL canGoBack;
@property (nonatomic, readonly) BOOL canGoForward;
- (nullable WKNavigation *)goBack;
- (nullable WKNavigation *)goForward;
- (nullable WKNavigation *)reload;
- (nullable WKNavigation *)reloadFromOrigin;
- (void)stopLoading;
- (void)evaluateJavaScript:(NSString *)javaScriptString
         completionHandler:(void (^_Nullable)(id _Nullable_result, NSError *_Nullable error))completionHandler;
// These two have forms of their own in Swift (overlays/WebKit).
- (void)evaluateJavaScript:(NSString *)javaScriptString
                   inFrame:(nullable WKFrameInfo *)frame
            inContentWorld:(WKContentWorld *)contentWorld
         completionHandler:(void (^_Nullable)(id _Nullable_result, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (void)callAsyncJavaScript:(NSString *)functionBody
                  arguments:(nullable NSDictionary<NSString *, id> *)arguments
                    inFrame:(nullable WKFrameInfo *)frame
             inContentWorld:(WKContentWorld *)contentWorld
          completionHandler:(void (^_Nullable)(id _Nullable_result, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (void)takeSnapshotWithConfiguration:(nullable WKSnapshotConfiguration *)snapshotConfiguration
                    completionHandler:(void (^)(UIImage *_Nullable snapshotImage, NSError *_Nullable error))completionHandler NS_SWIFT_ASYNC_NAME(takeSnapshot(configuration:));
- (void)createPDFWithConfiguration:(nullable WKPDFConfiguration *)pdfConfiguration
                 completionHandler:(void (^)(NSData *_Nullable pdfDocumentData, NSError *_Nullable error))completionHandler NS_REFINED_FOR_SWIFT;
- (void)findString:(NSString *)string
    withConfiguration:(nullable WKFindConfiguration *)configuration
    completionHandler:(void (^)(WKFindResult *result))completionHandler NS_SWIFT_NAME(find(_:configuration:completionHandler:));
- (WKNavigation *)loadSimulatedRequest:(NSURLRequest *)request response:(NSURLResponse *)response responseData:(NSData *)data;
- (WKNavigation *)loadSimulatedRequest:(NSURLRequest *)request responseHTMLString:(NSString *)string;
- (WKNavigation *)loadFileRequest:(NSURLRequest *)request allowingReadAccessToURL:(NSURL *)readAccessURL;
- (void)startDownloadUsingRequest:(NSURLRequest *)request
                completionHandler:(void (^)(WKDownload *))completionHandler API_AVAILABLE(ios(14.5));
@property (nonatomic, getter=isInspectable) BOOL inspectable;
@property (nonatomic) CGFloat pageZoom;
@property (nullable, nonatomic, copy) NSString *mediaType;
@property (null_resettable, nonatomic, copy) UIColor *underPageBackgroundColor;
@property (nonatomic) BOOL allowsBackForwardNavigationGestures;
@property (nullable, nonatomic, copy) NSString *customUserAgent;
@property (nonatomic) BOOL allowsLinkPreview;
@property (nonatomic, readonly) UIScrollView *scrollView;
+ (BOOL)handlesURLScheme:(NSString *)urlScheme;
@end
NS_ASSUME_NONNULL_END
#import <WebKit/WKWebExtension.h>
#endif

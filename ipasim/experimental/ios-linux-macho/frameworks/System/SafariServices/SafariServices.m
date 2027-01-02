#import <SafariServices/SafariServices.h>
#import <AuthenticationServices/AuthenticationServices.h>
#import <WebKit/WebKit.h>
#import "ApxSystem_Private.h"

NSString *const SFErrorDomain = @"SFErrorDomain",
                *const SFAuthenticationErrorDomain = @"com.apple.SafariServices.Authentication",
                *const SFContentBlockerErrorDomain = @"SFContentBlockerErrorDomain",
                *const SSReadingListErrorDomain = @"SSReadingListErrorDomain";
NSString *const SFExtensionMessageKey = @"message", *const SFExtensionProfileKey = @"profile";

@implementation SFSafariViewControllerActivityButton
- (instancetype)initWithTemplateImage:(UIImage *)image extensionIdentifier:(NSString *)identifier {
  if ((self = [super init])) {
    _templateImage = image;
    _extensionIdentifier = [identifier copy];
  }
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_templateImage forKey:@"image"];
  [coder encodeObject:_extensionIdentifier forKey:@"extension"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  return [self initWithTemplateImage:[coder decodeObjectOfClass:[UIImage class] forKey:@"image"]
                 extensionIdentifier:[coder decodeObjectOfClass:[NSString class] forKey:@"extension"]];
}
@end
@implementation SFSafariViewControllerPrewarmingToken
- (void)invalidate {}  // nothing was opened ahead of time
@end
@implementation SFSafariViewControllerDataStore
+ (SFSafariViewControllerDataStore *)defaultDataStore {
  static SFSafariViewControllerDataStore *store;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ store = [SFSafariViewControllerDataStore new]; });
  return store;
}
- (void)clearWebsiteDataWithCompletionHandler:(void (^)(void))completion {
  ApxOnMain(^{
    WKWebsiteDataStore *safari = ApxBrowserView(CGRectZero, NO).configuration.websiteDataStore;
    [safari removeDataOfTypes:[WKWebsiteDataStore allWebsiteDataTypes] modifiedSince:[NSDate dateWithTimeIntervalSince1970:0]
            completionHandler:completion ?: ^{}];
  });
}
@end

// The sign-in of iOS 11, which had no presentation context: it shows on the app's window.
@interface SFAuthenticationSession () <ASWebAuthenticationPresentationContextProviding>
@end
@implementation SFAuthenticationSession {
  ASWebAuthenticationSession *_session;
}
- (instancetype)initWithURL:(NSURL *)url callbackURLScheme:(NSString *)scheme completionHandler:(SFAuthenticationCompletionHandler)handler {
  if ((self = [super init])) {
    _session = [[ASWebAuthenticationSession alloc] initWithURL:url callbackURLScheme:scheme completionHandler:^(NSURL *to, NSError *e) {
      handler(to, e ? [NSError errorWithDomain:SFAuthenticationErrorDomain code:SFAuthenticationErrorCanceledLogin userInfo:nil] : nil);
    }];
    _session.presentationContextProvider = self;
  }
  return self;
}
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session {
  return UIApplication.sharedApplication.keyWindow ?: UIApplication.sharedApplication.windows.firstObject;
}
- (BOOL)start { return [_session start]; }
- (void)cancel { [_session cancel]; }
@end

@implementation SFContentBlockerState
- (BOOL)isEnabled { return NO; }
@end
@implementation SFContentBlockerManager
static NSError *no_extension(void) { return [NSError errorWithDomain:SFErrorDomain code:SFErrorNoExtensionFound userInfo:nil]; }
+ (void)getStateOfContentBlockerWithIdentifier:(NSString *)identifier completionHandler:(void (^)(SFContentBlockerState *, NSError *))completion {
  apx_gap("SFContentBlockerManager: Safari has no extensions here");
  ApxOnMain(^{ completion(nil, no_extension()); });
}
+ (void)reloadContentBlockerWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion {
  apx_gap("SFContentBlockerManager: Safari has no extensions here");
  if (completion) ApxOnMain(^{ completion(no_extension()); });
}
@end
@implementation SSReadingList
+ (SSReadingList *)defaultReadingList {
  static SSReadingList *list;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ list = [SSReadingList new]; });
  return list;
}
+ (BOOL)supportsURL:(NSURL *)url { return [@[ @"http", @"https" ] containsObject:url.scheme.lowercaseString ?: @""]; }
- (BOOL)addReadingListItemWithURL:(NSURL *)url title:(NSString *)title previewText:(NSString *)text error:(NSError **)error {
  if (![SSReadingList supportsURL:url]) {
    if (error) *error = [NSError errorWithDomain:SSReadingListErrorDomain code:SSReadingListErrorURLSchemeNotAllowed userInfo:nil];
    return NO;
  }
  apx_gap("SSReadingList: Safari has no reading list here");
  return YES;
}
@end

@implementation SFSafariViewControllerConfiguration
- (instancetype)init {
  if ((self = [super init])) _barCollapsingEnabled = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  SFSafariViewControllerConfiguration *c = [[self class] new];
  c.entersReaderIfAvailable = _entersReaderIfAvailable;
  c.barCollapsingEnabled = _barCollapsingEnabled;
  c.activityButton = _activityButton;
  return c;
}
@end
@interface SFSafariViewController () <WKNavigationDelegate>
@end
@implementation SFSafariViewController {
  NSURL *_url;
  BOOL _loaded;
}
- (instancetype)initWithURL:(NSURL *)url configuration:(SFSafariViewControllerConfiguration *)configuration {
  NSString *scheme = url.scheme.lowercaseString;
  if (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"])
    [NSException raise:NSInvalidArgumentException
                format:@"The specified URL has an unsupported scheme. Only HTTP and HTTPS URLs are "
                       @"supported."];
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _url = [url copy];
    _configuration = [configuration copy];
    self.modalPresentationStyle = UIModalPresentationFullScreen;
  }
  return self;
}
- (instancetype)initWithURL:(NSURL *)url {
  return [self initWithURL:url configuration:[SFSafariViewControllerConfiguration new]];
}
- (instancetype)initWithURL:(NSURL *)url entersReaderIfAvailable:(BOOL)reader {
  SFSafariViewControllerConfiguration *c = [SFSafariViewControllerConfiguration new];
  c.entersReaderIfAvailable = reader;
  return [self initWithURL:url configuration:c];
}
+ (SFSafariViewControllerPrewarmingToken *)prewarmConnectionsToURLs:(NSArray<NSURL *> *)urls { return [SFSafariViewControllerPrewarmingToken new]; }
- (void)viewDidLoad {
  [super viewDidLoad];
  WKWebView *web = ApxBrowserView(self.view.bounds, NO);
  web.navigationDelegate = self;
  NSString *const buttons[] = {@"Done", @"Close", @"Cancel"};
  __weak SFSafariViewController *weak = self;
  ApxPlaceholder(self, _url.host ?: @"", buttons[MIN(2, (NSUInteger)_dismissButtonStyle)], web, nil,
                 ^{ [weak _apxFinish]; });
  [web loadRequest:[NSURLRequest requestWithURL:_url]];
}
- (void)_apxFinish {
  id<SFSafariViewControllerDelegate> d = _delegate;
  ApxDismiss(self);
  if ([d respondsToSelector:@selector(safariViewControllerDidFinish:)]) [d safariViewControllerDidFinish:self];
}
- (void)_apxLoaded:(BOOL)success {
  if (_loaded) return;
  _loaded = YES;
  if ([_delegate respondsToSelector:@selector(safariViewController:didCompleteInitialLoad:)])
    [_delegate safariViewController:self didCompleteInitialLoad:success];
}
- (void)webView:(WKWebView *)web didReceiveServerRedirectForProvisionalNavigation:(WKNavigation *)navigation {
  if (!_loaded && [_delegate respondsToSelector:@selector(safariViewController:initialLoadDidRedirectToURL:)]) [_delegate safariViewController:self initialLoadDidRedirectToURL:web.URL];
}
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation { [self _apxLoaded:YES]; }
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  UILabel *why = [[UILabel alloc] initWithFrame:CGRectInset(web.bounds, 24, 24)];
  why.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  why.numberOfLines = 0;
  why.textAlignment = NSTextAlignmentCenter;
  why.textColor = UIColor.secondaryLabelColor;
  why.text = [NSString
      stringWithFormat:@"Safari cannot open the page.\n\n%@\n\n%@", _url.absoluteString, error.localizedDescription];
  [web addSubview:why];
  [self _apxLoaded:NO];
}
@end

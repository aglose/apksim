#import <AuthenticationServices/AuthenticationServices.h>
#import <WebKit/WebKit.h>
#import "ApxSystem_Private.h"
#import "Passkeys_Private.h"

NSErrorDomain const ASWebAuthenticationSessionErrorDomain = @"com.apple.AuthenticationServices.WebAuthenticationSession";
NSErrorDomain const ASAuthorizationErrorDomain = @"com.apple.AuthenticationServices.AuthorizationError";

@interface ASWebAuthenticationSessionCallback ()
- (BOOL)_apxIs:(NSURL *)url;
@end
@implementation ASWebAuthenticationSessionCallback {
  NSString *_scheme, *_host, *_path;
}
+ (instancetype)callbackWithCustomScheme:(NSString *)scheme {
  ASWebAuthenticationSessionCallback *callback = [self new];
  callback->_scheme = [scheme copy];
  return callback;
}
+ (instancetype)callbackWithHTTPSHost:(NSString *)host path:(NSString *)path {
  ASWebAuthenticationSessionCallback *callback = [self callbackWithCustomScheme:@"https"];
  callback->_host = [host copy];
  callback->_path = [path copy];
  return callback;
}
- (BOOL)matchesURL:(NSURL *)url { return [self _apxIs:url]; }
- (BOOL)_apxIs:(NSURL *)url {
  if (!_scheme.length || !url.scheme || [url.scheme caseInsensitiveCompare:_scheme]) return NO;
  if (!_host) return YES;
  NSString *path = [_path hasPrefix:@"/"] ? _path : [@"/" stringByAppendingString:_path ?: @""];
  return url.host && ![url.host caseInsensitiveCompare:_host] && [url.path.length ? url.path : @"/" isEqual:path];
}
@end

// The sheet with the page. It goes to the address that the callback names and no further.
@interface APXSignInPage : UIViewController <WKNavigationDelegate>
@property (nonatomic, copy) void (^ended)(NSURL *_Nullable);  // nil: Cancel
@property (nonatomic) ASWebAuthenticationSessionCallback *callback;
@property (nonatomic) NSURLRequest *request;
@property (nonatomic) BOOL alone;
@end
@implementation APXSignInPage
- (void)viewDidLoad {
  [super viewDidLoad];
  WKWebView *web = ApxBrowserView(self.view.bounds, _alone);
  web.navigationDelegate = self;
  __weak APXSignInPage *weak = self;
  ApxPlaceholder(self, _request.URL.host ?: @"", @"Cancel", web, nil, ^{ [weak _apxEnd:nil]; });
  [web loadRequest:_request];
}
- (void)viewDidDisappear:(BOOL)animated {  // also when a finger drags the sheet away
  [super viewDidDisappear:animated];
  if (self.isBeingDismissed) [self _apxEnd:nil];
}
- (void)_apxEnd:(NSURL *)url {
  void (^ended)(NSURL *) = _ended;
  _ended = nil;
  if (ended) ended(url);
}
- (void)webView:(WKWebView *)web decidePolicyForNavigationAction:(WKNavigationAction *)action decisionHandler:(void (^)(WKNavigationActionPolicy))decide {
  BOOL here = action.targetFrame.mainFrame && [_callback _apxIs:action.request.URL];
  decide(here ? WKNavigationActionPolicyCancel : WKNavigationActionPolicyAllow);
  if (here) [self _apxEnd:action.request.URL];
}
// A page with several frames can go there without the engine being sure which frame it is; that it was the main one shows when nobody has the scheme.
- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  NSURL *url = error.userInfo[NSURLErrorFailingURLErrorKey];
  if ([_callback _apxIs:url]) [self _apxEnd:url];
}
@end

@implementation ASWebAuthenticationSession {
  ASWebAuthenticationSessionCompletionHandler _completion;
  ASWebAuthenticationSessionCallback *_callback;
  NSURL *_url;
  BOOL _runs;
  APXSignInPage *_page;
}
- (instancetype)initWithURL:(NSURL *)url callbackURLScheme:(NSString *)scheme completionHandler:(ASWebAuthenticationSessionCompletionHandler)handler {
  return [self initWithURL:url callback:[ASWebAuthenticationSessionCallback callbackWithCustomScheme:scheme] completionHandler:handler];
}
- (instancetype)initWithURL:(NSURL *)url callback:(ASWebAuthenticationSessionCallback *)callback completionHandler:(ASWebAuthenticationSessionCompletionHandler)handler {
  NSString *scheme = url.scheme.lowercaseString;
  if (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"])
    [NSException raise:NSInvalidArgumentException format:@"The specified URL has an unsupported scheme. Only HTTP and HTTPS URLs are supported."];
  if ((self = [super init])) {
    _url = [url copy];
    _callback = callback;
    _completion = [handler copy];
  }
  return self;
}
- (BOOL)canStart { @synchronized (self) { return apx_web_there() && _completion && !_runs; } }
- (void)_apxEnd:(NSURL *)url code:(NSInteger)code {
  ASWebAuthenticationSessionCompletionHandler handler;
  APXSignInPage *page;
  @synchronized (self) { handler = _completion; _completion = nil; page = _page; _page = nil; }
  page.ended = nil;
  if (page || handler) ApxOnMain(^{
    if (page) ApxDismiss(page);
    if (handler) handler(url, url ? nil : [NSError errorWithDomain:ASWebAuthenticationSessionErrorDomain code:code userInfo:nil]);
  });
}
- (BOOL)start {
  if (!apx_web_there()) {
    apx_web_missing();
    [self cancel];
    return NO;
  }
  @synchronized (self) {
    if (_runs || !_completion) return NO;
    _runs = YES;
  }
  id<ASWebAuthenticationPresentationContextProviding> provider = _presentationContextProvider;
  UIWindow *window = [provider presentationAnchorForWebAuthenticationSession:self];
  UIViewController *from = window.rootViewController;
  while (from.presentedViewController) from = from.presentedViewController;
  if (!from) {
    [self _apxEnd:nil code:provider ? ASWebAuthenticationSessionErrorCodePresentationContextInvalid : ASWebAuthenticationSessionErrorCodePresentationContextNotProvided];
    return NO;
  }
  BOOL alone = _prefersEphemeralWebBrowserSession;
  void (^show)(void) = ^{  // the session is kept by what is on the screen
    APXSignInPage *page = [APXSignInPage new];
    @synchronized (self) {
      if (!self->_completion) return;
      self->_page = page;
    }
    NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:self->_url];
    r.allHTTPHeaderFields = self.additionalHeaderFields;
    page.request = r;
    page.callback = self->_callback;
    page.alone = alone;
    page.ended = ^(NSURL *url) { [self _apxEnd:url code:ASWebAuthenticationSessionErrorCodeCanceledLogin]; };
    [from presentViewController:page animated:YES completion:nil];
  };
  if (alone) ApxOnMain(show);
  else ApxSystemAlert([NSString stringWithFormat:@"“%@” Wants to Use “%@” to Sign In", ApxAppName(), _url.host], @"This allows the app and website to share information about you.", @[@"Cancel", @"Continue"],
                      ^(NSInteger index) { if (index == 1) show(); else [self cancel]; });
  return YES;
}
- (void)cancel { [self _apxEnd:nil code:ASWebAuthenticationSessionErrorCodeCanceledLogin]; }
@end

@implementation ASPasswordCredential
- (instancetype)initWithUser:(NSString *)user password:(NSString *)password {
  if ((self = [super init])) { _user = [user copy]; _password = [password copy]; }
  return self;
}
+ (instancetype)credentialWithUser:(NSString *)user password:(NSString *)password {
  return [[self alloc] initWithUser:user password:password];
}
@end
@implementation ASAuthorizationRequest @end
@implementation ASAuthorizationPasswordRequest @end
@implementation ASAuthorizationPasswordProvider
- (ASAuthorizationPasswordRequest *)createRequest { return [ASAuthorizationPasswordRequest new]; }
@end
ASAuthorizationScope const ASAuthorizationScopeFullName = @"full_name", ASAuthorizationScopeEmail = @"email";
ASAuthorizationOpenIDOperation const ASAuthorizationOperationImplicit = @"implicit", ASAuthorizationOperationLogin = @"login",
                                     ASAuthorizationOperationRefresh = @"refresh", ASAuthorizationOperationLogout = @"logout";
NSNotificationName const ASAuthorizationAppleIDProviderCredentialRevokedNotification = @"ASAuthorizationAppleIDCredentialRevokedNotification";
@implementation ASAuthorization
- (instancetype)_initApx:(id)provider credential:(id)credential {
  if ((self = [super init])) _provider = provider, _credential = credential;
  return self;
}
@end
@implementation ASAuthorizationOpenIDRequest
- (instancetype)init {
  if ((self = [super init])) _requestedOperation = ASAuthorizationOperationImplicit;
  return self;
}
@end
@implementation ASAuthorizationAppleIDRequest
@end
@implementation ASAuthorizationAppleIDCredential
@end
@implementation ASAuthorizationAppleIDProvider
- (ASAuthorizationAppleIDRequest *)createRequest { return [ASAuthorizationAppleIDRequest new]; }
- (void)getCredentialStateForUserID:(NSString *)userID completion:(void (^)(ASAuthorizationAppleIDProviderCredentialState, NSError *))completion {
  completion = [completion copy];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    completion(ASAuthorizationAppleIDProviderCredentialNotFound, nil);  // nobody is signed in on this device
  });
}
@end
@implementation ASAuthorizationAppleIDButton {
  UILabel *_label;
}
+ (instancetype)buttonWithType:(ASAuthorizationAppleIDButtonType)type style:(ASAuthorizationAppleIDButtonStyle)style {
  return [[self alloc] initWithAuthorizationButtonType:type authorizationButtonStyle:style];
}
- (instancetype)initWithFrame:(CGRect)frame {
  return [self initWithAuthorizationButtonType:ASAuthorizationAppleIDButtonTypeDefault authorizationButtonStyle:ASAuthorizationAppleIDButtonStyleBlack];
}
- (instancetype)initWithAuthorizationButtonType:(ASAuthorizationAppleIDButtonType)type authorizationButtonStyle:(ASAuthorizationAppleIDButtonStyle)style {
  if (!(self = [super initWithFrame:CGRectMake(0, 0, 140, 30)])) return nil;
  BOOL black = style == ASAuthorizationAppleIDButtonStyleBlack;
  self.backgroundColor = black ? UIColor.blackColor : UIColor.whiteColor;
  self.clipsToBounds = YES;
  self.cornerRadius = 6;
  if (style == ASAuthorizationAppleIDButtonStyleWhiteOutline) {
    self.layer.borderWidth = 1;
    self.layer.borderColor = UIColor.blackColor.CGColor;
  }
  _label = [UILabel new];
  _label.text = type == ASAuthorizationAppleIDButtonTypeContinue ? @"Continue with Apple" :
                type == ASAuthorizationAppleIDButtonTypeSignUp ? @"Sign up with Apple" : @"Sign in with Apple";
  _label.textColor = black ? UIColor.whiteColor : UIColor.blackColor;
  _label.textAlignment = NSTextAlignmentCenter;
  _label.adjustsFontSizeToFitWidth = YES;
  _label.minimumScaleFactor = 0.3;
  [self addSubview:_label];
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = _label.text;
  self.accessibilityTraits = UIAccessibilityTraitButton;
  return self;
}
- (void)setCornerRadius:(CGFloat)radius {
  _cornerRadius = radius;
  self.layer.cornerRadius = radius;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(140, 30); }
- (void)layoutSubviews {
  [super layoutSubviews];
  _label.frame = CGRectInset(self.bounds, 8, 0);
  _label.font = [UIFont systemFontOfSize:MIN(self.bounds.size.height * 0.43, 24) weight:UIFontWeightMedium];
}
- (void)setHighlighted:(BOOL)highlighted {
  super.highlighted = highlighted;
  self.alpha = highlighted ? 0.7 : 1;
}
@end
@implementation ASAuthorizationController {
  NSUInteger _generation;
  void (^_withdraw)(void);  // what runs: the passkeys' sheet, or nothing that is seen
}
- (instancetype)initWithAuthorizationRequests:(NSArray *)requests {
  if ((self = [super init])) _authorizationRequests = [requests copy];
  return self;
}
- (void)performRequests { [self performRequestsWithOptions:0]; }
- (void)performRequestsWithOptions:(ASAuthorizationControllerRequestOptions)options {
  BOOL passkeys = ApxPasskeyWanted(_authorizationRequests);
  if (!passkeys) apx_gap("AuthenticationServices: no credential providers");
  NSUInteger current;
  @synchronized (self) { current = ++_generation; }
  void (^done)(id, id, NSError *) = ^(id provider, id credential, NSError *error) {  // it keeps the controller, which apps do not
    @synchronized (self) { if (current != _generation) return; }
    _withdraw = nil;
    id<ASAuthorizationControllerDelegate> delegate = self.delegate;
    if (credential && [delegate respondsToSelector:@selector(authorizationController:didCompleteWithAuthorization:)])
      [delegate authorizationController:self didCompleteWithAuthorization:[[ASAuthorization alloc] _initApx:provider credential:credential]];
    if (error && [delegate respondsToSelector:@selector(authorizationController:didCompleteWithError:)]) [delegate authorizationController:self didCompleteWithError:error];
  };
  if (passkeys) _withdraw = ApxPasskeyPerform(_authorizationRequests, options & ASAuthorizationControllerRequestOptionPreferImmediatelyAvailableCredentials, done);
  else ApxOnMain(^{ done(nil, nil, [NSError errorWithDomain:ASAuthorizationErrorDomain code:ASAuthorizationErrorNotHandled userInfo:nil]); });
}
// A device offers what it has above the keyboard and says nothing when it has nothing. The request is there until it is cancelled.
- (void)performAutoFillAssistedRequests {
  apx_gap("AuthenticationServices: passkeys above the keyboard");
  if (!_withdraw) _withdraw = ^{};
}
- (void)cancel {
  void (^withdraw)(void) = _withdraw;
  if (!withdraw) return;
  _withdraw = nil;
  @synchronized (self) { ++_generation; }
  withdraw();
  // UNDOCUMENTED: that the delegate hears of it
  ApxOnMain(^{
    id<ASAuthorizationControllerDelegate> delegate = self.delegate;
    if ([delegate respondsToSelector:@selector(authorizationController:didCompleteWithError:)])
      [delegate authorizationController:self didCompleteWithError:[NSError errorWithDomain:ASAuthorizationErrorDomain code:ASAuthorizationErrorCanceled userInfo:nil]];
  });
}
@end

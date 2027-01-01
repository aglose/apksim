// With the plugin `web` a view is one page of its engine (WebPage.m). Without it, a web view that shows the text of its page: UIKit's reader of HTML makes
// an attributed string, a text view draws it. Loading, its order of delegate calls, the back-forward list and the observable properties are WebKit's.
#import "WebEngine_Private.h"
#import "UIKit/controls/Controls_Private.h"

static NSError *web_error(NSString *domain, NSInteger code, NSString *why, NSURL *url) {
  NSMutableDictionary *info = [@{NSLocalizedDescriptionKey : why} mutableCopy];
  if (url) info[NSURLErrorFailingURLErrorKey] = url;
  return [NSError errorWithDomain:domain code:code userInfo:info];
}

static NSString *without_place(NSURL *url) { return [url.absoluteString componentsSeparatedByString:@"#"].firstObject; }

@interface UIContextMenuConfiguration ()
- (UIMenu *)_apxMenuWith:(NSArray<UIMenuElement *> *)suggested;
@end
@implementation WKContextMenuElementInfo
- (instancetype)initApx:(NSURL *)url {
  if ((self = [super init])) _linkURL = url;
  return self;
}
@end
@interface WKWebView () <UITextViewDelegate>
@end
@implementation WKWebView {
  UIColor *_under;
  UITextView *_text;
  WKContextMenuElementInfo *_pressed;  // whose menu is open
  WKNavigation *_navigation;  // the one that loads
  enum { ApxWebAsked, ApxWebStarted, ApxWebCommitted } _told;  // what its delegate has heard of it
  NSURLSessionDataTask *_task;
  APXSchemeTask *_schemeTask;  // or one of the app's
  id<WKURLSchemeHandler> _schemeHandler;
  NSURLSession *_session;
  NSString *_source;
  APXPageScripts *_scripts;
  CGFloat _width;  // for which _text was measured
}
- (instancetype)initWithFrame:(CGRect)frame {
  return [self initWithFrame:frame configuration:[WKWebViewConfiguration new]];
}
- (instancetype)initWithFrame:(CGRect)frame configuration:(WKWebViewConfiguration *)configuration {
  if ((self = [super initWithFrame:frame])) {
    _configuration = [configuration copy];
    [self _apxWebStart];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    _configuration = [WKWebViewConfiguration new];
    [self _apxWebStart];
  }
  return self;
}
- (void)_apxWebStart {
  _backForwardList = [WKBackForwardList new];
  _allowsLinkPreview = YES;
  _pageZoom = 1;
  self.backgroundColor = UIColor.whiteColor;
  self.clipsToBounds = YES;
  if (APXWebEngine.there) {
    APXWebScrollView *scroll = [[APXWebScrollView alloc] initWithFrame:self.bounds];
    scroll.alwaysBounceVertical = YES;
    _scrollView = scroll;
    __apxPage = [[APXWebPage alloc] initWithView:self];
    scroll.page = __apxPage;
    [_scrollView addSubview:__apxPage.surface];
    [self addSubview:_scrollView];
    return;
  }
  _scrollView = [[UIScrollView alloc] initWithFrame:self.bounds];
  _scrollView.alwaysBounceVertical = YES;
  _text = [[UITextView alloc] initWithFrame:self.bounds];
  _text.editable = NO;
  _text.scrollEnabled = NO;
  _text.backgroundColor = UIColor.clearColor;
  _text.delegate = self;
  _text.textContainerInset = UIEdgeInsetsMake(8, 3, 8, 3);  // and the container's 5: a page's margin of 8
  [_scrollView addSubview:_text];
  [self addSubview:_scrollView];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _scrollView.frame = self.bounds;
  if (__apxPage) [__apxPage resize];
  else if (_width != self.bounds.size.width) [self _apxWebMeasure];
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [__apxPage safeAreaChanged];
}
- (void)setOpaque:(BOOL)opaque {
  [super setOpaque:opaque];
  [__apxPage backgroundChanged];
}
- (void)setBackgroundColor:(UIColor *)backgroundColor {
  [super setBackgroundColor:backgroundColor];
  [__apxPage backgroundChanged];
}
- (void)_apxWebMeasure {
  _width = self.bounds.size.width;
  if (_width <= 0) return;
  CGFloat height = _text.attributedText.length ? ceil([_text sizeThatFits:CGSizeMake(_width, CGFLOAT_MAX)].height) : 0;
  _text.frame = CGRectMake(0, 0, _width, height);
  _scrollView.contentSize = CGSizeMake(_width, height);
}

// ---- Loading ----
- (WKFrameInfo *)_apxWebFrame {
  WKFrameInfo *f = [WKFrameInfo new];
  f.mainFrame = YES;
  f.webView = self;
  f.securityOrigin = [WKSecurityOrigin _apxOriginOf:_URL.absoluteString ?: @""];
  f.request = [NSURLRequest requestWithURL:_URL ?: [NSURL URLWithString:@"about:blank"]];
  return f;
}
// `index` is where in the back-forward list the page goes: -1 for a new one after the current one.
- (WKNavigation *)_apxWebLoad:(WKBackForwardListItem *)item type:(WKNavigationType)type index:(NSInteger)index {
  [self _apxWebCancel];
  WKNavigation *n = _navigation = [WKNavigation new];
  WKBackForwardListItem *shown = _backForwardList.currentItem;
  if (index < 0 && !item.data) {
    BOOL same = [item.URL.absoluteString isEqual:shown.URL.absoluteString];
    if ([item.URL.absoluteString containsString:@"#"] && [without_place(item.URL) isEqual:without_place(shown.URL)] &&
        (!same || type == WKNavigationTypeLinkActivated)) {
      item._apxPage = shown._apxPage;
      item.data = shown.data;
      item.type = shown.type;
      item._apxEncoding = shown._apxEncoding;
    } else if (same) {
      index = _backForwardList.index;  // the page loads again and keeps its place, as with -reload
    }
  }
  BOOL here = item != shown && item._apxPage && item._apxPage == shown._apxPage;
  if (here && index >= 0) {
    ApxOnMain(^{
      if (self->_navigation == n) [self _apxWebMove:item index:index];
    });
    return n;
  }
  if (type != WKNavigationTypeLinkActivated && !here) [self _apxWebBegin:item];
  WKNavigationAction *action = [WKNavigationAction new];
  action.navigationType = type;
  action.request = item.request;
  action.sourceFrame = action.targetFrame = [self _apxWebFrame];
  void (^decided)(WKNavigationActionPolicy) = ^(WKNavigationActionPolicy policy) {
    if (self->_navigation != n) return;
    if (policy == WKNavigationActionPolicyDownload) {
      [self _apxWebStop];
      WKDownload *dl = [[WKDownload alloc] _initApxWithRequest:action.request webView:self frame:action.sourceFrame];
      id<WKNavigationDelegate> del = self->_navigationDelegate;
      if ([del respondsToSelector:@selector(webView:navigationAction:didBecomeDownload:)])
        [del webView:self navigationAction:action didBecomeDownload:dl];
      [dl _apxStart];
      return;
    }
    if (policy != WKNavigationActionPolicyAllow) [self _apxWebStop];
    else if (here) [self _apxWebMove:item index:index];
    else [self _apxWebFetch:item navigation:n index:index];
  };
  ApxOnMain(^{
    if (self->_navigation != n) return;
    id<WKNavigationDelegate> d = self->_navigationDelegate;
    if ([d respondsToSelector:@selector(webView:decidePolicyForNavigationAction:preferences:decisionHandler:)])
      [d webView:self decidePolicyForNavigationAction:action preferences:self->_configuration.defaultWebpagePreferences
          decisionHandler:^(WKNavigationActionPolicy policy, WKWebpagePreferences *p) { decided(policy); }];
    else if ([d respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)])
      [d webView:self decidePolicyForNavigationAction:action decisionHandler:decided];
    else decided(WKNavigationActionPolicyAllow);
  });
  return n;
}
- (void)_apxWebBegin:(WKBackForwardListItem *)item {
  self.URL = item.URL;
  self.loading = YES;
  self.estimatedProgress = 0.1;
}
// To another #place in the page that is shown: nothing loads, and the delegate hears nothing.
- (void)_apxWebMove:(WKBackForwardListItem *)item index:(NSInteger)index {
  if (index >= 0 || ![item.URL isEqual:_backForwardList.currentItem.URL]) [self _apxWebList:item index:index];
  item.title = self.title;
  [self _apxWebStop];
  [self _apxWebArrows];
}
- (void)_apxWebList:(WKBackForwardListItem *)item index:(NSInteger)index {
  WKBackForwardList *list = _backForwardList;
  if (index < 0) {
    NSUInteger from = list.index + 1;
    [list.items removeObjectsInRange:NSMakeRange(from, list.items.count - from)];
    [list.items addObject:item];
    index = from;
  } else {
    list.items[index] = item;
  }
  list.index = index;
}
// The load that the navigation waits for is not needed any more. The app may start another one when its handler hears of that.
- (void)_apxWebCancelTask {
  [_task cancel];
  _task = nil;
  APXSchemeTask *task = _schemeTask;
  id<WKURLSchemeHandler> handler = _schemeHandler;
  _schemeTask = nil;
  _schemeHandler = nil;
  if ([task stop]) [handler webView:self stopURLSchemeTask:task];
}
- (void)_apxWebStop {
  _navigation = nil;
  _task = nil;
  _schemeTask = nil;
  _schemeHandler = nil;
  self.loading = NO;
  NSURL *shown = _backForwardList.currentItem.URL;
  if (![_URL isEqual:shown]) self.URL = shown;
}
- (void)_apxWebArrows {
  BOOL back = _backForwardList.backItem != nil, forward = _backForwardList.forwardItem != nil;
  if (_canGoBack != back) self.canGoBack = back;
  if (_canGoForward != forward) self.canGoForward = forward;
}
// Another navigation takes the place of this one, whose end the delegate still waits for if it has heard of the start.
- (void)_apxWebCancel {
  WKNavigation *n = _navigation;
  if (n && _told != ApxWebAsked) {
    BOOL committed = _told == ApxWebCommitted;
    NSError *error = web_error(NSURLErrorDomain, NSURLErrorCancelled, @"cancelled", _URL);
    ApxOnMain(^{
      id<WKNavigationDelegate> d = self->_navigationDelegate;
      if (!committed && [d respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)])
        [d webView:self didFailProvisionalNavigation:n withError:error];
      if (committed && [d respondsToSelector:@selector(webView:didFailNavigation:withError:)])
        [d webView:self didFailNavigation:n withError:error];
    });
  }
  _navigation = nil;
  _told = ApxWebAsked;
  [self _apxWebCancelTask];
}
- (void)_apxWebFail:(NSError *)error navigation:(WKNavigation *)n {
  if (_navigation != n) return;
  [self _apxWebStop];
  apx_log([@"WKWebView: " stringByAppendingString:error.localizedDescription].UTF8String);
  if ([_navigationDelegate respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)])
    [_navigationDelegate webView:self didFailProvisionalNavigation:n withError:error];
}
- (void)_apxWebFetch:(WKBackForwardListItem *)item navigation:(WKNavigation *)n index:(NSInteger)index {
  if (!_loading || ![_URL isEqual:item.URL]) [self _apxWebBegin:item];
  _told = ApxWebStarted;
  id<WKNavigationDelegate> d = _navigationDelegate;
  if ([d respondsToSelector:@selector(webView:didStartProvisionalNavigation:)])
    [d webView:self didStartProvisionalNavigation:n];
  if (_navigation != n) return;
  NSURL *url = item.URL;
  NSString *scheme = url.scheme.lowercaseString;
  if (item.data || !url || [scheme isEqual:@"about"]) {
    ApxOnMain(^{
      [self _apxWebCommit:item data:item.data ?: [NSData data] type:item.type encoding:item._apxEncoding navigation:n
                 index:index];
    });
    return;
  }
  if (url.isFileURL) {
    NSError *error = nil;
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&error];
    NSString *type = [UTType typeWithFilenameExtension:url.pathExtension].preferredMIMEType ?: @"text/plain";
    ApxOnMain(^{
      if (!data)
        [self _apxWebFail:web_error(NSURLErrorDomain, NSURLErrorFileDoesNotExist,
                                 @"The requested URL was not found on this server.", url)
            navigation:n];
      else [self _apxWebCommit:item data:data type:type encoding:0 navigation:n index:index];
    });
    return;
  }
  __weak WKWebView *weak = self;
  id<WKURLSchemeHandler> handler = [self _apxWebHandler:url];
  if (handler) {
    _schemeHandler = handler;
    APXSchemeTask *task = _schemeTask = [[APXSchemeTask alloc] initWithRequest:item.request finished:^(NSURLResponse *response, NSData *data, NSError *error) {
      [weak _apxWebAnswer:response data:data error:error item:item navigation:n index:index];
    }];
    [handler webView:self startURLSchemeTask:task];
    return;
  }
  if (![scheme isEqual:@"http"] && ![scheme isEqual:@"https"]) {
    ApxOnMain(^{
      [self _apxWebFail:web_error(NSURLErrorDomain, NSURLErrorUnsupportedURL, @"unsupported URL", url) navigation:n];
    });
    return;
  }
  NSMutableURLRequest *request = [item.request mutableCopy];
  if (_customUserAgent) [request setValue:_customUserAgent forHTTPHeaderField:@"User-Agent"];
  if (!_session)
    _session = [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.defaultSessionConfiguration];
  _task =
      [_session dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        ApxOnMain(^{ [weak _apxWebAnswer:response data:data error:error item:item navigation:n index:index]; });
      }];
  [_task _apxResume];
}
- (id<WKURLSchemeHandler>)_apxWebHandler:(NSURL *)url {
  NSString *scheme = url.scheme;
  return [_configuration urlSchemeHandlerForURLScheme:scheme] ?: [_configuration urlSchemeHandlerForURLScheme:scheme.lowercaseString];
}
- (void)_apxWebAnswer:(NSURLResponse *)response
              data:(NSData *)data
             error:(NSError *)error
              item:(WKBackForwardListItem *)item
        navigation:(WKNavigation *)n
             index:(NSInteger)index {
  if (_navigation != n) return;
  if (!response || error) {
    [self _apxWebFail:error ?: web_error(NSURLErrorDomain, NSURLErrorUnknown, @"unknown error", item.URL) navigation:n];
    return;
  }
  // UNDOCUMENTED what another address in the answer of a handler of the app means: nothing here.
  if (response.URL && ![response.URL isEqual:item.URL] && ![self _apxWebHandler:item.URL]) {
    item.URL = response.URL;
    self.URL = response.URL;
    if ([_navigationDelegate respondsToSelector:@selector(webView:didReceiveServerRedirectForProvisionalNavigation:)])
      [_navigationDelegate webView:self didReceiveServerRedirectForProvisionalNavigation:n];
  }
  WKNavigationResponse *r = [WKNavigationResponse new];
  r.forMainFrame = YES;
  r.response = response;
  NSString *type = response.MIMEType ?: @"text/html";
  r.canShowMIMEType =
      [type hasPrefix:@"text/"] || [type hasPrefix:@"image/"] || [type hasSuffix:@"json"] || [type hasSuffix:@"xml"];
  void (^decided)(WKNavigationResponsePolicy) = ^(WKNavigationResponsePolicy policy) {
    if (policy == WKNavigationResponsePolicyAllow) {
      [self _apxWebCommit:item data:data type:type encoding:[self _apxWebEncoding:response.textEncodingName] navigation:n
                 index:index];
    } else if (policy == WKNavigationResponsePolicyDownload) {
      [self _apxWebStop];
      NSURLRequest *req = item.request ?: [NSURLRequest requestWithURL:item.URL];
      WKDownload *dl = [[WKDownload alloc] _initApxWithRequest:req webView:self frame:[self _apxWebFrame]];
      id<WKNavigationDelegate> d = self->_navigationDelegate;
      if ([d respondsToSelector:@selector(webView:navigationResponse:didBecomeDownload:)])
        [d webView:self navigationResponse:r didBecomeDownload:dl];
      [dl _apxStart];
    } else {
      [self _apxWebFail:web_error(@"WebKitErrorDomain", 102, @"Frame load interrupted", item.URL) navigation:n];
    }
  };
  if ([_navigationDelegate respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)])
    [_navigationDelegate webView:self decidePolicyForNavigationResponse:r decisionHandler:decided];
  else decided(r.canShowMIMEType ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyCancel);
}
- (NSStringEncoding)_apxWebEncoding:(NSString *)name {
  if (!name.length) return 0;
  CFStringEncoding e = CFStringConvertIANACharSetNameToEncoding((__bridge CFStringRef)name);
  return e == kCFStringEncodingInvalidId ? 0 : CFStringConvertEncodingToNSStringEncoding(e);
}
- (void)_apxWebCommit:(WKBackForwardListItem *)item
              data:(NSData *)data
              type:(NSString *)type
          encoding:(NSStringEncoding)encoding
        navigation:(WKNavigation *)n
             index:(NSInteger)index {
  if (_navigation != n) return;
  _told = ApxWebCommitted;
  if (!item._apxPage) item._apxPage = index < 0 ? [NSObject new] : _backForwardList.currentItem._apxPage;
  [self _apxWebList:item index:index];
  self.estimatedProgress = 0.5;
  if (self.title.length) self.title = @"";
  APXPageScripts *scripts = _scripts = [[APXPageScripts alloc] initWithView:self];  // what the delegate asks now is of the new page
  if ([_navigationDelegate respondsToSelector:@selector(webView:didCommitNavigation:)])
    [_navigationDelegate webView:self didCommitNavigation:n];
  [self _apxWebArrows];
  [scripts start];
  if (_navigation != n) return;
  [self _apxWebShow:data type:type ?: @"text/html" encoding:encoding];
  [scripts end];
  item.title = self.title;
  if (_navigation != n) return;
  _navigation = nil;
  _task = nil;
  _schemeTask = nil;
  _schemeHandler = nil;
  self.estimatedProgress = 1;
  self.loading = NO;
  if ([_navigationDelegate respondsToSelector:@selector(webView:didFinishNavigation:)])
    [_navigationDelegate webView:self didFinishNavigation:n];
}

// ---- The page ----
- (void)_apxWebShow:(NSData *)data type:(NSString *)type encoding:(NSStringEncoding)encoding {
  apx_web_missing();  // the text of the page is all that is shown: no style sheets, scripts of the page, images or forms
  NSDictionary *plain =
      @{NSFontAttributeName : [UIFont fontWithName:@"Courier" size:13] ?: [UIFont systemFontOfSize:13]};
  NSAttributedString *text = nil;
  _source = @"";
  if ([type hasPrefix:@"image/"]) {
    UIImage *image = [UIImage imageWithData:data];
    if (image) {
      NSTextAttachment *a = [NSTextAttachment new];
      a.image = image;
      CGFloat width = MAX(1, self.bounds.size.width - 16), scale = MIN(1, width / image.size.width);
      a.bounds = CGRectMake(0, 0, image.size.width * scale, image.size.height * scale);
      text = [NSAttributedString attributedStringWithAttachment:a];
    }
  } else {
    if (encoding) _source = [[NSString alloc] initWithData:data encoding:encoding];
    if (!_source.length) _source = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (!_source) _source = [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] ?: @"";
    if ([type rangeOfString:@"html"].length) {
      NSDictionary *options = @{
        NSDocumentTypeDocumentOption : NSHTMLTextDocumentType,
        NSCharacterEncodingDocumentOption : @(NSUTF8StringEncoding)
      };
      text = [[NSAttributedString alloc] initWithData:[_source dataUsingEncoding:NSUTF8StringEncoding]
                                              options:options
                                   documentAttributes:nil
                                                error:nil];
      text = [self _apxWebLarger:text];
      NSString *title = [self _apxWebTitle];
      if (title.length) self.title = title;
    } else {
      text = [[NSAttributedString alloc] initWithString:_source attributes:plain];
    }
  }
  _text.attributedText = text ?: [NSAttributedString new];
  [_scrollView
      setContentOffset:CGPointMake(-_scrollView.adjustedContentInset.left, -_scrollView.adjustedContentInset.top)];
  [self _apxWebMeasure];
}
// The reader's text is 12 points, as UIKit's; a web page's is 16.
- (NSAttributedString *)_apxWebLarger:(NSAttributedString *)text {
  NSMutableAttributedString *larger = [text mutableCopy];
  [text enumerateAttribute:NSFontAttributeName
                   inRange:NSMakeRange(0, text.length)
                   options:0
                usingBlock:^(UIFont *font, NSRange range, BOOL *stop) {
                  UIFont *f = [font fontWithSize:font.pointSize * 4 / 3];
                  if (f) [larger addAttribute:NSFontAttributeName value:f range:range];
                }];
  return larger;
}
- (NSString *)_apxWebTitle {
  NSRange open = [_source rangeOfString:@"<title" options:NSCaseInsensitiveSearch];
  if (!open.length) return nil;
  NSRange rest = NSMakeRange(NSMaxRange(open), _source.length - NSMaxRange(open));
  NSRange start = [_source rangeOfString:@">" options:0 range:rest];
  NSRange end = [_source rangeOfString:@"</title" options:NSCaseInsensitiveSearch range:rest];
  if (!start.length || !end.length || end.location < start.location) return nil;
  NSString *raw = [_source substringWithRange:NSMakeRange(start.location + 1, end.location - start.location - 1)];
  // The reader of HTML knows the character references.
  NSData *data = [[NSString stringWithFormat:@"<p>%@</p>", raw] dataUsingEncoding:NSUTF8StringEncoding];
  NSDictionary *options = @{
    NSDocumentTypeDocumentOption : NSHTMLTextDocumentType,
    NSCharacterEncodingDocumentOption : @(NSUTF8StringEncoding)
  };
  NSString *text =
      [[NSAttributedString alloc] initWithData:data options:options documentAttributes:nil error:nil].string;
  return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}
- (NSURL *)_apxTarget:(NSURL *)url { return [NSURL URLWithString:url.relativeString relativeToURL:_backForwardList.currentItem.URL ?: _URL].absoluteURL ?: url; }  // _URL may be of another page, which still loads
// The menu of a link, when the app gives it one at once.
- (UITextItemMenuConfiguration *)textView:(UITextView *)view menuConfigurationForTextItem:(UITextItem *)item defaultMenu:(UIMenu *)menu {
  id<WKUIDelegate> d = self.UIDelegate;
  _pressed = nil;
  if (!item.link) return [UITextItemMenuConfiguration configurationWithMenu:menu];
  if (![d respondsToSelector:@selector(webView:contextMenuConfigurationForElement:completionHandler:)]) return nil;
  NSURL *link = [self _apxTarget:item.link];
  WKContextMenuElementInfo *info = [[WKContextMenuElementInfo alloc] initApx:link];
  __block UIContextMenuConfiguration *got;
  __block BOOL answered = NO, late = NO;
  [d webView:self contextMenuConfigurationForElement:info completionHandler:^(UIContextMenuConfiguration *c) {
    got = c, answered = YES;
    if (late && c) apx_gap("WebKit: the menu of a link that the app gives only later is not shown");
  }];
  late = !answered;
  __weak WKWebView *me = self;
  UIMenu *own = [got _apxMenuWith:@[  // UNDOCUMENTED: which actions are suggested
    [UIAction actionWithTitle:apx_kit_string(@"Open Link") image:[UIImage systemImageNamed:@"safari"] identifier:nil handler:^(UIAction *a) { [me loadRequest:[NSURLRequest requestWithURL:link]]; }],
    [UIAction actionWithTitle:apx_kit_string(@"Copy Link") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) { UIPasteboard.generalPasteboard.URL = link; }],
  ]];
  if (!own.children.count) return nil;
  _pressed = info;
  return [UITextItemMenuConfiguration configurationWithMenu:own];
}
- (void)textView:(UITextView *)view textItemMenuWillDisplayForTextItem:(UITextItem *)item animator:(id<UIContextMenuInteractionAnimating>)animator {
  if (_pressed && [self.UIDelegate respondsToSelector:@selector(webView:contextMenuWillPresentForElement:)]) [self.UIDelegate webView:self contextMenuWillPresentForElement:_pressed];
}
- (void)textView:(UITextView *)view textItemMenuWillEndForTextItem:(UITextItem *)item animator:(id<UIContextMenuInteractionAnimating>)animator {
  if (_pressed && [self.UIDelegate respondsToSelector:@selector(webView:contextMenuDidEndForElement:)]) [self.UIDelegate webView:self contextMenuDidEndForElement:_pressed];
  _pressed = nil;
}
- (BOOL)textView:(UITextView *)view
    shouldInteractWithURL:(NSURL *)url
                  inRange:(NSRange)range
              interaction:(UITextItemInteraction)how {
  if (how != UITextItemInteractionInvokeDefaultAction) return NO;
  WKBackForwardListItem *item = [self _apxWebItem:[NSURLRequest requestWithURL:[self _apxTarget:url]]];
  [self _apxWebLoad:item type:WKNavigationTypeLinkActivated index:-1];
  return NO;
}

// ---- What apps call ----
- (WKBackForwardListItem *)_apxWebItem:(NSURLRequest *)request {
  WKBackForwardListItem *item = [WKBackForwardListItem new];
  item.request = request;
  item.URL = item.initialURL = request.URL;
  return item;
}
- (WKNavigation *)loadRequest:(NSURLRequest *)request {
  if (__apxPage) return [__apxPage load:request reads:nil];
  return [self _apxWebLoad:[self _apxWebItem:request] type:WKNavigationTypeOther index:-1];
}
- (WKNavigation *)loadFileURL:(NSURL *)url allowingReadAccessToURL:(NSURL *)readAccess {
  if (!url.isFileURL) [NSException raise:NSInvalidArgumentException format:@"%@ is not a file URL", url];
  if (!readAccess.isFileURL) [NSException raise:NSInvalidArgumentException format:@"%@ is not a file URL", readAccess];
  NSURLRequest *request = [NSURLRequest requestWithURL:url];
  return __apxPage ? [__apxPage load:request reads:readAccess] : [self loadRequest:request];
}
- (WKNavigation *)loadFileRequest:(NSURLRequest *)request allowingReadAccessToURL:(NSURL *)readAccess { return [self loadFileURL:request.URL allowingReadAccessToURL:readAccess]; }
- (WKNavigation *)loadSimulatedRequest:(NSURLRequest *)request response:(NSURLResponse *)response responseData:(NSData *)data {
  return [self loadData:data MIMEType:response.MIMEType ?: @"text/html" characterEncodingName:response.textEncodingName ?: @"" baseURL:request.URL];
}
- (WKNavigation *)loadSimulatedRequest:(NSURLRequest *)request responseHTMLString:(NSString *)string { return [self loadHTMLString:string baseURL:request.URL]; }
- (WKNavigation *)loadHTMLString:(NSString *)html baseURL:(NSURL *)base {
  return [self loadData:[html ?: @"" dataUsingEncoding:NSUTF8StringEncoding]
                   MIMEType:@"text/html"
      characterEncodingName:@"utf-8"
                    baseURL:base ?: [NSURL URLWithString:@"about:blank"]];
}
- (WKNavigation *)loadData:(NSData *)data
                  MIMEType:(NSString *)type
     characterEncodingName:(NSString *)encoding
                   baseURL:(NSURL *)base {
  if (__apxPage) return [__apxPage load:data ?: [NSData data] type:type ?: @"text/html" encoding:encoding ?: @"" base:base ?: [NSURL URLWithString:@"about:blank"]];
  WKBackForwardListItem *item =
      [self _apxWebItem:[NSURLRequest requestWithURL:base ?: [NSURL URLWithString:@"about:blank"]]];
  item.data = data ?: [NSData data];
  item.type = type;
  item._apxEncoding = [self _apxWebEncoding:encoding];
  return [self _apxWebLoad:item type:WKNavigationTypeOther index:-1];
}
- (WKNavigation *)goToBackForwardListItem:(WKBackForwardListItem *)item {
  if (__apxPage) return [__apxPage go:item];
  NSUInteger i = [_backForwardList.items indexOfObjectIdenticalTo:item];
  return i == NSNotFound ? nil : [self _apxWebLoad:item type:WKNavigationTypeBackForward index:i];
}
- (WKNavigation *)goBack {
  WKBackForwardListItem *item = _backForwardList.backItem;
  return item ? [self goToBackForwardListItem:item] : nil;
}
- (WKNavigation *)goForward {
  WKBackForwardListItem *item = _backForwardList.forwardItem;
  return item ? [self goToBackForwardListItem:item] : nil;
}
- (WKNavigation *)reload {
  if (__apxPage) return [__apxPage reload:NO];
  WKBackForwardListItem *item = _backForwardList.currentItem;
  return item ? [self _apxWebLoad:item type:WKNavigationTypeReload index:_backForwardList.index] : nil;
}
- (WKNavigation *)reloadFromOrigin { return __apxPage ? [__apxPage reload:YES] : [self reload]; }
- (void)stopLoading {
  if (__apxPage) { [__apxPage stop]; return; }
  WKNavigation *n = _navigation;
  if (!n) return;
  if (_told == ApxWebAsked) {
    [self _apxWebStop];  // there is no start to report an end of
    return;
  }
  NSError *error = web_error(NSURLErrorDomain, NSURLErrorCancelled, @"cancelled", _URL);
  [self _apxWebCancelTask];
  ApxOnMain(^{ [self _apxWebFail:error navigation:n]; });
}
- (BOOL)hasOnlySecureContent { return [_URL.scheme.lowercaseString isEqual:@"https"]; }
+ (BOOL)handlesURLScheme:(NSString *)scheme {
  return [@[ @"http", @"https", @"file", @"about", @"data", @"blob", @"javascript", @"ftp" ]
      containsObject:scheme.lowercaseString ?: @""];
}
// The usual questions about a page, which need no script engine.
- (id)_apxWebAnswer:(NSString *)script {
  NSString *s = [script stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  while ([s hasSuffix:@";"]) s = [s substringToIndex:s.length - 1];
  if ([s hasSuffix:@".toString()"]) s = [s substringToIndex:s.length - 11];
  if ([s isEqual:@"document.title"]) return self.title ?: @"";
  if ([s isEqual:@"document.readyState"]) return _loading ? @"loading" : @"complete";
  if ([s isEqual:@"document.documentElement.outerHTML"]) return _source ?: @"";
  if ([s isEqual:@"document.body.innerText"] || [s isEqual:@"document.body.textContent"]) return _text.text ?: @"";
  if ([s isEqual:@"window.location.href"] || [s isEqual:@"document.URL"]) return _URL.absoluteString ?: @"about:blank";
  for (NSString *element in @[ @"document.body.", @"document.documentElement." ])
    if ([s isEqual:[element stringByAppendingString:@"scrollHeight"]] ||
        [s isEqual:[element stringByAppendingString:@"offsetHeight"]])
      return @(_scrollView.contentSize.height);
  return nil;
}
- (void)evaluateJavaScript:(NSString *)script completionHandler:(void (^)(id, NSError *))completion {
  [self evaluateJavaScript:script inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:completion];
}
- (APXPageScripts *)_apxWebScripts {
  if (!_scripts) _scripts = [[APXPageScripts alloc] initWithView:self];  // of the empty page before the first one
  return _scripts;
}
- (void)evaluateJavaScript:(NSString *)script
                   inFrame:(WKFrameInfo *)frame
            inContentWorld:(WKContentWorld *)world
         completionHandler:(void (^)(id, NSError *))completion {
  if (__apxPage) { [__apxPage evaluate:script ?: @"" arguments:nil frame:frame world:world completion:completion]; return; }
  id value = _scripts.used ? nil : [self _apxWebAnswer:script];
  if (!value) [self._apxWebScripts evaluate:script arguments:nil world:world completion:completion];
  else if (completion) ApxOnMain(^{ completion(value, nil); });
}
- (NSString *)_apxWebString:(NSString *)script {  // for UIWebView
  if (__apxPage) return [__apxPage stringOf:script];
  id value = _scripts.used ? nil : [self _apxWebAnswer:script];
  return value ? [value description] : [self._apxWebScripts stringOf:script];
}
- (void)callAsyncJavaScript:(NSString *)body
                  arguments:(NSDictionary *)arguments
                    inFrame:(WKFrameInfo *)frame
             inContentWorld:(WKContentWorld *)world
          completionHandler:(void (^)(id, NSError *))completion {
  if (__apxPage) { [__apxPage evaluate:body ?: @"" arguments:arguments ?: @{} frame:frame world:world completion:completion]; return; }
  [self._apxWebScripts evaluate:body arguments:arguments ?: @{} world:world completion:completion];
}
- (void)setNavigationDelegate:(id<WKNavigationDelegate>)d {
  if (d != _navigationDelegate) [__apxPage delegateChanged];
  _navigationDelegate = d;
}
- (void)setCustomUserAgent:(NSString *)agent {
  _customUserAgent = [agent copy];
  [__apxPage changed];
}
- (void)setPageZoom:(CGFloat)zoom {
  _pageZoom = zoom;
  if (__apxPage) [__apxPage zoomChanged];
  else if (zoom != 1) apx_gap("WKWebView: pageZoom");
}
- (void)setMediaType:(NSString *)type {
  _mediaType = [type copy];
  if (__apxPage) [__apxPage mediaTypeChanged];
  else if (type) apx_gap("WKWebView: mediaType");
}
- (UIColor *)underPageBackgroundColor { return _under ?: self.backgroundColor; }
- (void)setUnderPageBackgroundColor:(UIColor *)color {
  _under = [color copy];
  [__apxPage backgroundChanged];
}
- (void)takeSnapshotWithConfiguration:(WKSnapshotConfiguration *)c completionHandler:(void (^)(UIImage *, NSError *))completion {
  if (__apxPage) { [__apxPage snapshot:c completion:completion]; return; }
  CGRect whole = self.bounds, rect = !c || CGRectIsNull(c.rect) ? whole : CGRectIntersection(c.rect, whole);
  UIImage *image = nil;
  if (!CGRectIsEmpty(rect)) {
    CGFloat scale = c.snapshotWidth.doubleValue > 0 ? c.snapshotWidth.doubleValue / rect.size.width : 1;
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(rect.size.width * scale, rect.size.height * scale), NO, 0);
    CGContextRef g = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(g, scale, scale);
    CGContextTranslateCTM(g, -rect.origin.x, -rect.origin.y);
    [self.layer renderInContext:g];
    image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
  }
  ApxOnMain(^{ completion(image, image ? nil : web_error(WKErrorDomain, WKErrorUnknown, @"An unknown error occurred", nil)); });
}
// One page as large as what is asked for. The page is a picture in it, so its text cannot be searched or selected, as a phone's can.
- (void)createPDFWithConfiguration:(WKPDFConfiguration *)c completionHandler:(void (^)(NSData *, NSError *))completion {
  WKSnapshotConfiguration *s = [WKSnapshotConfiguration new];
  if (c) s.rect = c.rect;
  BOOL seeThrough = c.allowTransparentBackground;
  [self takeSnapshotWithConfiguration:s completionHandler:^(UIImage *image, NSError *error) {
    if (!image) { completion(nil, error); return; }
    CGRect page = {CGPointZero, image.size};
    completion([[[UIGraphicsPDFRenderer alloc] initWithBounds:page] PDFDataWithActions:^(UIGraphicsPDFRendererContext *g) {
      [g beginPage];
      if (!seeThrough) {
        [UIColor.whiteColor setFill];
        UIRectFill(page);
      }
      [image drawInRect:page];
    }], nil);
  }];
}
- (void)findString:(NSString *)string withConfiguration:(WKFindConfiguration *)c completionHandler:(void (^)(WKFindResult *))completion {
  if (!c) c = [WKFindConfiguration new];
  void (^found)(BOOL) = ^(BOOL yes) {
    WKFindResult *r = [WKFindResult new];
    r.matchFound = yes;
    completion(r);
  };
  if (!__apxPage) {
    BOOL yes = string.length && [_text.text rangeOfString:string options:c.caseSensitive ? 0 : NSCaseInsensitiveSearch].length;
    ApxOnMain(^{ found(yes); });
    return;
  }
  [__apxPage evaluate:@"return !!text && window.find(text, exact, back, wraps)"
      arguments:@{@"text": string ?: @"", @"exact": @(c.caseSensitive), @"back": @(c.backwards), @"wraps": @(c.wraps)} frame:nil world:WKContentWorld.defaultClientWorld
      completion:^(id value, NSError *error) { found([value isKindOfClass:NSNumber.class] && [value boolValue]); }];
}
- (void)startDownloadUsingRequest:(NSURLRequest *)request completionHandler:(void (^)(WKDownload *))completionHandler {
  WKDownload *dl = [[WKDownload alloc] _initApxWithRequest:request webView:self frame:[self _apxWebFrame]];
  ApxOnMain(^{
    if (completionHandler) completionHandler(dl);
    [dl _apxStart];
  });
}
- (void)dealloc {
  [__apxPage close];
  [_session invalidateAndCancel];
  [_schemeTask abandon];  // the handler cannot be told without a view
}
@end
